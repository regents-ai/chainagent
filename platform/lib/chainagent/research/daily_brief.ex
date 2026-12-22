defmodule Chainagent.Research.DailyBrief do
  @moduledoc """
  Builds the ranked **Daily Signals** browsing feed from recent public Lake events
  (automated RSS/Atom/GitHub streams + Polymarket catalyst movers + Hyperliquid
  perp movers).

  Ranks events by Jev 3-axis Hype/Fact/Signal scores, freshness, and personal wallet
  watchlist overlap; attaches matched tickers, inline live Hyperliquid/Polymarket
  price markers, and the best-matching thesis (C&E Chain) for one-click Agree or
  Disagree routing.
  """

  require Ash.Query

  alias Chainagent.Research
  alias Chainagent.Research.{LiveQuotes, Polymarket, Source, WatchlistMatcher}

  @default_limit 24
  @window_hours 72

  @doc """
  Lists ranked daily research events.

  Options:
  - `:filter` - `"all"` | `"signal"` | `"fact"` | `"movers"` | `"watchlist"`
  - `:q` - optional search string
  - `:limit` - max events to return (1..50, default 24)
  - `:watchlist` - list of `WatchlistItem` structs for match tagging & boosting
  - `:my_chains` - list of owner's `Chain` structs for default thesis suggestion
  - `:default_chain_id` - fallback thesis ID
  """
  @spec list(keyword()) :: %{
          events: [map()],
          sweep: struct() | nil,
          counts: %{
            all: integer(),
            signal: integer(),
            fact: integer(),
            movers: integer(),
            watchlist: integer()
          }
        }
  def list(opts \\ []) do
    filter = Keyword.get(opts, :filter, "all")
    query_str = opts |> Keyword.get(:q, "") |> to_string() |> String.trim()
    limit = opts |> Keyword.get(:limit, @default_limit) |> max(1) |> min(50)
    {ranked, sweep} = snapshot(opts)
    {events, counts} = ranked |> filter_query(query_str) |> select(filter)

    %{events: Enum.take(events, limit), sweep: sweep, counts: counts}
  end

  @doc "The full ranked window and its latest sweep, for browsing without repeating the reads."
  def snapshot(opts) do
    ranked =
      case ranked(opts) do
        {:ok, events} -> events
        _ -> []
      end

    sweep =
      case Research.latest_sweep_run() do
        {:ok, run} -> run
        _ -> nil
      end

    {ranked, sweep}
  end

  @doc "The ranked Lake window, with read failures preserved for personalized views."
  def ranked(opts) do
    watchlist = Keyword.get(opts, :watchlist, [])
    my_chains = Keyword.get(opts, :my_chains, [])
    default_chain_id = Keyword.get(opts, :default_chain_id)
    now = Keyword.get(opts, :now, DateTime.utc_now())

    since = DateTime.add(now, -@window_hours, :hour)
    pub_floor = DateTime.add(now, -14 * 86_400, :second)

    raw_sources =
      Source
      |> Ash.Query.filter(
        in_lake and inserted_at >= ^since and
          (is_nil(published_at) or published_at >= ^pub_floor)
      )
      |> Ash.Query.sort(inserted_at: :desc, id: :desc)
      |> Ash.Query.limit(120)
      |> Ash.Query.load([:stream, :public_chain_count])
      |> Ash.read()

    with {:ok, sources} <- raw_sources do
      ranked =
        sources
        |> Enum.reject(&Polymarket.sports_or_esports?/1)
        |> dedupe_sources()
        |> Enum.map(&enrich_source(&1, watchlist, my_chains, default_chain_id, now))
        |> Enum.sort_by(&{&1.rank_score, &1.timestamp_unix}, :desc)

      {:ok, ranked}
    end
  end

  @doc "Selects one category and counts every category in the same search results."
  def select(events, filter) do
    counts = %{
      all: length(events),
      signal: Enum.count(events, &(&1.source.label == :signal)),
      fact: Enum.count(events, &(&1.source.label == :fact)),
      movers: Enum.count(events, & &1.market_mover?),
      watchlist: Enum.count(events, &(&1.watchlist_matches != []))
    }

    {apply_filter(events, filter), counts}
  end

  defp dedupe_sources(sources) do
    sources
    |> Enum.uniq_by(fn s ->
      s.title
      |> to_string()
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/, " ")
      |> String.trim()
      |> String.slice(0, 72)
    end)
  end

  defp enrich_source(source, watchlist, my_chains, default_chain_id, now) do
    tickers = WatchlistMatcher.source_tickers(source)
    watchlist_matches = WatchlistMatcher.match_source(source, watchlist)
    market_mover? = market_mover?(source)
    price_markers = LiveQuotes.markers_for_tokens(tickers, 2)
    suggested_chain_id = WatchlistMatcher.suggest_chain(source, my_chains, default_chain_id)
    rank_score = compute_rank(source, watchlist_matches, market_mover?, now)
    at = source.published_at || source.inserted_at

    %{
      id: source.id,
      source: source,
      tickers: tickers,
      watchlist_matches: watchlist_matches,
      market_mover?: market_mover?,
      price_markers: price_markers,
      suggested_chain_id: suggested_chain_id,
      rank_score: rank_score,
      timestamp_unix: if(at, do: DateTime.to_unix(at), else: 0)
    }
  end

  defp compute_rank(source, watchlist_matches, market_mover?, now) do
    hfs = hfs_base_score(source)
    suspect_penalty = if source.suspect_combo, do: -22.0, else: 0.0
    watchlist_bonus = if watchlist_matches != [], do: 24.0, else: 0.0
    mover_bonus = if market_mover?, do: 14.0, else: 0.0
    age_hours = max(DateTime.diff(now, source.published_at || source.inserted_at, :hour), 0)
    freshness = max(18.0 - age_hours * 0.45, 0.0)

    Float.round(hfs + suspect_penalty + watchlist_bonus + mover_bonus + freshness, 2)
  end

  defp hfs_base_score(%{signal_score: s} = src) when is_integer(s) do
    s * 0.55 + (src.fact_score || 0) * 0.35 - (src.hype_score || 0) * 0.25
  end

  defp hfs_base_score(%{label: :signal}), do: 68.0
  defp hfs_base_score(%{label: :fact}), do: 54.0
  defp hfs_base_score(%{label: :hype}), do: 14.0
  defp hfs_base_score(_source), do: 36.0

  defp market_mover?(source) do
    pub = String.downcase(source.publisher || "")
    pub in ["polymarket", "hyperliquid"] or not is_nil(source.market_id)
  end

  defp filter_query(events, ""), do: events

  defp filter_query(events, q) do
    needle = String.downcase(q)

    Enum.filter(events, fn ev ->
      haystack =
        [
          ev.source.title,
          ev.source.summary,
          ev.source.excerpt,
          ev.source.publisher,
          Enum.join(ev.tickers, " ")
        ]
        |> Enum.reject(&is_nil/1)
        |> Enum.join(" ")
        |> String.downcase()

      String.contains?(haystack, needle)
    end)
  end

  defp apply_filter(events, "signal"), do: Enum.filter(events, &(&1.source.label == :signal))
  defp apply_filter(events, "fact"), do: Enum.filter(events, &(&1.source.label == :fact))
  defp apply_filter(events, "movers"), do: Enum.filter(events, & &1.market_mover?)
  defp apply_filter(events, "watchlist"), do: Enum.filter(events, &(&1.watchlist_matches != []))
  defp apply_filter(events, _all), do: events
end
