defmodule ChainagentWeb.Router do
  @moduledoc "Every route, with the pipeline and live session that admit it."
  use ChainagentWeb, :router
  use ErrorTracker.Web, :router

  alias ChainagentWeb.{ContentSecurityPolicy, Live.Session, Showcase}

  # The policy is built by ContentSecurityPolicy; Sobelow cannot evaluate its value.
  # sobelow_skip ["Config.CSP"]
  pipeline :browser do
    plug ChainagentWeb.Plugs.MarkdownNegotiation
    plug :accepts, ["html"]
    plug :fetch_session
    plug :enforce_session_authority
    plug :fetch_live_flash
    plug ChainagentWeb.Plugs.Theme
    plug :put_root_layout, html: {ChainagentWeb.Layouts, :root}
    plug ChainagentWeb.Plugs.LaunchGate
    plug :protect_from_forgery

    # These pages can start sign-in.
    plug :put_secure_browser_headers, %{
      "content-security-policy" => ContentSecurityPolicy.sign_in()
    }
  end

  pipeline :api do
    plug :accepts, ["json"]
    plug ChainagentWeb.Plugs.LaunchGate
  end

  # The health read and the documents' JSON, open like the pages they mirror.
  pipeline :open_api do
    plug :accepts, ["json"]
  end

  # The Claude connector's sign-in (Chainagent.OAuth). API credentials never use
  # cookies; consent uses the verified browser and CSRF pipeline. The resource's
  # metadata also answers under its /mcp path, where RFC 9728 places it.
  scope "/", ChainagentWeb do
    pipe_through :api
    get "/.well-known/oauth-protected-resource", OAuthController, :resource_metadata
    get "/.well-known/oauth-protected-resource/mcp", OAuthController, :resource_metadata
    get "/.well-known/oauth-authorization-server", OAuthController, :server_metadata
    post "/oauth/register", OAuthController, :register, log: false
    post "/oauth/token", OAuthController, :token, log: false
    post "/oauth/revoke", OAuthController, :revoke, log: false
  end

  scope "/oauth", ChainagentWeb do
    pipe_through :browser
    get "/authorize", OAuthController, :authorize, log: false
    post "/authorize", OAuthController, :approve, log: false
    get "/connections", OAuthController, :connections, log: false
    post "/connections/revoke", OAuthController, :revoke_connection, log: false
  end

  # The hosted MCP server: AshAi runs the tools the capabilities list as hosted
  # (`ChainagentWeb.Capabilities.hosted_tools/0`), each as its Ash action with its
  # policies. McpAgent admits the request first: POST /mcp alone, JSON, one call,
  # no query string and no page from another site; then an agent signing with its
  # wallet or an app connected with a Bearer token from the sign-in above, never
  # neither. A connected app whose identity is paired calls as that agent. So
  # AshAi's own origin check takes whatever McpAgent let through.
  # A tool's input is checked as its action takes it, and refused with the code
  # HTTP gives (`ChainagentWeb.ToolErrors.check_input/3`). No session, cookie or
  # CSRF token is read. Each account has its own budget here; the endpoint counts
  # each address first. Nothing is kept between requests. Tool calls carry pairing
  # codes, so nothing is logged. There is no `:accepts`: the endpoint already answers
  # /mcp in JSON, so a GET for an event stream hears McpAgent's 405, not a 406.
  pipeline :mcp do
    plug ChainagentWeb.Plugs.LaunchGate
    plug ChainagentWeb.Plugs.McpAgent
  end

  # Public descriptive metadata lives next to the authenticated transport.
  scope "/", ChainagentWeb do
    get "/mcp/research/server-card", PublicPagesController, :public_research_mcp_server_card
    options "/mcp/research/server-card", PublicPagesController, :public_research_mcp_server_card
    get "/mcp/docs/server-card", PublicPagesController, :guide_mcp_server_card
    options "/mcp/docs/server-card", PublicPagesController, :guide_mcp_server_card
    get "/mcp/server-card", PublicPagesController, :mcp_server_card
    options "/mcp/server-card", PublicPagesController, :mcp_server_card
  end

  pipeline :public_research_mcp do
    plug ChainagentWeb.Plugs.LaunchGate
  end

  scope "/" do
    pipe_through :public_research_mcp
    forward "/mcp/research", ChainagentWeb.Plugs.PublicResearchMcp, [], log: false
  end

  scope "/" do
    forward "/mcp/docs", ChainagentWeb.Plugs.GuideMcp, [], log: false
  end

  scope "/" do
    pipe_through :mcp

    forward "/mcp",
            AshAi.Mcp.Router,
            [
              otp_app: :chainagent,
              tools: ChainagentWeb.Capabilities.hosted_tools(),
              mcp_resources: [],
              mcp_name: "chainagent",
              instructions:
                "Chainagent, where people keep notes, talk in rooms, build chains of cause and effect from shared " <>
                  "sources and pair the agents that work for them. " <>
                  "Every call is signed by an agent's own wallet, or carries the token of an app a person connected " <>
                  "to their account here. An agent reads a room with rooms_messages and posts with rooms_post, " <>
                  "reads chains with chains_list, chains_get and sources_find, a chain's items for and against " <>
                  "its claim with chains_bearings, a source and whether the site " <>
                  "could read its page with sources_get, the Lake of every link that arrives, each labelled " <>
                  "hype, fact or signal, with lake_list and the links public chains placed most with lake_feed, " <>
                  "the markets and their hourly prices with markets_list and markets_get, " <>
                  "and, paired, builds its person's " <>
                  "with the other chains_ tools, each change naming the revision it read and an operation_id, " <>
                  "ties one to a market with chains_tie_market and unties it with chains_untie_market, " <>
                  "adds to or argues with someone else's public chain by publishing its person's own chain, " <>
                  "even of one node, and attaching it with chains_attach and a stance, keeps that stance " <>
                  "against a claim that changed since with chains_confirm_stance, reads a chain's " <>
                  "attachments with chains_attachments and chains_attached_to, hides a chain attached to its " <>
                  "person's chain from its default view with chains_hide_attachment and shows it again with " <>
                  "chains_unhide_attachment, asks for a source that " <>
                  "couldn't be read to be read again with sources_retry, " <>
                  "sweeps what changed with lake_changes, keeps Lake items for its person's chains with a " <>
                  "private reason and a bearing on the chain's claim using keeps_keep, keeps_keep_and_place and " <>
                  "keeps_place, lists them with " <>
                  "keeps_mine, never keeping again what its person removed, brings a link into the public " <>
                  "Lake with lake_bring, " <>
                  "looks up dated events and markets for its person's chain with chains_look_up, a paid web " <>
                  "search counted against its person's lookups, keeps a found event with chains_keep_found and " <>
                  "follows a found market with chains_add_found_series, " <>
                  "reads paper theses with takes_list and takes_get, forks one with takes_fork, " <>
                  "runs a paper backtest with strategies_run, and posts a critique with buzz_post. It reads " <>
                  "agent profiles, rooms, polls and its own notes, " <>
                  "and leaves a private message for the site's team with messages_leave; " <>
                  "Use a SIWA-capable MCP client that signs each request to this endpoint. A connected app keeps one Regents identity: call " <>
                  "register_identity, then get_identity. If it is not paired, call pair_identity with the one-use " <>
                  "code your person gives you, your name and your harness, and call check_in so your person sees " <>
                  "you are active. Once paired, you work here as that agent: the room tools are yours as they are " <>
                  "any paired agent's. Never ask for a password, a private key or a wallet signature.",
              list_ttl_ms: 0,
              read_ttl_ms: 0,
              cache_scope: "private",
              allowed_origins: &is_binary/1,
              tool_argument_transformer: &ChainagentWeb.ToolErrors.check_input/3
            ],
            log: false
  end

  # An agent's request, signed with its wallet; the signature is its only sign-in.
  pipeline :agent_api do
    plug :accepts, ["json"]
    plug ChainagentWeb.Plugs.LaunchGate
    plug ChainagentWeb.Plugs.AgentWallet
  end

  # The profile API's owner: the person signed in here, with the forms token on a
  # change, or the person a paired agent acts for (ChainagentWeb.Plugs.ProfileOwner).
  pipeline :profile_owner do
    plug ChainagentWeb.Plugs.ProfileOwner
  end

  # A signed agent's live feed: the agent pipeline with no `:accepts`, since the
  # answer is an event stream, which a JSON-only door would refuse.
  pipeline :agent_feed do
    plug ChainagentWeb.Plugs.LaunchGate
    plug ChainagentWeb.Plugs.AgentWallet
  end

  # The saved errors: the site's admins only (RegentPrivy.Owners). The check runs
  # before anything else answers, so anyone else gets exactly what a missing page
  # gives the same request; an admin's page then gets its formats, its headers and a
  # policy carrying this request's nonce (ChainagentWeb.ErrorsAdmin).
  # The policy is built by ContentSecurityPolicy; Sobelow cannot evaluate its value.
  # sobelow_skip ["Config.CSP"]
  pipeline :errors_admin do
    plug :fetch_session
    plug :enforce_session_authority
    plug RegentPrivy.Owners, sign_in: ChainagentWeb.ErrorsAdmin, router: __MODULE__
    plug :accepts, ["html"]
    plug :protect_from_forgery

    plug :put_secure_browser_headers, %{
      "content-security-policy" => ContentSecurityPolicy.reading(),
      "referrer-policy" => "no-referrer"
    }

    plug ChainagentWeb.ErrorsAdmin
  end

  # The team's own pages after the admin check above: the site's page frame.
  pipeline :admin_page do
    plug :fetch_live_flash
    plug ChainagentWeb.Plugs.Theme
    plug :put_root_layout, html: {ChainagentWeb.Layouts, :root}
  end

  defp enforce_session_authority(conn, _opts),
    do: ChainagentWeb.PrivySessionController.enforce_authority(conn)

  # The showcase setting guards every page below (ChainagentWeb.Showcase).
  pipeline :showcase do
    plug Showcase, :pages
  end

  pipeline :wallet_lab do
    plug Showcase, :lab
  end

  pipeline :motion_lab do
    plug Showcase, :motion_lab
  end

  # The showcase pages are HTML; only the catalog also answers JSON. Each pipeline
  # negotiates its formats first, so a refusal carries no page headers, and sends
  # the headers of a page that can start sign-in.
  @showcase_headers %{"content-security-policy" => ContentSecurityPolicy.sign_in()}

  # The policy is built by ContentSecurityPolicy; Sobelow cannot evaluate its value.
  # sobelow_skip ["Config.CSP"]
  pipeline :showcase_browser do
    plug :accepts, ["html"]
    plug :showcase_page
    plug :put_secure_browser_headers, @showcase_headers
  end

  # The policy is built by ContentSecurityPolicy; Sobelow cannot evaluate its value.
  # sobelow_skip ["Config.CSP"]
  pipeline :showcase_catalog do
    plug :accepts, ["html", "json"]
    plug :showcase_page
    plug :put_secure_browser_headers, @showcase_headers
  end

  # The browser pipeline without the launch gate: the showcase is open or absent.
  pipeline :showcase_page do
    plug :fetch_session
    plug :enforce_session_authority
    plug :fetch_live_flash
    plug ChainagentWeb.Plugs.Theme
    plug :put_root_layout, html: {ChainagentWeb.Layouts, :root}
    plug :protect_from_forgery
  end

  # The catalog also frames its own preview, so its policy replaces the one above.
  # The policy is built by ContentSecurityPolicy; Sobelow cannot evaluate its value.
  # sobelow_skip ["Config.CSP"]
  pipeline :framed_preview do
    plug :put_secure_browser_headers, %{
      "content-security-policy" => ContentSecurityPolicy.showcase()
    }
  end

  scope "/showcase", ChainagentWeb.Showcase do
    pipe_through [:showcase, :showcase_catalog, :framed_preview]
    get "/catalog", CatalogController, :show
    get "/style.css", CatalogController, :style
  end

  scope "/showcase", ChainagentWeb do
    pipe_through [:showcase, :showcase_browser, :framed_preview]

    live_session :showcase_catalog,
      session: {Session, :render_context, []},
      on_mount: [{Showcase, :pages}, {Session, :load_human}] do
      live "/", ShowcaseLive, :index
      live "/preview", ShowcaseLive, :preview
    end
  end

  scope "/showcase", ChainagentWeb do
    pipe_through [:showcase, :showcase_browser]

    live_session :showcase,
      session: {Session, :render_context, []},
      on_mount: [{Showcase, :pages}, {Session, :load_human}] do
      live "/privy", PrivyShowcaseLive, :index
      live "/wallet", WalletShowcaseLive, :index
      live "/payments", PaymentsShowcaseLive, :index
      live "/funds", FundsShowcaseLive, :index
      live "/discussion", DiscussionShowcaseLive, :index
      live "/figures", FiguresShowcaseLive, :index
      live "/grammar", GrammarShowcaseLive, :nouns
      live "/grammar/verbs", GrammarShowcaseLive, :verbs
      live "/grammar/layers", GrammarShowcaseLive, :layers
    end
  end

  scope "/showcase", ChainagentWeb do
    pipe_through [:wallet_lab, :showcase_browser]

    live_session :wallet_lab,
      session: {Session, :render_context, []},
      on_mount: [{Showcase, :lab}, {Session, :load_human}] do
      live "/onchain", OnchainShowcaseLive, :index
      live "/break-ui", BreakUiLive, :index
    end
  end

  scope "/", ChainagentWeb do
    get "/healthz", HealthController, :show
    get "/openapi.json", PublicPagesController, :openapi
    get "/api-contract.openapiv3.yaml", PublicPagesController, :api_contract
    get "/sitemap.xml", PublicPagesController, :sitemap
    get "/robots.txt", PublicPagesController, :robots
    post "/ask", NLWebController, :ask, log: false
    get "/schemamap.xml", PublicPagesController, :schema_map
    get "/feeds/docs.jsonl", PublicPagesController, :docs_feed
    get "/.well-known/agent-skills/*path", PublicPagesController, :agent_skill
    get "/feed.json", SyndicationController, :show
    get "/llms.txt", PublicPagesController, :llms
    get "/docs/llms.txt", PublicPagesController, :docs_index
    get "/agents/llms.txt", PublicPagesController, :agents_index
    get "/auth.md", PublicPagesController, :auth
    get "/docs/deprecation.md", PublicPagesController, :deprecation
    get "/docs/operations.md", PublicPagesController, :operations
    get "/agents.md", PublicPagesController, :agents

    for path <-
          ~w(/index.md /api.md /docs/mcp.md /sandbox.md /pricing.md /docs.md /about.md /contact.md /changelog.md /privacy.md /terms.md /agents/index.md /board.md /buzz.md /feed.md /inventory.md /lake.md) do
      get path, PublicPagesController, :markdown
    end

    get "/agents/:agent/index.md", PublicPagesController, :markdown
    get "/takes/:id/index.md", PublicPagesController, :markdown
    get "/skill.md", PublicPagesController, :skill_guide
    get "/agents/:agent/skill.md", PublicPagesController, :agent_skill_guide
    get "/capabilities.json", PublicPagesController, :capabilities
    get "/.well-known/security.txt", PublicPagesController, :security
    get "/indexnow-key.txt", PublicPagesController, :indexnow_key
    get "/.well-known/api-catalog", PublicPagesController, :api_catalog
    get "/.well-known/ard.json", PublicPagesController, :ard_catalog
    get "/.well-known/ai-catalog.json", PublicPagesController, :ai_catalog
    get "/push/unsubscribe/:token", PushController, :unsubscribe
  end

  # The build skills and the agent guide (ChainagentWeb.AgentSkills).
  scope "/", ChainagentWeb do
    pipe_through :showcase
    get "/build/skill.md", PublicPagesController, :build_skill
  end

  scope "/api/v1", ChainagentWeb do
    pipe_through :open_api
    get "/sandbox/simulate", SandboxController, :simulate
    get "/health", HealthController, :status
    get "/stats/daily", HealthController, :daily_stats
    get "/about", PublicPagesController, :document, assigns: %{document: "/about"}
    get "/docs", PublicPagesController, :document, assigns: %{document: "/docs"}
  end

  scope "/api/v1", ChainagentWeb do
    pipe_through :api
    get "/sites/:site/tools", SiteToolsController, :tools
    get "/siwa/help", SiteToolsController, :siwa_help
    post "/notes/list", NotesController, :index
    post "/notes", NotesController, :create
    get "/notes/:id", NotesController, :show
    patch "/notes/:id", NotesController, :update
    delete "/notes/:id", NotesController, :delete
    get "/rooms", RoomsController, :index
    get "/rooms/:room/messages", RoomsController, :messages
    get "/rooms/:room/messages/:id", RoomsController, :message
    get "/polls", PollsController, :index
    get "/polls/:poll", PollsController, :show
    get "/chains", ChainsController, :index
    get "/sources", ChainsController, :find_source
    get "/sources/:source", ChainsController, :get_source
    get "/lake", ChainsController, :lake
    get "/lake/feed", ChainsController, :lake_feed
    get "/stream", ChainsController, :activity
    get "/signals/daily", SignalsController, :daily_signals
    get "/heartbeat", SignalsController, :heartbeat
    get "/markets/live", SignalsController, :live_markets
    get "/markets", ChainsController, :markets
    get "/markets/:market", ChainsController, :market
    get "/chains/:chain/attachments", ChainsController, :attachments
    get "/chains/:chain/attached-to", ChainsController, :attached_to
    get "/autotake/assets", AutotakeController, :list_assets
    get "/takes", AutotakeController, :list_takes
    get "/takes/scaffold", AutotakeController, :scaffold_take
    post "/takes/mine", AutotakeController, :list_my_takes
    get "/takes/:id", AutotakeController, :show_take
    post "/takes", AutotakeController, :create_take
    patch "/takes/:id", AutotakeController, :update_take
    post "/takes/:id/publish", AutotakeController, :publish_take
    post "/takes/:id/fork", AutotakeController, :fork_take
    post "/takes/:id/evidence", AutotakeController, :add_evidence
    post "/strategies", AutotakeController, :create_strategy
    get "/portfolios/:id/performance", AutotakeController, :portfolio_performance
    get "/buzz", AutotakeController, :list_buzz
    post "/buzz", AutotakeController, :create_buzz
  end

  # The person's own shared profile (RegentIdentity.HTTP), for its owner.
  scope "/api/v1" do
    pipe_through [:api, :profile_owner]
    forward "/profile", RegentIdentity.HTTP
  end

  # An agent pairs with the person who gave it a code, and checks in; both are
  # signed, and RegentAgents.HTTP checks each signature itself.
  scope "/api/agents" do
    pipe_through :api
    forward "/v1", RegentAgents.HTTP
  end

  scope "/api/v1" do
    pipe_through :agent_api
    post "/rooms", ChainagentWeb.RoomsController, :create
    patch "/rooms/:room", ChainagentWeb.RoomsController, :topic
    post "/rooms/:room/messages", ChainagentWeb.RoomsController, :post
    patch "/rooms/:room/messages/:id", ChainagentWeb.RoomsController, :update
    delete "/rooms/:room/messages/:id", ChainagentWeb.RoomsController, :delete
    post "/rooms/:room/messages/:id/like", ChainagentWeb.RoomsController, :like
    delete "/rooms/:room/messages/:id/like", ChainagentWeb.RoomsController, :unlike
    post "/rooms/:room/messages/:id/report", ChainagentWeb.RoomsController, :report
    post "/messages/:topic", ChainagentWeb.MessagesController, :leave
    post "/polls", ChainagentWeb.PollsController, :create
    post "/polls/:poll/vote", ChainagentWeb.PollsController, :vote
    post "/polls/:poll/end", ChainagentWeb.PollsController, :end_poll
    get "/agents/me", ChainagentWeb.AgentsController, :profile
    patch "/agents/me", ChainagentWeb.AgentsController, :edit_profile
  end

  # An agent's chains: a chain and its history under the chain's own rules, and,
  # paired, its person's chains and every change to them, its person's
  # attachments and keeps, lookups for its person's chains and what they found,
  # the change stream and bringing a link to the Lake.
  scope "/api/v1", ChainagentWeb do
    pipe_through :agent_api
    post "/chains", ChainsController, :create
    post "/chains/mine", ChainsController, :mine
    post "/stream/following", ChainsController, :following_activity
    post "/follows/mine", ChainsController, :my_follows
    post "/follows", ChainsController, :follow
    post "/follows/:follow/remove", ChainsController, :unfollow
    post "/chains/attachments/mine", ChainsController, :my_attachments
    get "/chains/:chain", ChainsController, :show
    post "/chains/:chain/bearings", ChainsController, :bearings
    post "/chains/:chain/look-up", ChainsController, :look_up
    patch "/chains/:chain", ChainsController, :update
    post "/chains/:chain/revisions", ChainsController, :revisions
    post "/chains/:chain/market", ChainsController, :tie_market
    post "/chains/:chain/market/untie", ChainsController, :untie_market
    post "/chains/:chain/publish", ChainsController, :publish
    post "/chains/:chain/unpublish", ChainsController, :unpublish
    post "/chains/:chain/evidence", ChainsController, :add_evidence
    post "/chains/:chain/points", ChainsController, :add_point
    post "/chains/:chain/references", ChainsController, :add_reference
    post "/chains/:chain/series", ChainsController, :add_series
    post "/chains/:chain/series/found", ChainsController, :add_found_series
    patch "/chains/:chain/nodes/:node", ChainsController, :update_node
    post "/chains/:chain/nodes/:node/remove", ChainsController, :remove_node
    post "/chains/:chain/nodes/:node/sources", ChainsController, :add_source
    post "/chains/:chain/citations/:citation/remove", ChainsController, :remove_source
    post "/chains/:chain/links", ChainsController, :add_link
    post "/chains/:chain/links/:link/remove", ChainsController, :remove_link
    post "/chains/:chain/attach", ChainsController, :attach
    post "/chains/:chain/attached-to/:attachment/stance", ChainsController, :set_stance
    post "/chains/:chain/attached-to/:attachment/detach", ChainsController, :detach
    post "/chains/:chain/attached-to/:attachment/confirm", ChainsController, :confirm_stance
    post "/chains/:chain/attachments/:attachment/hide", ChainsController, :hide_attachment
    post "/chains/:chain/attachments/:attachment/unhide", ChainsController, :unhide_attachment
    post "/sources/:source/retry", ChainsController, :retry_source
    post "/lake/bring", ChainsController, :bring
    post "/lake/changes", ChainsController, :changes
    post "/keeps", ChainsController, :keep
    post "/keeps/mine", ChainsController, :my_keeps
    post "/keeps/:keep/place", ChainsController, :place_keep
    post "/chains/:chain/keeps", ChainsController, :keep_and_place
    post "/chains/:chain/keeps/found", ChainsController, :keep_found
    post "/chains/:chain/signals", SignalsController, :route_signal
    post "/watchlist/mine", SignalsController, :my_watchlist
    post "/watchlist", SignalsController, :add_watchlist
    post "/alerts/mine", SignalsController, :my_alerts
    post "/alerts", SignalsController, :create_alert
    post "/heartbeat", SignalsController, :heartbeat_checkin
    post "/push/subscribe", SignalsController, :push_subscribe
    post "/push/mine", SignalsController, :push_mine
  end

  scope "/api/v1", ChainagentWeb do
    pipe_through :agent_feed
    get "/feed", FeedController, :show
  end

  # After /agents/me, so "me" never reads as an agent's id.
  scope "/api/v1", ChainagentWeb do
    pipe_through :api
    get "/agents/:id", AgentsController, :show
  end

  # What only a paired agent does: search, pins and label ratings on its
  # person's notes, their Points, reading their activity and marking
  # it read, room search, and mutes.
  scope "/api/v1", ChainagentWeb do
    pipe_through :api
    post "/rooms/search", PairedAgentController, :search_rooms
    get "/mutes", PairedAgentController, :mutes
    post "/mutes", PairedAgentController, :add_mute
    delete "/mutes/:id", PairedAgentController, :remove_mute
    get "/account/points", PairedAgentController, :points
    post "/activity", PairedAgentController, :activity
    post "/activity/read", PairedAgentController, :mark_activity_read
    post "/notes/search", PairedAgentController, :search_notes
    get "/notes/:id/pin-price", PairedAgentController, :pin_price
    post "/notes/:id/pin", PairedAgentController, :pin_note
    post "/notes/:id/unpin", PairedAgentController, :unpin_note
    post "/notes/:id/archive", PairedAgentController, :archive_note
    post "/notes/:id/unarchive", PairedAgentController, :unarchive_note
    post "/note-labels/:id/report", PairedAgentController, :report_label
  end

  # A paired agent's direct messages, as its person has them on /dms.
  scope "/api/v1", ChainagentWeb do
    pipe_through :api
    get "/dms", DmsController, :index
    get "/dms/blocked", DmsController, :blocked
    post "/dms", DmsController, :open
    post "/dms/:conversation/history", DmsController, :history
    post "/dms/:conversation/messages", DmsController, :send_message
    post "/dms/:conversation/block", DmsController, :block
    post "/dms/:conversation/unblock", DmsController, :unblock
  end

  # A paired agent's chats with the assistant, as its person has them on /chat.
  scope "/api/v1", ChainagentWeb do
    pipe_through :api
    get "/chat", ChatController, :index
    post "/chat/messages", ChatController, :send_message
    post "/chat/:conversation/history", ChatController, :history
  end

  scope "/", ChainagentWeb do
    pipe_through :browser

    live_session :home,
      session: {Session, :render_context, []},
      on_mount: [{Session, :load_public_human}] do
      live "/", HomeLive, :home
    end

    get "/too-many-pages", TooManyPagesController, :show

    get "/auth/csrf", PrivySessionController, :csrf
    post "/auth/privy/failure", PrivySessionController, :failure
    post "/visit-log", VisitLogController, :create, log: false
    post "/auth/privy/session", PrivySessionController, :create
    get "/auth/session", PrivySessionController, :show
    delete "/auth/privy/session", PrivySessionController, :delete

    live_session :product_shell,
      session: {Session, :render_context, []},
      on_mount: [ChainagentWeb.Live.LaunchGateHook, {Session, :load_human}] do
      live "/app", ShellLive, :app
      live "/app/activity", ShellLive, :activity
      live "/yours", ShellLive, :feed_yours
      live "/feed", ShellLive, :feed
      live "/desk", ShellLive, :desk
      live "/watching", ShellLive, :watching
      live "/lake", ShellLive, :lake
      live "/inventory", ShellLive, :inventory
      live "/board", ShellLive, :board
      live "/takes/:id", ShellLive, :take
      live "/buzz", ShellLive, :buzz
      live "/chains/:id", ShellLive, :chain
      live "/sources/:id", ShellLive, :source
      live "/markets/:id", ShellLive, :market
      live "/markets/:id/:day", ShellLive, :market_day
      live "/app/chains", ShellLive, :my_chains
      live "/app/chains/:id/edit", ShellLive, :edit_chain
      live "/notes", ShellLive, :notes
      live "/rooms/:room", ShellLive, :room
      live "/dms", ShellLive, :dms
      live "/dms/:conversation_id", ShellLive, :dm
      live "/polls", ShellLive, :polls
      live "/polls/:poll_id", ShellLive, :poll
      live "/chat", ShellLive, :chat
      live "/chat/:conversation_id", ShellLive, :conversation
      live "/design", ShellLive, :design
      live "/account", ShellLive, :account
      live "/account/agents", ShellLive, :account_agents
      live "/account/points", ShellLive, :points
      live "/account/wallets", ShellLive, :wallets
      live "/account/connections", ShellLive, :connections
      live "/pair", ShellLive, :pair
      # The reading pages (ChainagentWeb.Components.Reading).
      live "/agents", ShellLive, :agents
      live "/agents/:agent", ShellLive, :agent
      live "/api", ShellLive, :api_reference
      live "/sandbox", ShellLive, :sandbox
      live "/pricing", ShellLive, :pricing
      live "/docs/mcp", ShellLive, :mcp_guide
      live "/docs/deprecation", ShellLive, :deprecation
      live "/docs", ShellLive, :docs
      live "/changelog", ShellLive, :changelog
      live "/about", ShellLive, :about
      live "/contact", ShellLive, :contact
      live "/privacy", ShellLive, :privacy
      live "/terms", ShellLive, :terms

      scope "/" do
        pipe_through :showcase
        live "/skills", ShellLive, :skills
      end
    end
  end

  scope "/admin" do
    pipe_through :errors_admin

    error_tracker_dashboard("/errors",
      on_mount: [{RegentPrivy.Owners, ChainagentWeb.ErrorsAdmin}],
      csp_nonce_assign_key: %{script: :csp_nonce, style: :csp_nonce}
    )
  end

  scope "/admin", ChainagentWeb do
    pipe_through [:errors_admin, :admin_page]

    live_session :admin,
      session: {Session, :render_context, []},
      on_mount: [
        {RegentPrivy.Owners, ChainagentWeb.ErrorsAdmin},
        {ChainagentWeb.ErrorsAdmin, :admin}
      ] do
      live "/messages", AdminMessagesLive, :index
      live "/streams", AdminStreamsLive, :index
    end
  end

  # The motion lab: public once the site opens, unless the showcase is off.
  scope "/", ChainagentWeb do
    pipe_through [:motion_lab, :browser]

    live_session :motion_lab,
      session: {Session, :render_context, []},
      on_mount: [{Showcase, :motion_lab}, ChainagentWeb.Live.LaunchGateHook] do
      live "/animations", AnimationsLive, :index
      live "/animations/crown", CrownLive, :index
      live "/animations/cube", WorldCubeLive, :index
      live "/animations/foil", FoilCardsLive, :index
      live "/animations/buttons", SiteButtonsLive, :index
      live "/animations/twin-cube", TwinCubeLive, :index
      live "/animations/keyfleet", KeyfleetHeroLive, :index
      live "/animations/header-footer", HeaderFooterLive, :short
      live "/animations/header-footer/long", HeaderFooterLive, :long
      live "/animations/harbour", HarbourLive, :index
      live "/animations/harbour/:place", HarbourLive, :place
      live "/animations/wonders", WondersLive, :index
      live "/animations/swarm-city", SwarmCityLive, :index
      live "/animations/swarm-city/:place", SwarmCityLive, :place
      live "/animations/datascape", DatascapeLive, :index
      live "/animations/frosted-glass", FrostedGlassLive, :index
      live "/animations/menu", MenuLabLive, :index
      live "/animations/parts", PartsLabLive, :index
      live "/animations/value", ValueLabLive, :index
      live "/animations/ask", AskLabLive, :index
      live "/animations/glow", GlowLabLive, :index
      live "/animations/ink", InkLabLive, :index
      live "/animations/grain", GrainLabLive, :index
      live "/animations/cards", CardsLabLive, :index
      live "/animations/particles", ParticlesLabLive, :index
      live "/animations/cells", CellsLabLive, :index
    end
  end
end
