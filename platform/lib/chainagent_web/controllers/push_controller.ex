defmodule ChainagentWeb.PushController do
  @moduledoc """
  Public one-click opt-out endpoint for SMS, Telegram, and Webhook push
  subscriptions (`GET /push/unsubscribe/:token`).
  """

  use ChainagentWeb, :controller

  alias Chainagent.Research.PushDispatcher

  def unsubscribe(conn, %{"token" => token}) do
    {status, title, body} =
      case PushDispatcher.unsubscribe_by_token(token) do
        {:ok, sub} ->
          {200, "Unsubscribed from Chainagent pushes",
           "#{sub.destination_masked} will no longer receive Chainagent signal pushes. You can re-subscribe anytime at chainagent.ai."}

        {:error, :not_found} ->
          {404, "Unsubscribe link not found",
           "This opt-out link is invalid or has already been removed."}
      end

    conn
    |> put_resp_header("x-frame-options", "DENY")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> put_resp_header("referrer-policy", "no-referrer")
    |> put_status(status)
    |> put_layout(false)
    |> put_root_layout(false)
    |> put_view(html: ChainagentWeb.PushHTML)
    |> render(:unsubscribe, title: title, body: body)
  end
end
