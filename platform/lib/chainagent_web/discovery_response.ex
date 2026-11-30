defmodule ChainagentWeb.DiscoveryResponse do
  @moduledoc "Renders the same discovery operation for the HTTP API and its browser clients."

  import Plug.Conn, only: [put_status: 2]
  import Phoenix.Controller, only: [json: 2]
  alias Chainagent.Agents.DiscoveryRunner
  alias ChainagentWeb.FormErrors
  alias RegentHttp.UnexpectedFailure

  def send(conn, action, input, actor) do
    case DiscoveryRunner.fetch(action, input, actor) do
      {:ok, body} ->
        json(conn, body)

      {:error, code} ->
        refuse(conn, action, code, %{})

      {:error, code, error} ->
        refuse(conn, action, code, %{details: FormErrors.details(error)})

      {:unavailable, code, error} ->
        conn |> UnexpectedFailure.log(error) |> refuse(action, code, %{})
    end
  end

  defp refuse(conn, action, code, extra) do
    {status, message, hint} = DiscoveryRunner.words(action, code)
    error = Map.merge(%{code: code, message: message, hint: hint}, extra)
    conn |> put_status(status) |> json(%{error: error})
  end
end
