defmodule Chainagent.Research.Stream.Discover do
  @moduledoc """
  Turns any HTTPS site or repository URL into a watchable `Chainagent.Research.Stream`:

  1. A GitHub repository link (`github.com/:owner/:repo`) resolves to its Atom
     releases feed (`https://github.com/:owner/:repo/releases.atom`, kind `:github_releases`).
  2. A direct RSS 2.0, RSS 1.0, Atom or JSON Feed returns as kind `:feed`.
  3. An HTML page is inspected for `<link rel="alternate">` feed links (skipping
     comments feeds), then common feed paths (`/feed`, `/rss.xml`, `/atom.xml`,
     `/feed.xml`, `/index.xml`).
  4. If no feed exists, falls back to a same-host article listing (`:web_page`)
     when at least 3 article links are present.

  Every network request passes through `Chainagent.Research.OutsideRead` (HTTPS
  only, public addresses verified on every hop, bounded size and timeout) and
  every HTML parse uses bounded `LazyHTML`.
  """

  import Chainagent.Research.OutsideRead, only: [line: 2, text: 1]

  alias Chainagent.Research.{OutsideRead, SourceUrl, StreamFeed}
  alias Chainagent.Research.Stream.Listing

  @accept "text/html, application/xhtml+xml, application/rss+xml, application/atom+xml, " <>
            "application/feed+json, application/xml;q=0.9, text/xml;q=0.8"
  @feed_paths ["/feed", "/rss.xml", "/atom.xml", "/feed.xml", "/index.xml"]
  @alternate_types ["application/rss+xml", "application/atom+xml", "application/feed+json"]
  @parse [max_depth: 512, max_memory: 64_000_000, max_attributes: 256, timeout: 2_000]
  @probe_limit 10
  @min_listing_links 3
  @name_length 80

  @aggregators ~w(
    news.ycombinator.com
    hn.algolia.com
    bing.com
    google.com
    x.com
    twitter.com
    t.co
    reddit.com
    youtube.com
    youtu.be
    polymarket.com
  )

  @type discovered :: %{
          kind: :feed | :github_releases | :web_page,
          url: String.t(),
          name: String.t(),
          entries: non_neg_integer()
        }

  @doc """
  Canonical site key for deduplicating Streams and Stream leads: lowercased host
  without `www.`, or `github.com/owner/repo` for GitHub repository links.

      iex> Chainagent.Research.Stream.Discover.site_key("https://www.Anthropic.com/news")
      {:ok, "anthropic.com"}

      iex> Chainagent.Research.Stream.Discover.site_key("https://github.com/ash-project/ash/releases/tag/v3.0.0")
      {:ok, "github.com/ash-project/ash"}
  """
  @spec site_key(String.t() | nil) :: {:ok, String.t()} | :error
  def site_key(url) when is_binary(url) do
    case URI.new(String.trim(url)) do
      {:ok, %URI{scheme: scheme, host: host, path: path}}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        clean_host = host |> String.downcase() |> String.replace_prefix("www.", "")
        {:ok, github_or_host(clean_host, path)}

      _ ->
        :error
    end
  end

  def site_key(_other), do: :error

  @doc "Whether `url` belongs to an aggregator that should not become a Stream lead."
  @spec aggregator?(String.t() | nil) :: boolean()
  def aggregator?(url) do
    case site_key(url) do
      {:ok, key} ->
        host = key |> String.split("/") |> hd()
        Enum.any?(@aggregators, &(host == &1 or String.ends_with?(host, "." <> &1)))

      :error ->
        true
    end
  end

  @doc "Finds an existing `Stream` already watching the same `site_key` as `url`, if any."
  @spec watching([map()], String.t()) :: map() | nil
  def watching(streams, url) when is_list(streams) do
    case site_key(url) do
      {:ok, target} ->
        Enum.find(streams, fn stream ->
          match?({:ok, ^target}, site_key(stream.url))
        end)

      :error ->
        nil
    end
  end

  @doc """
  Discovers a feed, GitHub releases Atom feed, or article listing page from `raw_url`.
  Only `https://` links to public addresses are probed.
  """
  @spec discover(String.t()) :: {:ok, discovered()} | {:error, atom()}
  def discover(raw_url) when is_binary(raw_url) do
    with {:ok, url} <- secure_url(raw_url),
         {:ok, key} <- site_key(url) do
      if String.starts_with?(key, "github.com/") do
        discover_github(key)
      else
        discover_site(url, key)
      end
    end
  end

  def discover(_other), do: {:error, :not_secure}

  defp secure_url(raw_url) do
    case SourceUrl.normalize(raw_url) do
      {:ok, "https://" <> _ = url} -> {:ok, url}
      _ -> {:error, :not_secure}
    end
  end

  defp github_or_host("github.com", path) when is_binary(path) do
    case String.split(path, "/", trim: true) do
      [owner, repo | _] when owner != "" and repo != "" ->
        "github.com/#{String.downcase(owner)}/#{String.downcase(repo)}"

      _ ->
        "github.com"
    end
  end

  defp github_or_host(host, _path), do: host

  defp discover_github(key) do
    [_, _owner, repo] = String.split(key, "/")
    feed_url = "https://#{key}/releases.atom"

    case StreamFeed.fetch(feed_url, @probe_limit) do
      {:ok, %{entries: entries}} ->
        {:ok,
         %{
           kind: :github_releases,
           url: feed_url,
           name: safe_name("#{repo} releases", key),
           entries: length(entries)
         }}

      {:unavailable, reason} ->
        {:error, reason}

      {:again, reason} ->
        {:error, reason}
    end
  end

  defp discover_site(url, key) do
    case OutsideRead.get(url, @accept) do
      {:ok, %{body: body, final_url: final_url, type: type}} ->
        discover_from_response(body, final_url, type, key)

      {:unavailable, reason} when reason in [:not_found, :refused, :not_a_page] ->
        fallback_from_origin(url, key, reason)

      {:unavailable, reason} ->
        {:error, reason}

      {:again, reason} ->
        {:error, reason}
    end
  end

  # When a deep article URL returns 404/403 (expired or paywalled), still try the
  # origin's common feed paths and homepage before giving up.
  defp fallback_from_origin(url, key, original_reason) do
    case URI.parse(url) do
      %URI{scheme: "https", host: host, port: port, path: path}
      when is_binary(host) and path not in [nil, "", "/"] ->
        origin = %URI{scheme: "https", host: host, port: port} |> URI.to_string()

        case probe_candidates(common_feed_urls(origin), key) do
          {:ok, found} -> {:ok, found}
          :none -> discover_origin_home(origin, key, original_reason)
        end

      _ ->
        {:error, original_reason}
    end
  end

  defp discover_origin_home(origin, key, original_reason) do
    case OutsideRead.get(origin <> "/", @accept) do
      {:ok, %{body: body, final_url: final_url, type: type}} ->
        discover_from_response(body, final_url, type, key)

      _ ->
        {:error, original_reason}
    end
  end

  defp discover_from_response(body, final_url, type, key) do
    case StreamFeed.parse(body, final_url, @probe_limit) do
      {:ok, %{publisher: publisher, entries: entries}} ->
        {:ok,
         %{
           kind: :feed,
           url: final_url,
           name: safe_name(publisher, key),
           entries: length(entries)
         }}

      {:unavailable, _not_feed} ->
        if type in ["text/html", "application/xhtml+xml"] do
          discover_from_html(body, final_url, key)
        else
          {:error, :no_feed_found}
        end
    end
  end

  defp discover_from_html(body, final_url, key) do
    html = LazyHTML.from_document(text(body), @parse)
    candidates = alternate_urls(html, final_url) ++ common_feed_urls(final_url)

    case probe_candidates(Enum.uniq(candidates), key) do
      {:ok, found} ->
        {:ok, found}

      :none ->
        fallback_listing(html, final_url, key)
    end
  rescue
    RuntimeError -> {:error, :unreadable}
  end

  defp alternate_urls(html, base_url) do
    base = URI.parse(base_url)

    html
    |> LazyHTML.query("link[rel][href]")
    |> Enum.flat_map(fn link ->
      rel = link |> LazyHTML.attribute("rel") |> List.first("") |> String.downcase()
      type = link |> LazyHTML.attribute("type") |> List.first("") |> base_media_type()
      href = link |> LazyHTML.attribute("href") |> List.first()

      if alternate_feed?(rel, type, href) do
        resolve_https(base, href)
      else
        []
      end
    end)
    |> Enum.reject(&Regex.match?(~r/comments/i, &1))
    |> Enum.uniq()
    |> Enum.take(3)
  end

  defp alternate_feed?(rel, type, href) do
    is_binary(href) and
      "alternate" in String.split(rel) and
      type in @alternate_types
  end

  defp base_media_type(value),
    do: value |> String.split(";") |> hd() |> String.trim() |> String.downcase()

  defp common_feed_urls(base_url) do
    case URI.parse(base_url) do
      %URI{scheme: "https", host: host, port: port} when is_binary(host) ->
        origin = %URI{scheme: "https", host: host, port: port} |> URI.to_string()
        Enum.map(@feed_paths, &(origin <> &1))

      _ ->
        []
    end
  end

  defp resolve_https(base, href) do
    merged = base |> URI.merge(String.trim(href)) |> URI.to_string()

    case SourceUrl.normalize(merged) do
      {:ok, "https://" <> _ = url} -> [url]
      _ -> []
    end
  rescue
    ArgumentError -> []
  end

  defp probe_candidates(urls, key) do
    Enum.reduce_while(urls, :none, fn candidate, :none ->
      case StreamFeed.fetch(candidate, @probe_limit) do
        {:ok, %{publisher: publisher, entries: entries}} ->
          {:halt,
           {:ok,
            %{
              kind: :feed,
              url: candidate,
              name: safe_name(publisher, key),
              entries: length(entries)
            }}}

        _miss ->
          {:cont, :none}
      end
    end)
  end

  defp fallback_listing(html, final_url, key) do
    links = Listing.listing_links(html, final_url, 30)

    if length(links) >= @min_listing_links do
      {:ok,
       %{
         kind: :web_page,
         url: final_url,
         name: safe_name(page_title(html), key),
         entries: length(links)
       }}
    else
      {:error, :no_feed_found}
    end
  end

  defp page_title(html) do
    og =
      html
      |> LazyHTML.query(~s(meta[property="og:site_name"]))
      |> LazyHTML.attribute("content")
      |> Enum.find(&(&1 != ""))

    title =
      case Enum.take(LazyHTML.query(html, "title"), 1) do
        [node] -> LazyHTML.text(node)
        [] -> nil
      end

    og || title
  end

  defp safe_name(preferred, fallback) do
    candidate = line(preferred, @name_length) || line(fallback, @name_length) || "Stream"
    if Regex.match?(RegentFormat.Name.pattern(), candidate), do: candidate, else: fallback
  end
end
