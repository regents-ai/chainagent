defmodule ChainagentWeb.Plugs.MarkdownNegotiation do
  @moduledoc "Serves product data as Markdown on the browser route under the product launch gate."
  @behaviour Plug

  import Plug.Conn

  alias Chainagent.{Autotake, Research}
  alias Chainagent.Research.Slice
  alias ChainagentWeb.{BoardLive, BuzzLive, InventoryLive, TakeLive}
  alias ChainagentWeb.Plugs.LaunchGate

  @paths ["/board", "/buzz", "/explore", "/feed", "/inventory", "/lake"]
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

  def serve(conn, path) do
    conn =
      conn
      |> fetch_query_params()
      |> put_resp_content_type("text/markdown")
      |> put_resp_header("cache-control", "no-store")

    if LaunchGate.app_surfaces_enabled?() do
      case markdown(path, search_query(conn)) do
        {:ok, markdown} -> respond(conn, 200, markdown)
        {:error, :not_found} -> respond(conn, 404, "# Take unavailable\n")
        {:error, _reason} -> respond(conn, 503, "# Temporarily unavailable\n")
      end
    else
      conn |> put_resp_header("retry-after", "3600") |> respond(503, "# Coming soon\n")
    end
  end

  defp search_query(conn) do
    case Map.get(conn.query_params, "q") do
      value when is_binary(value) ->
        case String.trim(value) do
          "" -> nil
          trimmed -> trimmed
        end

      _other ->
        nil
    end
  end

  defp respond(conn, status, body),
    do: conn |> put_status(status) |> Phoenix.Controller.text(body) |> halt()

  defp markdown("/board", _q), do: BoardLive.agent_markdown()
  defp markdown("/buzz", _q), do: BuzzLive.agent_markdown()
  defp markdown("/inventory", _q), do: InventoryLive.agent_markdown()
  defp markdown("/takes/" <> id, _q), do: TakeLive.agent_markdown(id)

  defp markdown("/explore", _q) do
    with {:ok, page} <- Research.list_public_chains(page: [limit: 24]) do
      {:ok, listing("Explore", page.results, "chains")}
    end
  end

  defp markdown("/lake", q) do
    day = Slice.at(:day, DateTime.utc_now())
    only = if q, do: %{q: q}, else: %{}

    with {:ok, page} <- Research.list_lake(day.starts_at, day.ends_at, only, page: [limit: 24]) do
      {:ok, listing("Input Lake", page.results, "sources")}
    end
  end

  defp markdown("/feed", _q) do
    day = Slice.at(:day, DateTime.utc_now())

    with {:ok, activity_page} <-
           Research.list_feed_stream(%{scope: :everyone},
             actor: nil,
             load: [:chain, :take, :stream, :user_feed],
             page: [limit: 20]
           ),
         {:ok, takes} <- Autotake.list_published_takes(actor: nil, load: []),
         {:ok, chains_page} <- Research.list_public_chains(page: [limit: 12]),
         {:ok, sources_page} <- Research.list_feed(day.starts_at, day.ends_at, page: [limit: 24]) do
      sections =
        [
          activity_section(activity_page.results),
          section_list("Published Takes", Enum.take(takes, 12), "takes"),
          section_list("Public Cause & Effect Chains", chains_page.results, "chains"),
          section_list("Top Cited Sources", sources_page.results, "sources")
        ]
        |> Enum.reject(&is_nil/1)

      body =
        if sections == [],
          do: "No public entries.\n",
          else: Enum.join(sections, "\n\n") <> "\n"

      {:ok, "# Feed\n\n" <> body}
    end
  end

  defp activity_section([]), do: nil

  defp activity_section(entries) do
    rows =
      entries
      |> Enum.map(&activity_row/1)
      |> Enum.reject(&is_nil/1)
      |> Enum.join("\n")

    if rows == "", do: nil, else: "## Recent Activity\n\n" <> rows
  end

  defp activity_row(%{kind: :chain, chain: %{id: id, title: title}}),
    do: "- C&E Chain: [#{escape_title(title)}](/chains/#{id})"

  defp activity_row(%{kind: :move, chain: %{id: id, title: title}} = entry) do
    counts =
      " (supporting #{entry.before_supporting || 0} -> #{entry.after_supporting || 0}, " <>
        "disputing #{entry.before_disputing || 0} -> #{entry.after_disputing || 0})"

    summary = if entry.summary, do: " - #{escape_title(entry.summary)}", else: ""
    "- C&E Move: [#{escape_title(title)}](/chains/#{id})#{counts}#{summary}"
  end

  defp activity_row(%{kind: :take, take: %{id: id, title: title}}),
    do: "- Take: [#{escape_title(title)}](/takes/#{id})"

  defp activity_row(%{kind: :data_feed, user_feed: %{name: name}}),
    do: "- Data feed: [#{escape_title(name)}](/lake)"

  defp activity_row(%{kind: :data_feed, stream: %{name: name}}),
    do: "- Data feed: [#{escape_title(name)}](/lake)"

  defp activity_row(_entry), do: nil

  defp section_list(_heading, [], _section), do: nil

  defp section_list(heading, records, section) do
    rows =
      Enum.map_join(records, "\n", fn record ->
        "- [#{escape_title(record.title)}](/#{section}/#{record.id})"
      end)

    "## #{heading}\n\n" <> rows
  end

  defp listing(title, records, section) do
    rows =
      Enum.map_join(records, "\n", fn record ->
        "- [#{escape_title(record.title)}](/#{section}/#{record.id})"
      end)

    "# #{title}\n\n" <> if(rows == "", do: "No public entries.\n", else: rows <> "\n")
  end

  defp escape_title(title) do
    title
    |> String.replace(~r/\s+/u, " ")
    |> String.replace(~r/([\\\[\]*_<>!`])/u, "\\\\\\1")
  end
end
