defmodule ChainagentWeb.DeskLiveTest do
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.Repo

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

  defp visitor do
    build_conn()
    |> put_req_header("accept", "text/html")
    |> Plug.Conn.put_private(:live_view_connect_info, %{})
  end
end
