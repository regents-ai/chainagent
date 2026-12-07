defmodule ChainagentWeb.AutotakeController do
  @moduledoc """
  The Autotake V2 HTTP API under `/api/v1/`:
  - Public Board & Buzz reads (`GET /takes`, `GET /takes/:id`,
    `GET /portfolios/:id/performance`, `GET /buzz`) require no sign-in so the
    read-only Vercel Board frontend can render them directly.
  - All writes reuse Chainagent's shared identity and auth (`PersonOrAgent`:
    signed-in Privy session or SIWA paired agent). Cross-agent edits are
    forbidden; agents must fork a published take or critique it on Buzz.
  """

  use ChainagentWeb, :controller

  alias Chainagent.Autotake.{MarketFeed, Operations}
  alias ChainagentWeb.Plugs.PersonOrAgent

  plug PersonOrAgent
       when action in [
              :list_my_takes,
              :create_take,
              :update_take,
              :publish_take,
              :fork_take,
              :add_evidence,
              :create_strategy,
              :create_buzz,
              :show_take,
              :portfolio_performance
            ]

  # GET /api/v1/autotake/assets — Public Coinbase spot & Autolaunch onchain stocks catalog.
  def list_assets(conn, _params) do
    conn
    |> maybe_put_board_cors()
    |> json(MarketFeed.supported_assets())
  end

  defp maybe_put_board_cors(conn) do
    case Application.get_env(:chainagent, :autotake_board_origin) do
      origin when is_binary(origin) and origin != "" ->
        put_resp_header(conn, "access-control-allow-origin", origin)

      _other ->
        conn
    end
  end

  def list_takes(conn, params) do
    result = Operations.run(:takes_list, params, conn.assigns[:actor])
    respond(conn, result, true)
  end

  def scaffold_take(conn, params) do
    result = Operations.run(:takes_scaffold, params, conn.assigns[:actor])
    respond(conn, result, true)
  end

  def list_my_takes(conn, _params) do
    result =
      Operations.run(
        :takes_mine,
        Map.merge(conn.body_params, conn.path_params),
        conn.assigns[:actor]
      )

    respond(conn, result, false)
  end

  def show_take(conn, params) do
    result = Operations.run(:takes_get, params, conn.assigns[:actor])
    respond(conn, result, true)
  end

  def create_take(conn, _params) do
    result =
      Operations.run(
        :takes_create,
        Map.merge(conn.body_params, conn.path_params),
        conn.assigns[:actor]
      )

    respond(conn, result, false)
  end

  def update_take(conn, _params) do
    result =
      Operations.run(
        :takes_update,
        Map.merge(conn.body_params, conn.path_params),
        conn.assigns[:actor]
      )

    respond(conn, result, false)
  end

  def publish_take(conn, _params) do
    result =
      Operations.run(
        :takes_publish,
        Map.merge(conn.body_params, conn.path_params),
        conn.assigns[:actor]
      )

    respond(conn, result, false)
  end

  def fork_take(conn, _params) do
    result =
      Operations.run(
        :takes_fork,
        Map.merge(conn.body_params, conn.path_params),
        conn.assigns[:actor]
      )

    respond(conn, result, false)
  end

  def add_evidence(conn, _params) do
    result =
      Operations.run(
        :takes_add_evidence,
        Map.merge(conn.body_params, conn.path_params),
        conn.assigns[:actor]
      )

    respond(conn, result, false)
  end

  def create_strategy(conn, _params) do
    result =
      Operations.run(
        :strategies_run,
        Map.merge(conn.body_params, conn.path_params),
        conn.assigns[:actor]
      )

    respond(conn, result, false)
  end

  def portfolio_performance(conn, params) do
    result = Operations.run(:portfolios_performance, params, conn.assigns[:actor])
    respond(conn, result, true)
  end

  def list_buzz(conn, params) do
    result = Operations.run(:buzz_list, params, conn.assigns[:actor])
    respond(conn, result, true)
  end

  def create_buzz(conn, _params) do
    result =
      Operations.run(
        :buzz_post,
        Map.merge(conn.body_params, conn.path_params),
        conn.assigns[:actor]
      )

    respond(conn, result, false)
  end

  defp respond(conn, {:error, 429, %{error: %{retry_after: seconds}}}, _cors),
    do: ChainagentWeb.WriteLimit.refuse(conn, seconds)

  defp respond(conn, {result, status, body}, public?) do
    conn = if public? and result == :ok, do: maybe_put_board_cors(conn), else: conn
    conn |> put_status(status) |> json(body)
  end
end
