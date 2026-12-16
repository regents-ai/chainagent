defmodule ChainagentWeb.BreakUiFixtures do
  @moduledoc """
  Local-only fixture datasets (`:demo`, `:worst`, `:empty`, `:one`, `:huge`)
  for `ChainagentWeb.BreakUiLive` (`/showcase/break-ui`).

  Every worst-case value comes from realistic production edge cases or the
  actual Ash/DB schema limits so components are stress-tested at their real
  data boundaries without modifying production templates or CSS.
  """

  alias Chainagent.AccessContext.AccountControl
  alias Chainagent.Accounts.{HumanAccount, LinkedIdentity}
  alias Chainagent.Actors.Human
  alias Chainagent.Agents.Agent
  alias Chainagent.Autotake.{BuzzPost, Evidence, Portfolio, Strategy, Take, TradeReceipt}

  alias Chainagent.Research.{
    AgentHeartbeat,
    AlertDelivery,
    AlertRule,
    Attachment,
    Chain,
    Citation,
    FeedEntry,
    Graph,
    Keep,
    Link,
    Market,
    MarketPrice,
    Node,
    NodeLibrary,
    PushDispatch,
    PushSubscription,
    Slice,
    Source,
    Stream,
    TakeScaffold,
    UserFeed,
    UserFeedItem,
    WatchlistItem
  }

  alias ChainagentWeb.{HomeWorkbench, Read, RouteCatalog}
  alias RegentAgents.PairedAgent

  @now ~U[2026-12-09 10:15:00Z]
  @today ~D[2026-12-09]
  @epoch ~U[1970-01-01 00:00:00Z]

  @wallet_primary "0x71c7656ec7ab88b098defb751b7401b5f6d8976f"
  @wallet_embedded "0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48"
  @wallet_agent "0x3c44cdddb6a900fa2b585dd299e03d12fa4293bc"

  @long_url "https://example.com/workspaces/northwind-industries-holdings/research/q4-macro-and-semiconductor-supply-chain/filings/9f8e7d6c-5b4a-4c3d-8e2f-1a0b9c8d7e6f?tab=citations&filter=unresolved&source=Benachrichtigungseinstellungen&ref=" <>
              String.duplicate("segment0123456789abcdef-", 40) <> "v12-final"

  @long_title_200 "Semiconductor packaging bottlenecks across CoWoS-L interposers, HBM4 memory stacks, and hyperscaler capital expenditure schedules through Q4 2027 (Benachrichtigungseinstellungen - revised v12 final)"
  @long_claim_300 "If TSMC CoWoS-L wafer capacity expands slower than 42% YoY while sovereign AI cluster orders keep doubling, GPU lead times stay above 26 weeks through 2027 and NVDAc-USD / HYPE-USD outperform consensus despite short-term export-control volatility (see https://example.com/q4/9f8e7d6c5b4a?v=12)"
  @long_source_300 "Quarterly Foundry Utilization, CoWoS-L Packaging Allocation, and Sovereign AI Rack Delivery Audit - Aleksandra Wiśniewska-Kowalczyk & Đặng Thị Ngọc Hân (Q4 Board Deck FINAL revised v12 [approved by legal].pdf) https://example.com/reports/2026/q4-foundry-utilization-audit-9f8e7d6c5b4a"
  @long_desc_multi """
  Line one: institutional demand across hyperscalers continues to outpace advanced packaging supply.

  Line two: escaping probe <script>alert(1)</script> &amp; **bold markdown** rendered as literal text, alongside email bartholomew.fitzgerald@northwind-industries-holdings.example.com and German compound Benachrichtigungseinstellungen.

  Line three: multilingual desk notes from 王秀英, نور الهدى عبد الرحمن, and Seán O'Brien-Ó Súilleabháin. #{String.duplicate("Supply chain telemetry confirms extended lead times across HBM4 and liquid-cooled racks. ", 20)}
  """

  @names [
    "Aleksandra Wiśniewska-Kowalczyk",
    "Christopher Alexander Montgomery III",
    "Đặng Thị Ngọc Hân",
    "王秀英",
    "نور الهدى عبد الرحمن",
    "Seán O'Brien-Ó Súilleabháin",
    "🦊 Fox",
    "👩🏽‍💻 Priya",
    "Jo",
    "J"
  ]

  @doc "Supported dataset modes."
  def modes, do: [:demo, :worst, :empty, :one, :huge]

  @doc "Supported core routes in the Break-UI harness."
  def routes do
    [
      {"home", "/ (Home)"},
      {"feed", "/feed (Feed)"},
      {"yours", "/yours (Private Lake)"},
      {"lake", "/lake (Public Lake)"},
      {"inventory", "/inventory (Data Inventory)"},
      {"my_chains", "/app/chains (New & My Chains)"},
      {"chain", "/chains/:id (Chain Detail)"},
      {"chain_edit", "/app/chains/:id/edit (Chain Editor)"},
      {"board", "/board (Takes Board)"},
      {"take", "/takes/:id (Take Detail)"},
      {"buzz", "/buzz (Buzz Chat)"},
      {"market", "/markets/:id (Market Detail)"},
      {"source", "/sources/:id (Source Detail)"},
      {"account", "/account/* (Profile, Agents, Wallets, Alerts, Connections)"}
    ]
  end

  @doc "Shared Shell assigns for any shell-framed route."
  def shell_assigns(route_key, mode) do
    action = route_action(route_key)
    spec = RouteCatalog.fetch!(action, %{})

    %{
      route_spec: spec,
      account_control: account_control(mode),
      shell_instance: 1,
      unread: unread_count(mode),
      healthy: mode != :empty,
      search: search_state(mode)
    }
  end

  @doc "Build the exact assigns map expected by the target route's `render/1`."
  def route_assigns(route_key, mode, opts \\ []) do
    route_key
    |> build_route_assigns(mode, opts)
    |> Map.put(:__changed__, %{})
  end

  defp build_route_assigns("home", mode, opts), do: home_assigns(mode, opts)
  defp build_route_assigns("feed", mode, opts), do: feed_assigns(mode, opts)
  defp build_route_assigns("yours", mode, opts), do: yours_assigns(mode, opts)
  defp build_route_assigns("lake", mode, opts), do: lake_assigns(mode, opts)
  defp build_route_assigns("inventory", mode, opts), do: inventory_assigns(mode, opts)
  defp build_route_assigns("my_chains", mode, opts), do: my_chains_assigns(mode, opts)
  defp build_route_assigns("chain", mode, opts), do: chain_assigns(mode, opts)
  defp build_route_assigns("chain_edit", mode, opts), do: chain_edit_assigns(mode, opts)
  defp build_route_assigns("board", mode, opts), do: board_assigns(mode, opts)
  defp build_route_assigns("take", mode, opts), do: take_assigns(mode, opts)
  defp build_route_assigns("buzz", mode, opts), do: buzz_assigns(mode, opts)
  defp build_route_assigns("market", mode, opts), do: market_assigns(mode, opts)
  defp build_route_assigns("source", mode, opts), do: source_assigns(mode, opts)
  defp build_route_assigns("account", mode, opts), do: account_assigns(mode, opts)
  defp build_route_assigns(_other, mode, opts), do: home_assigns(mode, opts)

  # ---------------------------------------------------------------------------
  # Route Builders
  # ---------------------------------------------------------------------------

  defp home_assigns(mode, opts) do
    chains = sample_chains(mode)
    featured = List.first(chains)
    others = Enum.drop(chains, 1) |> Enum.take(3)
    take_text = home_take_text(mode)
    scaffold = TakeScaffold.build(take_text, include_db_markets?: false)
    scaffold = patch_scaffold(scaffold, mode)
    wb = home_workbench(mode)
    journey_wb = HomeWorkbench.new(@today)

    %{
      install_mode: Keyword.get(opts, :install_mode, "MCP"),
      subtitle:
        "Your chains are a factory for filtering signal into takes and alpha on the market.",
      account_control: account_control(mode),
      chains:
        if(featured,
          do: ready(%{chain: featured, others: others, total: chain_total(mode)}),
          else: ready(nil)
        ),
      series_closes: ready(%{}),
      lake: ready(lake_counts(mode)),
      workbench: wb,
      journey: ChainagentWeb.Components.HomePicture.build(journey_wb),
      agent_call: nil,
      view: Keyword.get(opts, :view, "simple"),
      chapters: home_chapters(),
      take_text: take_text,
      scaffold: scaffold,
      excluded_steps:
        if(mode == :one, do: MapSet.new([hd(scaffold.steps).id]), else: MapSet.new()),
      save_notice:
        if(mode == :worst,
          do:
            "Cannot save: bartholomew.fitzgerald@northwind-industries-holdings.example.com needs a verified session.",
          else: nil
        ),
      hook_pulse: market_pulse(mode),
      hook_signals: daily_events(mode) |> Enum.take(2),
      push_channel: if(mode == :worst, do: "webhook", else: "sms"),
      push_cadence: "breaking",
      push_topics:
        if(mode == :worst,
          do: ~w(BTC ETH HYPE NVDAc Macro Polymarket Benachrichtigungseinstellungen),
          else: ~w(BTC ETH)
        ),
      push_destination:
        if(mode == :worst,
          do:
            "https://hooks.northwind-industries-holdings.example.com/chainagent/alerts/9f8e7d6c5b4a",
          else: ""
        ),
      push_verify_input: "",
      push_result: home_push_result(mode),
      push_error: nil,
      push_notice: nil
    }
  end

  defp feed_assigns(mode, opts) do
    actor = sample_actor(mode)

    tab =
      parse_atom(
        Keyword.get(opts, :tab, "everyone"),
        [:everyone, :signals, :following, :top],
        :everyone
      )

    view = parse_atom(Keyword.get(opts, :view, "list"), [:list, :edition, :canvas, :river], :list)
    chains = sample_chains(mode)
    takes = sample_takes(mode)
    sources = sample_sources(mode)

    placed =
      Enum.map(sources, fn s ->
        %{
          item: s,
          chain_count: max(1, length(s.placing_chain_ids)),
          people_count: if(mode == :worst, do: 1_284, else: 1),
          chains: Enum.take(chains, 2)
        }
      end)

    entries = sample_feed_entries(mode, chains, takes, sources)
    events = daily_events(mode)

    %{
      myself: nil,
      id: "break-feed",
      account: sample_account(mode),
      actor: actor,
      time_zone: "Etc/UTC",
      tab: tab,
      slice: Slice.at(:day, @now),
      stream_filter: "all",
      items: ready({placed, if(mode == :huge, do: "next-cursor", else: nil)}),
      chains: ready(chains),
      live_takes: ready(takes),
      live_chains: ready(chains),
      found: %Read{},
      link: nil,
      typed: "",
      chain_sort: "newest",
      link_error: nil,
      activity_loaded?: true,
      activity_count: length(entries),
      activity_more: if(mode == :huge, do: "more-cursor", else: nil),
      activity_by_id: Map.new(entries, &{&1.id, &1}),
      streams: %{activity: Enum.map(entries, &{"activity-#{&1.id}", &1})},
      followed_people: MapSet.new([1]),
      followed_chains: MapSet.new(Enum.take(chains, 1) |> Enum.map(& &1.id)),
      follow_ids: %{},
      my_chains: chains,
      watchlist: sample_watchlist(mode),
      daily_filter: "all",
      daily_events: events,
      daily_counts: %{
        all: length(events),
        signal: Enum.count(events, &(&1.source.label == :signal)),
        fact: Enum.count(events, &(&1.source.label == :fact)),
        movers: Enum.count(events, & &1.market_mover?),
        watchlist: Enum.count(events, &(&1.watchlist_matches != []))
      },
      latest_sweep: nil,
      market_pulse: market_pulse(mode),
      signal_chains: %{},
      routed_signals:
        case events do
          [first | _] when mode == :worst ->
            %{
              first.id => %{
                bearing: :supports,
                chain_id: hd(chains).id,
                chain_title: hd(chains).title
              }
            }

          _ ->
            %{}
        end,
      watch_input: "",
      signal_notice:
        if(mode == :worst,
          do:
            "Synced 1 wallet position across 1 wallet: BENACHRICHTIGUNGSEINSTELLUNGEN, BTC, ETH",
          else: nil
        ),
      call_chain_id: chains |> List.first() |> then(&(&1 && &1.id)),
      called_entries: %{},
      view: view,
      layers: nil,
      full?: false
    }
  end

  defp yours_assigns(mode, opts) do
    actor = sample_actor(mode)
    view = parse_atom(Keyword.get(opts, :view, "list"), [:list, :edition, :canvas, :river], :list)
    chains = sample_chains(mode)
    keeps = sample_keeps(mode, chains)
    agents = sample_paired_agents(mode)

    %{
      myself: nil,
      id: "break-yours",
      actor: actor,
      account: sample_account(mode),
      time_zone: "Etc/UTC",
      shown: actor,
      slice: Slice.at(:day, @now),
      counts:
        ready(
          Map.merge(lake_counts(mode), %{
            kept: length(keeps),
            placed: Enum.count(keeps, &(&1.placement == :on)),
            loose: Enum.count(keeps, &(&1.placement == :loose))
          })
        ),
      keeps: ready({keeps, nil}),
      agents:
        ready(
          Enum.map(
            agents,
            &%{id: &1.id, name: &1.name, wallet: &1.wallet, synced_at: &1.last_contact_at}
          )
        ),
      chains: ready(chains),
      undo: %{},
      moving: %{},
      notice: nil,
      view: view,
      layers: nil,
      full?: false,
      folded: false,
      open: nil,
      open_chain: %Read{}
    }
  end

  defp lake_assigns(mode, _opts) do
    sources = sample_sources(mode)
    streams = sample_streams(mode)
    chains = sample_chains(mode)

    %{
      myself: nil,
      id: "break-lake",
      actor: sample_actor(mode),
      time_zone: "Etc/UTC",
      bring: Phoenix.Component.to_form(%{"url" => ""}, as: :source),
      brought: nil,
      slice: Slice.at(:day, @now),
      label: nil,
      route_label: nil,
      stream_id: nil,
      query: "",
      sample_stream: nil,
      stream_list: ready(streams),
      counts: ready(lake_counts(mode)),
      items: ready({sources, if(mode == :huge, do: "lake-next", else: nil)}),
      my_chains: Enum.take(chains, 20),
      watchlist: sample_watchlist(mode),
      signal_chains: %{},
      routed_signals: %{}
    }
  end

  defp inventory_assigns(mode, opts) do
    view = Keyword.get(opts, :view, "all")
    view = if view in ~w(all public private items), do: view, else: "all"
    feeds = sample_user_feeds(mode)
    items = sample_user_feed_items(mode, feeds)

    %{
      myself: nil,
      id: "break-inventory",
      actor: sample_actor(mode),
      shown_actor: sample_actor(mode),
      time_zone: "Etc/UTC",
      view: view,
      category: "all",
      query: "",
      drawer_open?: mode == :worst,
      feeds: ready(feeds),
      items: ready(items),
      preview_keys: MapSet.new(),
      private_name:
        if(mode == :worst, do: "Benachrichtigungseinstellungen Institutional Filings", else: ""),
      private_url: if(mode == :worst, do: @long_url, else: ""),
      private_kind: "feed",
      private_category: "private",
      discovering?: false,
      discover_round: 0,
      pulling_ids: MapSet.new(),
      discover_notice: if(mode == :one, do: "Found RSS feed (1 item).", else: nil),
      form_notice: nil,
      action_notice: if(mode == :one, do: "Added 1 starter feed.", else: nil)
    }
  end

  defp my_chains_assigns(mode, _opts) do
    chains = sample_chains(mode)
    take_text = home_take_text(mode)
    scaffold = TakeScaffold.build(take_text, include_db_markets?: false) |> patch_scaffold(mode)

    %{
      myself: nil,
      id: "break-my-chains",
      actor: sample_actor(mode),
      shown: sample_actor(mode),
      chains: ready({chains, if(mode == :huge, do: "more-chains", else: nil)}),
      form:
        Phoenix.Component.to_form(%{"title" => "", "claim" => "", "mode" => "reporting"},
          as: :chain
        ),
      take_text: take_text,
      scaffold: scaffold,
      excluded_steps:
        if(mode == :one, do: MapSet.new([hd(scaffold.steps).id]), else: MapSet.new()),
      save_notice: nil
    }
  end

  defp chain_assigns(mode, opts) do
    chains = sample_chains(mode)
    chain = List.first(chains) || build_empty_chain()
    selected_node = List.first(chain.nodes)
    view = Keyword.get(opts, :view, "timeline")
    attached = sample_attachments(mode, chain, chains)
    keeps = sample_keeps(mode, [chain])

    %{
      myself: nil,
      id: "break-chain",
      account: nil,
      actor: nil,
      lease: nil,
      chain_id: chain.id,
      node_id: if(mode in [:demo, :worst] and selected_node, do: selected_node.id, else: nil),
      hide: nil,
      hidden: [],
      time_zone: "Etc/UTC",
      shown: chain.id,
      chain: ready(chain),
      attached: ready({attached, nil}),
      attached_to: ready({Enum.take(attached, 2), nil}),
      supporting: ready({keeps, nil}),
      contradicting: ready({Enum.take(keeps, 1), nil}),
      layer_chains: ready(Enum.drop(chains, 1)),
      lake: ready({sample_sources(mode), false}),
      closes: ready(sample_market_closes(mode)),
      series_closes: ready(%{}),
      layers: if(view == "canvas", do: "on", else: nil),
      full?: false,
      editable?: mode in [:demo, :worst],
      library: sample_library(mode),
      recon_notice: nil,
      opened: %{},
      said: %{}
    }
  end

  defp chain_edit_assigns(mode, opts) do
    chains = sample_chains(mode)
    chain = List.first(chains) || build_empty_chain()
    markets = sample_markets(mode)
    view = parse_atom(Keyword.get(opts, :view, "add"), [:add, :edit, :timeline], :add)
    selected_node = List.first(chain.nodes)
    forms = chain_edit_forms(chain, selected_node)

    cards = sample_lookup_cards(mode)

    %{
      myself: nil,
      id: "break-chain-edit",
      actor: sample_actor(mode),
      lease: nil,
      chain_id: chain.id,
      shown: chain.id,
      view: view,
      node_id: if(view == :timeline and selected_node, do: selected_node.id, else: nil),
      chain: ready(chain),
      markets: ready(markets),
      forms: forms,
      said: %{},
      previewing?: mode == :worst and view == :edit,
      lookup: %{
        words:
          if(mode == :worst,
            do: "Benachrichtigungseinstellungen CoWoS-L HBM4 sovereign AI",
            else: "ETH ETF inflows"
          ),
        asked: "ETH ETF inflows",
        state: if(cards == [], do: :idle, else: :ready),
        refused: nil,
        round: 1
      },
      cards: cards,
      total: length(cards),
      queue: [],
      deck_said:
        if(mode == :worst,
          do: "Kept on chain: #{@long_title_200}",
          else: nil
        )
    }
  end

  defp board_assigns(mode, _opts) do
    takes = sample_takes(mode)
    posts = sample_buzz_posts(mode, takes, sample_chains(mode))
    chains = sample_chains(mode)

    %{
      myself: nil,
      id: "break-board",
      actor: sample_actor(mode),
      account: sample_account(mode),
      lease: nil,
      notice: nil,
      operation_id: uuid(900),
      takes: ready(takes),
      drafts: ready(Enum.take(takes, if(mode == :empty, do: 0, else: 2))),
      posts: ready(posts),
      chains: ready(chains),
      mode: "all",
      buzz_kind: "all",
      composer_open?: mode == :worst,
      preview_title:
        if(mode == :worst,
          do: String.slice(@long_title_200, 0, 160),
          else: "ETH L2 blob fees compress rollup margins"
        ),
      preview_thesis:
        if(mode == :worst,
          do: @long_desc_multi,
          else:
            "When blob utilization stays above target for three consecutive epochs, sequencer costs rise."
        ),
      preview_category:
        if(mode == :worst, do: "enterprise-semiconductor-supply-chains", else: "crypto"),
      preview_strategy: "momentum",
      preview_asset: if(mode == :worst, do: "VERY-LONG-ONCHAIN-EQUITY-PAIR-USD", else: "ETH-USD"),
      query: "",
      category: "",
      strategy: "",
      sort: "return",
      reply_to_id: nil,
      form_reset: 0,
      buzz_notice: nil
    }
  end

  defp take_assigns(mode, _opts) do
    takes = sample_takes(mode)
    take = List.first(takes) || build_empty_take()
    portfolio = List.first(take.portfolios)
    receipts = sample_receipts(mode, portfolio)
    parent = Enum.at(takes, 1)
    posts = sample_buzz_posts(mode, [take], sample_chains(mode))

    %{
      myself: nil,
      id: "break-take",
      actor: sample_actor(mode),
      account: sample_account(mode),
      lease: nil,
      notice: nil,
      operation_id: uuid(901),
      critique_reset: 0,
      detail:
        ready(%{
          take: take,
          portfolio: portfolio,
          receipts: receipts,
          parent: parent,
          posts: posts
        })
    }
  end

  defp buzz_assigns(mode, _opts) do
    takes = sample_takes(mode)
    chains = sample_chains(mode)
    posts = sample_buzz_posts(mode, takes, chains)

    %{
      myself: nil,
      id: "break-buzz",
      actor: sample_actor(mode),
      account: sample_account(mode),
      lease: nil,
      notice: nil,
      operation_id: uuid(902),
      posts: ready(posts),
      takes: ready(takes),
      chains: ready(chains),
      query: "",
      kind: "all",
      room: "",
      kinds: ~w(all critique strategy_run publish comment fork evidence),
      reply_to_id: nil,
      form_reset: 0
    }
  end

  defp market_assigns(mode, _opts) do
    markets = sample_markets(mode)
    market = List.first(markets) || build_market(:demo, 1)
    prices = sample_market_prices(mode, market)
    moves = sample_sources(mode) |> Enum.take(if(mode == :huge, do: 50, else: 4))
    chains = sample_chains(mode)

    %{
      myself: nil,
      id: "break-market",
      market_id: market.id,
      day: if(mode == :worst, do: @today, else: nil),
      shown: {market.id, nil},
      period: "week",
      market: ready(market),
      prices: ready(prices),
      move: ready(List.first(moves)),
      moves: ready({moves, nil}),
      chains: ready({chains, nil})
    }
  end

  defp source_assigns(mode, _opts) do
    sources = sample_sources(mode)
    source = List.first(sources) || build_source(:demo, 1, nil, [])
    chains = sample_chains(mode)

    %{
      myself: nil,
      id: "break-source",
      actor: sample_actor(mode),
      time_zone: "Etc/UTC",
      source_id: source.id,
      shown: {sample_actor(mode), source.id},
      source: ready(source),
      public: ready({chains, nil}),
      own: ready({Enum.take(chains, if(mode == :empty, do: 0, else: 2)), nil}),
      said: nil
    }
  end

  defp account_assigns(mode, _opts) do
    account = sample_account(mode)
    actor = sample_actor(mode)
    chains = sample_chains(mode)
    agents = sample_paired_agents(mode)
    watchlist = sample_watchlist(mode)
    rules = sample_alert_rules(mode, chains)
    deliveries = sample_alert_deliveries(mode)
    push_subs = sample_push_subs(mode)
    push_dispatches = sample_push_dispatches(mode)

    %{
      account: account,
      account_control: account_control(mode),
      sign_in_wallets: %{user: @wallet_primary, embedded: @wallet_embedded},
      verified_connections: ready(sample_linked_identities(mode)),
      verified_connections_notice:
        if(mode == :worst,
          do: %{
            tone: :error,
            message:
              "Could not refresh connection for bartholomew.fitzgerald@northwind-industries-holdings.example.com."
          },
          else: nil
        ),
      agents_assigns: %{
        __changed__: %{},
        myself: nil,
        id: "break-agents",
        account: account,
        person: account && %{privy_user_id: account.privy_user_id},
        agents: agents,
        site: %{},
        now: @now,
        detail: nil,
        notice: nil,
        name_error: nil,
        heartbeats: sample_heartbeats(mode)
      },
      watchlist_assigns: %{
        __changed__: %{},
        myself: nil,
        id: "break-watchlist",
        account: account,
        actor: actor,
        mode: :full,
        chain: nil,
        live_markers: sample_live_markers(mode),
        watchlist: watchlist,
        my_chains: chains,
        rules: rules,
        deliveries: deliveries,
        push_subs: push_subs,
        push_dispatches: push_dispatches,
        push_channel: "webhook",
        push_cadence: "breaking",
        push_destination: if(mode == :worst, do: @long_url, else: ""),
        push_topics:
          if(mode == :worst, do: "BTC, ETH, NVDAc, Benachrichtigungseinstellungen", else: ""),
        push_secret: "",
        push_preview_codes: %{},
        symbol_input: "",
        kind_input: "token",
        rule_kind: "price_below",
        rule_name: "",
        rule_symbol: "ETH",
        rule_chain_id: nil,
        rule_threshold: "",
        rule_webhook: "",
        rule_secret: "",
        notice: nil,
        error: nil,
        loaded_actor_id: account && account.id
      }
    }
  end

  # ---------------------------------------------------------------------------
  # Domain Record Generators
  # ---------------------------------------------------------------------------

  defp account_control(:worst) do
    %AccountControl{
      kind: :signed_in,
      label: "Aleksandra Wiśniewska-Kowalczyk (Northwind Institutional Research Desk Lead)",
      wallet: @wallet_primary,
      ens_name: "aleksandra-wisniewska-kowalczyk-northwind-holdings.eth",
      squares: sample_squares(),
      picture: "https://example.com/broken-avatar-404.png"
    }
  end

  defp account_control(:one) do
    %AccountControl{
      kind: :signed_in,
      label: "J",
      wallet: @wallet_primary,
      ens_name: nil,
      squares: sample_squares(),
      picture: nil
    }
  end

  defp account_control(:empty) do
    %AccountControl{kind: :signed_out, label: "Sign in"}
  end

  defp account_control(_mode) do
    %AccountControl{
      kind: :signed_in,
      label: "Jane Doe",
      wallet: @wallet_primary,
      ens_name: "janedoe.eth",
      squares: sample_squares(),
      picture: nil
    }
  end

  defp sample_account(:empty), do: nil

  defp sample_account(:worst) do
    %HumanAccount{
      id: 101,
      privy_user_id: "did:privy:break-ui-worst",
      wallet_address: @wallet_primary,
      wallet_addresses:
        [@wallet_primary, @wallet_embedded] ++
          for(i <- 1..12, do: "0x" <> String.pad_leading(Integer.to_string(i, 16), 40, "a")),
      display_name: "Aleksandra Wiśniewska-Kowalczyk (Northwind Institutional Research Desk Lead)"
    }
  end

  defp sample_account(mode) do
    %HumanAccount{
      id: 101,
      privy_user_id: "did:privy:break-ui-#{mode}",
      wallet_address: @wallet_primary,
      wallet_addresses: [@wallet_primary, @wallet_embedded],
      display_name: if(mode == :one, do: "J", else: "Jane Doe")
    }
  end

  defp sample_actor(:empty), do: nil
  defp sample_actor(mode), do: Human.for_account(sample_account(mode))

  defp unread_count(:empty), do: nil
  defp unread_count(:one), do: 1
  defp unread_count(:worst), do: 142
  defp unread_count(:huge), do: 12_840
  defp unread_count(:demo), do: 3

  defp search_state(:worst) do
    %{
      query: "Benachrichtigungseinstellungen",
      results: [
        {"Pages",
         [
           %{label: @long_title_200, detail: @long_url, path: "/feed", kind: :page, live?: true},
           %{
             label: "Paramètres de confidentialité et de sécurité",
             detail: "bartholomew.fitzgerald@northwind-industries-holdings.example.com",
             path: "/account",
             kind: :action,
             live?: true
           }
         ]}
      ]
    }
  end

  defp search_state(_mode), do: %{query: "", results: []}

  defp lake_counts(:empty), do: %{arrived: 0, fact: 0, signal: 0, hype: 0}
  defp lake_counts(:one), do: %{arrived: 1, fact: 1, signal: 0, hype: 0}
  defp lake_counts(:worst), do: %{arrived: 1_284, fact: 412, signal: 689, hype: 183}

  defp lake_counts(:huge),
    do: %{arrived: 1_000_000, fact: 350_000, signal: 510_000, hype: 140_000}

  defp lake_counts(:demo), do: %{arrived: 42, fact: 18, signal: 19, hype: 5}

  defp chain_total(:empty), do: 0
  defp chain_total(:one), do: 1
  defp chain_total(:worst), do: 1_284
  defp chain_total(:huge), do: 1_000_000
  defp chain_total(:demo), do: 14

  defp home_take_text(:empty), do: "Oil prices rise."
  defp home_take_text(:one), do: "TSMC expands CoWoS."

  defp home_take_text(:worst) do
    "Benachrichtigungseinstellungen: If TSMC CoWoS-L packaging stays constrained while sovereign AI clusters bid up HBM4 and bartholomew.fitzgerald@northwind-industries-holdings.example.com rotates treasury cash into NVDAc-USD and ETH, then rollup blob fees surge and Polymarket semiconductor odds reprice sharply."
  end

  defp home_take_text(_mode), do: hd(TakeScaffold.starters()).take

  defp patch_scaffold(scaffold, :worst) do
    preds =
      Enum.with_index(scaffold.predictions, 1)
      |> Enum.map(fn {pred, idx} ->
        case idx do
          1 ->
            Map.merge(pred, %{latest_price: Decimal.new("64.2500"), question: @long_source_300})

          2 ->
            Map.merge(pred, %{
              latest_price: Decimal.new("95432.1000"),
              unit: :usd,
              side_label: "Tracked",
              question:
                "Hyperliquid BTC-USD perpetual breaks $125,000 before Q2 2027 (Benachrichtigungseinstellungen)"
            })

          _ ->
            Map.put(pred, :side_label, "Tracked")
        end
      end)

    %{scaffold | predictions: preds}
  end

  defp patch_scaffold(scaffold, :one) do
    %{scaffold | steps: Enum.take(scaffold.steps, 1)}
  end

  defp patch_scaffold(scaffold, _mode), do: scaffold

  defp home_workbench(:worst) do
    wb = HomeWorkbench.new(@today)

    worst_queue = [
      %{
        id: "worst-in-1",
        source: "Benachrichtigungseinstellungen Institutional Desk",
        tag: :signal,
        text:
          "Aleksandra Wiśniewska-Kowalczyk & Đặng Thị Ngọc Hân: CoWoS-L & HBM4 wafer allocation audit (<script>alert(1)</script> &amp; **bold**)",
        agent: %{side: :supports, confidence: 0.94}
      },
      %{
        id: "worst-in-2",
        source: "bartholomew.fitzgerald@northwind-industries-holdings.example.com",
        tag: :fact,
        text:
          "نور الهدى عبد الرحمن · 王秀英 - Sovereign AI cluster backlog exceeds 1,284,000 wafers",
        agent: %{side: :disputes, confidence: 0.12}
      }
    ]

    %{wb | queues: Map.put(wb.queues, "core", worst_queue)}
  end

  defp home_workbench(_mode), do: HomeWorkbench.new(@today)

  defp home_push_result(:worst) do
    %{
      subscription: List.first(sample_push_subs(:worst)),
      dispatch: List.first(sample_push_dispatches(:worst)),
      verify_code_preview: "847291"
    }
  end

  defp home_push_result(_mode), do: nil

  defp market_pulse(:empty), do: %{hyperliquid: [], polymarket: []}

  defp market_pulse(:worst) do
    %{
      hyperliquid: [
        pulse_item(
          :hyperliquid,
          "BTC",
          "$95,432.10",
          "+142.38%",
          :up,
          "+0.0412%/h",
          true,
          @long_url
        ),
        pulse_item(
          :hyperliquid,
          "HYPE",
          "$12,345,678.90",
          "-42.50%",
          :down,
          "-0.1250%/h",
          false,
          "https://example.com/hl/hype"
        )
      ],
      polymarket: [
        pulse_item(
          :polymarket,
          "Will Benachrichtigungseinstellungen pass the Q4 2026 regulatory vote before Dec 31?",
          "64.3%",
          "+18.4%",
          :up,
          nil,
          false,
          @long_url
        )
      ]
    }
  end

  defp market_pulse(:one) do
    %{
      hyperliquid: [
        pulse_item(
          :hyperliquid,
          "ETH",
          "$3,210.50",
          "+1.2%",
          :up,
          nil,
          true,
          "https://example.com/hl/eth"
        )
      ],
      polymarket: []
    }
  end

  defp market_pulse(_mode) do
    %{
      hyperliquid: [
        pulse_item(
          :hyperliquid,
          "BTC",
          "$94,210.00",
          "+2.4%",
          :up,
          "+0.01%/h",
          true,
          "https://example.com/hl/btc"
        ),
        pulse_item(
          :hyperliquid,
          "ETH",
          "$3,420.00",
          "-0.8%",
          :down,
          "+0.01%/h",
          false,
          "https://example.com/hl/eth"
        )
      ],
      polymarket: [
        pulse_item(
          :polymarket,
          "Fed cuts 25bps in March?",
          "62%",
          "+4.1%",
          :up,
          nil,
          false,
          "https://example.com/pm/fed"
        )
      ]
    }
  end

  defp pulse_item(venue, label, price_text, delta_text, delta_dir, funding_text, watched?, url) do
    %{
      venue: venue,
      venue_label: if(venue == :hyperliquid, do: "Hyperliquid", else: "Polymarket"),
      label: label,
      price_text: price_text,
      delta_text: delta_text,
      delta_dir: delta_dir,
      funding_text: funding_text,
      watched?: watched?,
      url: url
    }
  end

  defp sample_live_markers(mode) do
    pulse = market_pulse(mode)
    pulse.hyperliquid ++ pulse.polymarket
  end

  defp sample_streams(:empty), do: []

  defp sample_streams(:one),
    do: [
      %Stream{id: uuid(10), name: "SEC EDGAR", url: "https://example.com/sec.xml", state: :active}
    ]

  defp sample_streams(:worst) do
    [
      %Stream{
        id: uuid(10),
        name: "Benachrichtigungseinstellungen Institutional Semiconductor & Regulatory Filings!",
        url: @long_url,
        state: :active
      },
      %Stream{
        id: uuid(11),
        name: "Đặng Thị Ngọc Hân - Macro Desk RSS",
        url: "https://example.com/macro.xml",
        state: :active
      },
      %Stream{id: uuid(12), name: "X", url: "https://a.test/rss", state: :active}
    ]
  end

  defp sample_streams(_mode) do
    [
      %Stream{
        id: uuid(10),
        name: "Ethereum Research",
        url: "https://example.com/eth.xml",
        state: :active
      },
      %Stream{
        id: uuid(11),
        name: "SemiAnalysis",
        url: "https://example.com/semi.xml",
        state: :active
      }
    ]
  end

  defp sample_markets(:empty), do: []
  defp sample_markets(:one), do: [build_market(:demo, 1)]
  defp sample_markets(:worst), do: [build_market(:worst, 1), build_market(:worst, 2)]
  defp sample_markets(:huge), do: for(i <- 1..100, do: build_market(:worst, i))
  defp sample_markets(:demo), do: [build_market(:demo, 1), build_market(:demo, 2)]

  defp build_market(:worst, 1) do
    %Market{
      id: uuid(20),
      slug: "hyperliquid-btc-usd-perp-break-ui",
      name: "Hyperliquid BTC-USD Perpetual - " <> String.slice(@long_title_200, 0, 160),
      outcome: "Long BTC-USD Perpetual Settlement (Benachrichtigungseinstellungen - Q4 2026)",
      venue: :hyperliquid,
      unit: :usd,
      state: :paused,
      url: @long_url,
      token: "BTC",
      ends_at: DateTime.add(@now, 72 * 3600, :second),
      latest_price: Decimal.new("95432.1000"),
      latest_hour: @now
    }
  end

  defp build_market(:worst, idx) do
    %Market{
      id: uuid(20 + idx),
      slug: "poly-market-#{idx}",
      name: "Will sovereign AI chip capacity exceed 1,284,000 HBM4 wafers before 2027? (##{idx})",
      outcome: "Yes - exceeds threshold before Dec 31, 2026",
      venue: :polymarket,
      unit: :percent,
      state: :ended,
      url: "https://example.com/markets/poly-#{idx}",
      token: "YES",
      ends_at: @epoch,
      latest_price: Decimal.new("64.2500"),
      latest_hour: DateTime.add(@now, -12 * 86_400, :second)
    }
  end

  defp build_market(_mode, idx) do
    %Market{
      id: uuid(20 + idx),
      slug: "eth-etf-inflows-#{idx}",
      name:
        if(idx == 1,
          do: "ETH ETF net inflows positive in Q1?",
          else: "Fed cuts rates by 25 bps in March?"
        ),
      outcome: "Yes",
      venue: :polymarket,
      unit: :percent,
      state: :active,
      url: "https://example.com/markets/demo-#{idx}",
      token: "YES",
      ends_at: DateTime.add(@now, 30 * 86_400, :second),
      latest_price: Decimal.new("62.5"),
      latest_hour: @now
    }
  end

  defp sample_market_prices(:empty, _market), do: []

  defp sample_market_prices(:one, market) do
    [
      %MarketPrice{
        id: uuid(30),
        market_id: market.id,
        hour: @now,
        price: market.latest_price || Decimal.new("50")
      }
    ]
  end

  defp sample_market_prices(mode, market) do
    base = if market.unit == :usd, do: 94_000.0, else: 52.0
    step = if market.unit == :usd, do: 380.0, else: 2.5
    count = if mode == :huge, do: 168, else: 14

    for i <- 0..(count - 1) do
      %MarketPrice{
        id: uuid(3000 + i),
        market_id: market.id,
        hour: DateTime.add(@now, -(count - i) * 3600, :second),
        price: Decimal.from_float(Float.round(base + :math.sin(i / 2.0) * step + i * 0.4, 4))
      }
    end
  end

  defp sample_market_closes(:empty), do: %{}

  defp sample_market_closes(:worst) do
    %{
      Date.add(@today, -6) => %MarketPrice{
        hour: DateTime.add(@now, -6 * 86_400, :second),
        price: Decimal.new("91200.5000")
      },
      Date.add(@today, -3) => %MarketPrice{
        hour: DateTime.add(@now, -3 * 86_400, :second),
        price: Decimal.new("93810.2500")
      },
      @today => %MarketPrice{hour: @now, price: Decimal.new("95432.1000")}
    }
  end

  defp sample_market_closes(_mode) do
    %{
      Date.add(@today, -6) => %MarketPrice{
        hour: DateTime.add(@now, -6 * 86_400, :second),
        price: Decimal.new("54.0")
      },
      Date.add(@today, -3) => %MarketPrice{
        hour: DateTime.add(@now, -3 * 86_400, :second),
        price: Decimal.new("59.5")
      },
      @today => %MarketPrice{hour: @now, price: Decimal.new("62.5")}
    }
  end

  defp sample_sources(:empty), do: []

  defp sample_sources(:one),
    do: [build_source(:demo, 1, List.first(sample_streams(:one)), [uuid(100)])]

  defp sample_sources(:demo),
    do: for(i <- 1..4, do: build_source(:demo, i, List.first(sample_streams(:demo)), [uuid(100)]))

  defp sample_sources(:worst),
    do:
      for(
        i <- 1..6,
        do:
          build_source(:worst, i, Enum.at(sample_streams(:worst), rem(i - 1, 3)), [
            uuid(100),
            uuid(101)
          ])
      )

  defp sample_sources(:huge),
    do:
      for(
        i <- 1..1000,
        do: build_source(:worst, i, List.first(sample_streams(:worst)), [uuid(100)])
      )

  defp build_source(:worst, idx, stream, chain_ids) do
    label = Enum.at([:signal, :fact, :hype, nil], rem(idx - 1, 4))
    unavailable? = rem(idx, 3) == 2

    %Source{
      id: uuid(4000 + idx),
      url: worst_source_url(idx),
      title: worst_source_title(idx),
      publisher: worst_source_publisher(idx),
      published_on: worst_source_date(idx),
      published_at: DateTime.add(@now, -idx * 3600, :second),
      inserted_at: DateTime.add(@now, -idx * 1800, :second),
      last_placed_at: DateTime.add(@now, -idx * 900, :second),
      fetch_state: if(unavailable?, do: :unavailable, else: :retrieved),
      unavailable_reason: if(unavailable?, do: :refused, else: nil),
      read_at: @now,
      excerpt:
        "Multi-line excerpt:\nLine two with <script>alert(1)</script> &amp; **bold** and Benachrichtigungseinstellungen.",
      summary: String.slice(@long_desc_multi, 0, 950),
      date_source: :meta,
      release_version:
        "v2026.12.09-northwind-release-candidate-with-extended-metadata-hash-9f8e7d6c5b4a",
      labelled_at: @now,
      hype_score: 88,
      fact_score: 74,
      signal_score: 91,
      suspect_combo: rem(idx, 2) == 1,
      label: label,
      label_reason: label && :opinion,
      label_basis: :page,
      label_state: if(label, do: :labelled, else: :waiting),
      stream: stream,
      stream_id: stream && stream.id,
      market: nil,
      market_id: nil,
      placing_chain_ids: chain_ids,
      public_chain_count: if(idx == 1, do: 1_284, else: 1)
    }
  end

  defp build_source(_mode, idx, stream, chain_ids) do
    %Source{
      id: uuid(4000 + idx),
      url: "https://example.com/research/story-#{idx}",
      title: "Ethereum blob utilization rose #{18 + idx}% week over week",
      publisher: "Ethereum Research",
      published_on: Date.add(@today, -idx),
      published_at: DateTime.add(@now, -idx * 3600, :second),
      inserted_at: DateTime.add(@now, -idx * 1800, :second),
      last_placed_at: DateTime.add(@now, -idx * 900, :second),
      fetch_state: :retrieved,
      read_at: @now,
      excerpt: "Sequencer demand stayed above target for three straight epochs.",
      summary: "Blob fees rose while L2 transaction counts held steady across Base and Arbitrum.",
      date_source: :meta,
      labelled_at: @now,
      hype_score: 14,
      fact_score: 82,
      signal_score: 79,
      suspect_combo: false,
      label: Enum.at([:signal, :fact, :hype], rem(idx - 1, 3)),
      label_reason: :event,
      label_basis: :page,
      label_state: :labelled,
      stream: stream,
      stream_id: stream && stream.id,
      market: nil,
      market_id: nil,
      placing_chain_ids: chain_ids,
      public_chain_count: 3
    }
  end

  defp worst_source_title(idx) do
    case rem(idx, 5) do
      1 ->
        @long_source_300

      2 ->
        "<script>alert(1)</script> &amp; **bold** - bartholomew.fitzgerald@northwind-industries-holdings.example.com"

      3 ->
        "Đặng Thị Ngọc Hân & 王秀英: نور الهدى عبد الرحمن semiconductor tariff ruling"

      4 ->
        "J"

      _ ->
        "Benachrichtigungseinstellungen Q4 filing #{idx} - Q3 Board Deck FINAL (revised) v12 [approved by legal].pdf"
    end
  end

  defp worst_source_url(idx) when rem(idx, 3) == 1, do: @long_url
  defp worst_source_url(idx), do: "https://sub.department.region.example.test/docs/#{idx}"

  defp worst_source_publisher(idx) when rem(idx, 4) == 0, do: nil

  defp worst_source_publisher(idx) do
    name = Enum.at(@names, rem(idx, length(@names)))
    "Northwind Institutional Research & Benachrichtigungseinstellungen Desk (#{name})"
  end

  defp worst_source_date(idx) when rem(idx, 3) == 0, do: ~D[1970-01-01]
  defp worst_source_date(idx), do: Date.add(@today, -rem(idx, 12))

  defp sample_chains(:empty), do: []
  defp sample_chains(:one), do: [build_chain(:one, 1)]
  defp sample_chains(:demo), do: for(i <- 1..3, do: build_chain(:demo, i))
  defp sample_chains(:worst), do: for(i <- 1..5, do: build_chain(:worst, i))
  defp sample_chains(:huge), do: for(i <- 1..200, do: build_chain(:worst, i))

  defp build_empty_chain do
    %Chain{
      id: uuid(999),
      title: "Empty Chain",
      claim: "No nodes have been placed on this chain yet.",
      description: nil,
      mode: :thesis,
      visibility: :public,
      revision: 0,
      owner_id: 101,
      owner_person: %{name: nil, ens_name: nil, wallet: @wallet_primary},
      first_on: nil,
      last_on: nil,
      source_count: 0,
      supporting_count: 0,
      disputing_count: 0,
      market: nil,
      market_id: nil,
      nodes: [],
      links: [],
      planes: [],
      spine: []
    }
  end

  defp build_chain(mode, idx) do
    chain_id = uuid(100 + idx - 1)
    market = if idx == 1, do: build_market(mode, 1), else: nil
    sources = sample_sources(if(mode == :huge, do: :worst, else: mode))
    nodes = build_chain_nodes(mode, chain_id, market, sources)
    links = build_chain_links(chain_id, nodes)
    counts = chain_counts(mode)

    %Chain{
      id: chain_id,
      title: chain_title(mode, idx),
      claim: chain_claim(mode, idx),
      description: chain_description(mode),
      mode: Enum.at([:thesis, :reporting, :prediction], rem(idx - 1, 3)),
      visibility: chain_visibility(mode, idx),
      revision: if(mode == :worst, do: 1_284, else: 4),
      owner_id: 101,
      owner_person: chain_owner(mode, idx),
      first_on: Date.add(@today, -30),
      last_on: @today,
      source_count: counts.source,
      supporting_count: counts.supporting,
      disputing_count: counts.disputing,
      market: market,
      market_id: market && market.id,
      nodes: nodes,
      links: links,
      planes: Graph.planes(nodes),
      spine: Graph.spine(nodes, links)
    }
  end

  defp chain_owner(:worst, idx) do
    %{
      name: Enum.at(@names, rem(idx - 1, length(@names))),
      ens_name: "aleksandra-wisniewska-kowalczyk-research.eth",
      wallet: @wallet_primary
    }
  end

  defp chain_owner(:one, _idx), do: %{name: "J", ens_name: nil, wallet: @wallet_primary}

  defp chain_owner(_mode, _idx),
    do: %{name: "Jane Doe", ens_name: "janedoe.eth", wallet: @wallet_primary}

  defp chain_title(:worst, 1), do: @long_title_200
  defp chain_title(:worst, 2), do: "<script>alert(1)</script> &amp; **bold** - Đặng Thị Ngọc Hân"
  defp chain_title(:worst, 3), do: "نور الهدى عبد الرحمن · 王秀英"
  defp chain_title(:worst, 4), do: "Jo"
  defp chain_title(:worst, idx), do: "Chain ##{idx}: Benachrichtigungseinstellungen"
  defp chain_title(:one, _idx), do: "Single Step Chain"
  defp chain_title(_mode, idx), do: "ETH L2 blob fees & ETF demand ##{idx}"

  defp chain_claim(:worst, 1), do: @long_claim_300

  defp chain_claim(:worst, 2),
    do:
      "bartholomew.fitzgerald@northwind-industries-holdings.example.com expects CoWoS-L bottlenecks to persist."

  defp chain_claim(:worst, 3), do: "J"
  defp chain_claim(:worst, idx), do: "Claim ##{idx}: " <> String.slice(@long_claim_300, 0, 140)
  defp chain_claim(:one, _idx), do: "One dated evidence node tests singular counts."

  defp chain_claim(_mode, _idx),
    do: "Rising L2 blob demand and positive ETF inflows support ETH valuation through Q2."

  defp chain_description(:worst), do: @long_desc_multi

  defp chain_description(_mode),
    do: "Structured cause and effect chain tracking dated filings and onchain telemetry."

  defp chain_visibility(:worst, 2), do: :private
  defp chain_visibility(_mode, _idx), do: :public

  defp chain_counts(:one), do: %{source: 1, supporting: 1, disputing: 1}
  defp chain_counts(:worst), do: %{source: 1_284, supporting: 1_284, disputing: 42}
  defp chain_counts(:huge), do: %{source: 1_000_000, supporting: 100_000, disputing: 9_876}
  defp chain_counts(_mode), do: %{source: 6, supporting: 4, disputing: 1}

  defp build_chain_nodes(:one, chain_id, _market, sources) do
    src = List.first(sources)

    [
      %Node{
        id: uuid(500),
        chain_id: chain_id,
        kind: :evidence,
        title: "Single dated filing",
        comment: "One node on the chain.",
        event_on: @today,
        importance: 3,
        inserted_at: @now,
        citations:
          if(src,
            do: [
              %Citation{
                id: uuid(600),
                node_id: uuid(500),
                source_id: src.id,
                source: src,
                first_hand: true,
                quote: "Primary filing excerpt.",
                quote_status: :found
              }
            ],
            else: []
          )
      }
    ]
  end

  defp build_chain_nodes(mode, chain_id, market, sources) do
    src1 = Enum.at(sources, 0)
    src2 = Enum.at(sources, 1) || src1
    worst? = mode == :worst

    base = [
      %Node{
        id: uuid(501),
        chain_id: chain_id,
        kind: :evidence,
        title:
          if(worst?,
            do: @long_source_300,
            else: "TSMC reports CoWoS packaging utilization above 98%"
          ),
        comment:
          if(worst?,
            do: @long_desc_multi,
            else: "Quarterly earnings release confirms sustained rack backlog."
          ),
        event_on: Date.add(@today, -14),
        importance: 5,
        inserted_at: DateTime.add(@now, -14 * 86_400, :second),
        citations: build_citations(mode, uuid(501), src1)
      },
      %Node{
        id: uuid(502),
        chain_id: chain_id,
        kind: :point,
        title:
          if(worst?,
            do: "Benachrichtigungseinstellungen - Đặng Thị Ngọc Hân & نور الهدى عبد الرحمن",
            else: "Hyperscaler capex guidance raised 22% YoY"
          ),
        comment:
          if(worst?,
            do: "<script>alert(1)</script> &amp; **bold**",
            else: "Cloud providers guided higher GPU spend."
          ),
        event_on: Date.add(@today, -6),
        importance: 4,
        inserted_at: DateTime.add(@now, -6 * 86_400, :second),
        citations: build_citations(:demo, uuid(502), src2)
      },
      series_node(worst?, chain_id, market)
    ]

    if worst?, do: base ++ [child_chain_node(chain_id)], else: base
  end

  defp series_node(worst?, chain_id, market) do
    %Node{
      id: uuid(503),
      chain_id: chain_id,
      kind: :series,
      title:
        if(worst?,
          do: "Hyperliquid BTC-USD Perp Tracker (USD price formatted via ChainParts)",
          else: "ETH ETF Q1 Odds"
        ),
      comment: nil,
      event_on: Date.add(@today, -2),
      importance: 5,
      rise: :supports,
      market: market,
      market_id: market && market.id,
      reading: series_reading(market),
      inserted_at: DateTime.add(@now, -2 * 86_400, :second),
      citations: []
    }
  end

  defp series_reading(nil), do: nil

  defp series_reading(market) do
    %{
      side: :supports,
      strength: 4,
      latest_price: market.latest_price,
      latest_hour: @now,
      move: Decimal.new("12.4000"),
      start_price: Decimal.new("82000.0000"),
      start_hour: DateTime.add(@now, -14 * 86_400, :second)
    }
  end

  defp child_chain_node(chain_id) do
    %Node{
      id: uuid(504),
      chain_id: chain_id,
      kind: :chain,
      title: nil,
      comment: nil,
      event_on: @today,
      importance: 2,
      referenced_chain_id: uuid(101),
      referenced_revision: 12,
      referenced_chain: %Chain{id: uuid(101), title: @long_title_200, claim: @long_claim_300},
      inserted_at: @now,
      citations: []
    }
  end

  defp build_citations(_mode, _node_id, nil), do: []

  defp build_citations(:worst, node_id, src) do
    for i <- 1..5 do
      %Citation{
        id: uuid(610 + i),
        node_id: node_id,
        source_id: src.id,
        source: src,
        first_hand: rem(i, 2) == 1,
        quote:
          "Citation ##{i}: bartholomew.fitzgerald@northwind-industries-holdings.example.com - <script>alert(1)</script> &amp; **bold**",
        quote_status: Enum.at([:found, :not_found, :unchecked], rem(i, 3))
      }
    end
  end

  defp build_citations(_mode, node_id, src) do
    [
      %Citation{
        id: uuid(610),
        node_id: node_id,
        source_id: src.id,
        source: src,
        first_hand: true,
        quote: "Verified earnings excerpt.",
        quote_status: :found
      }
    ]
  end

  defp build_chain_links(chain_id, [n1, n2 | rest]) do
    l1 = %Link{
      id: uuid(701),
      chain_id: chain_id,
      from_node_id: n1.id,
      to_node_id: n2.id,
      relation: :led_to,
      inserted_at: @now
    }

    case rest do
      [n3 | _] ->
        [
          l1,
          %Link{
            id: uuid(702),
            chain_id: chain_id,
            from_node_id: n2.id,
            to_node_id: n3.id,
            relation: :supports,
            inserted_at: @now
          }
        ]

      [] ->
        [l1]
    end
  end

  defp build_chain_links(_chain_id, _nodes), do: []

  defp sample_attachments(:empty, _target, _chains), do: []

  defp sample_attachments(mode, target, chains) do
    other = Enum.at(chains, 1) || target
    stances = if mode == :one, do: [:supports], else: [:supports, :disputes, :none]

    Enum.with_index(stances, 1)
    |> Enum.map(fn {stance, i} ->
      %Attachment{
        id: uuid(800 + i),
        attached_chain_id: other.id,
        target_chain_id: target.id,
        attached_chain: other,
        target_chain: target,
        stance: stance,
        claim_revision: target.revision || 1,
        hidden: false,
        earlier_claim: false,
        counted: stance != :none,
        inserted_at: @now
      }
    end)
  end

  defp sample_library(mode) do
    base = NodeLibrary.list_for_actor(nil)

    if mode == :worst do
      archived = [
        %{
          id: uuid(850),
          title: @long_source_300,
          category: "enterprise-semiconductor-supply-chains",
          kind: :evidence,
          source: :archived,
          badge: "ARCHIVED",
          source_chain_title: @long_title_200,
          archived: true
        }
      ]

      %{base | archived: archived, all: archived ++ base.all}
    else
      base
    end
  end

  defp sample_lookup_cards(:empty), do: []

  defp sample_lookup_cards(:worst) do
    [
      %{
        id: "card-1",
        kind: :stream,
        words: "semiconductors",
        sending?: false,
        back: false,
        item: %{
          outcome:
            "Yes - Long BTC-USD & Benachrichtigungseinstellungen exceeding 1,284,000 HBM4 wafers before Q4 2027",
          name: @long_source_300,
          url: @long_url
        }
      },
      %{
        id: "card-2",
        kind: :event,
        words: "semiconductors",
        sending?: false,
        back: false,
        item: %{
          on: @today,
          title: @long_source_300,
          publisher: "bartholomew.fitzgerald@northwind-industries-holdings.example.com",
          url: @long_url
        }
      }
    ]
  end

  defp sample_lookup_cards(_mode) do
    [
      %{
        id: "card-1",
        kind: :event,
        words: "eth",
        sending?: false,
        back: false,
        item: %{
          on: @today,
          title: "Spot ETH ETF inflows hit 5-day streak",
          publisher: "Farside",
          url: "https://example.com/etf"
        }
      }
    ]
  end

  defp sample_keeps(:empty, _chains), do: []

  defp sample_keeps(mode, chains) do
    chain = List.first(chains)
    sources = sample_sources(if(mode == :huge, do: :worst, else: mode))
    agents = sample_paired_agents(mode)
    agent = List.first(agents)

    Enum.with_index(sources, 1)
    |> Enum.map(fn {src, i} ->
      %Keep{
        id: uuid(900 + i),
        source_id: src.id,
        source: src,
        chain_id: chain && chain.id,
        chain: chain,
        node_id:
          if(rem(i, 2) == 0 and chain,
            do: chain.nodes |> List.first() |> then(&(&1 && &1.id)),
            else: nil
          ),
        reason:
          if(mode == :worst,
            do:
              "Agent rationale ##{i}: bartholomew.fitzgerald@northwind-industries-holdings.example.com flagged Benachrichtigungseinstellungen - <script>alert(1)</script>",
            else: "Direct evidence for the active thesis."
          ),
        state: Enum.at([:kept, :approved, :removed], rem(i - 1, 3)),
        bearing: Enum.at([:supports, :contradicts, :neither], rem(i - 1, 3)),
        placement: Enum.at([:waiting, :on, :removed], rem(i - 1, 3)),
        kept_by_agent:
          agent && %Agent{id: agent.id, name: agent.name, wallet_address: agent.wallet},
        inserted_at: DateTime.add(@now, -i * 1800, :second)
      }
    end)
  end

  defp sample_takes(:empty), do: []
  defp sample_takes(:one), do: [build_take(:one, 1)]
  defp sample_takes(:demo), do: for(i <- 1..4, do: build_take(:demo, i))
  defp sample_takes(:worst), do: for(i <- 1..6, do: build_take(:worst, i))
  defp sample_takes(:huge), do: for(i <- 1..1000, do: build_take(:worst, i))

  defp build_empty_take do
    %Take{
      id: uuid(1099),
      title: "Draft Take",
      description: "Minimal draft take with no portfolio, no evidence, and no strategies yet.",
      status: :draft,
      category: "crypto",
      author_display_name: nil,
      version: 1,
      human_account_id: 101,
      portfolios: [],
      strategies: [],
      evidence: [],
      aggregates: %{paper_count: 0, evidence_count: 0},
      inserted_at: @now
    }
  end

  defp build_take(mode, idx) do
    id = uuid(1100 + idx)
    portfolio = build_portfolio(mode, id, idx)
    evidence = build_evidence(mode, id)
    meta = take_meta(mode, idx)

    %Take{
      id: id,
      title: take_title(mode, idx),
      description: meta.description,
      status: meta.status,
      category: meta.category,
      author_display_name: meta.author,
      forecast_value: meta.forecast_value,
      forecast_date: meta.forecast_date,
      forecast_confidence: meta.confidence,
      version: 1,
      human_account_id: 101,
      parent_take_id: if(idx == 1, do: uuid(1102), else: nil),
      portfolios: List.wrap(portfolio),
      strategies: build_strategies(mode, id),
      evidence: evidence,
      aggregates: %{paper_count: meta.paper_count, evidence_count: length(evidence)},
      inserted_at: DateTime.add(@now, -idx * 3600, :second)
    }
  end

  defp take_title(:worst, idx) do
    case rem(idx, 5) do
      1 ->
        String.slice(
          "Aleksandra Wiśniewska-Kowalczyk: CoWoS-L & HBM4 packaging deficit drives NVDAc-USD outperformance through Q4 2027 (Benachrichtigungseinstellungen v12 final)",
          0,
          160
        )

      2 ->
        "<script>alert(1)</script> &amp; **bold** - bartholomew.fitzgerald@northwind-industries-holdings.example.com"

      3 ->
        "Đặng Thị Ngọc Hân · 王秀英 · نور الهدى عبد الرحمن"

      4 ->
        "Jo"

      0 ->
        "🦊 Fox & 👩🏽‍💻 Priya - Take ##{idx}"
    end
  end

  defp take_title(:one, _idx), do: "Single Published Take"
  defp take_title(_mode, idx), do: "ETH L2 blob fees lift validator revenue ##{idx}"

  defp take_meta(:worst, idx) do
    %{
      description: @long_desc_multi,
      status: if(idx == 2, do: :draft, else: :published),
      category:
        Enum.at(
          [
            "enterprise-semiconductor-supply-chains",
            "crypto",
            "Crypto",
            "Benachrichtigungseinstellungen"
          ],
          rem(idx - 1, 4)
        ),
      author: if(idx == 5, do: nil, else: Enum.at(@names, rem(idx - 1, length(@names)))),
      forecast_value: "NVDAc-USD > $220.000000001 & ETH/BTC >= 0.065",
      forecast_date: ~D[2027-12-31],
      confidence: 100,
      paper_count: 1_284
    }
  end

  defp take_meta(mode, _idx) do
    %{
      description:
        "When blob utilization holds above target for three epochs, ETH burn accelerates.",
      status: :published,
      category: "crypto",
      author: if(mode == :one, do: "J", else: "Jane Doe"),
      forecast_value: "ETH > $4,200",
      forecast_date: ~D[2026-06-30],
      confidence: 74,
      paper_count: 1
    }
  end

  defp build_portfolio(:worst, _take_id, 5), do: nil

  defp build_portfolio(mode, take_id, idx) do
    {ret, dd} =
      case {mode, rem(idx, 4)} do
        {:worst, 1} -> {Decimal.new("12345678.900000001"), Decimal.new("42.500000001")}
        {:worst, 2} -> {Decimal.new("-42.5"), Decimal.new("88.12345")}
        {:worst, 3} -> {Decimal.new("0.30000000000000004"), Decimal.new("0")}
        {:worst, 0} -> {Decimal.new("142"), Decimal.new("-3")}
        {:one, _} -> {Decimal.new("1.0"), Decimal.new("1.0")}
        _ -> {Decimal.new("#{12 + idx}.4"), Decimal.new("4.2")}
      end

    vals =
      for d <- 1..14 do
        %{
          "date" => Date.to_iso8601(Date.add(@today, -(15 - d))),
          "equity_usd" => Float.round(10_000.0 + d * 240.0 + :math.sin(d) * 320.0, 2)
        }
      end

    %Portfolio{
      id: uuid(1200 + idx),
      take_id: take_id,
      mode: :paper,
      starting_cash_usd: Decimal.new("10000"),
      cash_usd: Decimal.new("2500"),
      equity_usd: Decimal.new("12345678.90"),
      total_return_pct: ret,
      max_drawdown_pct: dd,
      benchmark_return_pct: Decimal.new("8.4"),
      valuations: vals,
      last_execution_id: "exec-#{idx}"
    }
  end

  defp build_strategies(:empty, _take_id), do: []

  defp build_strategies(:one, take_id),
    do: [
      %Strategy{
        id: uuid(1300),
        take_id: take_id,
        name: "Buy & Hold ETH",
        strategy_type: :buy_and_hold,
        universe: ["ETH-USD"],
        params: %{},
        rebalance: %{cadence: "weekly"},
        risk_limits: %{},
        fees: Decimal.new("0.001"),
        slippage: Decimal.new("0.0005")
      }
    ]

  defp build_strategies(:worst, take_id) do
    [
      %Strategy{
        id: uuid(1301),
        take_id: take_id,
        name:
          "Benachrichtigungseinstellungen Multi-Asset Momentum & Volatility Target Sleeve (Aleksandra Wiśniewska-Kowalczyk)",
        strategy_type: :momentum,
        universe: [
          "NVDAc-USD",
          "TSM-USD",
          "ETH-USD",
          "BTC-USD",
          "HYPE-USD",
          "VERY-LONG-ONCHAIN-TOKEN-SYMBOL-USD"
        ],
        params: %{
          "lookback_days" => 21,
          "note" => String.duplicate("strategy-param-payload ", 30)
        },
        rebalance: %{"cadence" => "weekly"},
        risk_limits: %{"max_drawdown" => 0.25},
        fees: Decimal.new("0.001"),
        slippage: Decimal.new("0.0005")
      },
      %Strategy{
        id: uuid(1302),
        take_id: take_id,
        name: "Volatility Target Hedge",
        strategy_type: :volatility_target,
        universe: ["BTC-USD"],
        params: %{},
        rebalance: %{"cadence" => "daily"},
        risk_limits: %{},
        fees: Decimal.new("0.001"),
        slippage: Decimal.new("0.0005")
      }
    ]
  end

  defp build_strategies(_mode, take_id) do
    [
      %Strategy{
        id: uuid(1301),
        take_id: take_id,
        name: "ETH Momentum 14d",
        strategy_type: :momentum,
        universe: ["ETH-USD", "BTC-USD"],
        params: %{"window" => 14},
        rebalance: %{"cadence" => "weekly"},
        risk_limits: %{},
        fees: Decimal.new("0.001"),
        slippage: Decimal.new("0.0005")
      }
    ]
  end

  defp build_evidence(:empty, _take_id), do: []

  defp build_evidence(:one, take_id),
    do: [
      %Evidence{
        id: uuid(1400),
        take_id: take_id,
        kind: :link,
        content: "Single evidence note.",
        url: "https://example.com/filing-1"
      }
    ]

  defp build_evidence(:worst, take_id) do
    [
      %Evidence{
        id: uuid(1401),
        take_id: take_id,
        kind: :link,
        content: @long_desc_multi,
        url: @long_url
      },
      %Evidence{
        id: uuid(1402),
        take_id: take_id,
        kind: :market_data,
        content: "Line 1\nLine 2: <script>alert(1)</script> &amp; **bold**",
        url: nil
      }
    ]
  end

  defp build_evidence(_mode, take_id) do
    [
      %Evidence{
        id: uuid(1401),
        take_id: take_id,
        kind: :link,
        content: "Blob fee telemetry confirms 3 epochs above target.",
        url: "https://example.com/blobs"
      }
    ]
  end

  defp sample_receipts(_mode, nil), do: []
  defp sample_receipts(:empty, _p), do: []

  defp sample_receipts(mode, portfolio) do
    count = mode_count(mode, %{one: 1, huge: 500, worst: 8, default: 3})
    worst? = mode == :worst

    for i <- 1..count do
      %TradeReceipt{
        id: uuid(1500 + i),
        portfolio_id: portfolio.id,
        execution_id: portfolio.last_execution_id,
        action: if(rem(i, 2) == 1, do: :buy, else: :sell),
        asset: if(worst? and i == 1, do: "SUPER-LONG-ONCHAIN-ASSET-PAIR", else: "BTC-USD"),
        quantity: if(worst?, do: Decimal.new("0.00012345"), else: Decimal.new("0.25")),
        price: if(worst?, do: Decimal.new("95432.1000"), else: Decimal.new("94200.00")),
        fee: Decimal.new("1.2500"),
        slippage_bps: Decimal.new("5.00"),
        executed_at: DateTime.add(@now, -i * 86_400, :second)
      }
    end
  end

  defp sample_buzz_posts(:empty, _takes, _chains), do: []

  defp sample_buzz_posts(mode, takes, chains) do
    take = List.first(takes)
    chain = List.first(chains)
    count = mode_count(mode, %{one: 1, worst: 6, huge: 200, default: 3})
    ref_takes = Enum.take(takes, 3) |> Enum.map(& &1.id)
    ref_chains = Enum.take(chains, 3) |> Enum.map(& &1.id)

    roots = for i <- 1..count, do: build_buzz_root(mode, i, take, ref_takes, ref_chains)
    append_nested_replies(mode, roots, take, chain)
  end

  defp build_buzz_root(mode, i, take, ref_takes, ref_chains) do
    worst_first? = mode == :worst and i == 1

    %BuzzPost{
      id: uuid(1600 + i),
      kind:
        Enum.at([:critique, :strategy_run, :publish, :comment, :fork, :evidence], rem(i - 1, 6)),
      subject:
        if(worst_first?,
          do: String.slice("Benachrichtigungseinstellungen - " <> @long_title_200, 0, 160),
          else: "Thread ##{i}: CoWoS supply vs HBM4 pricing"
        ),
      content:
        if(worst_first?,
          do: "Tagging @thisisaverylongusernamethatisallowed and @a.\n\n" <> @long_desc_multi,
          else: "Checking @foundry-grid thesis against Q4 packaging guidance."
        ),
      author_display_name:
        if(mode == :worst, do: Enum.at(@names, rem(i - 1, length(@names))), else: "Jane Doe"),
      take_id: take && take.id,
      take: take,
      referenced_take_ids: ref_takes,
      referenced_chain_ids: ref_chains,
      parent_post_id: nil,
      inserted_at: DateTime.add(@now, -i * 3600, :second)
    }
  end

  defp append_nested_replies(:worst, [root | _] = roots, take, chain) do
    reply1 = %BuzzPost{
      id: uuid(1901),
      kind: :comment,
      content:
        "Depth-1 reply from Đặng Thị Ngọc Hân referencing bartholomew.fitzgerald@northwind-industries-holdings.example.com",
      author_display_name: "Đặng Thị Ngọc Hân",
      parent_post_id: root.id,
      take_id: take && take.id,
      referenced_take_ids: if(take, do: [take.id], else: []),
      referenced_chain_ids: if(chain, do: [chain.id], else: []),
      inserted_at: DateTime.add(@now, -1800, :second)
    }

    reply2 = %BuzzPost{
      id: uuid(1902),
      kind: :critique,
      content:
        "Depth-2 reply (to reply1) - tests whether BoardThreads.group/1 drops nested replies!",
      author_display_name: "🦊 Fox",
      parent_post_id: reply1.id,
      take_id: take && take.id,
      referenced_take_ids: [],
      referenced_chain_ids: [],
      inserted_at: DateTime.add(@now, -900, :second)
    }

    roots ++ [reply1, reply2]
  end

  defp append_nested_replies(_mode, roots, _take, _chain), do: roots

  defp daily_events(mode) do
    sources = sample_sources(if(mode == :huge, do: :worst, else: mode))
    chains = sample_chains(if(mode == :huge, do: :worst, else: mode))
    markers = sample_live_markers(mode)

    Enum.with_index(sources, 1)
    |> Enum.map(fn {src, i} ->
      %{
        id: src.id,
        source: src,
        tickers: if(mode == :worst, do: ~w(BTC ETH HYPE NVDAc TSM), else: ~w(ETH BTC)),
        watchlist_matches:
          if(mode == :worst,
            do: ["BTC", "NVDAc", "BENACHRICHTIGUNGSEINSTELLUNGEN-WATCHLIST-SYMBOL-01"],
            else: if(i == 1, do: ["ETH"], else: [])
          ),
        market_mover?: rem(i, 2) == 1,
        price_markers: Enum.take(markers, 2),
        suggested_chain_id: chains |> List.first() |> then(&(&1 && &1.id)),
        rank_score: 92.5 - i * 4.0,
        timestamp_unix: DateTime.to_unix(src.inserted_at)
      }
    end)
  end

  defp sample_feed_entries(:empty, _chains, _takes, _sources), do: []

  defp sample_feed_entries(mode, chains, takes, sources) do
    chain = List.first(chains)
    take = List.first(takes)
    source = List.first(sources)

    entries =
      [
        chain &&
          %FeedEntry{
            id: uuid(2001),
            kind: :chain,
            summary: if(mode == :worst, do: @long_claim_300, else: "Published a new C&E Chain."),
            actor_id: 101,
            actor_person: chain.owner_person,
            chain_id: chain.id,
            chain: chain,
            source: source,
            inserted_at: @now
          },
        chain &&
          %FeedEntry{
            id: uuid(2002),
            kind: :move,
            summary:
              if(mode == :worst,
                do: "Added 1,284 citations & Benachrichtigungseinstellungen audit",
                else: "Added dated filing."
              ),
            before_supporting: 1,
            before_disputing: 0,
            after_supporting: if(mode == :worst, do: 1_284, else: 2),
            after_disputing: if(mode == :worst, do: 42, else: 1),
            actor_id: 101,
            actor_person: chain.owner_person,
            chain_id: chain.id,
            chain: chain,
            source: source,
            inserted_at: DateTime.add(@now, -1800, :second)
          },
        take &&
          %FeedEntry{
            id: uuid(2003),
            kind: :take,
            summary: nil,
            actor_id: 101,
            actor_person: %{
              name: take.author_display_name,
              ens_name: nil,
              wallet: @wallet_primary
            },
            take_id: take.id,
            take: take,
            source: nil,
            stream: nil,
            user_feed: nil,
            inserted_at: DateTime.add(@now, -3600, :second)
          }
      ]
      |> Enum.reject(&is_nil/1)

    if mode == :one, do: Enum.take(entries, 1), else: entries
  end

  defp sample_user_feeds(:empty), do: []

  defp sample_user_feeds(mode) do
    count = mode_count(mode, %{one: 1, worst: 4, huge: 150, default: 2})
    for i <- 1..count, do: build_user_feed(mode, i)
  end

  defp build_user_feed(mode, i) do
    worst? = mode == :worst
    failed? = rem(i, 3) == 0
    {inc, exc, hl} = feed_shaping_fixture(worst?)

    %UserFeed{
      id: uuid(2100 + i),
      name:
        if(worst?,
          do: "Benachrichtigungseinstellungen Private Institutional Feed ##{i} (Aleksandra)",
          else: "Private Macro Feed ##{i}"
        ),
      url:
        if(worst? and i == 1, do: @long_url, else: "https://example.com/private-feed-#{i}.xml"),
      kind: Enum.at([:feed, :github_releases, :web_page], rem(i - 1, 3)),
      category: if(worst?, do: "enterprise-semiconductor-supply-chains", else: "crypto"),
      state: Enum.at([:active, :paused, :failing], rem(i - 1, 3)),
      include_keywords: inc,
      exclude_keywords: exc,
      highlight_keywords: hl,
      pinned: i == 1,
      position: i,
      catalog_key: nil,
      item_count: if(worst?, do: 12_840, else: i),
      checked_at: DateTime.add(@now, -i * 600, :second),
      last_status: if(failed?, do: :failed, else: :ok),
      failure: if(failed?, do: :site_error, else: nil)
    }
  end

  defp feed_shaping_fixture(true),
    do: {"blackwell, cowos, hbm4, rate cut", "sponsored, podcast", "etf, exploit, fomc, fusaka"}

  defp feed_shaping_fixture(false), do: {"", "", "fomc"}

  defp sample_user_feed_items(:empty, _feeds), do: []

  defp sample_user_feed_items(mode, feeds) do
    feed = List.first(feeds)
    count = if mode == :one, do: 1, else: 4

    for i <- 1..count do
      %UserFeedItem{
        id: uuid(2200 + i),
        user_feed_id: feed && feed.id,
        user_feed: feed,
        title: if(mode == :worst, do: @long_source_300, else: "Private release note ##{i}"),
        url: if(mode == :worst, do: @long_url, else: "https://example.com/private-item-#{i}"),
        publisher:
          if(mode == :worst,
            do: "bartholomew.fitzgerald@northwind-industries-holdings.example.com",
            else: "Internal Desk"
          ),
        summary:
          if(mode == :worst,
            do: String.slice(@long_desc_multi, 0, 950),
            else: "Summary of private release ##{i}."
          ),
        published_at: DateTime.add(@now, -i * 3600, :second),
        inserted_at: DateTime.add(@now, -i * 3600, :second)
      }
    end
  end

  defp sample_watchlist(:empty), do: []

  defp sample_watchlist(mode) do
    count =
      case mode do
        :one -> 1
        :worst -> 5
        :huge -> 120
        _ -> 3
      end

    for i <- 1..count do
      %WatchlistItem{
        id: uuid(2300 + i),
        symbol:
          if(mode == :worst and i == 1,
            do: "BENACHRICHTIGUNGSEINSTELLUNGEN-SEMICONDUCTOR-HBM4-PERP-INDEX-2026-Q4",
            else: Enum.at(["BTC", "ETH", "HYPE", "NVDAc", "SOL"], rem(i - 1, 5))
          ),
        kind: Enum.at([:token, :perp, :polymarket, :keyword], rem(i - 1, 4)),
        source: Enum.at([:manual, :wallet_sync], rem(i, 2)),
        note: if(mode == :worst, do: "Tracking CoWoS-L & HBM4 squeeze", else: nil)
      }
    end
  end

  defp sample_alert_rules(:empty, _chains), do: []

  defp sample_alert_rules(mode, chains) do
    chain = List.first(chains)
    count = mode_count(mode, %{one: 1, worst: 4, huge: 80, default: 2})
    for i <- 1..count, do: build_alert_rule(mode, i, chain)
  end

  defp build_alert_rule(mode, i, chain) do
    worst? = mode == :worst
    worst_first? = worst? and i == 1

    %AlertRule{
      id: uuid(2400 + i),
      name:
        if(worst_first?,
          do:
            "Aleksandra Wiśniewska-Kowalczyk - Benachrichtigungseinstellungen BTC/HBM4 Threshold Breach Alert Rule ##{i}",
          else: "ETH below $3,000 alert ##{i}"
        ),
      kind:
        Enum.at([:price_below, :price_above, :chain_disputed, :watchlist_signal], rem(i - 1, 4)),
      venue: Enum.at([:hyperliquid, :polymarket, :chain, :lake], rem(i - 1, 4)),
      symbol: if(worst_first?, do: "BENACHRICHTIGUNGSEINSTELLUNGEN-PERP", else: "ETH"),
      chain_id: chain && chain.id,
      threshold: if(worst?, do: Decimal.new("999999999999.9999"), else: Decimal.new("3000.0000")),
      webhook_url: if(worst?, do: @long_url, else: nil),
      enabled: rem(i, 3) != 0,
      trigger_count: if(worst?, do: 1_284, else: 1),
      last_delivery_status: Enum.at([:in_app, :webhook_ok, :webhook_failed, nil], rem(i - 1, 4))
    }
  end

  defp sample_alert_deliveries(:empty), do: []

  defp sample_alert_deliveries(mode) do
    count = if mode == :one, do: 1, else: 4

    for i <- 1..count do
      %AlertDelivery{
        id: uuid(2500 + i),
        delivery_status: Enum.at([:in_app, :webhook_ok, :webhook_failed], rem(i - 1, 3)),
        headline:
          if(mode == :worst,
            do: "TRIGGERED [1,284]: #{@long_source_300}",
            else: "ETH crossed below $3,000"
          ),
        inserted_at: DateTime.add(@now, -i * 1200, :second)
      }
    end
  end

  defp sample_push_subs(:empty), do: []

  defp sample_push_subs(mode) do
    [
      %PushSubscription{
        id: uuid(2601),
        channel: :webhook,
        destination: @long_url,
        destination_masked:
          if(mode == :worst,
            do:
              "https://hooks.northwind-industries-holdings.example.com/chainagent/alerts/9f8e7d6c5b4a",
            else: "https://example.com/hook"
          ),
        cadence: :breaking,
        topics:
          if(mode == :worst,
            do: ~w(BTC ETH HYPE NVDAc Benachrichtigungseinstellungen Macro),
            else: ~w(BTC ETH)
          ),
        status: :pending,
        unsubscribe_token: "break-ui-unsub-token-001",
        sent_count: if(mode == :worst, do: 12_840, else: 1)
      }
    ]
  end

  defp sample_push_dispatches(:empty), do: []

  defp sample_push_dispatches(mode) do
    [
      %PushDispatch{
        id: uuid(2651),
        status: :sent,
        channel: :sms,
        headline:
          if(mode == :worst,
            do: String.slice(@long_source_300, 0, 240),
            else: "Breaking ETH ETF flow alert"
          ),
        message_body:
          if(mode == :worst,
            do: String.slice(@long_desc_multi, 0, 480),
            else: "Spot ETH ETF inflows turned positive."
          ),
        inserted_at: @now
      }
    ]
  end

  defp sample_paired_agents(:empty), do: []

  defp sample_paired_agents(mode) do
    count =
      case mode do
        :one -> 1
        :worst -> 4
        :huge -> 60
        _ -> 2
      end

    for i <- 1..count do
      %PairedAgent{
        id: uuid(2700 + i),
        name:
          if(mode == :worst,
            do:
              Enum.at(@names, rem(i - 1, length(@names))) <> " - Benachrichtigungseinstellungen",
            else: "Research Agent ##{i}"
          ),
        harness: Enum.at([:claude, :codex], rem(i - 1, 2)),
        wallet: @wallet_agent,
        paired_at: DateTime.add(@now, -i * 86_400, :second),
        last_contact_at: DateTime.add(@now, -i * 600, :second)
      }
    end
  end

  defp sample_heartbeats(:empty), do: []

  defp sample_heartbeats(mode) do
    count = if mode == :one, do: 1, else: 3
    for i <- 1..count, do: build_heartbeat(mode, i)
  end

  defp build_heartbeat(mode, i) do
    worst? = mode == :worst

    %AgentHeartbeat{
      id: uuid(2800 + i),
      client_name:
        if(worst?,
          do: "Benachrichtigungseinstellungen-Autonomous-Heartbeat-Daemon-Northwind-Desk-#{i}",
          else: "Claude Code Desk ##{i}"
        ),
      cadence_minutes: if(i == 1, do: 30, else: 120),
      check_in_count: mode_count(mode, %{one: 1, worst: 12_840, default: 14}),
      signals_seen: if(worst?, do: 1_000_000, else: 48),
      signals_routed: if(worst?, do: 1_284, else: 6),
      last_checked_at: DateTime.add(@now, -i * 900, :second),
      next_due_at: DateTime.add(@now, 1800 * i, :second)
    }
  end

  defp mode_count(mode, counts), do: Map.get(counts, mode, counts.default)

  defp chain_edit_forms(chain, selected_node) do
    %{
      details:
        Phoenix.Component.to_form(
          %{
            "title" => chain.title,
            "claim" => chain.claim,
            "description" => chain.description || "",
            "mode" => Atom.to_string(chain.mode)
          },
          as: :details
        ),
      market: Phoenix.Component.to_form(%{"market_id" => chain.market_id || ""}, as: :market),
      evidence:
        Phoenix.Component.to_form(
          %{
            "title" => "",
            "url" => "",
            "event_on" => "",
            "importance" => "3",
            "comment" => "",
            "quote" => "",
            "first_hand" => "false"
          },
          as: :evidence
        ),
      point:
        Phoenix.Component.to_form(
          %{"title" => "", "event_on" => "", "importance" => "3", "comment" => ""},
          as: :point
        ),
      series:
        Phoenix.Component.to_form(
          %{
            "market_id" => "",
            "title" => "",
            "event_on" => "",
            "rise" => "supports",
            "importance" => "3",
            "comment" => ""
          },
          as: :series
        ),
      reference: Phoenix.Component.to_form(%{"address" => ""}, as: :reference),
      link:
        Phoenix.Component.to_form(
          %{"from_node_id" => "", "relation" => "led_to", "to_node_id" => ""},
          as: :link
        ),
      node: chain_edit_node_form(selected_node),
      source:
        Phoenix.Component.to_form(
          %{"title" => "", "url" => "", "quote" => "", "first_hand" => "false"},
          as: :source
        )
    }
  end

  defp chain_edit_node_form(nil), do: nil

  defp chain_edit_node_form(node) do
    Phoenix.Component.to_form(
      %{
        "title" => node.title || "",
        "event_on" => if(node.event_on, do: Date.to_iso8601(node.event_on), else: ""),
        "importance" => to_string(node.importance || 3),
        "comment" => node.comment || "",
        "rise" => to_string(node.rise || :supports)
      },
      as: :node
    )
  end

  defp sample_linked_identities(:empty), do: []

  defp sample_linked_identities(:worst) do
    [
      %LinkedIdentity{
        id: uuid(2901),
        provider: :x,
        subject: "123456789",
        username: "thisisaverylongusernamethatisallowed_northwind_holdings",
        display_name: "Aleksandra Wiśniewska-Kowalczyk (Northwind Institutional Research)"
      },
      %LinkedIdentity{
        id: uuid(2902),
        provider: :github,
        subject: "987654321",
        username: "bartholomew-fitzgerald-northwind-industries-holdings",
        display_name: "Đặng Thị Ngọc Hân"
      },
      %LinkedIdentity{
        id: uuid(2903),
        provider: :farcaster,
        subject: "555",
        username: "a",
        display_name: "نور الهدى عبد الرحمن"
      }
    ]
  end

  defp sample_linked_identities(_mode) do
    [
      %LinkedIdentity{
        id: uuid(2901),
        provider: :x,
        subject: "1",
        username: "janedoe",
        display_name: "Jane Doe"
      }
    ]
  end

  defp home_chapters do
    [
      %{n: 1, title: "Start with a claim", body: "Write the thesis in plain English."},
      %{n: 2, title: "Attach dated evidence", body: "Every node carries a date and source."},
      %{n: 3, title: "Track market odds", body: "Pair Hyperliquid and Polymarket live moves."},
      %{
        n: 4,
        title: "Autotake",
        body: "Strategies read the thesis and act when conviction moves."
      }
    ]
  end

  defp sample_squares, do: Chainagent.PublicIdentity.squares(%{wallet_address: @wallet_primary})

  defp route_action("feed"), do: :feed
  defp route_action("yours"), do: :feed_yours
  defp route_action("lake"), do: :lake
  defp route_action("inventory"), do: :inventory
  defp route_action("my_chains"), do: :my_chains
  defp route_action("chain"), do: :chain
  defp route_action("chain_edit"), do: :edit_chain
  defp route_action("board"), do: :board
  defp route_action("take"), do: :take
  defp route_action("buzz"), do: :buzz
  defp route_action("market"), do: :market
  defp route_action("source"), do: :source
  defp route_action("account"), do: :account
  defp route_action(_), do: :app

  defp parse_atom(val, allowed, default) when is_binary(val) do
    Enum.find(allowed, default, &(Atom.to_string(&1) == val))
  end

  defp parse_atom(_val, _allowed, default), do: default

  defp ready(value),
    do: %Read{
      state: if(value in [nil, [], %{}], do: :empty, else: :ready),
      value: value,
      read_at: @now,
      generation: 1
    }

  defp uuid(n) do
    hex = n |> Integer.to_string(16) |> String.pad_leading(12, "0")
    "9f8e7d6c-5b4a-4c3d-8e2f-" <> hex
  end
end
