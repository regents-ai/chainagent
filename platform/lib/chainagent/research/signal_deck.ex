defmodule Chainagent.Research.SignalDeck do
  @moduledoc """
  Pure column-assembly engine for Chainagent's multi-column Signal Deck.

  Combines live public `DailyBrief` events, a person's saved `UserFeed`
  subscriptions (both public catalog and private feeds), their pulled
  `UserFeedItem`s, and `DataCatalog` starter decks into pinned, shaped,
  independently filterable lanes.

  Private feed columns strictly render only their owner's `UserFeedItem` rows
  and never mix with public Lake events.
  """

  alias Chainagent.Research.{DataCatalog, DeckCodec, SignalFilter}

  @domain_lanes [
    %{
      id: "lane:movers",
      title: "Market Movers",
      category: "movers",
      subtitle: "Polymarket & Hyperliquid",
      default_highlight: ""
    },
    %{
      id: "lane:crypto",
      title: "Crypto & Onchain",
      category: "crypto",
      subtitle: "Protocol, L2 & flows",
      default_highlight: ""
    },
    %{
      id: "lane:ai",
      title: "AI & Research",
      category: "ai",
      subtitle: "Models & preprints",
      default_highlight: ""
    },
    %{
      id: "lane:macro",
      title: "Macro & Markets",
      category: "macro",
      subtitle: "Fed, SEC & quant",
      default_highlight: ""
    },
    %{
      id: "lane:engineering",
      title: "Engineering & Releases",
      category: "engineering",
      subtitle: "Clients, HN & edge",
      default_highlight: ""
    }
  ]

  @doc "Preset tabs offered in the Signal Deck switcher."
  @spec presets(boolean()) :: [%{key: String.t(), label: String.t()}]
  def presets(has_saved_feeds?) do
    base =
      if has_saved_feeds? do
        [%{key: "my_feeds", label: "My Feeds"}, %{key: "all", label: "All Signals"}]
      else
        [%{key: "all", label: "All Signals"}]
      end

    starter = Enum.map(DataCatalog.decks(), &%{key: &1.key, label: &1.name})
    base ++ starter
  end

  @doc """
  Builds the ordered list of Signal Deck columns plus deck-level metadata
  (active deck spec for sharing and count of unsaved public catalog feeds).
  """
  @spec build(map()) :: %{
          columns: [map()],
          active_deck: DeckCodec.deck_spec(),
          unsaved_columns: [DeckCodec.column_spec()],
          total_highlights: non_neg_integer()
        }
  def build(opts) do
    user_feeds = Map.get(opts, :user_feeds, [])
    user_items = Map.get(opts, :user_feed_items, [])
    daily_events = Map.get(opts, :daily_events, [])
    watchlist = Map.get(opts, :watchlist, [])
    lane_queries = Map.get(opts, :lane_queries, %{})
    lane_overrides = Map.get(opts, :lane_overrides, %{})
    collapsed_ids = Map.get(opts, :collapsed_ids, MapSet.new())
    preset = Map.get(opts, :preset, "all")
    shared_deck = Map.get(opts, :shared_deck)

    saved_by_key =
      user_feeds
      |> Enum.filter(&(&1.visibility == :public and is_binary(&1.catalog_key)))
      |> Map.new(&{&1.catalog_key, &1})

    items_by_feed_id = Enum.group_by(user_items, & &1.user_feed_id)

    {raw_columns, active_deck, unsaved_columns} =
      build_preset_columns(
        preset,
        shared_deck,
        user_feeds,
        saved_by_key,
        items_by_feed_id,
        daily_events
      )

    columns =
      raw_columns
      |> Enum.with_index()
      |> Enum.map(fn {col, idx} ->
        apply_column_state(col, idx, lane_queries, lane_overrides, collapsed_ids, watchlist)
      end)
      |> Enum.sort_by(fn col -> {if(col.pinned?, do: 0, else: 1), col.order_index} end)

    total_highlights = Enum.sum(Enum.map(columns, & &1.highlight_count))

    %{
      columns: columns,
      active_deck: active_deck,
      unsaved_columns: unsaved_columns,
      total_highlights: total_highlights
    }
  end

  defp build_preset_columns(
         "shared",
         %{columns: cols} = deck,
         _feeds,
         saved_by_key,
         items_by_id,
         events
       )
       when is_list(cols) and cols != [] do
    built = build_spec_columns(cols, saved_by_key, items_by_id, events)
    unsaved = Enum.reject(cols, &Map.has_key?(saved_by_key, &1.catalog_key))
    {built, deck, unsaved}
  end

  defp build_preset_columns("my_feeds", _shared, user_feeds, _saved_by_key, items_by_id, events)
       when user_feeds != [] do
    active_feeds =
      case Enum.filter(user_feeds, &(&1.state == :active)) do
        [] -> user_feeds
        active -> active
      end

    feed_cols =
      Enum.map(active_feeds, fn feed ->
        user_feed_column(feed, Map.get(items_by_id, feed.id, []), events)
      end)

    movers = Enum.filter(events, & &1.market_mover?)

    columns =
      if movers != [] do
        feed_cols ++ [domain_column(hd(@domain_lanes), movers)]
      else
        feed_cols
      end

    deck = DeckCodec.from_user_feeds(active_feeds, "My Signal Deck")
    {columns, deck, []}
  end

  defp build_preset_columns(preset, _shared, user_feeds, saved_by_key, items_by_id, events) do
    case DataCatalog.fetch_deck(preset) do
      {:ok, starter} ->
        deck = DeckCodec.from_starter_deck(starter)
        built = build_spec_columns(deck.columns, saved_by_key, items_by_id, events)
        unsaved = Enum.reject(deck.columns, &Map.has_key?(saved_by_key, &1.catalog_key))
        {built, deck, unsaved}

      :error ->
        built = build_domain_columns(events)

        deck =
          if user_feeds != [] do
            DeckCodec.from_user_feeds(user_feeds, "All Signals")
          else
            DeckCodec.from_catalog_keys(DataCatalog.starter_keys(), "All Signals")
          end

        {built, deck, []}
    end
  end

  defp build_domain_columns(events) do
    grouped = Enum.group_by(events, &event_lane_category/1)

    populated =
      for lane <- @domain_lanes,
          lane_events = Map.get(grouped, lane.category, []),
          lane_events != [] do
        domain_column(lane, lane_events)
      end

    if populated != [] do
      populated
    else
      @domain_lanes
      |> Enum.take(4)
      |> Enum.map(&domain_column(&1, []))
    end
  end

  defp domain_column(lane, events) do
    %{
      id: lane.id,
      title: lane.title,
      subtitle: lane.subtitle,
      kind: :domain,
      visibility: :public,
      user_feed_id: nil,
      catalog_key: nil,
      include_keywords: "",
      exclude_keywords: "",
      highlight_keywords: lane.default_highlight,
      pinned?: false,
      raw_items: Enum.map(events, &daily_event_card/1)
    }
  end

  defp build_spec_columns(col_specs, saved_by_key, items_by_id, events) do
    for spec <- col_specs,
        {:ok, entry} <- [DataCatalog.fetch(spec.catalog_key)] do
      case Map.get(saved_by_key, spec.catalog_key) do
        %{id: _id} = saved ->
          user_feed_column(saved, Map.get(items_by_id, saved.id, []), events, spec)

        nil ->
          catalog_preview_column(entry, spec, events)
      end
    end
  end

  defp user_feed_column(feed, pulled_items, events, spec_defaults \\ nil) do
    own_cards = Enum.map(pulled_items, &user_feed_item_card(&1, feed))

    merged_cards =
      if feed.visibility == :public do
        own_urls = MapSet.new(own_cards, & &1.url)

        matching_public =
          events
          |> Enum.filter(&event_matches_feed?(&1, feed))
          |> Enum.reject(&MapSet.member?(own_urls, &1.source.url))
          |> Enum.map(&daily_event_card/1)

        own_cards ++ matching_public
      else
        own_cards
      end

    %{
      id: "feed:#{feed.id}",
      title: feed.name,
      subtitle: feed_subtitle(feed),
      kind: :user_feed,
      visibility: feed.visibility,
      user_feed_id: feed.id,
      catalog_key: feed.catalog_key,
      include_keywords:
        non_blank(feed.include_keywords, spec_defaults && spec_defaults.include_keywords),
      exclude_keywords:
        non_blank(feed.exclude_keywords, spec_defaults && spec_defaults.exclude_keywords),
      highlight_keywords:
        non_blank(feed.highlight_keywords, spec_defaults && spec_defaults.highlight_keywords),
      pinned?: feed.pinned == true,
      raw_items: merged_cards
    }
  end

  defp catalog_preview_column(entry, spec, events) do
    matching =
      events
      |> Enum.filter(&event_matches_catalog?(&1, entry))
      |> Enum.map(&daily_event_card/1)

    %{
      id: "catalog:#{entry.key}",
      title: entry.name,
      subtitle: "#{entry.publisher} · #{entry.format}",
      kind: :catalog,
      visibility: :public,
      user_feed_id: nil,
      catalog_key: entry.key,
      include_keywords: spec.include_keywords,
      exclude_keywords: spec.exclude_keywords,
      highlight_keywords: spec.highlight_keywords,
      pinned?: spec.pinned == true,
      raw_items: matching
    }
  end

  defp apply_column_state(col, idx, lane_queries, lane_overrides, collapsed_ids, watchlist) do
    override = Map.get(lane_overrides, col.id, %{})
    query = Map.get(lane_queries, col.id, "")

    include_kw = Map.get(override, :include_keywords, col.include_keywords)
    exclude_kw = Map.get(override, :exclude_keywords, col.exclude_keywords)
    highlight_kw = Map.get(override, :highlight_keywords, col.highlight_keywords)
    pinned? = Map.get(override, :pinned?, col.pinned?)

    shaped =
      SignalFilter.shape_items(col.raw_items,
        include: include_kw,
        exclude: exclude_kw,
        highlight: highlight_kw,
        watchlist: watchlist,
        query: query
      )

    has_rules? =
      include_kw != "" or exclude_kw != "" or highlight_kw != ""

    col
    |> Map.delete(:raw_items)
    |> Map.merge(%{
      order_index: idx,
      pinned?: pinned?,
      collapsed?: MapSet.member?(collapsed_ids, col.id),
      query: query,
      include_keywords: include_kw,
      exclude_keywords: exclude_kw,
      highlight_keywords: highlight_kw,
      has_rules?: has_rules?,
      items: shaped.items,
      total_count: shaped.total,
      shown_count: shaped.shown,
      highlight_count: shaped.highlight_count
    })
  end

  defp daily_event_card(ev) do
    src = ev.source

    %{
      id: "source:#{src.id}",
      route_kind: :source,
      source_id: src.id,
      feed_item_id: nil,
      url: src.url,
      title: src.title,
      summary: src.summary || src.excerpt,
      publisher: src.publisher || (src.stream && src.stream.name) || "Source",
      published_at: src.published_at || src.inserted_at,
      source: src,
      tickers: ev.tickers,
      watchlist_matches: ev.watchlist_matches,
      price_markers: ev.price_markers,
      suggested_chain_id: ev.suggested_chain_id,
      private?: false
    }
  end

  defp user_feed_item_card(item, feed) do
    %{
      id: "item:#{item.id}",
      route_kind: :feed_item,
      source_id: nil,
      feed_item_id: item.id,
      url: item.url,
      title: item.title,
      summary: item.summary,
      publisher: item.publisher || feed.name,
      published_at: item.published_at || item.inserted_at,
      source: nil,
      tickers: [],
      watchlist_matches: [],
      price_markers: [],
      suggested_chain_id: nil,
      private?: feed.visibility == :private
    }
  end

  defp event_matches_feed?(ev, feed) do
    stream_url = ev.source.stream && ev.source.stream.url

    cond do
      is_binary(stream_url) and stream_url == feed.url ->
        true

      is_binary(feed.catalog_key) ->
        case DataCatalog.fetch(feed.catalog_key) do
          {:ok, entry} -> event_matches_catalog?(ev, entry)
          :error -> false
        end

      true ->
        false
    end
  end

  defp event_matches_catalog?(ev, entry) do
    same_stream_url?(ev, entry.url) or
      publisher_matches?(ev.source.publisher, entry) or
      event_lane_category(ev) == entry.category
  end

  defp same_stream_url?(%{source: %{stream: %{url: url}}}, url) when is_binary(url), do: true
  defp same_stream_url?(_ev, _url), do: false

  defp publisher_matches?(pub, entry) when is_binary(pub) and pub != "" do
    down_pub = String.downcase(pub)
    entry_pub = String.downcase(entry.publisher || "")
    entry_name = String.downcase(entry.name || "")

    String.contains?(entry_pub, down_pub) or
      String.contains?(down_pub, entry_pub) or
      String.contains?(entry_name, down_pub)
  end

  defp publisher_matches?(_pub, _entry), do: false

  defp event_lane_category(ev) do
    if ev.market_mover? do
      "movers"
    else
      stream_url = ev.source.stream && ev.source.stream.url

      case DataCatalog.fetch_by_url(stream_url) do
        {:ok, entry} -> entry.category
        :error -> infer_category(ev)
      end
    end
  end

  defp infer_category(ev) do
    text = SignalFilter.searchable_text(ev)

    cond do
      String.contains?(text, [
        "fomc",
        "federal reserve",
        "sec.gov",
        "edgar",
        "treasury",
        "inflation",
        "q-fin"
      ]) ->
        "macro"

      String.contains?(text, [
        "openai",
        "anthropic",
        "arxiv",
        "hugging face",
        "llm",
        "transformer",
        "neural"
      ]) ->
        "ai"

      String.contains?(text, [
        "github.com",
        "cloudflare",
        "hacker news",
        "lobste.rs",
        "geth",
        "op stack",
        "release"
      ]) ->
        "engineering"

      true ->
        "crypto"
    end
  end

  defp feed_subtitle(%{visibility: :private, category: cat}),
    do: "Private · #{DataCatalog.category_label(cat)}"

  defp feed_subtitle(%{category: cat}),
    do: DataCatalog.category_label(cat)

  defp non_blank(val, _fallback) when is_binary(val) and val != "", do: val
  defp non_blank(_val, fallback) when is_binary(fallback), do: fallback
  defp non_blank(_val, _fallback), do: ""
end
