defmodule ChainagentWeb.ChainLookupLiveTest do
  # The chain editor's Add view (`ChainagentWeb.ChainEditLive`):
  # - a lookup's answer becomes one deck, two events then a market, until either
  #   runs out;
  # - For, Against and Neither keep an event with that bearing as an evidence node;
  #   Supports and Disputes add a market's Series rising that way; Skip writes
  #   nothing; each choice leaves the deck and the next card is on top;
  # - a choice sent against a revision that moved on comes back to the deck with
  #   nothing written, and lands when pressed again;
  # - a page kept for the chain already leaves the deck with nothing written;
  # - a lookup the backend refuses says why in the deck's place.
  # OpenRouter is `OpenRouter` below, a local server, and Polymarket is `Site`; no
  # test calls the real ones. test/browser/lookup.spec.ts walks the page itself.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.{Repo, Research, ResearchFixtures}
  alias ChainagentWeb.Components.ChainParts

  @endpoint ChainagentWeb.Endpoint

  # How long a lookup or a choice may take: each calls a stand-in and writes.
  @async_ms 5_000

  @events [
    {"Dock workers walked out", "2026-11-02", "https://news.example.com/strike"},
    {"Ships queued outside the harbour", "2026-11-03", "https://news.example.com/ships"},
    {"Talks began at the port", "2026-11-05", "https://news.example.com/talks"}
  ]

  @markets [
    {"harbour-reopens", "Will the harbour reopen by December?"},
    {"harbour-strike-ends", "Will the harbour strike end by December?"}
  ]

  defmodule OpenRouter do
    # Answers "harbour strike" with the three events, each on a page it cites.
    @moduledoc false
    @behaviour Plug

    @impl true
    def init(events), do: events

    @impl true
    def call(conn, events) do
      {:ok, body, conn} = Plug.Conn.read_body(conn)

      %{"messages" => [_system, %{"role" => "user", "content" => "harbour strike"}]} =
        JSON.decode!(body)

      found =
        for {title, on, url} <- events,
            do: %{"title" => title, "on" => on, "url" => url, "publisher" => "Harbour Post"}

      cited =
        for {title, _on, url} <- events,
            do: %{"type" => "url_citation", "url_citation" => %{"url" => url, "title" => title}}

      answer = %{
        "choices" => [
          %{
            "message" => %{
              "content" => JSON.encode!(%{"topic" => "Harbour strike", "events" => found}),
              "annotations" => cited
            }
          }
        ],
        "usage" => %{"cost" => 0.01}
      }

      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(200, JSON.encode!(answer))
    end
  end

  defmodule Site do
    # Gamma's search for "Harbour strike" finds the two markets; Gamma's markets
    # by slug and each token's prices, a point an hour, list one.
    @moduledoc false

    @markets %{
      "harbour-reopens" => "Will the harbour reopen by December?",
      "harbour-strike-ends" => "Will the harbour strike end by December?"
    }

    def request(:get, url, _opts), do: answer(URI.parse(url))

    defp answer(%URI{host: "gamma-api.polymarket.com", path: "/public-search", query: query}) do
      %{"q" => "Harbour strike"} = URI.decode_query(query)
      json(%{"events" => [%{"markets" => Enum.map(@markets, &market/1)}]})
    end

    defp answer(%URI{host: "gamma-api.polymarket.com", path: "/markets", query: query}) do
      %{"slug" => slug} = URI.decode_query(query)

      json([
        Map.merge(market({slug, @markets[slug]}), %{
          "clobTokenIds" => JSON.encode!(["#{slug}-yes", "#{slug}-no"]),
          "endDate" => "2026-12-31T12:00:00Z"
        })
      ])
    end

    defp answer(%URI{host: "clob.polymarket.com", path: "/prices-history", query: query}) do
      %{"startTs" => start, "endTs" => stop} = URI.decode_query(query)
      {start, stop} = {String.to_integer(start), String.to_integer(stop)}

      json(%{
        "history" =>
          for(t <- div(start, 3600)..div(stop, 3600), t * 3600 >= start, do: %{"t" => t * 3600, "p" => 0.41})
      })
    end

    defp market({slug, question}) do
      %{
        "slug" => slug,
        "question" => question,
        "active" => true,
        "closed" => false,
        "outcomes" => JSON.encode!(["Yes", "No"])
      }
    end

    defp json(body),
      do:
        {:ok,
         %{status: 200, headers: [{"content-type", "application/json"}], body: JSON.encode!(body)}}
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    openrouter =
      start_supervised!(
        {Bandit, plug: {OpenRouter, @events}, ip: :loopback, port: 0, startup_log: false}
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(openrouter)

    restore(
      :chainagent,
      :lookup,
      Keyword.merge(Application.fetch_env!(:chainagent, :lookup),
        endpoint: "http://127.0.0.1:#{port}/",
        api_key: "test-key"
      )
    )

    restore(:regent_http, :public_client, Site)

    {person, account} = ResearchFixtures.person()
    chain = ResearchFixtures.chain!(person)
    {:ok, view, _html} = live(signed_in(account), "/app/chains/#{chain.id}/edit")
    %{person: person, chain: chain, view: view}
  end

  test "a lookup becomes one deck, and each choice adds what it says", ctx do
    [first, second, third] = Enum.map(@events, &elem(&1, 0))
    [reopens, ends] = Enum.map(@markets, &elem(&1, 1))

    look_up(ctx.view)
    assert has_element?(ctx.view, "#lookup-count", ~r/1\s+of\s+5/)
    assert top(ctx.view) =~ first

    choose(ctx.view, "for")
    assert top(ctx.view) =~ second
    choose(ctx.view, "against")
    assert top(ctx.view) =~ reopens
    refute has_element?(ctx.view, "#lookup-for")
    choose(ctx.view, "supports")
    assert top(ctx.view) =~ third
    choose(ctx.view, "neither")
    assert top(ctx.view) =~ ends
    choose(ctx.view, "disputes")
    assert has_element?(ctx.view, "#lookup-done")

    chain = Research.get_chain_for_display!(ctx.chain.id, actor: ctx.person, load: [nodes: [:keep]])
    assert chain.revision == 5

    assert chain.nodes |> Enum.map(&kept/1) |> Enum.sort() ==
             Enum.sort([
               {:evidence, first, :supports},
               {:evidence, second, :contradicts},
               {:evidence, third, :neither},
               {:series, reopens, :supports},
               {:series, ends, :disputes}
             ])
  end

  test "Skip writes nothing; a stale choice comes back; a page kept already leaves the deck",
       ctx do
    [first, second | _] = Enum.map(@events, &elem(&1, 0))
    look_up(ctx.view)

    # Kept from elsewhere, which the page is told of: the page is on the chain
    # already, so this press leaves the deck.
    {:ok, _kept} =
      Research.keep_found(
        %{
          chain_id: ctx.chain.id,
          bearing: :supports,
          reason: "harbour strike",
          url: "https://news.example.com/strike",
          page_title: first,
          publisher: "Harbour Post",
          title: first,
          on: ~D[2026-11-02],
          expected_revision: 0
        },
        actor: ctx.person
      )

    choose(ctx.view, "for")
    assert top(ctx.view) =~ second
    assert ResearchFixtures.revision(ctx.chain.id) == 1

    # A change elsewhere the page is not told of: the choice comes back, unwritten.
    chain = Research.get_chain!(ctx.chain.id, actor: ctx.person)

    {:ok, _elsewhere, _notifications} =
      Research.edit_chain(chain, %{title: "Elsewhere", expected_revision: chain.revision},
        actor: ctx.person,
        return_notifications?: true
      )

    choose(ctx.view, "against")
    assert has_element?(ctx.view, "#lookup-said", ChainParts.conflict())
    assert top(ctx.view) =~ second
    assert ResearchFixtures.revision(ctx.chain.id) == 2

    choose(ctx.view, "against")
    refute top(ctx.view) =~ second
    assert ResearchFixtures.revision(ctx.chain.id) == 3

    choose(ctx.view, "skip")
    assert ResearchFixtures.revision(ctx.chain.id) == 3
    assert has_element?(ctx.view, "#lookup-count", ~r/4\s+of\s+5/)
  end

  test "a lookup the backend refuses says why in the deck's place", ctx do
    restore(:chainagent, :lookup, Keyword.delete(Application.fetch_env!(:chainagent, :lookup), :api_key))

    look_up(ctx.view)
    assert has_element?(ctx.view, "#lookup-refused")
    refute has_element?(ctx.view, ".lookup-card")
  end

  defp look_up(view) do
    view |> form("#lookup-form", words: "harbour strike") |> render_submit()
    render_async(view, @async_ms)
  end

  defp choose(view, choice) do
    view |> element("#lookup-#{choice}") |> render_click()
    render_async(view, @async_ms)
  end

  defp top(view), do: view |> element(~s(.lookup-card[data-depth="0"] h3)) |> render()

  defp kept(%{kind: :evidence, title: title, keep: %{bearing: bearing}}), do: {:evidence, title, bearing}
  defp kept(%{kind: :series, title: title, rise: rise}), do: {:series, title, rise}

  defp visitor do
    build_conn()
    |> put_req_header("accept", "text/html")
    |> Plug.Conn.put_private(:live_view_connect_info, %{})
  end

  defp signed_in(account) do
    {:bootstrap, claim} = SessionAuthority.renew(nil)
    {:ok, :bind, claim} = SessionAuthority.sign_in(claim, account.id)
    Plug.Test.init_test_session(visitor(), SessionAuthority.session(claim))
  end

  defp restore(app, key, value) do
    old = Application.fetch_env(app, key)
    Application.put_env(app, key, value)

    on_exit(fn ->
      case old do
        {:ok, value} -> Application.put_env(app, key, value)
        :error -> Application.delete_env(app, key)
      end
    end)
  end
end
