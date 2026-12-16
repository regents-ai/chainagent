defmodule Chainagent.Research.SignalFilter do
  @moduledoc """
  Pure keyword shaping and quick-search rules for Signal Deck lanes and feeds.

  Each lane supports three independent keyword lists plus an inline search query:

    * **Include keywords**: when non-empty, an item must match at least one term.
    * **Exclude keywords**: any match hides the item; exclude always wins over include.
    * **Highlight keywords**: matching terms are surfaced and counted on the lane header.
    * **Quick filter (`query`)**: transient literal substring filter on the lane.

  Terms are separated by commas, semicolons, or newlines so multi-word phrases
  such as `"rate cut"` or `"spot etf"` stay intact.
  """

  alias Chainagent.Research.WatchlistMatcher

  @max_keywords 16
  @max_keyword_length 64

  @doc "Parses comma, semicolon, or newline-separated keywords into unique lowercase terms."
  @spec parse_keywords(String.t() | [String.t()] | nil) :: [String.t()]
  def parse_keywords(nil), do: []

  def parse_keywords(list) when is_list(list) do
    list
    |> Enum.flat_map(&parse_keywords/1)
    |> Enum.uniq()
    |> Enum.take(@max_keywords)
  end

  def parse_keywords(raw) when is_binary(raw) do
    raw
    |> String.split(~r/[,;\n\r]+/)
    |> Enum.map(&clean_term/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.take(@max_keywords)
  end

  def parse_keywords(_other), do: []

  @doc "Normalizes a keyword input into a canonical comma-separated string for storage."
  @spec normalize_keywords(String.t() | [String.t()] | nil) :: String.t()
  def normalize_keywords(raw) do
    raw
    |> parse_keywords()
    |> Enum.join(", ")
  end

  @doc "Returns the lowercase searchable text across a Source, DailyBrief event, or UserFeedItem."
  @spec searchable_text(map()) :: String.t()
  def searchable_text(%{source: %{} = source} = event) do
    extra =
      case Map.get(event, :tickers) do
        tickers when is_list(tickers) -> Enum.join(tickers, " ")
        _ -> nil
      end

    [searchable_text(source), extra]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
    |> String.downcase()
  end

  def searchable_text(%{} = item) do
    [
      Map.get(item, :title),
      Map.get(item, :summary),
      Map.get(item, :excerpt),
      Map.get(item, :publisher),
      Map.get(item, :url)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
    |> String.downcase()
  end

  def searchable_text(_other), do: ""

  @doc "Returns which keywords from `keywords` match `item`."
  @spec matched_keywords(map(), String.t() | [String.t()] | nil) :: [String.t()]
  def matched_keywords(item, keywords) do
    terms = parse_keywords(keywords)
    if terms == [], do: [], else: match_terms(searchable_text(item), terms)
  end

  @doc "Checks whether `item` matches a literal quick-search phrase."
  @spec matches_query?(map(), String.t() | nil) :: boolean()
  def matches_query?(_item, nil), do: true

  def matches_query?(item, query) when is_binary(query) do
    needle = query |> String.trim() |> String.downcase()
    needle == "" or String.contains?(searchable_text(item), needle)
  end

  @doc """
  Evaluates include, exclude, and quick-search rules on `item`.
  Exclude always wins over include.
  """
  @spec passes_shaping?(
          map(),
          String.t() | [String.t()] | nil,
          String.t() | [String.t()] | nil,
          String.t() | nil
        ) :: boolean()
  def passes_shaping?(item, include_keywords, exclude_keywords, query \\ "") do
    text = searchable_text(item)
    inc = parse_keywords(include_keywords)
    exc = parse_keywords(exclude_keywords)
    needle = query |> to_string() |> String.trim() |> String.downcase()

    passes_text?(text, inc, exc, needle)
  end

  @doc """
  Applies include, exclude, quick-search, highlight keywords, and optional watchlist
  matching across a list of items, annotating each surviving item with
  `:matched_keywords` and `:watchlist_matches`.
  """
  @spec shape_items([map()], keyword()) :: %{
          items: [map()],
          total: non_neg_integer(),
          shown: non_neg_integer(),
          highlight_count: non_neg_integer()
        }
  def shape_items(items, opts \\ []) when is_list(items) do
    inc = parse_keywords(Keyword.get(opts, :include))
    exc = parse_keywords(Keyword.get(opts, :exclude))
    highlights = parse_keywords(Keyword.get(opts, :highlight))
    watchlist = Keyword.get(opts, :watchlist, [])
    needle = opts |> Keyword.get(:query, "") |> to_string() |> String.trim() |> String.downcase()

    shaped =
      items
      |> Enum.reduce([], fn item, acc ->
        text = searchable_text(item)

        if passes_text?(text, inc, exc, needle) do
          [enrich_item(item, text, highlights, watchlist) | acc]
        else
          acc
        end
      end)
      |> Enum.reverse()

    %{
      items: shaped,
      total: length(items),
      shown: length(shaped),
      highlight_count: Enum.count(shaped, & &1.highlighted?)
    }
  end

  defp enrich_item(item, text, highlights, watchlist) do
    kw_matches = match_terms(text, highlights)
    watch_matches = item_watchlist_matches(item, text, watchlist)

    item
    |> Map.put(:matched_keywords, kw_matches)
    |> Map.put(:watchlist_matches, watch_matches)
    |> Map.put(:highlighted?, kw_matches != [] or watch_matches != [])
  end

  defp item_watchlist_matches(%{watchlist_matches: [_ | _] = existing}, _text, _watchlist),
    do: existing

  defp item_watchlist_matches(_item, _text, []), do: []

  defp item_watchlist_matches(_item, text, watchlist),
    do: WatchlistMatcher.match_text(text, watchlist)

  defp passes_text?(text, inc, exc, needle) do
    excluded? = exc != [] and Enum.any?(exc, &String.contains?(text, &1))
    included? = inc == [] or Enum.any?(inc, &String.contains?(text, &1))
    query_ok? = needle == "" or String.contains?(text, needle)

    not excluded? and included? and query_ok?
  end

  defp match_terms(_text, []), do: []
  defp match_terms(text, terms), do: Enum.filter(terms, &String.contains?(text, &1))

  defp clean_term(term) do
    term
    |> String.trim()
    |> String.replace(~r/\s+/, " ")
    |> String.downcase()
    |> String.slice(0, @max_keyword_length)
  end
end
