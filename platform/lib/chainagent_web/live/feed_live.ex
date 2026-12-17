defmodule ChainagentWeb.FeedLive do
  @moduledoc """
  The Feed: one newest-first chronological stream (`Chainagent.Research.FeedEntry`
  `:stream`) across Everyone and Following (signed-in readers), backed by keyset
  pagination, LiveView streams and `phx-viewport-bottom` infinite scroll, with
  Follow controls and inline "Your call" (`Supports`, `Disputes`, `Skip`) onto
  one of the reader's own chains; plus the ranked "Top" view (`Source` `:feed`)
  in List, Edition, Canvas and River modes.

  Entries stay stationary once loaded so arriving updates never shift what the
  reader is looking at. Making a chain private, archiving a Take or making a
  data feed private removes its entries at once through resource policies.
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Actors.Human
  alias Chainagent.{Autotake, Research}
  alias Chainagent.Autotake.{BoardSnapshot, Portfolio, Strategy, Take}

  alias Chainagent.Research.{
    DailyBrief,
    DailySweep,
    DataCatalog,
    DeckCodec,
    Lake,
    LiveQuotes,
    Node,
    SignalDeck,
    SignalFilter,
    SignalRouter,
    Slice,
    Source,
    SourceUrl,
    UserFeed,
    WalletSync
  }

  alias ChainagentWeb.{
    AgentShowcase,
    FeedChains,
    Format,
    LakeLive,
    Read,
    ShowcaseParts,
    TelemetryViews
  }

  alias ChainagentWeb.Canvas.FeedPicture
  alias ChainagentWeb.Live.Session

  alias ChainagentWeb.Components.{
    AutotakeParts,
    Canvas,
    ChainParts,
    Edition,
    River,
    SignalParts,
    TelemetryStage,
    Tour
  }

  @tour [
    %{
      target: "#feed-switch",
      title: "Views",
      text: "Switch between List, Edition, Canvas, and River views of the same evidence."
    },
    %{
      target: "#feed-tabs",
      title: "Streams",
      text:
        "Open Daily Signals to filter by ticker, publisher or phrase. Bookmark the page to reuse your filters."
    },
    %{
      target: "#feed-stream-filter",
      title: "Filters",
      text: "Narrow the stream to Takes, C&E Chains, or newly cited Sources."
    },
    %{
      target: "#feed-search",
      title: "Find by source",
      text: "Paste any source URL to find every public C&E Chain already citing that link."
    }
  ]

  alias Regent.{Icons, Primitives}

  @page 24
  @activity_page 20
  @not_a_link "Paste a full link, such as https://example.com/story."
  @stream_filters ~w(all takes chains sources)
  @chain_tile [
    :first_on,
    :last_on,
    :source_count,
    :owner_person,
    :supporting_count,
    :disputing_count
  ]
  @activity_loads [
    :actor_person,
    :source,
    :stream,
    :user_feed,
    :take,
    chain: [:owner_person, :supporting_count, :disputing_count, :source_count]
  ]
  @sizes [
    %{value: "hour", label: "Hour"},
    %{value: "day", label: "Day"},
    %{value: "week", label: "Week"}
  ]
  @size_names %{"hour" => :hour, "day" => :day, "week" => :week}
  @tab_names %{
    "everyone" => :everyone,
    "signals" => :signals,
    "deck" => :deck,
    "following" => :following,
    "top" => :top
  }
  @daily_filters ~w(all signal fact movers watchlist)
  @all_signals %{signals: "all", show: "", hide: ""}

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(
       account: nil,
       actor: nil,
       tab: :everyone,
       refreshing_deck?: false,
       slice: Slice.at(:day, DateTime.utc_now()),
       stream_filter: "all",
       items: %Read{},
       chains: %Read{},
       live_takes: %Read{},
       live_chains: %Read{},
       found: %Read{},
       link: nil,
       typed: "",
       chain_sort: "newest",
       link_error: nil,
       activity_loaded?: false,
       activity_count: 0,
       activity_more: nil,
       activity_by_id: %{},
       followed_people: MapSet.new(),
       followed_chains: MapSet.new(),
       follow_ids: %{},
       my_chains: [],
       watchlist: [],
       daily: @all_signals,
       daily_events: nil,
       user_feeds: [],
       user_feed_items: [],
       deck_preset: "all",
       shared_deck: nil,
       lane_queries: %{},
       lane_overrides: %{},
       collapsed_lanes: MapSet.new(),
       open_shaper_id: nil,
       deck_pulling_ids: MapSet.new(),
       deck_refreshing_all?: false,
       deck_refresh_gen: 0,
       deck_import_draft: "",
       deck_notice: nil,
       deck_error: nil,
       last_route_tab: nil,
       last_deck_param: nil,
       latest_sweep: nil,
       pulse_order: "market",
       market_pulse: %{hyperliquid: [], polymarket: []},
       signal_chains: %{},
       routed_signals: %{},
       target_chain_query: "",
       daily_limit: @page,
       unified_limit: 24,
       shown_limit: 24,
       watch_input: "",
       signal_notice: nil,
       call_chain_id: nil,
       called_entries: %{},
       view: :list,
       layers: nil,
       full?: false
     )
     |> stream(:activity, [])}
  end

  @impl true
  def update(%{changed: :takes}, socket) do
    socket = read_live_takes(socket)
    {:ok, if(socket.assigns.activity_count == 0, do: reset_activity(socket), else: socket)}
  end

  def update(%{changed: :chains}, socket) do
    socket = read_live_chains(socket)

    socket =
      if Slice.current?(socket.assigns.slice),
        do: read_slice(socket),
        else: socket

    {:ok, if(socket.assigns.activity_count == 0, do: reset_activity(socket), else: socket)}
  end

  def update(%{public_activity: true}, socket) do
    empty? = socket.assigns.items.value == {[], nil} and Slice.current?(socket.assigns.slice)
    socket = read_live_chains(socket)
    socket = if socket.assigns.activity_count == 0, do: reset_activity(socket), else: socket
    {:ok, if(empty?, do: read_slice(socket), else: socket)}
  end

  # Reuse the current column layout and filters when the underlying data changes.
  def update(%{deck_arrival: true}, socket), do: {:ok, refresh_columns(socket)}

  def update(%{read_columns: true}, socket) do
    socket = assign(socket, refreshing_deck?: false)

    {:ok,
     if(socket.assigns.tab == :deck,
       do: socket |> load_user_feeds() |> load_daily_signals(),
       else: socket
     )}
  end

  def update(%{refresh_watchlist: true}, socket) do
    {:ok, socket |> load_watchlist() |> load_daily_signals()}
  end

  def update(%{labelled: %{id: id} = labelled}, socket) do
    {shown, more} = socket.assigns.items.value || {[], nil}

    shown =
      Enum.map(shown, fn
        %{item: %{id: ^id} = item} = placed -> %{placed | item: Map.merge(item, labelled)}
        placed -> placed
      end)

    {:ok,
     socket |> assign(:items, %{socket.assigns.items | value: {shown, more}}) |> refresh_columns()}
  end

  def update(
        %{id: id, view: view, layers: layers, full?: full?, time_zone: zone} = assigns,
        socket
      ) do
    socket =
      assign(socket,
        id: id,
        lease: assigns[:lease],
        view: view,
        layers: Canvas.named(layers),
        full?: full?,
        time_zone: zone
      )

    socket =
      socket
      |> take_account(assigns[:account])
      |> daily_route(assigns)
      |> apply_route_deck_params(assigns[:feed_tab], assigns[:deck_param])

    socket =
      if socket.assigns.live_takes.generation == 0,
        do: read_live_takes(socket),
        else: socket

    socket =
      if socket.assigns.live_chains.generation == 0,
        do: read_live_chains(socket),
        else: socket

    socket = if socket.assigns.activity_loaded?, do: socket, else: reset_activity(socket)
    socket = if socket.assigns.daily_events, do: socket, else: load_daily_signals(socket)

    if socket.assigns.items.generation == 0,
      do: {:ok, read_slice(socket)},
      else: {:ok, read_chains(socket)}
  end

  defp take_account(socket, account) do
    actor = account && Human.for_account(account)
    socket = assign(socket, :account, account)
    if socket.assigns.actor == actor, do: socket, else: take_actor(socket, actor)
  end

  defp take_actor(socket, nil) do
    tab = if socket.assigns.tab == :following, do: :everyone, else: socket.assigns.tab

    socket
    |> assign(
      actor: nil,
      tab: tab,
      followed_people: MapSet.new(),
      followed_chains: MapSet.new(),
      follow_ids: %{},
      my_chains: [],
      watchlist: [],
      user_feeds: [],
      user_feed_items: [],
      deck_preset:
        if(socket.assigns.deck_preset == "my_feeds", do: "all", else: socket.assigns.deck_preset),
      deck_pulling_ids: MapSet.new(),
      deck_refreshing_all?: false,
      deck_refresh_gen: socket.assigns.deck_refresh_gen + 1,
      call_chain_id: nil
    )
    |> load_daily_signals()
    |> then(&if(socket.assigns.tab == :following, do: reset_activity(&1), else: &1))
  end

  defp take_actor(socket, actor) do
    socket
    |> assign(:actor, actor)
    |> load_follows()
    |> load_my_chains()
    |> load_watchlist()
    |> load_user_feeds()
    |> load_daily_signals()
  end

  @impl true
  def handle_event("tab", %{"tab" => "signals"}, socket) do
    if socket.assigns.tab == :signals,
      do: {:noreply, clear_or_type_source(socket, "")},
      else: {:noreply, push_patch(socket, to: daily_path(socket.assigns.daily))}
  end

  def handle_event("tab", %{"tab" => "deck"}, socket) do
    {:noreply, push_patch(socket, to: ~p"/feed?tab=deck")}
  end

  def handle_event("tab", %{"tab" => tab_name}, socket) do
    tab = Map.get(@tab_names, tab_name, :everyone)
    tab = if tab == :following and is_nil(socket.assigns.actor), do: :everyone, else: tab

    leaving_feed_tab? = socket.assigns.tab in [:signals, :deck]
    socket = assign(socket, :tab, tab)

    socket = if tab in [:everyone, :following], do: reset_activity(socket), else: socket

    if leaving_feed_tab? or (tab in [:everyone, :following] and socket.assigns.view != :list) do
      {:noreply, push_patch(socket, to: ~p"/feed")}
    else
      {:noreply, socket}
    end
  end

  def handle_event("pulse_order", %{"order" => order}, socket) do
    {:noreply, assign(socket, :pulse_order, order)}
  end

  def handle_event("deck_preset", %{"preset" => preset}, socket) do
    valid = ["all", "my_feeds", "shared"] ++ Enum.map(DataCatalog.decks(), & &1.key)

    preset =
      cond do
        preset == "my_feeds" and socket.assigns.user_feeds == [] -> "all"
        preset == "shared" and is_nil(socket.assigns.shared_deck) -> "all"
        preset in valid -> preset
        true -> "all"
      end

    {:noreply,
     assign(socket,
       deck_preset: preset,
       open_shaper_id: nil,
       deck_notice: nil,
       deck_error: nil
     )}
  end

  def handle_event("deck_toggle_collapse", %{"lane" => lane}, socket) do
    collapsed =
      if MapSet.member?(socket.assigns.collapsed_lanes, lane),
        do: MapSet.delete(socket.assigns.collapsed_lanes, lane),
        else: MapSet.put(socket.assigns.collapsed_lanes, lane)

    {:noreply, assign(socket, :collapsed_lanes, collapsed)}
  end

  def handle_event("deck_toggle_shaper", %{"lane" => lane}, socket) do
    next = if socket.assigns.open_shaper_id == lane, do: nil, else: lane
    {:noreply, assign(socket, :open_shaper_id, next)}
  end

  def handle_event("deck_filter_lane", %{"lane" => lane, "q" => q}, socket) do
    queries = Map.put(socket.assigns.lane_queries, lane, String.slice(q, 0, 80))
    {:noreply, assign(socket, :lane_queries, queries)}
  end

  def handle_event("deck_toggle_pin", %{"lane" => lane, "feed-id" => feed_id}, socket) do
    case {socket.assigns.actor, feed_id} do
      {actor, id} when not is_nil(actor) and is_binary(id) and id != "" ->
        {:noreply, persist_feed_pin(socket, actor, id)}

      _session_only ->
        current = get_in(socket.assigns.lane_overrides, [lane, :pinned?])
        next_pin = if is_boolean(current), do: not current, else: true
        overrides = put_lane_override(socket.assigns.lane_overrides, lane, %{pinned?: next_pin})
        {:noreply, assign(socket, :lane_overrides, overrides)}
    end
  end

  def handle_event("deck_save_shaper", %{"lane" => lane} = params, socket) do
    rules = %{
      include_keywords: SignalFilter.normalize_keywords(params["include_keywords"]),
      exclude_keywords: SignalFilter.normalize_keywords(params["exclude_keywords"]),
      highlight_keywords: SignalFilter.normalize_keywords(params["highlight_keywords"])
    }

    feed_id = params["feed_id"]

    case {socket.assigns.actor, feed_id} do
      {actor, id} when not is_nil(actor) and is_binary(id) and id != "" ->
        {:noreply, persist_feed_rules(socket, actor, id, rules)}

      _session_only ->
        overrides = put_lane_override(socket.assigns.lane_overrides, lane, rules)

        {:noreply,
         assign(socket,
           lane_overrides: overrides,
           open_shaper_id: nil,
           deck_notice: "Updated lane keyword rules.",
           deck_error: nil
         )}
    end
  end

  def handle_event("deck_clear_shaper", %{"lane" => lane} = params, socket) do
    cleared = %{include_keywords: "", exclude_keywords: "", highlight_keywords: ""}
    feed_id = params["feed-id"] || params["feed_id"]

    case {socket.assigns.actor, feed_id} do
      {actor, id} when not is_nil(actor) and is_binary(id) and id != "" ->
        {:noreply, persist_feed_rules(socket, actor, id, cleared)}

      _session_only ->
        overrides = put_lane_override(socket.assigns.lane_overrides, lane, cleared)

        {:noreply,
         assign(socket,
           lane_overrides: overrides,
           open_shaper_id: nil,
           deck_notice: "Cleared lane keyword rules.",
           deck_error: nil
         )}
    end
  end

  def handle_event("deck_save_active", _params, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    built = build_deck_state(socket.assigns)

    added =
      for spec <- built.unsaved_columns,
          {:ok, entry} <- [DataCatalog.fetch(spec.catalog_key)],
          {:ok, _feed} <- [
            Research.add_user_feed(
              %{
                name: entry.name,
                url: entry.url,
                visibility: :public,
                catalog_key: entry.key,
                category: entry.category,
                kind: entry.kind,
                include_keywords: spec.include_keywords,
                exclude_keywords: spec.exclude_keywords,
                highlight_keywords: spec.highlight_keywords,
                pinned: spec.pinned
              },
              actor: actor
            )
          ],
          do: entry.name

    notice =
      if added == [],
        do: "All feeds in this deck are already in your Data Inventory.",
        else: "Saved #{Format.count(length(added), "feed", "feeds")} to your Data Inventory."

    {:noreply,
     socket
     |> assign(deck_notice: notice, deck_error: nil)
     |> load_user_feeds()}
  end

  def handle_event("deck_save_active", _params, socket), do: {:noreply, socket}

  def handle_event("deck_pull_feed", %{"feed-id" => id}, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    if MapSet.member?(socket.assigns.deck_pulling_ids, id) do
      {:noreply, socket}
    else
      case Research.get_user_feed(id, actor: actor) do
        {:ok, %UserFeed{} = feed} ->
          gen = socket.assigns.deck_refresh_gen

          {:noreply,
           socket
           |> assign(
             deck_pulling_ids: MapSet.put(socket.assigns.deck_pulling_ids, feed.id),
             deck_notice: nil,
             deck_error: nil
           )
           |> start_async({:deck_pull_feed, gen, feed.id, feed.name, actor}, fn ->
             Research.collect_user_feed(feed, actor: actor)
           end)}

        _missing ->
          {:noreply, assign(socket, :deck_error, "That feed could not be found.")}
      end
    end
  end

  def handle_event("deck_pull_feed", _params, socket), do: {:noreply, socket}

  def handle_event("deck_refresh_all", _params, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    if socket.assigns.deck_refreshing_all? do
      {:noreply, socket}
    else
      gen = socket.assigns.deck_refresh_gen + 1

      active_feeds =
        socket.assigns.user_feeds |> Enum.filter(&(&1.state == :active)) |> Enum.take(12)

      walk? = System.get_env("CHAINAGENT_WALK") == "true"

      {:noreply,
       socket
       |> assign(
         deck_refreshing_all?: true,
         deck_refresh_gen: gen,
         deck_notice: nil,
         deck_error: nil
       )
       |> start_async({:deck_refresh_all, gen, actor}, fn ->
         run_deck_refresh(active_feeds, actor, walk?)
       end)}
    end
  end

  def handle_event("deck_refresh_all", _params, socket), do: {:noreply, socket}

  def handle_event("deck_import", %{"payload" => payload}, socket) do
    case DeckCodec.decode(payload) do
      {:ok, deck} ->
        {:noreply,
         assign(socket,
           shared_deck: deck,
           deck_preset: "shared",
           deck_import_draft: "",
           open_shaper_id: nil,
           deck_notice:
             "Loaded \"#{deck.name}\" (#{Format.count(length(deck.columns), "feed", "feeds")}).",
           deck_error: nil
         )}

      {:error, reason} ->
        {:noreply,
         assign(socket,
           deck_import_draft: String.slice(payload, 0, 2000),
           deck_notice: nil,
           deck_error: DeckCodec.error_message(reason)
         )}
    end
  end

  def handle_event("deck_route_item", %{"key" => key, "stance" => "skip"}, socket) do
    routed =
      Map.put(socket.assigns.routed_signals, key, %{
        bearing: :skipped,
        chain_id: nil,
        chain_title: nil
      })

    {:noreply, assign(socket, :routed_signals, routed)}
  end

  def handle_event(
        "deck_route_item",
        %{
          "kind" => kind,
          "item" => item_id,
          "key" => key,
          "chain" => chain_id,
          "stance" => stance
        },
        %{assigns: %{actor: actor}} = socket
      )
      when not is_nil(actor) and stance in ["agree", "disagree"] do
    result =
      case kind do
        "source" ->
          SignalRouter.route(actor, chain_id, item_id, stance, reason: "Routed from Signal Deck")

        "feed_item" ->
          case Enum.find(socket.assigns.user_feed_items, &(&1.id == item_id)) do
            nil ->
              {:error, :item_not_found}

            item ->
              SignalRouter.route_url(actor, chain_id, item, stance,
                reason: "Routed from Signal Deck"
              )
          end

        _other ->
          {:error, :invalid_kind}
      end

    case result do
      {:ok, %{chain: chain, bearing: bearing}} ->
        routed =
          Map.put(socket.assigns.routed_signals, key, %{
            bearing: bearing,
            chain_id: chain.id,
            chain_title: chain.title
          })

        {:noreply,
         socket
         |> assign(routed_signals: routed, deck_error: nil)
         |> load_my_chains()}

      {:error, _reason} ->
        {:noreply, assign(socket, :deck_error, "Could not route that item right now. Try again.")}
    end
  end

  def handle_event("deck_route_item", _params, socket), do: {:noreply, socket}

  def handle_event("daily_filter", %{"filter" => filter}, socket) when filter in @daily_filters do
    daily = %{socket.assigns.daily | signals: filter}

    if socket.assigns.tab == :signals do
      {:noreply, push_patch(socket, to: daily_path(daily), replace: true)}
    else
      {:noreply, assign(socket, :daily, daily)}
    end
  end

  def handle_event("daily_search", %{"show" => show, "hide" => hide}, socket) do
    daily = %{socket.assigns.daily | show: show, hide: hide}
    {:noreply, push_patch(socket, to: daily_path(daily), replace: true)}
  end

  def handle_event("pick_signal_chain", %{"source_id" => src_id, "chain_id" => chain_id}, socket) do
    if Enum.any?(socket.assigns.my_chains, &(&1.id == chain_id)) do
      {:noreply,
       assign(socket, :signal_chains, Map.put(socket.assigns.signal_chains, src_id, chain_id))}
    else
      {:noreply, socket}
    end
  end

  def handle_event("filter_target_chains", %{"q" => q}, socket),
    do: {:noreply, assign(socket, :target_chain_query, String.slice(q, 0, 80))}

  def handle_event("pick_default_signal_chain", %{"chain_id" => chain_id}, socket) do
    if Enum.any?(socket.assigns.my_chains, &(&1.id == chain_id)) do
      {:noreply, assign(socket, :call_chain_id, chain_id)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("show_more_feed", %{"section" => "daily"}, socket),
    do: {:noreply, update(socket, :daily_limit, &(&1 + @page))}

  def handle_event("show_more_feed", %{"section" => "unified"}, socket),
    do: {:noreply, update(socket, :unified_limit, &(&1 + 24))}

  def handle_event("show_more_feed", %{"section" => "shown"}, socket),
    do: {:noreply, update(socket, :shown_limit, &(&1 + 24))}

  def handle_event("route_signal", %{"source" => src_id, "stance" => "skip"}, socket) do
    routed =
      Map.put(socket.assigns.routed_signals, src_id, %{
        bearing: :skipped,
        chain_id: nil,
        chain_title: nil
      })

    {:noreply, assign(socket, :routed_signals, routed)}
  end

  def handle_event(
        "route_signal",
        %{"source" => src_id, "chain" => chain_id, "stance" => stance},
        %{assigns: %{actor: actor}} = socket
      )
      when not is_nil(actor) and stance in ["agree", "disagree"] do
    case SignalRouter.route(actor, chain_id, src_id, stance) do
      {:ok, %{chain: chain, bearing: bearing}} ->
        routed =
          Map.put(socket.assigns.routed_signals, src_id, %{
            bearing: bearing,
            chain_id: chain.id,
            chain_title: chain.title
          })

        {:noreply,
         socket
         |> assign(routed_signals: routed, signal_notice: nil)
         |> load_my_chains()}

      {:error, _reason} ->
        {:noreply,
         assign(socket, :signal_notice, "Could not route that signal right now. Try again.")}
    end
  end

  def handle_event("quick_add_watch", %{"symbol" => sym}, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    case Research.add_watchlist_item(%{symbol: sym, kind: :token, source: :manual}, actor: actor) do
      {:ok, item} ->
        {:noreply,
         socket
         |> assign(watch_input: "", signal_notice: "Added #{item.symbol} to your watchlist.")
         |> load_watchlist()
         |> load_daily_signals()}

      {:error, _err} ->
        {:noreply, assign(socket, :signal_notice, "Enter a valid ticker or short keyword.")}
    end
  end

  def handle_event("sync_feed_wallets", _params, %{assigns: %{account: account}} = socket)
      when not is_nil(account) do
    {:ok, summary} = WalletSync.sync_account(account)

    msg =
      if summary.synced_count > 0 do
        "Synced #{Format.count(summary.synced_count, "wallet position", "wallet positions")}: #{Enum.join(summary.symbols, ", ")}."
      else
        "Checked #{Format.count(summary.wallets_checked, "wallet", "wallets")} on Hyperliquid & Polymarket."
      end

    {:noreply,
     socket
     |> assign(:signal_notice, msg)
     |> load_watchlist()
     |> load_daily_signals()}
  end

  def handle_event("run_daily_sweep", _params, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    opts =
      if System.get_env("CHAINAGENT_WALK") == "true",
        do: [trigger: :manual, bootstrap: false, skip_streams: true],
        else: [trigger: :manual, bootstrap: true]

    case DailySweep.run(opts) do
      {:ok, run} ->
        {:noreply,
         socket
         |> assign(:signal_notice, run.summary || "Daily market sweep completed.")
         |> load_daily_signals()}

      {:error, _} ->
        {:noreply, assign(socket, :signal_notice, "Daily sweep could not finish right now.")}
    end
  end

  def handle_event("load_more_activity", _params, socket) do
    if socket.assigns.activity_more do
      {:noreply, load_activity_page(socket, socket.assigns.activity_more, false)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("toggle_follow", %{"kind" => kind, "target" => target}, socket) do
    case socket.assigns.actor do
      nil -> {:noreply, socket}
      actor -> {:noreply, toggle_follow(socket, actor, kind, target)}
    end
  end

  def handle_event("pick_call_chain", %{"chain_id" => chain_id}, socket) do
    if Enum.any?(socket.assigns.my_chains, &(&1.id == chain_id)) do
      {:noreply, assign(socket, :call_chain_id, chain_id)}
    else
      {:noreply, socket}
    end
  end

  def handle_event(
        "your_call",
        %{"entry" => entry_id, "source" => source_id, "bearing" => bearing},
        socket
      ) do
    {:noreply, apply_your_call(socket, entry_id, source_id, bearing)}
  end

  def handle_event("stream", %{"stream" => stream}, socket) when stream in @stream_filters do
    socket = assign(socket, :stream_filter, stream)

    if stream in ["takes", "chains"] and socket.assigns.view != :list do
      {:noreply, push_patch(socket, to: ~p"/feed")}
    else
      {:noreply, socket}
    end
  end

  def handle_event("stream", _params, socket), do: {:noreply, socket}

  def handle_event("typed_source", %{"link" => typed}, socket) do
    case SourceUrl.normalize(String.trim(typed)) do
      {:ok, url} -> {:noreply, look_up_source(socket, typed, url)}
      :error -> {:noreply, clear_or_type_source(socket, typed)}
    end
  end

  def handle_event("look_up_source", %{"link" => typed}, socket) do
    case SourceUrl.normalize(String.trim(typed)) do
      {:ok, url} ->
        {:noreply, look_up_source(socket, typed, url)}

      :error ->
        {:noreply, socket |> clear_or_type_source(typed) |> assign(:link_error, @not_a_link)}
    end
  end

  def handle_event("sort_chains", %{"sort" => sort}, socket) when sort in ["newest", "sources"] do
    socket = socket |> assign(:chain_sort, sort) |> Read.clear(:live_chains) |> read_live_chains()

    if socket.assigns.link,
      do: {:noreply, socket |> Read.clear(:found) |> find_source_chains(nil)},
      else: {:noreply, socket}
  end

  def handle_event("sort_chains", _params, socket), do: {:noreply, socket}

  def handle_event("more_found", _params, %{assigns: %{link: url}} = socket)
      when is_binary(url) do
    {_source, _shown, more} = socket.assigns.found.value || {nil, [], nil}
    {:noreply, if(more, do: find_source_chains(socket, more), else: socket)}
  end

  def handle_event("more_found", _params, socket), do: {:noreply, socket}

  def handle_event("filter", %{"size" => size}, socket) do
    size = Map.get(@size_names, size, socket.assigns.slice.size)

    if size == socket.assigns.slice.size,
      do: {:noreply, socket},
      else:
        {:noreply,
         socket
         |> assign(:slice, Slice.at(size, LakeLive.latest(socket.assigns.slice)))
         |> read_slice()}
  end

  def handle_event("view", %{"view" => view}, socket),
    do: {:noreply, Edition.choose(socket, view, ~p"/feed")}

  def handle_event("layer", %{"layer" => key}, socket) do
    on = Canvas.toggle(FeedChains.on_ids(chains(socket.assigns)), key)
    {:noreply, push_patch(socket, to: layers_path(socket.assigns, on))}
  end

  def handle_event("layers", %{"to" => to}, socket) do
    on = if to == "all", do: Enum.map(ordered(socket.assigns), & &1.chain.id), else: []
    {:noreply, push_patch(socket, to: layers_path(socket.assigns, on))}
  end

  def handle_event("earlier", _params, socket),
    do: {:noreply, socket |> assign(:slice, Slice.previous(socket.assigns.slice)) |> read_slice()}

  def handle_event("later", _params, socket) do
    if Slice.current?(socket.assigns.slice),
      do: {:noreply, socket},
      else: {:noreply, socket |> assign(:slice, Slice.next(socket.assigns.slice)) |> read_slice()}
  end

  def handle_event("more", _params, socket) do
    {_shown, more} = socket.assigns.items.value

    {:noreply, socket |> update(:shown_limit, &(&1 + @page)) |> read_items(more) |> read_chains()}
  end

  @impl true
  def handle_async(
        {:deck_pull_feed, gen, feed_id, feed_name, actor},
        result,
        %{assigns: %{deck_refresh_gen: gen, actor: actor}} = socket
      ) do
    pulling = MapSet.delete(socket.assigns.deck_pulling_ids, feed_id)

    {notice, err} =
      case result do
        {:ok, {:ok, %{last_status: :ok}}} ->
          {"Pulled fresh entries from \"#{feed_name}\".", nil}

        {:ok, {:ok, %{last_status: status}}} when status in [:not_modified, :unchanged] ->
          {"Checked \"#{feed_name}\": already up to date.", nil}

        _other ->
          {nil, "Pull failed for \"#{feed_name}\"."}
      end

    {:noreply,
     socket
     |> assign(deck_pulling_ids: pulling, deck_notice: notice, deck_error: err)
     |> load_user_feeds()}
  end

  def handle_async({:deck_pull_feed, _stale_gen, feed_id, _name, _actor}, _result, socket) do
    {:noreply,
     assign(socket, :deck_pulling_ids, MapSet.delete(socket.assigns.deck_pulling_ids, feed_id))}
  end

  def handle_async(
        {:deck_refresh_all, gen, actor},
        result,
        %{assigns: %{deck_refresh_gen: gen, actor: actor}} = socket
      ) do
    {notice, err} =
      case result do
        {:ok, {:sweep, summary}} ->
          {summary, nil}

        {:ok, {:feeds, ok_count, total}} ->
          {"Refreshed #{Format.int(ok_count)} of #{Format.count(total, "active feed", "active feeds")}.",
           nil}

        {:ok, {:error, msg}} ->
          {nil, msg}

        _exit ->
          {nil, "Refresh did not complete. Try again."}
      end

    {:noreply,
     socket
     |> assign(deck_refreshing_all?: false, deck_notice: notice, deck_error: err)
     |> load_user_feeds()
     |> load_daily_signals()}
  end

  def handle_async({:deck_refresh_all, _stale, _actor}, _result, socket),
    do: {:noreply, assign(socket, :deck_refreshing_all?, false)}

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> feed_render_assigns()
      |> view_render_assigns()
      |> assign(:tour, @tour)

    ~H"""
    <article id="feed-page" class="account-page feed-page board-page">
      <.page_head title={if @show_deck?, do: "Signal Deck", else: "Feed"}>
        <:subtitle>
          {if @show_deck?,
            do: "Choose a set of feeds, filter each column and send evidence to a chain.",
            else: "Follow public questions, published Takes and the sources behind them."}
        </:subtitle>
        <:tip>
          {if @show_deck?,
            do:
              "Pin a column to keep it first. Use keyword rules to include, exclude or highlight new arrivals.",
            else: "Follow a chain for updates, or browse Top for the most cited sources."}
        </:tip>
        <:actions>
          <Tour.start_button for="feed-tour" />
          <a href={~p"/feed.json"} class="board-feed-link">Subscribe</a>
          <Edition.switch id="feed-switch" view={@view} myself={@myself} />
        </:actions>
      </.page_head>

      <TelemetryStage.pipeline_stage
        :if={@view == :list and @telemetry_pipeline}
        id="feed-telemetry"
        payload={@telemetry_pipeline}
      />

      <div id="feed-tabs" class="board-pills feed-tabs" role="tablist" aria-label="Feed tabs">
        <button
          id="feed-tab-everyone"
          type="button"
          role="tab"
          aria-selected={to_string(@tab == :everyone and @view == :list)}
          aria-pressed={to_string(@tab == :everyone and @view == :list)}
          phx-click="tab"
          phx-value-tab="everyone"
          phx-target={@myself}
        >
          Everyone
        </button>
        <button
          id="feed-tab-signals"
          type="button"
          role="tab"
          aria-selected={to_string(@tab == :signals and @view == :list)}
          aria-pressed={to_string(@tab == :signals and @view == :list)}
          phx-click="tab"
          phx-value-tab="signals"
          phx-target={@myself}
        >
          Daily Signals
          <span :if={@daily_events != []} class="feed-tab-count">
            {Format.int(length(@daily_events))}
          </span>
        </button>
        <button
          id="feed-tab-deck"
          type="button"
          role="tab"
          aria-selected={to_string(@tab == :deck and @view == :list)}
          aria-pressed={to_string(@tab == :deck and @view == :list)}
          phx-click="tab"
          phx-value-tab="deck"
          phx-target={@myself}
        >
          Deck
        </button>
        <button
          :if={@actor}
          id="feed-tab-following"
          type="button"
          role="tab"
          aria-selected={to_string(@tab == :following and @view == :list)}
          aria-pressed={to_string(@tab == :following and @view == :list)}
          phx-click="tab"
          phx-value-tab="following"
          phx-target={@myself}
        >
          Following
        </button>
        <button
          id="feed-tab-top"
          type="button"
          role="tab"
          aria-selected={to_string(@tab == :top or @view != :list)}
          aria-pressed={to_string(@tab == :top or @view != :list)}
          phx-click="tab"
          phx-value-tab="top"
          phx-target={@myself}
        >
          Top
        </button>
      </div>

      <SignalParts.market_pulse
        :if={@view == :list and is_nil(@link) and @tab in [:everyone, :signals]}
        id="feed-market-pulse"
        pulse={@market_pulse}
        order={if @tab == :signals, do: @pulse_order}
        target={@myself}
      />

      <ChainagentWeb.Components.SignalDeck.deck
        :if={@show_deck?}
        id="feed-signal-deck"
        actor={@actor}
        presets={@deck_presets}
        active_preset={@deck_preset}
        shared_deck_name={@shared_deck && @shared_deck.name}
        columns={@deck_columns}
        unsaved_count={@deck_unsaved_count}
        total_highlights={@deck_total_highlights}
        my_chains={@my_chains}
        call_chain_id={@call_chain_id}
        target_chain_query={Map.get(assigns, :target_chain_query, "")}
        routed_signals={@routed_signals}
        open_shaper_id={@open_shaper_id}
        pulling_ids={@deck_pulling_ids}
        refreshing_all?={@deck_refreshing_all?}
        share_url={@deck_share_url}
        share_json={@deck_share_json}
        import_draft={@deck_import_draft}
        deck_notice={@deck_notice}
        deck_error={@deck_error}
        myself={@myself}
      />

      <section
        :if={@show_daily_signals?}
        id="feed-daily-signals"
        class="signal-daily"
        aria-labelledby="feed-daily-signals-title"
      >
        <header class="signal-daily__head">
          <div>
            <h2 id="feed-daily-signals-title">Daily Signals</h2>
            <p class="board-meta">
              Public feeds, Polymarket odds and Hyperliquid movers from the last 72 hours.
              <span :if={@latest_sweep && @latest_sweep.summary} id="feed-sweep-summary">
                · {@latest_sweep.summary}
              </span>
            </p>
          </div>
          <div class="signal-daily__head-actions">
            <button
              :if={@actor}
              id="feed-run-sweep"
              type="button"
              class="feed-follow-btn"
              phx-click="run_daily_sweep"
              phx-target={@myself}
              phx-disable-with="Sweeping…"
            >
              Run sweep
            </button>
            <.link :if={@actor} navigate={~p"/account/wallets"} class="signal-daily__manage">
              Watchlist, Push &amp; Alerts →
            </.link>
            <.link :if={!@actor} href="/#home-hook" class="signal-daily__manage">
              Get signal texts →
            </.link>
            <a
              href="/.well-known/agent-skills/chainagent-heartbeat/SKILL.md"
              class="signal-daily__manage"
            >
              30m Agent Heartbeat
            </a>
          </div>
        </header>

        <p :if={@signal_notice} id="feed-signal-notice" class="signal-notice" role="status">
          {@signal_notice}
        </p>

        <form
          :if={@tab == :signals}
          id="feed-daily-search"
          class="board-filters"
          role="search"
          aria-label="Daily Signals"
          phx-change="daily_search"
          phx-submit="daily_search"
          phx-target={@myself}
        >
          <label :for={
            {name, label, value, example} <- [
              {"show", "Show any", @daily.show, "BTC, ETH, rate cut"},
              {"hide", "Hide any", @daily.hide, "Rumor, funding rate"}
            ]
          }>
            {label}
            <input
              type="search"
              name={name}
              value={value}
              placeholder={example}
              maxlength="140"
              autocomplete="off"
              aria-describedby="daily-search-hint"
              phx-debounce="200"
            />
          </label>
        </form>

        <div class="signal-daily__controls">
          <div
            id="feed-daily-filters"
            class="board-pills"
            role="group"
            aria-label="Daily signal filter"
          >
            <button
              :for={{key, label, count} <- daily_filter_tabs(@daily_counts, @watchlist != [])}
              id={"feed-daily-filter-#{key}"}
              type="button"
              aria-pressed={to_string(@daily.signals == key)}
              phx-click="daily_filter"
              phx-value-filter={key}
              phx-target={@myself}
            >
              {label} <span class="feed-tab-count">{Format.int(count)}</span>
            </button>
          </div>

          <div :if={@actor} class="signal-daily__watchbar">
            <form
              id="feed-quick-watch"
              class="signal-watchbar__form"
              phx-submit="quick_add_watch"
              phx-target={@myself}
            >
              <label class="visually-hidden" for="feed-watch-symbol">Watch ticker</label>
              <input
                id="feed-watch-symbol"
                type="text"
                name="symbol"
                value={@watch_input}
                placeholder="+ Watch ticker (ETH, HYPE…)"
                maxlength="80"
              />
              <button type="submit" class="feed-follow-btn">Watch</button>
            </form>
            <button
              id="feed-sync-wallets"
              type="button"
              class="feed-follow-btn"
              phx-click="sync_feed_wallets"
              phx-target={@myself}
              phx-disable-with="Syncing…"
            >
              Sync wallet
            </button>
          </div>
        </div>

        <div :if={@tab == :signals} class="signal-daily__status board-meta">
          <span id="daily-search-hint">Separate tickers, publishers or phrases with commas.</span>
          <span role="status">
            {Format.int(@daily_count)} of {Format.count(length(@daily_events), "signal", "signals")}
          </span>
          <.link :if={@daily != @all_signals} patch={daily_path(@all_signals)} replace>Clear filters</.link>
        </div>

        <Primitives.empty_state
          :if={@visible_daily_events == []}
          id="feed-daily-empty"
          title={
            if @daily_events == [], do: "No daily signals yet", else: "No signals match these filters"
          }
        >
          <%= cond do %>
            <% @daily_events == [] -> %>
              Chainagent checks for new signals every 15 minutes.
            <% @daily_counts.all == 0 -> %>
              Try a different term or clear the filters.
            <% @daily.signals == "watchlist" -> %>
              Add a ticker to your watchlist or choose All to see other signals.
            <% true -> %>
              Choose All to see matches in other categories.
          <% end %>
        </Primitives.empty_state>

        <SignalParts.chain_target_bar
          :if={@actor && @visible_daily_events != []}
          id="feed-signal-chain-bar"
          my_chains={@my_chains}
          selected_chain_id={@call_chain_id}
          query={Map.get(assigns, :target_chain_query, "")}
          myself={@myself}
        />

        <ol :if={@visible_daily_events != []} id="feed-daily-list" class="signal-daily__list">
          <li
            :for={ev <- @visible_daily_events}
            id={"daily-signal-#{ev.id}"}
            class={["board-card signal-card", ev.watchlist_matches != [] && "signal-card--watched"]}
          >
            <div class="signal-card__head">
              <div class="signal-card__badges">
                <ChainParts.lake_label id={"daily-label-#{ev.id}"} source={ev.source} states />
                <SignalParts.hfs_scores source={ev.source} />
                <mark :for={ticker <- Map.get(ev, :matched_tickers, [])}>{ticker}</mark>
                <span :if={ev.watchlist_matches != []} class="signal-card__watch-tag">
                  Watchlist: {Enum.join(ev.watchlist_matches, " · ")}
                </span>
              </div>
              <span class="board-meta">
                {highlight(ChainParts.publisher(ev.source), @daily_pattern)}
                <span :if={ev.source.published_at || ev.source.inserted_at}>
                  · {DateTime.to_date(ev.source.published_at || ev.source.inserted_at)}
                </span>
              </span>
            </div>

            <h3 class="signal-card__title">
              <.link navigate={~p"/sources/#{ev.source.id}"}>
                {highlight(ev.source.title, @daily_pattern)}
              </.link>
            </h3>
            <p :if={ev.source.summary || ev.source.excerpt} class="signal-card__summary">
              {highlight(ev.source.summary || ev.source.excerpt, @daily_pattern)}
            </p>

            <ul
              :if={ev.price_markers != []}
              class="signal-markers__list signal-markers__list--compact"
            >
              <li :for={marker <- ev.price_markers} class="signal-marker" data-venue={marker.venue}>
                <a
                  href={marker.url}
                  target="_blank"
                  rel="noopener noreferrer"
                  class="signal-marker__link"
                >
                  <span class="signal-marker__venue">{marker.venue_label}</span>
                  <span class="signal-marker__label">{marker.label}</span>
                  <span class="signal-marker__price">{marker.price_text}</span>
                  <span
                    :if={marker.delta_text}
                    class={["signal-marker__delta", "signal-marker__delta--#{marker.delta_dir}"]}
                  >
                    {marker.delta_text}
                  </span>
                </a>
              </li>
            </ul>

            <SignalParts.thesis_router
              id={"daily-router-#{ev.id}"}
              source_id={ev.source.id}
              actor={@actor}
              my_chains={@my_chains}
              selected_chain_id={
                Map.get(@signal_chains, ev.source.id) || ev.suggested_chain_id || @call_chain_id
              }
              routed={Map.get(@routed_signals, ev.source.id)}
              myself={@myself}
            />
          </li>
        </ol>

        <div :if={@tab == :signals and @daily_more > 0} class="chain-more">
          <Primitives.button
            type="button"
            variant="secondary"
            phx-click="show_more_feed"
            phx-value-section="daily"
            phx-target={@myself}
          >
            Show more ({Format.int(@daily_more)} remaining)
          </Primitives.button>
        </div>

        <div :if={@tab == :everyone and @daily_count > 4} class="signal-daily__more">
          <button
            id="feed-open-all-signals"
            type="button"
            class="feed-follow-btn"
            phx-click="tab"
            phx-value-tab="signals"
            phx-target={@myself}
          >
            Browse all {Format.int(@daily_count)} Daily Signals →
          </button>
        </div>
      </section>

      <section
        :if={@show_activity?}
        id="feed-activity-section"
        class="feed-unified"
        aria-label={if @tab == :following, do: "Following stream", else: "Activity stream"}
      >
        <div :if={@actor && length(@my_chains) > 1} class="feed-call-picker">
          <label for="feed-call-chain" class="board-meta">Your call places on</label>
          <form id="feed-call-chain-form" phx-change="pick_call_chain" phx-target={@myself}>
            <select id="feed-call-chain" name="chain_id">
              <option
                :for={chain <- @my_chains}
                value={chain.id}
                selected={chain.id == @call_chain_id}
              >
                {Format.truncate(chain.title, 60)}
              </option>
            </select>
          </form>
        </div>

        <Primitives.empty_state
          :if={@tab == :following and @activity_count == 0}
          id="feed-following-empty"
          title="Nothing in Following yet"
        >
          Follow a person or public C&amp;E Chain from Everyone to see their updates here.
        </Primitives.empty_state>

        <ol
          :if={@activity_count > 0}
          id="feed-activity"
          class="feed-stream-list"
          phx-update="stream"
          phx-viewport-bottom={@activity_more && "load_more_activity"}
          phx-target={@myself}
        >
          <li
            :for={{dom_id, entry} <- @streams.activity}
            id={dom_id}
            class={["board-card feed-entry", "feed-entry--#{entry.kind}"]}
            data-entry-kind={entry.kind}
          >
            <.activity_card
              entry={entry}
              actor={@actor}
              followed_people={@followed_people}
              followed_chains={@followed_chains}
              my_chains={@my_chains}
              called={Map.get(@called_entries, entry.id)}
              myself={@myself}
            />
          </li>
        </ol>

        <div :if={@activity_more} class="chain-more">
          <Primitives.button
            id="feed-activity-more"
            type="button"
            variant="secondary"
            phx-click="load_more_activity"
            phx-target={@myself}
            phx-disable-with="Loading…"
          >
            More
          </Primitives.button>
        </div>
      </section>

      <div :if={@view == :list and @tab != :deck} class="explore-controls feed-source-controls">
        <form
          id="feed-search"
          class="explore-search"
          role="search"
          phx-change="typed_source"
          phx-submit="look_up_source"
          phx-target={@myself}
        >
          <Primitives.field
            :let={field}
            id="feed-link"
            label="Find by source"
            errors={List.wrap(@link_error)}
          >
            <input
              id={field.id}
              type="search"
              name="link"
              value={@typed}
              placeholder="Paste a source URL to find citing C&E Chains"
              inputmode="url"
              autocomplete="off"
              spellcheck="false"
              phx-debounce="300"
              aria-invalid={field.aria_invalid}
              aria-describedby={field.described_by}
            />
          </Primitives.field>
        </form>
        <form
          :if={@link || @stream_filter == "chains"}
          id="feed-order"
          phx-change="sort_chains"
          phx-target={@myself}
        >
          <Primitives.field :let={field} id="feed-sort" label="Sort C&E Chains">
            <select id={field.id} name="sort">
              <option value="newest" selected={@chain_sort == "newest"}>Newest</option>
              <option value="sources" selected={@chain_sort == "sources"}>Most sources</option>
            </select>
          </Primitives.field>
        </form>
      </div>

      <section
        :if={not is_nil(@link) and @tab != :deck}
        id="feed-found"
        class="chain-section"
        aria-labelledby="feed-found-title"
      >
        <h2 id="feed-found-title">Citing C&amp;E Chains</h2>
        <Primitives.notice :if={@found.state in [:error, :stale]} tone="error">
          That link couldn’t be looked up. Try again.
        </Primitives.notice>
        <p :if={@found_source} id="feed-found-source" class="chain-meta">
          <.link navigate={~p"/sources/#{@found_source.id}"} class="chain-meta__title">
            {@found_source.title}
          </.link>
          <span>{ChainParts.publisher(@found_source)}</span>
          <ChainParts.source_state source={@found_source} />
          <ChainParts.lake_label id="feed-found-label" source={@found_source} />
        </p>
        <Primitives.empty_state
          :if={@found.state == :ready and @found_shown == []}
          id="feed-found-empty"
          title="No C&E Chains"
        >
          {if @found_source,
            do: "No public C&E Chain cites this link yet.",
            else: "Nobody has cited this link yet."}
          <:action>
            <ChainParts.link_button id="feed-found-start" navigate={~p"/app/chains"}>
              New Claim
            </ChainParts.link_button>
          </:action>
        </Primitives.empty_state>
        <ChainParts.citing_tiles
          :if={@found_shown != []}
          id="feed-found-chains"
          chains={@found_shown}
        />
        <div :if={@more_found} class="chain-more">
          <Primitives.button
            id="feed-found-more"
            type="button"
            variant="secondary"
            phx-click="more_found"
            phx-target={@myself}
            phx-disable-with="Loading…"
          >
            More
          </Primitives.button>
        </div>
      </section>

      <div
        :if={is_nil(@link) and @show_top_chrome? and @view == :list}
        id="feed-stream-filter"
        class="board-pills feed-stream-tabs"
        role="group"
        aria-label="Feed type"
      >
        <button
          :for={{id, label, count} <- @stream_tabs}
          type="button"
          phx-click="stream"
          phx-target={@myself}
          phx-value-stream={id}
          aria-pressed={to_string(@stream_filter == id)}
        >
          {label} <span class="feed-tab-count">{count}</span>
        </button>
      </div>

      <section
        :if={@show_unified?}
        id="feed-unified"
        class="feed-unified"
        aria-label="Recent Takes and C&E Chains"
      >
        <header :if={@stream_filter == "all"} id="feed-latest-head" class="feed-section-head">
          <h2>Latest Takes &amp; C&amp;E Chains</h2>
          <div class="feed-section-links">
            <.link navigate={~p"/board"}>Open Board →</.link>
            <.link navigate={~p"/app/chains"}>New Claim →</.link>
          </div>
        </header>
        <p :if={@unified == []} class="board-meta" role="status">
          {unified_empty_message(@stream_filter)}
        </p>
        <ol :if={@unified != []} class="feed-stream-list">
          <li
            :for={entry <- @unified}
            id={"feed-entry-#{entry.kind}-#{entry.id}"}
            class={["board-card feed-entry", "feed-entry--#{entry.kind}"]}
          >
            <div class="feed-entry__head">
              <span class={["feed-kind", "feed-kind--#{entry.kind}"]}>
                <Icons.icon name={if entry.kind == :take, do: "trending-up", else: "waypoints"} />
                {if entry.kind == :take, do: "Take", else: "C&E Chain"}
              </span>
              <span class="board-meta feed-entry__author">{entry.author}</span>
              <time :if={entry.at} class="board-meta" datetime={DateTime.to_iso8601(entry.at)}>
                {DateTime.to_date(entry.at)}
              </time>
            </div>
            <div :if={entry.kind == :take} class="feed-entry__body">
              <h3><.link navigate={~p"/takes/#{entry.record.id}"}>{entry.record.title}</.link></h3>
              <p class="feed-entry__summary">{Format.truncate(entry.record.description, 220)}</p>
              <div class="board-tags">
                <span class="board-tag">{entry.record.category}</span>
                <span :for={strategy <- take_strategies(entry.record)} class="board-tag">
                  {AutotakeParts.label(strategy)}
                </span>
              </div>
              <AutotakeParts.kpis take={entry.record} />
              <div class="feed-entry__foot">
                <.link navigate={~p"/takes/#{entry.record.id}"}>Inspect Take →</.link>
                <.link navigate={~p"/board"}>Discuss on Board →</.link>
              </div>
            </div>
            <div :if={entry.kind == :chain} class="feed-entry__body">
              <h3><.link navigate={~p"/chains/#{entry.record.id}"}>{entry.record.claim}</.link></h3>
              <p class="feed-entry__summary">{entry.record.title}</p>
              <p class="board-meta">
                <ChainParts.count value={entry.record.source_count} one="source" many="sources" /> ·
                <ChainParts.standing id={"feed-chain-#{entry.record.id}"} chain={entry.record} />
              </p>
              <div class="feed-entry__foot">
                <.link navigate={~p"/chains/#{entry.record.id}"}>Open C&amp;E Chain →</.link>
                <.link navigate={~p"/buzz"}>Discuss in Buzz →</.link>
              </div>
            </div>
          </li>
        </ol>
        <div :if={@unified_more > 0} class="chain-more">
          <Primitives.button
            type="button"
            variant="secondary"
            phx-click="show_more_feed"
            phx-value-section="unified"
            phx-target={@myself}
          >
            Show more ({Format.int(@unified_more)} remaining)
          </Primitives.button>
        </div>
      </section>

      <ShowcaseParts.feed :if={@showcase?} view={@view} stream_filter={@stream_filter} />

      <header
        :if={@show_sources? and !@showcase? and @stream_filter == "all" and @view == :list}
        class="feed-section-head"
      >
        <h2>Top cited sources</h2>
        <.link navigate={~p"/lake"}>Browse Public Lake →</.link>
      </header>

      <form
        :if={@show_sources? and (!@showcase? or @stream_filter == "sources" or @view != :list)}
        id="feed-filters"
        class="lake-filters"
        phx-change="filter"
        phx-target={@myself}
      >
        <Primitives.segmented
          id="feed-size"
          label="Slice"
          name="size"
          phx-hook="MotionTravel"
          options={sizes()}
          value={Atom.to_string(@slice.size)}
        />
      </form>

      <LakeLive.slice_nav
        :if={@show_sources? and (!@showcase? or @stream_filter == "sources" or @view != :list)}
        id="feed-slice"
        slice={@slice}
        time_zone={@time_zone}
        myself={@myself}
      />

      <p
        :if={
          @show_sources? and @view != :river and
            (!@showcase? or @stream_filter == "sources" or @view != :list)
        }
        id="feed-rule"
        class="feed-rule"
      >
        Ranked by how many people built on it. Not a measure of truth.
      </p>

      <Primitives.notice :if={@show_sources? and @items.state in [:error, :stale]} tone="error">
        The Feed couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>

      <Primitives.empty_state
        :if={@show_sources? and !@showcase? and @items.state in [:ready, :empty] and @shown == []}
        id="feed-empty"
        title="No placements"
      >
        Nothing was placed on a public C&amp;E Chain in this {LakeLive.slice_word(@slice.size)}.
      </Primitives.empty_state>

      <ol
        :if={@show_sources? and @view == :list and @shown != []}
        id="feed-items"
        class="lake-items feed-items"
        phx-hook="MotionSwap"
        data-part=".lake-label"
      >
        <li
          :for={{placed, rank} <- Enum.with_index(@shown, 1)}
          id={"feed-#{placed.item.id}"}
          class="lake-item feed-item"
          data-swap={placed.item.label || placed.item.label_state}
        >
          <div class="lake-item__head">
            <span class="feed-rank" aria-hidden="true">{rank
            |> Integer.to_string()
            |> String.pad_leading(2, "0")}</span>
            <.link navigate={~p"/sources/#{placed.item.id}"} class="lake-item__title">
              {placed.item.title}
            </.link>
            <ChainParts.lake_label
              id={"feed-#{placed.item.id}-label"}
              source={placed.item}
              states
            />
          </div>
          <p :if={placed.item.summary} class="lake-item__summary">{placed.item.summary}</p>
          <p class="lake-item__meta">
            <span>{ChainParts.publisher(placed.item)}</span>
            <span id={"feed-#{placed.item.id}-origin"} class="lake-item__origin">
              <Icons.icon name={ChainParts.origin_icon(placed.item)} />{ChainParts.origin(placed.item)}
            </span>
            <span id={"feed-#{placed.item.id}-people"} class="feed-item__placements">
              <ChainParts.count value={placed.people_count} one="person" many="people" />
            </span>
            <span id={"feed-#{placed.item.id}-chains"}>
              <ChainParts.count
                value={placed.chain_count}
                one="public C&E chain"
                many="public C&E chains"
              />
            </span>
          </p>
          <span class="chain-cited">
            <span class="chain-cited__label">C&amp;E Chains</span>
            <.link
              :for={chain <- placed.chains}
              id={"feed-#{placed.item.id}-chain-#{chain.id}"}
              navigate={~p"/chains/#{chain.id}"}
            >
              {chain.title}
            </.link>
          </span>
          <ChainagentWeb.Components.AgentCopy.controls
            id={"feed-copy-#{placed.item.id}"}
            kind={:source}
            record={placed.item}
          />
        </li>
      </ol>

      <Edition.columns
        :if={@show_sources? and @view == :edition and @shown != []}
        id="feed-edition"
        columns={Edition.by_label(@shown, & &1.item.label)}
      >
        <:card :let={placed}>
          <li id={"feed-#{placed.item.id}"} class="edition-card" data-label={placed.item.label}>
            <ChainParts.lake_label
              id={"feed-#{placed.item.id}-label"}
              source={placed.item}
              states
              reason
            />
            <.link navigate={~p"/sources/#{placed.item.id}"} class="edition-card__title">
              {placed.item.title}
            </.link>
            <p class="lake-item__meta">
              <span>{ChainParts.publisher(placed.item)}</span>
              <span id={"feed-#{placed.item.id}-origin"} class="lake-item__origin">
                <Icons.icon name={ChainParts.origin_icon(placed.item)} />{ChainParts.origin(
                  placed.item
                )}
              </span>
            </p>
            <p class="lake-item__meta">
              <span id={"feed-#{placed.item.id}-people"} class="feed-item__placements">
                <ChainParts.count value={placed.people_count} one="person" many="people" />
              </span>
              <span id={"feed-#{placed.item.id}-chains"}>
                <ChainParts.count
                  value={placed.chain_count}
                  one="public C&E chain"
                  many="public C&E chains"
                />
              </span>
            </p>
            <span class="edition-card__chains">
              <.link
                :for={chain <- placed.chains}
                id={"feed-#{placed.item.id}-chain-#{chain.id}"}
                class="edition-chip"
                navigate={~p"/chains/#{chain.id}"}
              >
                {chain.title}
              </.link>
            </span>
            <ChainagentWeb.Components.AgentCopy.controls
              id={"feed-copy-#{placed.item.id}"}
              kind={:source}
              record={placed.item}
            />
          </li>
        </:card>
      </Edition.columns>

      <div
        :if={@show_sources? and @view == :canvas and @shown != []}
        id="feed-canvas-area"
        class="feed-canvas-area"
      >
        <Canvas.canvas
          id="feed-canvas"
          picture={@picture}
          full={@full?}
          expand={Edition.address(~p"/feed", :canvas, @layers && Canvas.address(@layers), true)}
          close={Edition.address(~p"/feed", :canvas, @layers && Canvas.address(@layers))}
        >
          <:layers>
            <Canvas.layers id="feed-layers" groups={@layer_groups} myself={@myself} />
          </:layers>
          <:note :if={@more}>
            Showing the first
            <Primitives.figure value={Format.int(length(@shown))} />. More adds the next.
          </:note>
        </Canvas.canvas>
      </div>

      <River.river
        :if={@show_sources? and @view == :river and @shown != []}
        id="feed-river"
        rows={@river_rows}
        chains={@river_chains}
      >
        <:row :let={row}>
          <p id={"feed-river-row-#{row.source.id}-line"} class="river-row__line">
            {if row.source.label,
              do: ChainParts.label_reason(row.source.label_reason),
              else: ChainParts.publisher(row.source)}
          </p>
        </:row>
        <:layers>
          <Canvas.layers
            id="feed-river-layers-panel"
            groups={FeedChains.groups(@river_chains)}
            popover="feed-river-layers"
            myself={@myself}
          />
        </:layers>
      </River.river>

      <div :if={@show_sources? and (not is_nil(@more) or @shown_more > 0)} class="chain-more">
        <Primitives.button
          :if={@shown_more > 0}
          id="feed-shown-more"
          type="button"
          variant="secondary"
          phx-click="show_more_feed"
          phx-value-section="shown"
          phx-target={@myself}
        >
          Show more ({Format.int(@shown_more)} remaining)
        </Primitives.button>
        <Primitives.button
          :if={not is_nil(@more) and @shown_more == 0}
          id="feed-more"
          type="button"
          variant="secondary"
          phx-click="more"
          phx-target={@myself}
          phx-disable-with="Loading…"
        >
          More
        </Primitives.button>
      </div>
      <Tour.tour id="feed-tour" name="feed" steps={@tour} />
    </article>
    """
  end

  defp activity_card(assigns) do
    ~H"""
    <div class="feed-entry__head">
      <span class={["feed-kind", "feed-kind--#{@entry.kind}"]}>
        <Icons.icon name={kind_icon(@entry.kind)} />
        {kind_label(@entry.kind)}
      </span>
      <span class="board-meta feed-entry__author">{entry_actor_label(@entry)}</span>
      <time
        :if={@entry.inserted_at}
        class="board-meta"
        datetime={DateTime.to_iso8601(@entry.inserted_at)}
      >
        {DateTime.to_date(@entry.inserted_at)}
      </time>
      <button
        :if={@actor && @entry.actor_id && @entry.actor_id != @actor.human_account_id}
        id={"follow-person-#{@entry.id}"}
        type="button"
        class="feed-follow-btn"
        aria-pressed={to_string(MapSet.member?(@followed_people, @entry.actor_id))}
        phx-click="toggle_follow"
        phx-value-kind="person"
        phx-value-target={@entry.actor_id}
        phx-target={@myself}
      >
        {if MapSet.member?(@followed_people, @entry.actor_id), do: "Following", else: "Follow"}
      </button>
    </div>

    <div :if={@entry.kind == :chain and @entry.chain} class="feed-entry__body">
      <h3><.link navigate={~p"/chains/#{@entry.chain.id}"}>{@entry.chain.claim}</.link></h3>
      <p class="feed-entry__summary">{@entry.chain.title}</p>
      <p class="board-meta">
        <ChainParts.count value={@entry.chain.source_count} one="source" many="sources" /> ·
        <ChainParts.standing id={"act-chain-#{@entry.id}"} chain={@entry.chain} />
      </p>
      <div class="feed-entry__foot">
        <.link navigate={~p"/chains/#{@entry.chain.id}"}>Open C&amp;E Chain →</.link>
        <button
          :if={@actor}
          id={"follow-chain-#{@entry.id}"}
          type="button"
          class="feed-follow-btn"
          aria-pressed={to_string(MapSet.member?(@followed_chains, @entry.chain.id))}
          phx-click="toggle_follow"
          phx-value-kind="chain"
          phx-value-target={@entry.chain.id}
          phx-target={@myself}
        >
          {if MapSet.member?(@followed_chains, @entry.chain.id),
            do: "Following C&E chain",
            else: "Follow C&E chain"}
        </button>
      </div>
    </div>

    <div :if={@entry.kind == :move and @entry.chain} class="feed-entry__body">
      <h3><.link navigate={~p"/chains/#{@entry.chain.id}"}>{@entry.chain.title}</.link></h3>
      <p :if={@entry.summary} class="feed-entry__summary">{@entry.summary}</p>
      <p class="board-meta feed-move-counts">
        Supporting {Format.int(@entry.before_supporting || 0)} → {Format.int(
          @entry.after_supporting || 0
        )} · Disputing {Format.int(@entry.before_disputing || 0)} → {Format.int(
          @entry.after_disputing || 0
        )}
      </p>
      <div class="feed-entry__foot">
        <.link navigate={~p"/chains/#{@entry.chain.id}"}>Inspect move →</.link>
      </div>
    </div>

    <div :if={@entry.kind == :take and @entry.take} class="feed-entry__body">
      <h3><.link navigate={~p"/takes/#{@entry.take.id}"}>{@entry.take.title}</.link></h3>
      <p class="feed-entry__summary">{Format.truncate(@entry.take.description, 220)}</p>
      <div class="board-tags">
        <span class="board-tag">{@entry.take.category}</span>
      </div>
      <div class="feed-entry__foot">
        <.link navigate={~p"/takes/#{@entry.take.id}"}>Inspect Take →</.link>
      </div>
    </div>

    <div :if={@entry.kind == :data_feed} class="feed-entry__body">
      <h3>{feed_entry_name(@entry)}</h3>
      <p class="board-meta">{feed_entry_url(@entry)}</p>
      <div class="feed-entry__foot">
        <.link navigate={~p"/lake"}>Open Public Lake →</.link>
      </div>
    </div>

    <div :if={@actor && @my_chains != [] && @entry.source} class="feed-call">
      <span class="feed-call__source">
        <.link navigate={~p"/sources/#{@entry.source.id}"}>{@entry.source.title}</.link>
      </span>
      <div :if={is_nil(@called)} class="feed-call__actions" role="group" aria-label="Your call">
        <button
          id={"call-supports-#{@entry.id}"}
          type="button"
          class="feed-call__btn"
          phx-click="your_call"
          phx-value-entry={@entry.id}
          phx-value-source={@entry.source.id}
          phx-value-bearing="supports"
          phx-target={@myself}
        >
          Supports
        </button>
        <button
          id={"call-disputes-#{@entry.id}"}
          type="button"
          class="feed-call__btn"
          phx-click="your_call"
          phx-value-entry={@entry.id}
          phx-value-source={@entry.source.id}
          phx-value-bearing="contradicts"
          phx-target={@myself}
        >
          Disputes
        </button>
        <button
          id={"call-skip-#{@entry.id}"}
          type="button"
          class="feed-call__btn feed-call__btn--quiet"
          phx-click="your_call"
          phx-value-entry={@entry.id}
          phx-value-source={@entry.source.id}
          phx-value-bearing="skip"
          phx-target={@myself}
        >
          Skip
        </button>
      </div>
      <span :if={@called} id={"call-result-#{@entry.id}"} class="board-meta">
        {call_result_label(@called)}
      </span>
    </div>
    """
  end

  defp kind_icon(:chain), do: "waypoints"
  defp kind_icon(:move), do: "git-commit-horizontal"
  defp kind_icon(:take), do: "trending-up"
  defp kind_icon(:data_feed), do: "rss"

  defp kind_label(:chain), do: "C&E Chain"
  defp kind_label(:move), do: "C&E Move"
  defp kind_label(:take), do: "Take"
  defp kind_label(:data_feed), do: "Data feed"

  defp entry_actor_label(%{actor_person: person}) when is_map(person),
    do: chain_owner_label(person)

  defp entry_actor_label(%{kind: :data_feed, stream: %{}}), do: "Chainagent"
  defp entry_actor_label(_entry), do: "Researcher"

  defp feed_entry_name(%{user_feed: %{name: name}}), do: name
  defp feed_entry_name(%{stream: %{name: name}}), do: name
  defp feed_entry_name(_entry), do: "Public data feed"

  defp feed_entry_url(%{user_feed: %{url: url}}), do: url
  defp feed_entry_url(%{stream: %{url: url}}), do: url
  defp feed_entry_url(_entry), do: ""

  defp call_result_label(:supports), do: "Placed as supporting"
  defp call_result_label(:contradicts), do: "Placed as disputing"
  defp call_result_label(:skipped), do: "Skipped"

  defp sizes, do: @sizes

  defp feed_render_assigns(assigns) do
    {shown, more} = assigns.items.value || {[], nil}
    {found_source, found_shown, more_found} = assigns.found.value || {nil, [], nil}
    takes = assigns.live_takes.value || []
    chains = assigns.live_chains.value || []
    showcase? = feed_showcase?(assigns, shown, takes, chains)
    {take_count, chain_count, source_count} = stream_counts(showcase?, takes, chains, shown)
    flags = feed_section_flags(assigns, showcase?)

    telemetry_pipeline =
      if assigns.view == :list and assigns.tab != :deck do
        TelemetryViews.pipeline_payload(shown, takes, chains, assigns.slice,
          showcase?: showcase?,
          time_zone: assigns.time_zone
        )
      end

    shown_limit = Map.get(assigns, :shown_limit, 24)
    unified_limit = Map.get(assigns, :unified_limit, 24)
    all_unified = unified_entries(takes, chains, assigns.stream_filter, assigns.chain_sort)

    assign(
      assigns,
      Keyword.merge(
        [
          shown: Enum.take(shown, shown_limit),
          shown_more: max(length(shown) - shown_limit, 0),
          more: more,
          found_source: found_source,
          found_shown: found_shown,
          more_found: more_found,
          telemetry_pipeline: telemetry_pipeline,
          unified: Enum.take(all_unified, unified_limit),
          unified_more: max(length(all_unified) - unified_limit, 0),
          stream_tabs: [
            {"all", "All", take_count + chain_count + source_count},
            {"takes", "Takes", take_count},
            {"chains", "C&E Chains", chain_count},
            {"sources", "Sources", source_count}
          ]
        ],
        flags
      )
    )
  end

  defp feed_section_flags(assigns, showcase?) do
    searching? = not is_nil(assigns.link)
    list? = assigns.view == :list
    following? = assigns.tab == :following and list?
    signals_tab? = assigns.tab == :signals and list?
    deck_tab? = assigns.tab == :deck and list?
    regular_feed? = not searching? and not signals_tab? and not deck_tab?

    Keyword.merge(
      base_feed_flags(
        assigns,
        showcase?,
        searching?,
        list?,
        following?,
        signals_tab?,
        deck_tab?,
        regular_feed?
      ),
      deck_render_assigns(assigns, deck_tab?)
    )
  end

  defp base_feed_flags(
         assigns,
         showcase?,
         searching?,
         list?,
         following?,
         signals_tab?,
         deck_tab?,
         regular_feed?
       ) do
    has_activity? = assigns.activity_count > 0
    show = keyword_pattern(assigns.daily.show)
    hide = keyword_pattern(assigns.daily.hide)
    matches = filter_keywords(assigns.daily_events, show, hide)
    {daily, counts} = DailyBrief.select(matches, assigns.daily.signals)
    limit = if signals_tab?, do: assigns.daily_limit, else: 4

    [
      showcase?: regular_feed? and showcase? and not following?,
      show_daily_signals?: show_daily_signals?(assigns, searching?, list?, signals_tab?),
      daily_counts: counts,
      daily_count: length(daily),
      daily_pattern: show,
      all_signals: @all_signals,
      visible_daily_events: Enum.take(daily, limit),
      daily_more: max(length(daily) - limit, 0),
      show_activity?:
        show_regular_activity?(regular_feed?, list?, following?, assigns, has_activity?),
      show_top_chrome?: not following? and not signals_tab? and not deck_tab?,
      show_unified?:
        show_regular_unified?(
          regular_feed?,
          showcase?,
          following?,
          assigns,
          list?,
          has_activity?
        ),
      show_sources?:
        regular_feed? and show_sources?(following?, assigns.tab, list?, assigns.stream_filter)
    ]
  end

  defp deck_render_assigns(_assigns, false) do
    [
      show_deck?: false,
      deck_presets: [],
      deck_columns: [],
      deck_unsaved_count: 0,
      deck_total_highlights: 0,
      deck_share_url: "",
      deck_share_json: ""
    ]
  end

  defp deck_render_assigns(assigns, true) do
    built = build_deck_state(assigns)
    token = DeckCodec.encode_token(built.active_deck)
    share_url = ChainagentWeb.PublicDocuments.url("/feed?tab=deck&deck=" <> token)

    [
      show_deck?: true,
      deck_presets: SignalDeck.presets(assigns.user_feeds != []),
      deck_columns: built.columns,
      deck_unsaved_count: length(built.unsaved_columns),
      deck_total_highlights: built.total_highlights,
      deck_share_url: share_url,
      deck_share_json: DeckCodec.encode_json(built.active_deck)
    ]
  end

  defp show_regular_activity?(false, _list?, _following?, _assigns, _has_activity?), do: false

  defp show_regular_activity?(true, list?, following?, assigns, has_activity?),
    do: show_activity?(list?, following?, assigns.tab, has_activity?, assigns.stream_filter)

  defp show_regular_unified?(false, _sc?, _f?, _assigns, _list?, _ha?), do: false

  defp show_regular_unified?(true, showcase?, following?, assigns, list?, has_activity?),
    do:
      show_unified?(
        showcase?,
        following?,
        assigns.tab,
        list?,
        has_activity?,
        assigns.stream_filter
      )

  defp show_daily_signals?(_assigns, true, _list?, _signals_tab?), do: false
  defp show_daily_signals?(_assigns, _searching?, false, _signals_tab?), do: false
  defp show_daily_signals?(_assigns, false, true, true), do: true

  defp show_daily_signals?(assigns, false, true, false),
    do: assigns.tab == :everyone and assigns.daily_events != [] and assigns.stream_filter == "all"

  defp daily_route(socket, %{view: :list, feed_tab: "signals", signals: nil} = params),
    do: daily_route(socket, %{params | signals: "all"})

  defp daily_route(socket, %{view: :list, signals: filter} = params)
       when filter in @daily_filters do
    filter = if filter == "watchlist" and socket.assigns.watchlist == [], do: "all", else: filter
    daily = %{signals: filter, show: search_input(params.show), hide: search_input(params.hide)}

    if socket.assigns.tab == :signals and socket.assigns.daily == daily do
      socket
    else
      socket
      |> clear_or_type_source("")
      |> assign(tab: :signals, daily: daily, daily_limit: @page)
    end
  end

  # Back can restore Everyone without the tab click that repopulates its stream.
  defp daily_route(%{assigns: %{tab: :signals}} = socket, _params) do
    socket |> assign(tab: :everyone, daily: @all_signals) |> reset_activity()
  end

  defp daily_route(%{assigns: %{tab: :deck}} = socket, %{feed_tab: nil, deck_param: nil}) do
    socket |> assign(tab: :everyone) |> reset_activity()
  end

  defp daily_route(socket, _params) do
    assign(socket, :daily, %{socket.assigns.daily | show: "", hide: ""})
  end

  defp search_input(text) when is_binary(text), do: String.slice(text, 0, 140)
  defp search_input(_), do: ""

  defp daily_path(%{signals: filter, show: show, hide: hide}) do
    params =
      Enum.reject([signals: filter, show: show, hide: hide], fn {_, value} -> value == "" end)

    ~p"/feed?#{params}"
  end

  defp keyword_pattern(text) do
    terms =
      text
      |> String.split(",")
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.sort_by(&byte_size/1, :desc)
      |> Enum.map_join("|", &Regex.escape/1)

    # A ticker like OP shouldn't match "stopped". Use the same match for the highlight.
    if terms != "", do: ~r/(?<![a-z0-9])(?:#{terms})(?![a-z0-9])/iu
  end

  defp filter_keywords(events, nil, nil), do: events

  defp filter_keywords(events, show, hide) do
    Enum.flat_map(events, fn %{source: source, tickers: tickers} = event ->
      text =
        Enum.join(
          [source.title, source.summary || source.excerpt, ChainParts.publisher(source)],
          "\n"
        )

      cond do
        hide && Regex.match?(hide, Enum.join([text | tickers], "\n")) ->
          []

        is_nil(show) or Regex.match?(show, text) ->
          [event]

        true ->
          match_tickers(event, show)
      end
    end)
  end

  # Show the ticker when only an alias matched, e.g. Bitcoin for BTC.
  defp match_tickers(event, pattern) do
    case Enum.filter(event.tickers, &Regex.match?(pattern, &1)) do
      [] -> []
      matches -> [Map.put(event, :matched_tickers, matches)]
    end
  end

  defp highlight(text, nil), do: text
  defp highlight(nil, _pattern), do: nil

  defp highlight(text, pattern) do
    pattern
    |> Regex.split(text, include_captures: true)
    |> Enum.with_index(fn part, index ->
      if rem(index, 2) == 1,
        do: {:safe, ["<mark>", Phoenix.HTML.Engine.html_escape(part), "</mark>"]},
        else: part
    end)
  end

  defp daily_filter_tabs(counts, has_watchlist?) do
    base = [
      {"all", "All", counts.all},
      {"signal", "Signal", counts.signal},
      {"fact", "Fact", counts.fact},
      {"movers", "Market movers", counts.movers}
    ]

    if has_watchlist? or counts.watchlist > 0 do
      base ++ [{"watchlist", "Watchlist matches", counts.watchlist}]
    else
      base
    end
  end

  defp load_watchlist(%{assigns: %{actor: nil}} = socket), do: assign(socket, :watchlist, [])

  defp load_watchlist(%{assigns: %{actor: actor}} = socket) do
    case Research.list_my_watchlist(actor: actor) do
      {:ok, list} -> assign(socket, :watchlist, list)
      _ -> assign(socket, :watchlist, [])
    end
  end

  defp refresh_columns(%{assigns: %{tab: :deck, view: :list, refreshing_deck?: false}} = socket) do
    send_update_after(__MODULE__, [id: socket.assigns.id, read_columns: true], 750)
    assign(socket, refreshing_deck?: true)
  end

  defp refresh_columns(socket), do: socket

  defp load_daily_signals(socket) do
    {ranked, sweep} =
      DailyBrief.snapshot(
        watchlist: socket.assigns.watchlist,
        my_chains: socket.assigns.my_chains,
        default_chain_id: socket.assigns.call_chain_id
      )

    watched_syms = Enum.map(socket.assigns.watchlist, & &1.symbol)

    assign(socket,
      daily_events: ranked,
      latest_sweep: sweep,
      market_pulse: LiveQuotes.pulse(watched_syms)
    )
  end

  defp load_user_feeds(%{assigns: %{actor: nil}} = socket),
    do: assign(socket, user_feeds: [], user_feed_items: [])

  defp load_user_feeds(%{assigns: %{actor: actor}} = socket) do
    feeds = read_list(Research.list_my_user_feeds(load: [:item_count], actor: actor))
    items = read_list(Research.list_my_user_feed_items(actor: actor))
    preset = default_deck_preset(socket.assigns.deck_preset, feeds, socket.assigns.shared_deck)

    assign(socket, user_feeds: feeds, user_feed_items: items, deck_preset: preset)
  end

  defp read_list({:ok, list}) when is_list(list), do: list
  defp read_list(_other), do: []

  defp default_deck_preset("all", [_ | _], nil), do: "my_feeds"
  defp default_deck_preset("my_feeds", [], _shared), do: "all"
  defp default_deck_preset(preset, _feeds, _shared), do: preset

  defp apply_route_deck_params(socket, feed_tab, deck_param) do
    socket
    |> apply_route_tab(feed_tab)
    |> apply_route_deck_token(deck_param)
  end

  defp apply_route_tab(%{assigns: %{last_route_tab: same}} = socket, same), do: socket

  defp apply_route_tab(socket, feed_tab) do
    socket = assign(socket, :last_route_tab, feed_tab)
    activate_route_tab(socket, Map.get(@tab_names, feed_tab))
  end

  defp activate_route_tab(socket, nil), do: socket
  defp activate_route_tab(%{assigns: %{actor: nil}} = socket, :following), do: socket

  defp activate_route_tab(socket, :deck),
    do:
      socket
      |> clear_or_type_source("")
      |> assign(:tab, :deck)
      |> load_user_feeds()
      |> load_daily_signals()

  defp activate_route_tab(socket, tab), do: assign(socket, :tab, tab)

  defp apply_route_deck_token(%{assigns: %{last_deck_param: same}} = socket, same), do: socket

  defp apply_route_deck_token(socket, deck_param) do
    socket = assign(socket, :last_deck_param, deck_param)

    if is_binary(deck_param) and String.trim(deck_param) != "" do
      load_shared_deck_token(socket, deck_param)
    else
      socket
    end
  end

  defp load_shared_deck_token(socket, deck_param) do
    case DeckCodec.decode(deck_param) do
      {:ok, deck} ->
        socket
        |> assign(
          tab: :deck,
          shared_deck: deck,
          deck_preset: "shared",
          deck_notice:
            "Loaded shared deck \"#{deck.name}\" (#{Format.count(length(deck.columns), "feed", "feeds")}).",
          deck_error: nil
        )
        |> load_daily_signals()

      {:error, reason} ->
        assign(socket, tab: :deck, deck_error: DeckCodec.error_message(reason))
    end
  end

  defp build_deck_state(assigns) do
    SignalDeck.build(%{
      preset: assigns.deck_preset,
      shared_deck: assigns.shared_deck,
      daily_events: assigns.daily_events,
      user_feeds: assigns.user_feeds,
      user_feed_items: assigns.user_feed_items,
      watchlist: assigns.watchlist,
      lane_queries: assigns.lane_queries,
      lane_overrides: assigns.lane_overrides,
      collapsed_ids: assigns.collapsed_lanes
    })
  end

  defp put_lane_override(overrides, lane, attrs) do
    Map.update(overrides, lane, attrs, &Map.merge(&1, attrs))
  end

  defp persist_feed_pin(socket, actor, feed_id) do
    with {:ok, %UserFeed{} = feed} <- Research.get_user_feed(feed_id, actor: actor),
         {:ok, updated} <-
           Research.shape_user_feed(feed, %{pinned: not feed.pinned}, actor: actor) do
      action = if updated.pinned, do: "Pinned", else: "Unpinned"

      socket
      |> assign(deck_notice: "#{action} \"#{updated.name}\".", deck_error: nil)
      |> load_user_feeds()
    else
      {:ok, nil} -> assign(socket, :deck_error, "That feed could not be found.")
      _error -> assign(socket, :deck_error, "Could not update pin state right now.")
    end
  end

  defp persist_feed_rules(socket, actor, feed_id, rules) do
    with {:ok, %UserFeed{} = feed} <- Research.get_user_feed(feed_id, actor: actor),
         {:ok, updated} <- Research.shape_user_feed(feed, rules, actor: actor) do
      socket
      |> assign(
        open_shaper_id: nil,
        deck_notice: "Saved keyword rules for \"#{updated.name}\".",
        deck_error: nil
      )
      |> load_user_feeds()
    else
      {:ok, nil} -> assign(socket, :deck_error, "That feed could not be found.")
      _error -> assign(socket, :deck_error, "Could not save keyword rules right now.")
    end
  end

  defp run_deck_refresh([], _actor, walk?) do
    opts =
      if walk?,
        do: [trigger: :manual, bootstrap: false, skip_streams: true],
        else: [trigger: :manual, bootstrap: true]

    case DailySweep.run(opts) do
      {:ok, run} -> {:sweep, run.summary || "Refreshed daily market signals."}
      {:error, _} -> {:error, "Could not refresh signals right now."}
    end
  end

  defp run_deck_refresh(feeds, _actor, true), do: {:feeds, length(feeds), length(feeds)}

  defp run_deck_refresh(feeds, actor, false) do
    ok_count = Enum.count(feeds, &collect_feed_ok?(&1, actor))
    {:feeds, ok_count, length(feeds)}
  end

  defp collect_feed_ok?(feed, actor) do
    match?({:ok, %{failure: nil}}, Research.collect_user_feed(feed, actor: actor))
  end

  defp show_activity?(false, _following?, _tab, _has_activity?, _filter), do: false
  defp show_activity?(true, true, _tab, _has_activity?, _filter), do: true
  defp show_activity?(true, false, :everyone, has_activity?, "all"), do: has_activity?
  defp show_activity?(_list?, _following?, _tab, _has_activity?, _filter), do: false

  defp show_unified?(false, false, :everyone, true, false, filter),
    do: filter in ["all", "takes", "chains"]

  defp show_unified?(false, false, :everyone, true, true, filter),
    do: filter in ["takes", "chains"]

  defp show_unified?(_showcase?, _following?, _tab, _list?, _has_activity?, _filter), do: false

  defp show_sources?(true, _tab, _list?, _filter), do: false
  defp show_sources?(false, :top, _list?, _filter), do: true
  defp show_sources?(false, _tab, false, _filter), do: true
  defp show_sources?(false, _tab, true, filter), do: filter in ["all", "sources"]

  defp view_render_assigns(%{view: :canvas} = assigns), do: assign(assigns, canvas(assigns))
  defp view_render_assigns(%{view: :river} = assigns), do: assign(assigns, river(assigns))
  defp view_render_assigns(assigns), do: assigns

  defp feed_showcase?(assigns, [], [], []) do
    assigns.items.state == :ready and
      assigns.activity_count == 0 and
      assigns.view in [:list, :edition] and
      Slice.current?(assigns.slice)
  end

  defp feed_showcase?(_assigns, _shown, _takes, _chains), do: false

  defp stream_counts(true, _takes, _chains, _shown) do
    {
      length(AgentShowcase.takes()),
      length(AgentShowcase.research_chains("newest")),
      length(AgentShowcase.feed_sources())
    }
  end

  defp stream_counts(false, takes, chains, shown),
    do: {length(takes), length(chains), length(shown)}

  defp unified_empty_message("takes"), do: "No published Takes yet."
  defp unified_empty_message("chains"), do: "No public C&E Chains yet."
  defp unified_empty_message(_other), do: "No published Takes or C&E Chains yet."

  defp reset_activity(socket), do: load_activity_page(socket, nil, true)

  defp load_activity_page(socket, after_keyset, reset?) do
    scope = if socket.assigns.tab == :following, do: :following, else: :everyone

    page_opts =
      if after_keyset,
        do: [limit: @activity_page, after: after_keyset],
        else: [limit: @activity_page]

    case Research.list_feed_stream(%{scope: scope},
           page: page_opts,
           load: @activity_loads,
           actor: socket.assigns.actor
         ) do
      {:ok, page} ->
        more = if page.more?, do: List.last(page.results).__metadata__.keyset

        count =
          if reset?,
            do: length(page.results),
            else: socket.assigns.activity_count + length(page.results)

        by_id = if reset?, do: %{}, else: socket.assigns.activity_by_id
        by_id = Map.merge(by_id, Map.new(page.results, &{&1.id, &1}))

        socket
        |> assign(
          activity_loaded?: true,
          activity_more: more,
          activity_count: count,
          activity_by_id: by_id
        )
        |> stream(:activity, page.results, reset: reset?)

      {:error, _error} ->
        assign(socket, activity_loaded?: true, activity_more: nil)
    end
  end

  defp load_follows(%{assigns: %{actor: nil}} = socket), do: socket

  defp load_follows(%{assigns: %{actor: actor}} = socket) do
    case Research.list_my_follows_all(actor: actor) do
      {:ok, follows} ->
        people =
          for %{subject_kind: :person, subject_person_id: id} <- follows,
              into: MapSet.new(),
              do: id

        chains =
          for %{subject_kind: :chain, subject_chain_id: id} <- follows, into: MapSet.new(), do: id

        ids =
          Map.new(follows, fn
            %{id: id, subject_kind: :person, subject_person_id: target} -> {{:person, target}, id}
            %{id: id, subject_kind: :chain, subject_chain_id: target} -> {{:chain, target}, id}
          end)

        assign(socket, followed_people: people, followed_chains: chains, follow_ids: ids)

      {:error, _error} ->
        socket
    end
  end

  defp load_my_chains(%{assigns: %{actor: nil}} = socket), do: socket

  defp load_my_chains(%{assigns: %{actor: actor}} = socket) do
    case Research.list_chains_by_owner(actor.human_account_id, page: [limit: 100], actor: actor) do
      {:ok, %{results: chains}} ->
        selected =
          if Enum.any?(chains, &(&1.id == socket.assigns.call_chain_id)),
            do: socket.assigns.call_chain_id,
            else: chains |> List.first() |> then(&(&1 && &1.id))

        assign(socket, my_chains: chains, call_chain_id: selected)

      {:error, _error} ->
        socket
    end
  end

  defp toggle_follow(socket, actor, "person", target_str) do
    case Integer.parse(target_str) do
      {person_id, ""} -> toggle_follow_key(socket, actor, {:person, person_id})
      _other -> socket
    end
  end

  defp toggle_follow(socket, actor, "chain", chain_id),
    do: toggle_follow_key(socket, actor, {:chain, chain_id})

  defp toggle_follow(socket, _actor, _kind, _target), do: socket

  defp toggle_follow_key(socket, actor, key) do
    case Map.get(socket.assigns.follow_ids, key) do
      nil -> create_follow_key(socket, actor, key)
      follow_id -> delete_follow_key(socket, actor, follow_id)
    end
  end

  defp create_follow_key(socket, actor, {:person, person_id}) do
    case Research.follow_person(%{subject_person_id: person_id}, actor: actor) do
      {:ok, _follow} ->
        socket |> load_follows() |> refresh_stream_entries(&(&1.actor_id == person_id))

      {:error, _error} ->
        socket
    end
  end

  defp create_follow_key(socket, actor, {:chain, chain_id}) do
    case Research.follow_chain(%{subject_chain_id: chain_id}, actor: actor) do
      {:ok, _follow} ->
        socket |> load_follows() |> refresh_stream_entries(&(&1.chain_id == chain_id))

      {:error, _error} ->
        socket
    end
  end

  defp delete_follow_key(socket, actor, follow_id) do
    with {:ok, follow} when not is_nil(follow) <- Research.get_follow(follow_id, actor: actor),
         :ok <- Research.unfollow(follow, actor: actor) do
      socket |> load_follows() |> refresh_after_unfollow()
    else
      _other -> socket
    end
  end

  defp refresh_after_unfollow(%{assigns: %{tab: :following}} = socket), do: reset_activity(socket)
  defp refresh_after_unfollow(socket), do: refresh_stream_entries(socket, &is_map/1)

  defp apply_your_call(socket, entry_id, _source_id, "skip") do
    socket
    |> assign(:called_entries, Map.put(socket.assigns.called_entries, entry_id, :skipped))
    |> refresh_stream_entry(entry_id)
  end

  defp apply_your_call(
         %{assigns: %{actor: actor, call_chain_id: chain_id}} = socket,
         entry_id,
         source_id,
         bearing
       )
       when not is_nil(actor) and not is_nil(chain_id) and bearing in ["supports", "contradicts"] do
    bearing_atom = String.to_existing_atom(bearing)

    with {:ok, chain} when not is_nil(chain) <- Research.get_chain(chain_id, actor: actor),
         {:ok, keep} <-
           Research.keep_item(
             %{
               source_id: source_id,
               chain_id: chain.id,
               bearing: bearing_atom,
               reason: "Placed from Feed"
             },
             actor: actor
           ),
         {:ok, _placed} <- maybe_place_keep(keep, chain, actor) do
      socket
      |> assign(:called_entries, Map.put(socket.assigns.called_entries, entry_id, bearing_atom))
      |> load_my_chains()
      |> refresh_stream_entry(entry_id)
    else
      _other -> socket
    end
  end

  defp apply_your_call(socket, _entry_id, _source_id, _bearing), do: socket

  defp refresh_stream_entry(socket, entry_id) do
    case Map.get(socket.assigns.activity_by_id, entry_id) do
      nil -> socket
      entry -> stream_insert(socket, :activity, entry)
    end
  end

  defp refresh_stream_entries(socket, pred) do
    socket.assigns.activity_by_id
    |> Map.values()
    |> Enum.filter(pred)
    |> Enum.reduce(socket, &stream_insert(&2, :activity, &1))
  end

  defp maybe_place_keep(%{node_id: nil} = keep, chain, actor),
    do: Research.place_keep(keep, %{expected_revision: chain.revision}, actor: actor)

  defp maybe_place_keep(keep, _chain, _actor), do: {:ok, keep}

  defp canvas(assigns) do
    items =
      for placed <- assigns.shown, do: %{source: placed.item, at: placed.item.last_placed_at}

    chains = chains(assigns)

    %{
      picture: FeedPicture.picture(items, chains, assigns.slice, assigns.time_zone),
      layer_groups: FeedChains.groups(chains)
    }
  end

  defp river(assigns) do
    chains = chains(assigns)

    rows =
      assigns.shown
      |> Enum.sort_by(&{&1.item.last_placed_at, &1.item.id}, :desc)
      |> Enum.map(fn %{item: item} ->
        %{
          source: item,
          places:
            for(
              %{chain: chain, tone: tone} <- chains,
              chain.id in item.placing_chain_ids,
              do: %{chain: chain, tone: tone, waiting?: false, href: ~p"/chains/#{chain.id}"}
            )
        }
      end)

    %{river_rows: rows, river_chains: chains}
  end

  defp chains(assigns), do: FeedChains.list(ordered(assigns), assigns.layers)

  defp ordered(assigns) do
    {shown, _more} = assigns.items.value || {[], nil}

    placing = fn chain ->
      for placed <- shown, chain.id in placed.item.placing_chain_ids, do: placed.item.id
    end

    (assigns.chains.value || [])
    |> Enum.map(&%{chain: &1, sources: placing.(&1)})
    |> Enum.sort_by(&{-length(&1.sources), &1.chain.title})
  end

  defp layers_path(assigns, on),
    do: Edition.address(~p"/feed", assigns.view, Canvas.address(on), assigns.full?)

  defp read_chains(%{assigns: %{view: view, items: %Read{value: {shown, _more}}}} = socket)
       when view in [:canvas, :river] do
    ids = shown |> Enum.flat_map(& &1.item.placing_chain_ids) |> Enum.uniq() |> Enum.sort()

    if socket.assigns.chains.owner == ids,
      do: socket,
      else: Read.now(socket, :chains, ids, fn -> list_chains(ids) end)
  end

  defp read_chains(socket), do: socket

  defp list_chains([]), do: {:ok, []}
  defp list_chains(ids), do: Research.list_public_chains_listed(ids)

  defp read_live_takes(socket) do
    Read.now(socket, :live_takes, :public, fn ->
      BoardSnapshot.fetch(:feed_takes, fn ->
        portfolio =
          Portfolio
          |> Ash.Query.filter_input(%{valuations: %{not_eq: []}})
          |> Ash.Query.select([:mode, :total_return_pct, :max_drawdown_pct])
          |> Ash.Query.limit(1)

        strategies = Ash.Query.select(Strategy, [:strategy_type])

        Autotake.list_published_takes(
          actor: nil,
          query: Ash.Query.limit(Take, 12),
          load: [portfolios: portfolio, strategies: strategies]
        )
      end)
    end)
  end

  defp read_live_chains(socket) do
    sort = socket.assigns.chain_sort
    opts = chain_page_options(sort, nil, 50)

    Read.now(socket, :live_chains, sort, fn ->
      with {:ok, page} <- Research.list_public_chains(Keyword.put(opts, :load, @chain_tile)),
           do: {:ok, page.results}
    end)
  end

  defp clear_or_type_source(socket, typed) do
    socket = assign(socket, typed: typed, link_error: nil)

    if String.trim(typed) == "",
      do: socket |> assign(:link, nil) |> Read.clear(:found),
      else: socket
  end

  defp look_up_source(%{assigns: %{link: url}} = socket, typed, url),
    do: assign(socket, typed: typed, link_error: nil)

  defp look_up_source(socket, typed, url) do
    socket
    |> assign(typed: typed, link: url, link_error: nil)
    |> Read.clear(:found)
    |> find_source_chains(nil)
  end

  defp find_source_chains(%{assigns: %{link: url, actor: actor}} = socket, after_keyset) do
    {_source, shown, _more} = socket.assigns.found.value || {nil, [], nil}
    options = chain_page_options(socket.assigns.chain_sort, after_keyset, @page)

    Read.now(socket, :found, url, fn ->
      with {:ok, source} <- Research.get_source_by_url(url, actor: actor),
           {:ok, chains, more} <- citing_chains(source, options),
           do: {:ok, {source, shown ++ chains, more}}
    end)
  end

  defp citing_chains(nil, _options), do: {:ok, [], nil}

  defp citing_chains(%Source{id: id}, options) do
    with {:ok, page} <-
           Research.list_public_chains_citing(
             id,
             Keyword.put(options, :load, @chain_tile ++ [nodes: Node.citing(id)])
           ),
         do: {:ok, page.results, next_keyset(page)}
  end

  defp chain_page_options("sources", keyset, limit),
    do: [query: [sort: [source_count: :desc]], page: keyset_page(keyset, limit)]

  defp chain_page_options(_newest, keyset, limit), do: [page: keyset_page(keyset, limit)]

  defp keyset_page(nil, limit), do: [limit: limit]
  defp keyset_page(after_keyset, limit), do: [limit: limit, after: after_keyset]

  defp next_keyset(%{more?: true, results: results}), do: List.last(results).__metadata__.keyset
  defp next_keyset(_page), do: nil

  defp unified_entries(takes, chains, filter, chain_sort) do
    take_items = if filter in ["all", "takes"], do: Enum.map(takes, &take_entry/1), else: []
    chain_items = if filter in ["all", "chains"], do: Enum.map(chains, &chain_entry/1), else: []

    if filter == "chains" and chain_sort == "sources" do
      chain_items
    else
      (take_items ++ chain_items)
      |> Enum.sort_by(&entry_sort_key/1, :desc)
    end
  end

  defp take_entry(take) do
    %{
      kind: :take,
      id: take.id,
      at: take.published_at || take.inserted_at,
      author: take.author_display_name || "Researcher",
      record: take
    }
  end

  defp chain_entry(chain) do
    %{
      kind: :chain,
      id: chain.id,
      at: chain.published_at || chain.inserted_at,
      author: chain_owner_label(chain.owner_person),
      record: chain
    }
  end

  defp entry_sort_key(%{at: nil}), do: 0
  defp entry_sort_key(%{at: at}), do: DateTime.to_unix(at, :microsecond)

  defp chain_owner_label(%{name: name}) when is_binary(name) and name != "", do: name

  defp chain_owner_label(%{wallet: wallet}) when is_binary(wallet),
    do: String.slice(wallet, 0, 10)

  defp chain_owner_label(_other), do: "Researcher"

  defp take_strategies(%{strategies: strategies}) when is_list(strategies),
    do: strategies |> Enum.map(&Atom.to_string(&1.strategy_type)) |> Enum.uniq()

  defp take_strategies(_take), do: []

  defp read_slice(socket), do: socket |> Read.clear(:items) |> read_items(nil) |> read_chains()

  defp read_items(%{assigns: %{slice: slice}} = socket, after_keyset) do
    {shown, _more} = socket.assigns.items.value || {[], nil}
    page = if after_keyset, do: [limit: @page, after: after_keyset], else: [limit: @page]

    Read.now(socket, :items, slice, fn ->
      with {:ok, page} <-
             Research.list_feed(slice.starts_at, slice.ends_at,
               page: page,
               load: [:public_chain_count, :stream]
             ),
           {:ok, chains} <- Lake.placing_chains(page.results) do
        more = if page.more?, do: List.last(page.results).__metadata__.keyset
        {:ok, {shown ++ Enum.map(page.results, &placed(&1, chains)), more}}
      end
    end)
  end

  defp placed(item, chains),
    do: %{
      item: item,
      people_count: item.people_count,
      chain_count: item.chain_count,
      chains: Map.fetch!(chains, item.id)
    }
end
