defmodule ChainagentWeb.NLWebController do
  @moduledoc "NLWeb conversational search over the public Chainagent guides."

  use ChainagentWeb, :controller

  alias ChainagentWeb.PublicGuideSearch

  @version "0.55"
  @formats [{"json", "application", "json"}, {"sse", "text", "event-stream"}]
  @meta %{response_type: "answer", version: @version, response_format: "conversational_search"}
  def ask(conn, _params) do
    conn = put_resp_header(conn, "cache-control", "no-store")

    with [type] <- get_req_header(conn, "content-type"),
         {:ok, "application", "json", _} <- Plug.Conn.Utils.media_type(type) do
      search(conn, conn.body_params)
    else
      _ -> failure(conn, 415, "INVALID_QUERY", "Send an application/json body.")
    end
  end

  defp search(conn, %{"query" => %{"text" => text}} = params)
       when is_binary(text) and byte_size(text) in 1..512 do
    prefer = Map.get(params, "prefer", %{})

    cond do
      not is_map(prefer) or not is_boolean(Map.get(prefer, "streaming", false)) ->
        failure(
          conn,
          400,
          "INVALID_QUERY",
          "Use a prefer object with an optional streaming boolean."
        )

      Map.get(prefer, "response_format", "conversational_search") != "conversational_search" ->
        failure(conn, 200, "UNSUPPORTED_FORMAT", "Use the conversational_search response format.")

      Map.get(prefer, "mode", "list") != "list" ->
        failure(conn, 200, "UNSUPPORTED_MODE", "Use list mode to find public documentation.")

      String.trim(text) == "" ->
        invalid_query(conn)

      true ->
        results = Enum.map(PublicGuideSearch.search(text), &PublicGuideSearch.article/1)

        if Map.get(prefer, "streaming", accepts_stream?(conn)) do
          stream(conn, results)
        else
          json(conn, answer(results))
        end
    end
  end

  defp search(conn, _params), do: invalid_query(conn)

  defp invalid_query(conn),
    do: failure(conn, 400, "INVALID_QUERY", "Provide query.text with 1 to 512 UTF-8 bytes.")

  defp failure(conn, status, code, message) do
    conn
    |> put_status(status)
    |> json(%{
      _meta: %{version: @version, response_type: "failure"},
      error: %{code: code, message: message}
    })
  end

  defp answer([]) do
    %{
      _meta: %{version: @version, response_type: "failure"},
      error: %{code: "NO_RESULTS", message: "No published Chainagent guide matched the question."}
    }
  end

  defp answer(results), do: %{_meta: @meta, results: results}

  defp accepts_stream?(conn) do
    RegentAgentAccess.negotiate(get_req_header(conn, "accept"), @formats) == "sse"
  end

  defp stream(conn, results) do
    conn =
      conn
      |> put_resp_content_type("text/event-stream")
      |> send_chunked(200)

    response = answer(results)
    start = {"start", %{_meta: Map.put(@meta, :streaming, true)}}

    messages =
      case response do
        %{error: _error} ->
          [{"error", response}]

        %{results: items} ->
          Enum.with_index(items, fn item, index -> {"result", %{index: index, item: item}} end)
      end

    events = [start | messages] ++ [{"complete", %{_meta: response._meta}}]

    Enum.reduce_while(events, conn, fn {name, data}, conn ->
      case chunk(conn, ["event: ", name, "\ndata: ", Jason.encode_to_iodata!(data), "\n\n"]) do
        {:ok, conn} -> {:cont, conn}
        {:error, _reason} -> {:halt, conn}
      end
    end)
  end
end
