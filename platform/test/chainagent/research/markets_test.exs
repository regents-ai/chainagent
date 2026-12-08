defmodule Chainagent.Research.MarketsTest do
  # Invariant: the site follows the prediction markets an admin lists, and
  # nothing else of the venue:
  # - only an admin adds, pauses, resumes or removes a market; adding looks the
  #   market up at Polymarket and keeps its question, link, venue, unit, outcome
  #   and end, and a link that is no Polymarket market, a closed market, an
  #   outcome it does not list or a market already listed is refused in plain
  #   words on the field that holds it;
  # - the first read keeps about 90 days back, a request for each 14 days, and
  #   every read keeps one price an hour, the hour's last; reading again changes
  #   nothing;
  # - a failed read keeps no price, never counts as collected and says why; a
  #   paused or removed market is not read, and one its venue closed ends and is
  #   not read again, its prices kept;
  # - a price that moved by the venue's large move within 24 hours adds one Lake
  #   item that day, published by the venue and arriving in the Lake's changes;
  # - an owner ties a chain to one listed market at a time and unties it, each a
  #   new revision; the tie is public on a public chain and nobody else's on a
  #   private one.
  # Polymarket is `Site` below; no test calls the real one.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures

  alias Chainagent.{Repo, Research}
  alias Chainagent.Research.{Market, MarketPrice, Source}

  defmodule Site do
    # Gamma's markets by slug, and each outcome token's prices by the hour: a
    # point on the hour and a later one at half past, so the half past stands.
    @markets %{
      "harbour-reopens" => {"Will the harbour reopen by December?", false, ["111", "222"]},
      "harbour-moves" => {"Will the harbour strike end this week?", false, ["333", "334"]},
      "harbour-fails" => {"Will the dock cranes be fixed?", false, ["444", "445"]},
      "harbour-closes" => {"Will the ferry run in November?", true, ["555", "556"]}
    }

    def request(:get, url, opts) do
      send(self(), {:asked, url, opts})
      answer(URI.parse(url))
    end

    defp answer(%URI{host: "gamma-api.polymarket.com", path: "/markets", query: query}) do
      %{"slug" => slug} = URI.decode_query(query)

      case @markets[slug] do
        nil -> json([])
        {question, closed, tokens} -> json([market(slug, question, closed, tokens)])
      end
    end

    defp answer(%URI{host: "clob.polymarket.com", path: "/prices-history", query: query}) do
      %{"market" => token, "startTs" => start, "endTs" => stop} = URI.decode_query(query)
      {start, stop} = {String.to_integer(start), String.to_integer(stop)}

      case token do
        "444" -> {:ok, %{status: 500, headers: [], body: ""}}
        token -> json(%{"history" => history(token, start, stop)})
      end
    end

    defp market(slug, question, closed, tokens) do
      %{
        "slug" => slug,
        "question" => question,
        "closed" => closed,
        "outcomes" => JSON.encode!(["Yes", "No"]),
        "clobTokenIds" => JSON.encode!(tokens),
        "endDate" => "2026-12-31T12:00:00Z"
      }
    end

    # Every point from start to stop, so the hour a window ends in keeps its half
    # past from the next window; the answer also carries a point outside the
    # window, as Polymarket's does.
    defp history(token, start, stop) do
      points =
        for t <- div(start, 1800)..div(stop, 1800), t * 1800 >= start do
          %{"t" => t * 1800, "p" => price(token, t * 1800)}
        end

      points ++ [%{"t" => stop + 7200, "p" => 0.99}]
    end

    # "333" stood at 41% and moved to 55% in the last six hours; the rest stand
    # still, at 41.5% after the half hour.
    defp price("333", t) do
      if t >= :os.system_time(:second) - 6 * 3600, do: 0.55, else: 0.41
    end

    defp price(_token, t), do: if(rem(t, 3600) == 0, do: 0.41, else: 0.415)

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

    # Jev is asked nothing here (Chainagent.Research.LakeLabelsTest asks it).
    key = Application.get_env(:regent_jev, :api_key)
    Application.delete_env(:regent_jev, :api_key)
    on_exit(fn -> Application.put_env(:regent_jev, :api_key, key) end)

    %{admin: admin()}
  end

  test "an admin adds a market from its link or slug, and every other refusal is in plain words",
       %{admin: admin} do
    market =
      Research.add_market!(
        %{link: "https://polymarket.com/event/harbour/harbour-reopens", outcome: " yes "},
        actor: admin
      )

    assert {market.venue, market.slug, market.name, market.url, market.outcome, market.unit,
            market.ends_at, market.state} ==
             {:polymarket, "harbour-reopens", "Will the harbour reopen by December?",
              "https://polymarket.com/market/harbour-reopens", "Yes", :percent,
              ~U[2026-12-31 12:00:00.000000Z], :active}

    # Gamma was asked by slug and nothing on the request names the site.
    assert_received {:asked, "https://gamma-api.polymarket.com/markets?slug=harbour-reopens",
                     opts}

    refute Enum.any?(Keyword.get(opts, :headers, []), fn {name, _value} ->
             String.downcase(name) == "user-agent"
           end)

    for {link, outcome, field, words} <- [
          {"harbour-reopens", "Yes", :link, "That market is already listed."},
          {"https://example.com/harbour-reopens", "Yes", :link,
           "Paste a polymarket.com market link or its slug."},
          {"no-such-market", "Yes", :link,
           "Polymarket has no market at that link. Open the market itself and paste its link."},
          {"harbour-closes", "Yes", :link, "That market has closed."},
          {"harbour-moves", "Maybe", :outcome, "This market’s outcomes are Yes and No."}
        ] do
      assert {:error, error} = Research.add_market(%{link: link, outcome: outcome}, actor: admin)
      assert [%{field: ^field, message: ^words}] = Ash.Error.to_error_class(error).errors
    end

    {person, _account} = person()

    assert {:error, %Ash.Error.Forbidden{}} =
             Research.add_market(%{link: "harbour-moves", outcome: "Yes"}, actor: person)

    assert {:error, %Ash.Error.Forbidden{}} = Research.pause_market(market, actor: person)
    assert {:error, %Ash.Error.Forbidden{}} = Research.remove_market(market, actor: person)

    # Removed, it leaves the list, and the same market may be listed again.
    Research.remove_market!(market, actor: admin)
    assert {:ok, []} = Research.list_markets()
    again = Research.add_market!(%{link: "harbour-reopens", outcome: "No"}, actor: admin)
    assert {:ok, [%{id: id, outcome: "No"}]} = Research.list_markets()
    assert id == again.id
  end

  test "the first read keeps 90 days a price an hour, and reading again changes nothing",
       %{admin: admin} do
    market = Research.add_market!(%{link: "harbour-reopens", outcome: "Yes"}, actor: admin)
    drain_asked()

    collect()

    asked = asked_prices()
    assert length(asked) == 7

    prices = prices(market)
    hours = Enum.map(prices, & &1.hour)
    assert length(hours) == length(Enum.uniq(hours))
    assert length(prices) in (90 * 24 - 1)..(90 * 24 + 1)
    # The hour's last point stands; the hour under way may have only its first yet.
    assert Enum.all?(Enum.drop(prices, -1), &Decimal.equal?(&1.price, Decimal.new("41.50")))
    assert DateTime.diff(DateTime.utc_now(), hd(hours), :day) in 89..90

    market = Ash.get!(Market, market.id, actor: admin)
    assert market.collected_at && market.checked_at && market.failure == nil

    # Not due again within the hour; past it, only the hours since the last kept
    # are asked for, and the rows stay one an hour.
    collect()
    assert asked_prices() == []
    past_interval(market)
    collect()
    assert [_one] = asked_prices()
    assert length(prices(market)) in [length(prices), length(prices) + 1]
    assert Enum.all?(Enum.drop(prices(market), -1), &Decimal.equal?(&1.price, Decimal.new("41.50")))
  end

  test "a failed read keeps no price and says why; paused and removed markets are not read; a closed one ends",
       %{admin: admin} do
    fails = Research.add_market!(%{link: "harbour-fails", outcome: "Yes"}, actor: admin)
    paused = Research.add_market!(%{link: "harbour-reopens", outcome: "Yes"}, actor: admin)
    Research.pause_market!(paused, actor: admin)
    drain_asked()

    collect()

    fails = Ash.get!(Market, fails.id, actor: admin)
    assert {fails.failure, fails.collected_at, prices(fails)} == {:site_error, nil, []}
    assert fails.checked_at
    assert prices(paused) == []
    refute Enum.any?(asked_prices(), &String.contains?(&1, "market=111"))

    # Its venue closed it after it was added: its prices are kept, and it ends.
    ending = Research.add_market!(%{link: "harbour-moves", outcome: "Yes"}, actor: admin)

    Repo.query!(
      "UPDATE chainagent_app.research_markets SET slug = 'harbour-closes' WHERE id = $1",
      [Ecto.UUID.dump!(ending.id)]
    )

    collect()
    ending = Ash.get!(Market, ending.id, actor: admin)
    assert ending.state == :ended
    assert prices(ending) != []
    past_interval(ending)
    drain_asked()
    collect()
    assert asked_prices() == []

    Research.remove_market!(fails, actor: admin)
    past_interval(fails)
    collect()
    assert asked_prices() == []
  end

  test "a large move adds one Lake item that day, published by the venue", %{admin: admin} do
    market = Research.add_market!(%{link: "harbour-moves", outcome: "Yes"}, actor: admin)
    still = Research.add_market!(%{link: "harbour-reopens", outcome: "Yes"}, actor: admin)

    collect()
    past_interval(market)
    collect()

    assert {:ok, %{results: []}} = Research.list_market_moves(still.id)
    assert {:ok, %{results: [move]}} = Research.list_market_moves(market.id)
    today = Date.utc_today()

    assert {move.title, move.publisher, move.url, move.fetch_state, move.published_on,
            move.market_id} ==
             {"Will the harbour strike end this week? Yes moved from 41% to 55% in a day",
              "Polymarket", "#{ChainagentWeb.Endpoint.url()}/markets/#{market.id}/#{today}",
              :retrieved, today, market.id}

    assert move.excerpt =~
             ~r/\AYes was 41% at \d\d:00 UTC on .+ and 55% at \d\d:00 UTC on .+, on Polymarket\.\z/

    assert move.brought_at && move.read_at
    assert {:ok, %Source{id: id}} = Research.get_source_by_url(move.url)
    assert id == move.id

    # It arrives in the Lake's changes, as Jev's labels and agents' sweeps read it.
    {_person, account} = person()
    {:ok, page} = Research.lake_changes(%{}, actor: paired_agent(account))
    assert {:arrived, move.id} in Enum.map(page.entries, &{&1.kind, &1.item.id})

    # The venue's page is never fetched for it.
    refute Enum.any?(asked_all(), &String.starts_with?(&1, "https://polymarket.com"))
  end

  test "an owner ties a chain to one listed market and unties it; the tie shows only where the chain does",
       %{admin: admin} do
    market = Research.add_market!(%{link: "harbour-reopens", outcome: "Yes"}, actor: admin)
    other = Research.add_market!(%{link: "harbour-moves", outcome: "Yes"}, actor: admin)
    {owner, _account} = person()
    {stranger, _account} = person()
    chain = chain!(owner)
    evidence!(chain.id, owner, %{event_on: ~D[2026-11-02]})

    tied = tie!(chain.id, market.id, owner)
    assert {tied.market_id, tied.revision} == {market.id, 2}
    assert tie!(chain.id, other.id, owner).market_id == other.id

    assert {:error, _not_theirs} =
             Research.tie_chain(tied, %{market_id: market.id, expected_revision: 3},
               actor: stranger
             )

    # Private: the tie is the owner's alone; the market lists no chain.
    assert {:ok, %{results: []}} = Research.list_chains_tied_to_market(other.id)
    assert {:ok, nil} = Research.get_chain(chain.id, actor: stranger)
    assert Ash.get!(Market, other.id, load: [:public_chain_count]).public_chain_count == 0

    {:ok, _public} = publish(chain.id, owner)
    assert {:ok, %{results: [%{id: listed}]}} = Research.list_chains_tied_to_market(other.id)
    assert listed == chain.id
    assert Ash.get!(Market, other.id, load: [:public_chain_count]).public_chain_count == 1
    assert {:ok, %{market_id: market_id}} = Research.get_chain(chain.id, actor: stranger)
    assert market_id == other.id

    # A removed market is tied to no new chain, and stays on the chains tied to it.
    Research.remove_market!(market, actor: admin)
    current = Research.get_chain!(chain.id, actor: owner)

    assert {:error, error} =
             Research.tie_chain(
               current,
               %{market_id: market.id, expected_revision: current.revision},
               actor: owner
             )

    assert [%{field: :market_id, message: "Choose a market from the list."}] =
             Ash.Error.to_error_class(error).errors

    untied =
      Research.untie_chain!(current, %{expected_revision: current.revision}, actor: owner)

    assert {untied.market_id, untied.revision} == {nil, current.revision + 1}

    assert {:error, error} =
             Research.untie_chain(untied, %{expected_revision: untied.revision}, actor: owner)

    assert [%{message: "This chain has no market."}] = Ash.Error.to_error_class(error).errors
  end

  test "each dated day shows the day's last price, an undated one none", %{admin: admin} do
    market = Research.add_market!(%{link: "harbour-reopens", outcome: "Yes"}, actor: admin)
    collect()
    today = Date.utc_today()
    yesterday = Date.add(today, -1)

    assert {:ok, closes} = MarketPrice.on_days(market.id, [yesterday, ~D[2001-01-01]])
    assert [^yesterday] = Map.keys(closes)
    assert closes[yesterday].hour == DateTime.new!(yesterday, ~T[23:00:00])
    assert MarketPrice.figure(closes[yesterday].price) == "41.5%"
    assert MarketPrice.on_days(market.id, []) == {:ok, %{}}
  end

  defp tie!(chain_id, market_id, owner) do
    chain = Research.get_chain!(chain_id, actor: owner)

    Research.tie_chain!(chain, %{market_id: market_id, expected_revision: chain.revision},
      actor: owner
    )
  end

  defp collect, do: AshOban.schedule_and_run_triggers({Market, :collect}, drain_queues?: true)

  defp prices(market) do
    {:ok, prices} =
      Research.list_market_prices(
        market.id,
        DateTime.add(DateTime.utc_now(), -100, :day),
        DateTime.add(DateTime.utc_now(), 1, :day)
      )

    prices
  end

  defp past_interval(market) do
    Repo.query!(
      "UPDATE chainagent_app.research_markets SET checked_at = checked_at - interval '1 hour' WHERE id = $1",
      [Ecto.UUID.dump!(market.id)]
    )
  end

  # The price reads asked for since the last look, emptying the mailbox of asks.
  defp asked_prices,
    do: Enum.filter(asked_all(), &String.starts_with?(&1, "https://clob.polymarket.com"))

  defp asked_all do
    receive do
      {:asked, url, _opts} -> [url | asked_all()]
    after
      0 -> []
    end
  end

  defp drain_asked, do: asked_all()

  defp admin do
    did = "did:privy:markets-admin-" <> Ecto.UUID.generate()
    old = Application.fetch_env(:regent_agents, :admins)
    Application.put_env(:regent_agents, :admins, [did])

    on_exit(fn ->
      case old do
        {:ok, value} -> Application.put_env(:regent_agents, :admins, value)
        :error -> Application.delete_env(:regent_agents, :admins)
      end
    end)

    %RegentAgents.Person{privy_user_id: did, role: :admin}
  end
end
