defmodule Chainagent.Research.FoundSeriesTest do
  # Invariant: a chain's owner, in person or through an agent they paired, adds a
  # Series of a market a lookup found in one step:
  # - a market the site does not list yet is listed first, at most five a day for
  #   each person, its prices read at once, and the Series starts on the first
  #   day it has a price;
  # - a market the site lists already is used as it is, and read no sooner;
  # - nobody else adds one to the chain or lists a market for it;
  # - a market listed and then refused for want of prices stays listed, and the
  #   chain is left as it was.
  # Polymarket is `Site` below; no test calls the real one.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures

  require Ash.Query

  alias Ash.Error.Changes.{InvalidArgument, InvalidAttribute}
  alias Chainagent.Actors.System
  alias Chainagent.{Limits, Repo, Research}
  alias Chainagent.Research.{Market, Node}

  defmodule Site do
    # Gamma's markets by slug, and each outcome token's price, a point an hour;
    # "444"'s history cannot be read.
    @moduledoc false

    @markets %{
      "harbour-reopens" => {"Will the harbour reopen by December?", ["111", "222"]},
      "harbour-fails" => {"Will the dock cranes be fixed?", ["444", "445"]}
    }

    def request(:get, url, opts) do
      send(self(), {:asked, url, opts})
      answer(URI.parse(url))
    end

    defp answer(%URI{host: "gamma-api.polymarket.com", path: "/markets", query: query}) do
      %{"slug" => slug} = URI.decode_query(query)
      {question, tokens} = @markets[slug]

      json([
        %{
          "slug" => slug,
          "question" => question,
          "closed" => false,
          "outcomes" => JSON.encode!(["Yes", "No"]),
          "clobTokenIds" => JSON.encode!(tokens),
          "endDate" => "2026-12-31T12:00:00Z"
        }
      ])
    end

    defp answer(%URI{host: "clob.polymarket.com", path: "/prices-history", query: query}) do
      %{"market" => token, "startTs" => start, "endTs" => stop} = URI.decode_query(query)
      {start, stop} = {String.to_integer(start), String.to_integer(stop)}

      case token do
        "444" ->
          {:ok, %{status: 500, headers: [], body: ""}}

        _token ->
          json(%{
            "history" =>
              for(t <- div(start, 3600)..div(stop, 3600), t * 3600 >= start, do: %{"t" => t * 3600, "p" => 0.41})
          })
      end
    end

    defp json(body),
      do:
        {:ok,
         %{status: 200, headers: [{"content-type", "application/json"}], body: JSON.encode!(body)}}
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    Application.put_env(:regent_http, :public_client, Site)
    on_exit(fn -> Application.delete_env(:regent_http, :public_client) end)

    {person, account} = person()
    %{person: person, account: account, chain: chain!(person)}
  end

  test "a market the site does not list is listed, read at once and followed", ctx do
    assert {:ok, %Node{} = series} =
             Research.add_found_series(ctx.chain.id, found("harbour-reopens", 0), actor: ctx.person)

    assert [market] = markets("harbour-reopens")

    assert {market.state, market.outcome, market.name, market.failure} ==
             {:active, "Yes", "Will the harbour reopen by December?", nil}

    assert market.collected_at
    first_day = DateTime.to_date(market.first_hour)
    assert Date.diff(Date.utc_today(), first_day) in 89..90

    assert {series.chain_id, series.kind, series.market_id, series.rise, series.title,
            series.event_on} ==
             {ctx.chain.id, :series, market.id, :supports, market.name, first_day}

    assert revision(ctx.chain.id) == 1
  end

  test "a market the site lists is used as it is, read no sooner", ctx do
    {:ok, first} =
      Research.add_found_series(ctx.chain.id, found("harbour-reopens", 0), actor: ctx.person)

    drain_asked()

    {stranger, stranger_account} = person()
    theirs = chain!(stranger)
    agent = paired_agent(stranger_account)

    assert {:ok, second} =
             Research.add_found_series(theirs.id, found("harbour-reopens", 0, :disputes),
               actor: agent
             )

    assert {second.market_id, second.event_on, second.rise, second.via_agent_id} ==
             {first.market_id, first.event_on, :disputes, agent.agent_id}

    assert [_one] = markets("harbour-reopens")
    assert drain_asked() == []
  end

  test "nobody else adds one to the chain or lists a market for it", ctx do
    {stranger, stranger_account} = person()
    public = chain!(ctx.person)
    {:ok, _public} = publish(public.id, ctx.person)

    for actor <- [stranger, paired_agent(stranger_account)], chain <- [ctx.chain, public] do
      assert {:error, %Ash.Error.Forbidden{}} =
               Research.add_found_series(chain.id, found("harbour-reopens", revision(chain.id)),
                 actor: actor
               )

      assert {:error, %Ash.Error.Forbidden{}} =
               Research.bring_market(
                 %{chain_id: chain.id, link: "harbour-reopens", outcome: "Yes"},
                 actor: actor
               )
    end

    assert markets("harbour-reopens") == []
    assert drain_asked() == []
    assert {revision(ctx.chain.id), revision(public.id)} == {0, 1}
  end

  test "past the day's five listings no market is looked up or listed", ctx do
    for _spent <- 1..5, do: :ok = Limits.spend(:market_bring, Limits.writer(ctx.person))

    assert {:error,
            %Ash.Error.Invalid{
              errors: [%InvalidAttribute{field: :link, vars: [retry_after: seconds]}]
            }} =
             Research.add_found_series(ctx.chain.id, found("harbour-reopens", 0), actor: ctx.person)

    assert seconds in 1..86_400
    assert markets("harbour-reopens") == []
    assert drain_asked() == []
    assert revision(ctx.chain.id) == 0
  end

  test "a market with no prices stays listed and the chain is left as it was", ctx do
    assert {:error, %Ash.Error.Invalid{errors: [%InvalidArgument{field: :slug}]}} =
             Research.add_found_series(ctx.chain.id, found("harbour-fails", 0), actor: ctx.person)

    assert [%Market{failure: :site_error, first_hour: nil}] = markets("harbour-fails")
    assert revision(ctx.chain.id) == 0

    # It is read once by a person; the sweep reads it after that.
    [market] = markets("harbour-fails")
    assert {:error, %Ash.Error.Forbidden{}} = Research.collect_market(market, actor: ctx.person)
  end

  defp found(slug, expected_revision, rise \\ :supports),
    do: %{slug: slug, outcome: "Yes", rise: rise, expected_revision: expected_revision}

  defp markets(slug) do
    Market
    |> Ash.Query.filter(slug == ^slug)
    |> Ash.Query.load(:first_hour)
    |> Ash.read!(actor: %System{})
  end

  defp drain_asked do
    receive do
      {:asked, url, _opts} -> [url | drain_asked()]
    after
      0 -> []
    end
  end
end
