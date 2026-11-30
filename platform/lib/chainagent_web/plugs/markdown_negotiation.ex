defmodule ChainagentWeb.Plugs.MarkdownNegotiation do
  @moduledoc "Serves product data as Markdown on the browser route under the product launch gate."
  @behaviour Plug

  import Plug.Conn

  alias Chainagent.Research
  alias Chainagent.Research.Slice
  alias ChainagentWeb.{BoardLive, BuzzLive, TakeLive}
  alias ChainagentWeb.Plugs.LaunchGate

  @paths ["/board", "/buzz", "/explore", "/feed", "/lake"]
  @formats [{"html", "text", "html"}, {"md", "text", "markdown"}]

  def served?("/takes/" <> id), do: match?({:ok, _}, Ecto.UUID.cast(id))
  def served?(path), do: path in @paths

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%{method: method, request_path: path} = conn, _opts) when method in ["GET", "HEAD"] do
    if served?(path) and
         RegentAgentAccess.negotiate(get_req_header(conn, "accept"), @formats) == "md" do
      serve(conn, path)
    else
      conn
    end
  end

  def call(conn, _opts), do: conn

  defp serve(conn, path) do
    conn =
      conn
      |> put_resp_content_type("text/markdown")
      |> put_resp_header("cache-control", "no-store")

    if LaunchGate.app_surfaces_enabled?() do
      case markdown(path) do
        {:ok, markdown} -> respond(conn, 200, markdown)
        {:error, :not_found} -> respond(conn, 404, "# Take unavailable\n")
        {:error, _reason} -> respond(conn, 503, "# Temporarily unavailable\n")
      end
    else
      conn |> put_resp_header("retry-after", "3600") |> respond(503, "# Coming soon\n")
    end
  end

  defp respond(conn, status, body),
    do: conn |> put_status(status) |> Phoenix.Controller.text(body) |> halt()

  defp markdown("/board"), do: BoardLive.agent_markdown()
  defp markdown("/buzz"), do: BuzzLive.agent_markdown()
  defp markdown("/takes/" <> id), do: TakeLive.agent_markdown(id)

  defp markdown("/explore") do
    with {:ok, page} <- Research.list_public_chains(page: [limit: 24]) do
      {:ok, listing("Explore", page.results, "chains")}
    end
  end

  defp markdown(path) when path in ["/feed", "/lake"] do
    day = Slice.at(:day, DateTime.utc_now())

    result =
      case path do
        "/lake" -> Research.list_lake(day.starts_at, day.ends_at, page: [limit: 24])
        "/feed" -> Research.list_feed(day.starts_at, day.ends_at, page: [limit: 24])
      end

    with {:ok, page} <- result do
      {:ok,
       listing(if(path == "/lake", do: "Signal Lake", else: "Feed"), page.results, "sources")}
    end
  end

  defp listing(title, records, section) do
    rows =
      Enum.map_join(records, "\n", fn record ->
        title =
          record.title
          |> String.replace(~r/\s+/u, " ")
          |> String.replace(~r/([\\\[\]*_<>!`])/u, "\\\\\\1")

        "- [#{title}](/#{section}/#{record.id})"
      end)

    "# #{title}\n\n" <> if(rows == "", do: "No public entries.\n", else: rows <> "\n")
  end
end
