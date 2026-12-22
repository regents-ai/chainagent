defmodule ChainagentWeb.DeskLiveTest do
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.{Repo, Research}
  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.Actors.System
  alias Chainagent.Research.{ChartAttribution, ChartCatalyst, StrategyDesk}

  @endpoint ChainagentWeb.Endpoint

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  test "visitor explores Strategy flow, Data mini-charts, BTC candles, range attribution, and edits thesis" do
    {:ok, view, html} = live(visitor(), "/desk")

    assert html =~ "ECB hike odds: long gold, short crypto"
    assert html =~ "Long GOLD"
    assert html =~ "Short BTC"
    assert has_element?(view, "#desk-strategy-view")
    assert has_element?(view, "#desk-mode-strategy[aria-selected=true]")

    # Pause & Resume, then fire live paper trigger into Position card.
    view |> element("#desk-strategy-view button", "Pause") |> render_click()
    assert render(view) =~ "Strategy paused"

    view |> element("#desk-position-fire-btn") |> render_click()
    assert has_element?(view, "#desk-position-card .desk-pos-live")
    assert render(view) =~ "Open (Paper)"
    assert render(view) =~ "Triggered"

    # Mark position +3% in favor of thesis and close to realize PnL into durable ledger.
    view |> element("#desk-pos-favor") |> render_click()
    assert render(view) =~ "Simulated +3% thesis move"
    assert render(view) =~ "+$"

    view |> element("#desk-pos-close") |> render_click()
    assert render(view) =~ "Realized (1):"
    assert render(view) =~ "Closed paper position"

    # Inline thesis editor updates budget & trigger threshold live.
    view |> element(".desk-edit-btn") |> render_click()

    view
    |> form("#desk-edit-form", %{
      "title" => "ECB hike odds: tightened trigger",
      "budget_usd" => "15000",
      "threshold_pct" => "45"
    })
    |> render_submit()

    assert render(view) =~ "ECB hike odds: tightened trigger"
    assert render(view) =~ "Odds over 45%"

    # Switch to Data mode -> multi-asset mini candlestick grid.
    view |> element("#desk-mode-data") |> render_click()
    assert has_element?(view, "#desk-data-grid")
    assert has_element?(view, "[data-asset=GOLD]")
    assert has_element?(view, "[data-asset=BTC]")
    assert has_element?(view, "[data-asset=ETH]")
    assert has_element?(view, "[data-asset=SOL]")

    # Drill into BTC deep candlestick view.
    view |> element("[data-asset=BTC]") |> render_click()
    assert has_element?(view, "#desk-asset-detail")
    assert render(view) =~ "RSI 14"
    assert render(view) =~ "Weekly MA 20"

    # Toggle Select range -> label updates to Drag on chart.
    view |> element("#desk-range-toggle") |> render_click()
    assert render(view) =~ "Drag on chart"

    # Simulate chart range selection event -> opens Signal Attribution popover.
    view
    |> element("#desk-chart-canvas-BTC-1D")
    |> render_hook("select_range", %{"from_idx" => 40, "to_idx" => 72})

    assert has_element?(view, "#desk-attribution")
    assert render(view) =~ "What likely moved it"

    # Step to next move & close popover.
    view |> element("#desk-attribution button[aria-label='Next notable move']") |> render_click()
    assert has_element?(view, "#desk-attribution")

    view |> element("#desk-attribution button[aria-label='Close attribution']") |> render_click()
    refute has_element?(view, "#desk-attribution")

    # Switch timeframe to 1W and expand chart.
    view |> element(".desk-tf-btn", "1W") |> render_click()
    assert has_element?(view, "#desk-chart-canvas-BTC-1W")

    view |> element("#desk-expand-btn") |> render_click()
    assert has_element?(view, "#signal-desk.desk-workspace--expanded")

    # Return to mini-chart grid.
    view |> element("#desk-back-grid") |> render_click()
    assert has_element?(view, "#desk-data-grid")
  end

  test "signed-in owner clips a chart slice onto their C&E Chain and inspects it on /chains/:id" do
    {alice, alice_account} = person()

    {:ok, chain} =
      Research.create_chain(
        %{
          title: "Bitcoin liquidity & post-quantum drivers",
          claim: "Macro liquidity and security advisories drive BTC swings."
        },
        actor: alice
      )

    bundle = StrategyDesk.asset_bundle("BTC", "1D")
    from_date = Enum.at(bundle.candles, 35).date
    to_date = Enum.at(bundle.candles, 68).date

    {:ok, view, html} =
      live(
        signed_in(alice_account),
        "/desk?mode=data&asset=BTC&tf=1D&from=#{from_date}&to=#{to_date}"
      )

    # Deep-link automatically opens BTC chart with the requested range selected and explained.
    assert html =~ "What likely moved it"
    assert has_element?(view, "#desk-attribution")
    assert has_element?(view, "#desk-clip-slice-form")

    # Clip the sliced candlestick range directly onto Alice's C&E Chain.
    view
    |> form("#desk-clip-slice-form", %{"chain_id" => chain.id, "stance" => "supports"})
    |> render_submit()

    assert has_element?(view, "#desk-slice-clipped")
    assert render(view) =~ "Clipped to Bitcoin liquidity"

    # Verify the persisted node carries chart_slice and renders on /chains/:id.
    {:ok, loaded_chain} =
      Research.get_chain(chain.id, actor: alice, load: [nodes: [citations: :source]])

    assert [node] = loaded_chain.nodes
    assert node.chart_slice["symbol"] == "BTC"
    assert node.chart_slice["from_date"] == from_date
    assert node.chart_slice["to_date"] == to_date
    assert length(node.chart_slice["candles"]) <= 40

    {:ok, _chain_view, chain_html} = live(signed_in(alice_account), "/chains/#{chain.id}")
    assert chain_html =~ "data-chart-slice=\"BTC\""
    assert chain_html =~ "Inspect slice on Desk"
  end

  test "ChartAttribution prefers verified non-hype Lake sources and ChartCatalyst adjudicates with Jev" do
    today = DateTime.utc_now()

    {:ok, _fact_src} =
      Research.collect_source(
        %{
          url: "https://www.federalreserve.gov/newsevents/pressreleases/monetary20261220a.htm",
          title:
            "Federal Reserve cuts policy rate by 25 basis points on softer Bitcoin macro inflation",
          publisher: "Federal Reserve",
          summary:
            "Official FOMC statement lowering the target range and easing BTC dollar liquidity.",
          published_at: today
        },
        actor: %System{}
      )

    {:ok, _recap_src} =
      Research.collect_source(
        %{
          url: "https://example.com/why-bitcoin-moved-today",
          title: "Why Bitcoin jumped 4% today amid market wrap",
          publisher: "Daily Wrap",
          summary: "Bitcoin moved after the FOMC announcement.",
          published_at: today
        },
        actor: %System{}
      )

    bundle = StrategyDesk.asset_bundle("BTC", "1D")
    last_idx = length(bundle.candles) - 1
    attr = ChartAttribution.explain("BTC", bundle.candles, last_idx - 2, last_idx)

    assert Enum.any?(attr.news, &(&1.title =~ "Federal Reserve cuts policy rate"))
    [lead | _] = attr.news
    assert lead.catalyst_role == :catalyst

    recap = Enum.find(attr.news, &(&1.title =~ "Why Bitcoin jumped"))
    assert recap.catalyst_role == :recap

    # Deterministic Jev decision parsing via local stub endpoint.
    prev_ep = Application.get_env(:regent_jev, :endpoint)
    prev_key = Application.get_env(:regent_jev, :api_key)

    plug = fn conn, _opts ->
      answer = %{
        "model" => "jev-test",
        "answers" => %{
          "role" => %{"choice" => "catalyst"},
          "fit" => %{"choice" => "explains"}
        },
        "usage" => %{"input_tokens" => 1, "output_tokens" => 1, "cost" => 0.0001}
      }

      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(200, JSON.encode!(answer))
    end

    jev_pid =
      start_supervised!(
        {Bandit, plug: plug, ip: :loopback, port: 0, startup_log: false},
        id: :desk_jev_stub
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(jev_pid)
    Application.put_env(:regent_jev, :endpoint, "http://127.0.0.1:#{port}/")
    Application.put_env(:regent_jev, :api_key, "test-key")

    on_exit(fn ->
      Application.put_env(:regent_jev, :endpoint, prev_ep)
      Application.put_env(:regent_jev, :api_key, prev_key)
    end)

    verdict =
      ChartCatalyst.classify(
        %{
          title: "Treasury doubles bond buybacks",
          domain: "treasury.gov",
          summary: "Refunding release"
        },
        "BTC",
        12.4,
        "Dec 18 to Dec 20",
        force_jev: true
      )

    assert verdict == %{role: :catalyst, fit: :explains}
  end

  defp signed_in(account) do
    {:bootstrap, claim} = SessionAuthority.renew(nil)
    {:ok, :bind, claim} = SessionAuthority.sign_in(claim, account.id)
    Plug.Test.init_test_session(visitor(), SessionAuthority.session(claim))
  end

  defp visitor do
    build_conn()
    |> put_req_header("accept", "text/html")
    |> Plug.Conn.put_private(:live_view_connect_info, %{})
  end
end
