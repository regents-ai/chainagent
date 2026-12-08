defmodule ChainagentWeb.SignalsController do
  @moduledoc """
  HTTP `/api/v1/` endpoints for Daily Signals, Live Hyperliquid/Polymarket
  Quotes, Signal-to-Thesis Routing, Wallet Watchlists, and Threshold Alerts/Webhooks.
  """

  use ChainagentWeb, :controller

  alias Chainagent.Research.SignalsAgent

  def daily_signals(conn, params) do
    respond(conn, SignalsAgent.run(:stream_daily_signals, params, nil))
  end

  def live_markets(conn, params) do
    respond(conn, SignalsAgent.run(:markets_live, params, nil))
  end

  def route_signal(conn, params) do
    merged = Map.merge(conn.body_params, params)
    respond(conn, SignalsAgent.run(:chains_route_signal, merged, conn.assigns[:actor]))
  end

  def my_watchlist(conn, _params) do
    respond(conn, SignalsAgent.run(:lake_watchlist_mine, conn.body_params, conn.assigns[:actor]))
  end

  def add_watchlist(conn, _params) do
    respond(conn, SignalsAgent.run(:lake_watchlist_add, conn.body_params, conn.assigns[:actor]))
  end

  def my_alerts(conn, _params) do
    respond(conn, SignalsAgent.run(:markets_alerts_mine, conn.body_params, conn.assigns[:actor]))
  end

  def create_alert(conn, _params) do
    respond(
      conn,
      SignalsAgent.run(:markets_alerts_create, conn.body_params, conn.assigns[:actor])
    )
  end

  def heartbeat(conn, params) do
    respond(conn, SignalsAgent.run(:stream_heartbeat, params, nil))
  end

  def heartbeat_checkin(conn, _params) do
    respond(
      conn,
      SignalsAgent.run(:stream_heartbeat_checkin, conn.body_params, conn.assigns[:actor])
    )
  end

  def push_subscribe(conn, _params) do
    respond(
      conn,
      SignalsAgent.run(:markets_push_subscribe, conn.body_params, conn.assigns[:actor])
    )
  end

  def push_mine(conn, _params) do
    respond(
      conn,
      SignalsAgent.run(:markets_push_mine, conn.body_params, conn.assigns[:actor])
    )
  end

  defp respond(conn, {:ok, status, body}), do: conn |> put_status(status) |> json(body)
  defp respond(conn, {:error, status, body}), do: conn |> put_status(status) |> json(body)
end
