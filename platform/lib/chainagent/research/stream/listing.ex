defmodule Chainagent.Research.Stream.Listing do
  @moduledoc """
  Collects article links from a same-host HTML listing page (for sites such as
  `https://www.anthropic.com/news` that publish no RSS/Atom/JSON feed).

  Every read goes through `Chainagent.Research.OutsideRead` (HTTPS only, public
  addresses checked before and after every redirect, bounded size and time) and
  parses HTML through `LazyHTML` with strict bounds.
  """

  import Chainagent.Research.OutsideRead, only: [line: 2, text: 1]

  alias Chainagent.Research.{OutsideRead, SourceUrl}

  @accept "text/html, application/xhtml+xml"
  @title_length 300
  @publisher_length 200
  @min_anchor_length 12
  @parse [max_depth: 512, max_memory: 64_000_000, max_attributes: 256, timeout: 2_000]
  @asset_extensions ~w(.png .jpg .jpeg .gif .webp .svg .ico .css .js .pdf .zip .gz .mp4 .mp3 .woff .woff2)

  @doc """
  Fetches a listing page with optional conditional GET headers (`:if_none_match`,
  `:if_modified_since`) and extracts up to `limit` same-host article links.
  """
  @spec fetch(String.t(), pos_integer(), keyword()) ::
          {:ok,
           %{
             publisher: String.t() | nil,
             entries: [Chainagent.Research.StreamFeed.entry()],
             etag: String.t() | nil,
             last_modified: String.t() | nil
           }}
          | {:not_modified, OutsideRead.validators()}
          | {:unavailable, atom()}
          | {:again, atom()}
  def fetch(url, limit, opts \\ []) do
    case OutsideRead.get(url, @accept, :site, opts) do
      {:not_modified, validators} ->
        {:not_modified, validators}

      {:ok, %{type: type, body: body, final_url: final_url, etag: etag, last_modified: lm}}
      when type in ["text/html", "application/xhtml+xml"] ->
        with {:ok, listing} <- parse(body, final_url, limit) do
          {:ok, Map.merge(listing, %{etag: etag, last_modified: lm})}
        end

      {:ok, _non_html} ->
        {:unavailable, :not_a_feed}

      error ->
        error
    end
  end

  @doc "Parses up to `limit` same-host article links from HTML at `page_url`."
  @spec parse(binary(), String.t(), pos_integer()) ::
          {:ok, %{publisher: String.t() | nil, entries: [Chainagent.Research.StreamFeed.entry()]}}
          | {:unavailable, atom()}
  def parse(body, page_url, limit \\ 30) when is_binary(body) do
    html = LazyHTML.from_document(text(body), @parse)

    {:ok,
     %{
       publisher: publisher(html),
       entries: listing_links(html, page_url, limit)
     }}
  rescue
    RuntimeError -> {:unavailable, :unreadable}
  end

  @doc "Extracts up to `limit` deduplicated same-host article links under `page_url`'s path prefix."
  @spec listing_links(LazyHTML.t(), String.t(), pos_integer()) :: [
          Chainagent.Research.StreamFeed.entry()
        ]
  def listing_links(html, page_url, limit \\ 30) do
    page = URI.parse(page_url)
    page_host = page.host && String.downcase(page.host)
    prefix = (page.path || "/") |> String.trim_trailing("/")

    html
    |> LazyHTML.query("a[href]")
    |> Enum.reduce_while({MapSet.new(), []}, fn anchor, {seen, acc} ->
      if length(acc) >= limit do
        {:halt, {seen, acc}}
      else
        {:cont, maybe_take_anchor(anchor, page, page_host, prefix, seen, acc)}
      end
    end)
    |> elem(1)
    |> Enum.reverse()
  end

  defp maybe_take_anchor(anchor, page, page_host, prefix, seen, acc) do
    href = anchor |> LazyHTML.attribute("href") |> List.first()
    title = anchor |> LazyHTML.text() |> line(@title_length)

    with true <- is_binary(href) and is_binary(title),
         true <- String.length(title) >= @min_anchor_length,
         {:ok, normalized, uri} <- resolve_same_host(href, page, page_host, prefix),
         false <- MapSet.member?(seen, normalized),
         false <- asset_path?(uri.path) do
      entry = %{url: normalized, title: title, summary: nil, published_at: nil}
      {MapSet.put(seen, normalized), [entry | acc]}
    else
      _skip -> {seen, acc}
    end
  end

  defp resolve_same_host(href, page, page_host, prefix) do
    trimmed = String.trim(href)

    with false <- trimmed == "" or String.starts_with?(trimmed, ["#", "javascript:", "mailto:"]),
         {:ok, merged} <- safe_merge(page, trimmed),
         {:ok, normalized} <- SourceUrl.normalize(merged),
         {:ok, uri} <- URI.new(normalized),
         true <- uri.scheme == "https",
         true <- is_binary(uri.host) and String.downcase(uri.host) == page_host,
         true <- child_path?(uri.path || "/", prefix) do
      {:ok, normalized, uri}
    else
      _ -> :skip
    end
  end

  defp safe_merge(page, href) do
    {:ok, page |> URI.merge(href) |> URI.to_string()}
  rescue
    ArgumentError -> :error
  end

  defp child_path?(path, "") do
    trimmed = String.trim_trailing(path, "/")
    trimmed != "" and trimmed != "/"
  end

  defp child_path?(path, prefix) do
    trimmed = String.trim_trailing(path, "/")
    String.starts_with?(path, prefix <> "/") and trimmed != prefix
  end

  defp asset_path?(path) when is_binary(path) do
    down = String.downcase(path)
    Enum.any?(@asset_extensions, &String.ends_with?(down, &1))
  end

  defp asset_path?(_), do: false

  defp publisher(html) do
    meta =
      html
      |> LazyHTML.query(~s(meta[property="og:site_name"]))
      |> LazyHTML.attribute("content")
      |> Enum.find(&(&1 != ""))

    title =
      case Enum.take(LazyHTML.query(html, "title"), 1) do
        [node] -> LazyHTML.text(node)
        [] -> nil
      end

    line(meta || title, @publisher_length)
  end
end
