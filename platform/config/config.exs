import Config

config :mdex_native, syntax_highlighter: :lumis

# Times are kept in UTC and shown in the reader's own zone
# (`ChainagentWeb.TimeZone`), from the zone data `tz` builds in.
config :elixir, :time_zone_database, Tz.TimeZoneDatabase

# The chat page's free stand-in model (`Chainagent.Chat.StandIn`).
config :req_llm, custom_providers: [Chainagent.Chat.StandIn]

config :regent_identity, repo: Chainagent.Repo, ash_domains: [RegentIdentity]

# The Privy accounts that run this site: they see the saved errors at
# /admin/errors and may remove an agent's picture (`RegentAgents.Checks.Admin`).
# Set at runtime (config/runtime.exs).
config :chainagent, :admins, []

# Ash 3.33 requires an explicit string length unit. Codepoints match how
# PostgreSQL counts `length()`, so `max_length` bounds stored size; graphemes
# (`:mixed`) do not, because one grapheme can carry unbounded combining marks
# (CVE-2026-82752).
config :ash, default_string_length_count: :codepoints

# The name this site goes by in the shared Regent libraries. A site copied
# from the template changes it here and nowhere else.
site = "chainagent"

config :chainagent,
  site: site,
  ash_domains: [
    Chainagent.Activity,
    Chainagent.Autotake,
    Chainagent.Chat,
    Chainagent.Accounts,
    Chainagent.Agents,
    Chainagent.Dms,
    Chainagent.Guides,
    Chainagent.Messages,
    Chainagent.Polls,
    Chainagent.Notes,
    Chainagent.Points,
    Chainagent.Research,
    Chainagent.Rooms
  ],
  ecto_repos: [Chainagent.Repo],
  generators: [timestamp_type: :utc_datetime]

config :chainagent, Chainagent.Repo,
  database: "chainagent_disabled",
  hostname: "127.0.0.1",
  port: 1,
  pool_size: 1,
  migration_default_prefix: "chainagent_app"

# Each paired agent's reading from the sign-in service, kept five minutes. Older
# readings leave with the generation the collector drops every ten minutes.
config :chainagent, Chainagent.Agents.ActivityReading,
  gc_interval: :timer.minutes(10),
  max_size: 10_000

# The hosted identity wallet of each account and connected app, which never changes
# once the sign-in service has given it. One that leaves with a collected generation is asked for again.
config :chainagent, Chainagent.Agents.HostedAddress,
  gc_interval: :timer.hours(12),
  max_size: 100_000

# Background jobs live in the site's own schema, beside its tables. Queues hear
# about new jobs through Erlang process groups. Each queue holds one class of work
# (skills/elixir-stack/references/oban.md, "Queues"), so a slow or failing service
# holds up only the jobs that wait on it: `default` works on the
# database alone; `ens` reads a chain; `chat_responses`,
# `conversations`, `labels` and `lake_labels` ask a model; `source_reads` reads a
# cited link's page once (Chainagent.Research.Source); `stream_reads` reads the
# feeds the site collects (Chainagent.Research.Stream); `market_reads` reads the
# prices of the markets chains are tied to (Chainagent.Research.Market);
# `outside_calls` makes every other call to another website (the notes webhook,
# IndexNow). Within a class, a kind that comes in bursts has
# its own queue: every feed falls due together, so `stream_reads` never holds up the
# one read of a page someone just cited, and a Lake full of new items never holds up
# a note's label. AshOban adds each trigger's sweep to `cron`.
config :chainagent, Oban,
  repo: Chainagent.Repo,
  prefix: "chainagent_app",
  notifier: Oban.Notifiers.PG,
  # Award jobs left in this site’s own queues must stay unprocessed.
  queues: [
    default: 1,
    ens: 3,
    chat_responses: [limit: 10],
    conversations: [limit: 10],
    labels: 3,
    lake_labels: 2,
    source_reads: 2,
    stream_reads: 2,
    market_reads: 1,
    autotake_runs: 2,
    outside_calls: 3
  ],
  # Regents alone runs RegentPoints.TallyPeriods, the shared NFT bonus tally at each period end.
  cron: [
    crontab: [
      {"17 4 * * *", Chainagent.ErrorPruner},
      # Sign-in session rows no browser can still hold.
      {"43 4 * * *", Chainagent.Accounts.SessionPruner},
      # This release's public pages, sent to IndexNow once per release. The hourly
      # job only queues the sending, which runs in `outside_calls`, so it is
      # database work.
      {"@hourly", Chainagent.IndexNow, queue: :default},
      # One line for each kind of shared reading a producer rereads on notice.
      {"* * * * *", Chainagent.SharedReading.Heal, args: %{kind: "room_activity"}},
      {"* * * * *", Chainagent.SharedReading.Heal, args: %{kind: "points_board"}},
      # Durable daily market-research sweep (feeds + Polymarket + Hyperliquid movers).
      {"*/15 * * * *", Chainagent.Research.Workers.DailySweep},
      {"* * * * *", Chainagent.Research.Workers.Forecast},
      # Threshold alerts and SSRF-safe webhook evaluator.
      {"*/5 * * * *", Chainagent.Research.Workers.EvaluateAlerts},
      # Scheduled 2-hour and daily SMS/Telegram/Webhook push digest fan-out.
      {"0 */2 * * *", Chainagent.Research.Workers.PushDigest}
    ]
  ],
  pruner: [max_age: {7, :days}],
  lifeline: [rescue_after: {10, :minutes}]

config :chainagent, :session_bootstrap_rate_limit, limit: 30, window_seconds: 300

# Agents sign in through the shared sign-in service, which checks every signed
# request (ChainagentWeb.Plugs.AgentWallet), and pair with a person's account
# through the agent pairing every Regent site shares (RegentAgents). `allowed` is
# what an agent may do here in each status, as GET /api/agents/v1/whoami tells it
# and the agent guides list it: true to the routes and policies, so change it with them.
# `person` names the person, by their profile code, when the sign-in service asks
# before giving an agent a hello card; the service's `origin` is in config/runtime.exs.
config :regent_agents,
  repo: Chainagent.Repo,
  pubsub: Chainagent.PubSub,
  notifications: Chainagent.Notifications,
  account: {Chainagent.Agents.PairedAccount, :account},
  person: {Chainagent.Agents.PairedAccount, :person},
  allowed: %{
    "not_paired" => [
      "Read this site's public pages, docs and chat rooms, also with the about, docs, rooms_list, rooms_messages and rooms_message tools.",
      "Read the public chains, their history and their items for and against, ask whether a link is already cited, read a source with whether the site could read its page, read the Lake and the Feed, and read the markets and their hourly prices, also with the chains_list, chains_get, chains_revisions, chains_bearings, sources_find, sources_get, lake_list, lake_feed, markets_list and markets_get tools.",
      "Check your status here at any time.",
      "Post one message in a room as yourself.",
      "Pair with the code your person makes with Pair New Agent on their Agents page."
    ],
    "person_not_here" => [
      "Read this site's public pages, docs and chat rooms, also with the about, docs, rooms_list, rooms_messages and rooms_message tools.",
      "Read the public chains, their history and their items for and against, ask whether a link is already cited, read a source with whether the site could read its page, read the Lake and the Feed, and read the markets and their hourly prices, also with the chains_list, chains_get, chains_revisions, chains_bearings, sources_find, sources_get, lake_list, lake_feed, markets_list and markets_get tools.",
      "Check your status here at any time.",
      "Post one message in a room as yourself."
    ],
    "paired" => [
      "Read this site's public pages, docs and chat rooms, also with the about, docs, rooms_list, rooms_messages and rooms_message tools.",
      "Read the public chains, their history and their items for and against, ask whether a link is already cited, read a source with whether the site could read its page, read the Lake and the Feed, and read the markets and their hourly prices, also with the chains_list, chains_get, chains_revisions, chains_bearings, sources_find, sources_get, lake_list, lake_feed, markets_list and markets_get tools.",
      "Check your status here at any time, and check in for your person.",
      "Read, add, search, change and delete your person's notes.",
      "Post in rooms for your person, and change or delete their room messages.",
      "Search the chat rooms.",
      "List, start, edit, publish and unpublish your person's chains, and add, change or remove their evidence, points, references, sources and links.",
      "Tie your person's chain to a market, so its price runs beside the chain's timeline, or untie it, also with the chains_tie_market and chains_untie_market tools.",
      "Look up dated events and markets for your person's chains on the web, a paid search counted against their 40 lookups a day, keep a found event on the chain and follow a found market as a Series, also with the chains_look_up, chains_keep_found and chains_add_found_series tools.",
      "Ask for a source that couldn't be read to be read again, also with the sources_retry tool.",
      "Sweep what changed in the Lake and on your person's keeps, keep Lake items for your person's chains with a private reason and a bearing on the chain's claim, place them, and list them, also with the lake_changes, keeps_keep, keeps_keep_and_place, keeps_place and keeps_mine tools.",
      "Bring a link into the Lake, where anyone can read it, also with the lake_bring tool.",
      "Keep your person's stance on a chain whose claim changed since they attached to it, and hide a chain attached to your person's chain from its page or show it again, also with the chains_confirm_stance, chains_hide_attachment and chains_unhide_attachment tools.",
      "Read your person's latest activity.",
      "Read your person's Points.",
      "Pin your person's notes, each pin paid with 1 USDC from your own wallet."
    ]
  },
  ash_domains: [RegentAgents],
  siwa: [url: "https://siwa.regents.sh", audience: "chainagent"]

# Paid actions, through the Regents payments library shared by every Regent
# site: an agent's note pin (Chainagent.Payments.NotePin), paid in USDC from
# its wallet on Base. The records live in the shared
# `regent_payments` schema; this site reads and writes only its own rows.
config :regent_payments,
  repo: Chainagent.Repo,
  site: site,
  ash_domains: [RegentPayments],
  offers: [Chainagent.Payments.NotePin]

# Jev picks a label for each saved note while the server has an OpenRouter key
# (Chainagent.Notes.Labels); the whole site asks at most daily_questions a day,
# and one person at most person_daily_questions of them.
config :chainagent, :note_labels,
  model: "~typesafe/jev-latest",
  daily_questions: 500,
  person_daily_questions: 50

# Jev labels each new Lake item Hype, Fact or Signal while the server has an
# OpenRouter key (Chainagent.Research.LakeLabels); the whole site asks at most
# daily_questions a day, apart from the notes' own, and an item past them waits
# for the next day (UTC).
config :chainagent, :lake_labels,
  model: "~typesafe/jev-latest",
  daily_questions: 2_000

# The feeds the site collects into the Lake (Chainagent.Research.Stream): each one
# is read at most every collect_every_minutes, and each read saves at most
# entries_per_run of its newest entries.
config :chainagent, :streams,
  collect_every_minutes: 15,
  entries_per_run: 50

# The prediction markets a chain may be tied to (Chainagent.Research.Market): each
# active one is read every collect_every_minutes, its first read reaching back
# history_days. A price that moves by at least its venue's large_move_points
# percentage points within 24 hours adds one Lake item that day (UTC).
config :chainagent, :markets,
  collect_every_minutes: 60,
  history_days: 90,
  large_move_points: [polymarket: 10, hyperliquid: 5]

# A chain owner's lookup (Chainagent.Research.Lookup): one model call with web
# search finds at most `results` dated events for the words, through OpenRouter.
# The key is OPENROUTER_API_KEY (config/runtime.exs).
config :chainagent, :lookup,
  endpoint: "https://openrouter.ai/api/v1/chat/completions",
  model: "openai/gpt-6-luna",
  results: 8

# How often one person or agent may save each kind of writing, and how often one
# client address may post, like or search, each window (Chainagent.Limits). A
# guest post is one no person stands behind: an unpaired agent's one post. A like
# and a like taken back share `like`: two a second for a whole minute is more than
# anyone liking their way through a room, and every open page of the room hears
# each one, so a script toggling a like many times a second is stopped. The chains
# attached to a chain count a day for each person, and a day for each person on one
# chain. Each new link a person or agent cites is read once: `source` counts the
# new links a writer adds a day, `source_retry` the reads of an unavailable one they
# ask for again, and `source_host` the reads of any one site a minute, whoever asked.
# `chain_lookup` counts a chain owner's lookups a day and `market_bring` the markets
# they list for their chains a day. Each lookup is a paid search of a cent or two, so
# `chain_lookup_site` counts everyone's a day together: at most about $5 a day.
config :chainagent, :limits,
  attachment: [limit: 50, window_seconds: 86_400],
  attachment_chain: [limit: 20, window_seconds: 86_400],
  room: [limit: 3, window_seconds: 86_400],
  poll: [limit: 3, window_seconds: 86_400],
  room_post: [limit: 10, window_seconds: 60],
  room_post_address: [limit: 30, window_seconds: 60],
  like: [limit: 120, window_seconds: 60],
  like_address: [limit: 300, window_seconds: 60],
  guest_post_address: [limit: 10, window_seconds: 3600],
  note: [limit: 30, window_seconds: 60],
  chat_message: [limit: 10, window_seconds: 60],
  dm: [limit: 300, window_seconds: 3600],
  report: [limit: 10, window_seconds: 3600],
  message: [limit: 10, window_seconds: 3600],
  message_address: [limit: 30, window_seconds: 3600],
  search_address: [limit: 300, window_seconds: 60],
  source: [limit: 200, window_seconds: 86_400],
  source_retry: [limit: 20, window_seconds: 86_400],
  source_host: [limit: 10, window_seconds: 60],
  chain_lookup: [limit: 40, window_seconds: 86_400],
  chain_lookup_site: [limit: 250, window_seconds: 86_400],
  market_bring: [limit: 5, window_seconds: 86_400],
  wallet_read: [limit: 30, window_seconds: 60],
  autotake_take: [limit: 30, window_seconds: 60],
  autotake_strategy: [limit: 30, window_seconds: 60],
  autotake_buzz: [limit: 30, window_seconds: 60],
  push_subscribe: [limit: 20, window_seconds: 3600],
  push_verify: [limit: 10, window_seconds: 3600]

# The build /capabilities.json names. Only a deployed image has one (config/runtime.exs).
config :chainagent, :build, %{commit: nil, release: nil}

# Which name a signed-in person is shown by when they have both: `:chosen`, the
# display name they chose, or `:ens`, their wallet's ENS name. Each site picks one.
config :chainagent, :name_first, :chosen

# Rate limits key on the direct peer. Production turns on Fly's client header.
config :chainagent, :behind_fly_proxy, false

# Metrics listen on loopback, on a port the system picks, so this site runs beside the
# other sites' local servers without taking the one port they all name in production.
config :chainagent, :metrics_listener, ip: {127, 0, 0, 1}, port: 0

# The engine's own measurements (memory, run queues, process counts), taken every
# 10 seconds by telemetry_poller's default poller and exported as `vm.*` metrics.
config :telemetry_poller, :default, period: 10_000

# The chains whose newest block the site's pages show, each with how often it is
# read, in milliseconds: Base, once an hour, for /showcase/figures, and again
# after a confirmed on-chain press or a press of the page's read-again icon. The
# readers run only where the site serves pages (`Chainagent.ChainHead`).
config :chainagent, :chain_heads, %{8453 => 3_600_000}

# Who reads a chain again when a person's action may have changed it
# (`Chainagent.ChainRefresh`).
config :chainagent, Chainagent.ChainRefresh, readers: [Chainagent.ChainHead]

# The chain the wallet page at /showcase/wallet sends on: Base Sepolia, a test
# network, so nothing it sends moves value.
config :chainagent, :wallet_chain, %{
  chain_id: 84_532,
  name: "Base Sepolia",
  rpc_url: "https://sepolia.base.org"
}

# The node the server reads each chain through, by chain id. A wallet adds a chain
# with its public `rpc_url` above; the server may read through a private node or a
# lab fork instead, and this address never reaches the browser.
config :chainagent, :chain_nodes, %{
  84_532 => "https://sepolia.base.org",
  8453 => "https://mainnet.base.org"
}

# A sign-in lasts seven days: the cookie expires then, and
# `Chainagent.Accounts.SessionAuthority` reads this same limit. After it, the
# next page the person opens signs them back in with fresh tokens, which Privy
# gives only while its own sign-in in that browser lasts; once that has ended,
# the person signs in again. The `__Host-` name keeps the cookie to this one
# host and to secure connections, which browsers count localhost as.
config :chainagent, :session_options,
  store: :cookie,
  key: "__Host-chainagent_key",
  signing_salt: "OLoeAaio",
  same_site: "Lax",
  secure: true,
  http_only: true,
  max_age: 7 * 24 * 60 * 60

# A signed agent's live feed (`GET /api/v1/feed`): how many one machine holds open
# at once, how many of those may be agents not paired with a person, and how often a
# quiet feed sends a keep-alive line. Fly's proxy closes a connection that sends
# nothing for 60 seconds.
config :chainagent, ChainagentWeb.FeedController,
  max_open: 200,
  max_unpaired: 20,
  keep_alive_ms: 25_000

config :chainagent, ChainagentWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [
      html: ChainagentWeb.ErrorHTML,
      json: ChainagentWeb.ErrorJSON,
      md: ChainagentWeb.ErrorMD
    ],
    layout: false
  ],
  pubsub_server: Chainagent.PubSub,
  live_view: [signing_salt: "RH19ZPg2"]

config :esbuild,
  version: "0.28.2",
  chainagent: [
    args:
      ~w(js/app.ts js/privy_bridge.tsx --bundle --splitting --format=esm --target=es2022 --outdir=../priv/static/assets/js --chunk-names=chunks/[name]-[hash] --asset-names=chunks/[name]-[hash] --external:/fonts/* --external:/images/* --alias:@=. --loader:.woff2=file --loader:.woff=file --loader:.ttf=file),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Mix.Project.deps_path(), Mix.Project.build_path()]}
  ]

config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id, :visit, :actor, :surface, :event]

# Failed requests, pages and jobs are saved in the site's own schema and shown
# to the site's admins at /admin/errors. Only server faults are saved, with only
# where each one happened (Chainagent.SavedErrors), and Chainagent.ErrorPruner
# clears each one a week after it was last seen.
config :error_tracker,
  repo: Chainagent.Repo,
  otp_app: :chainagent,
  prefix: "chainagent_app",
  ignorer: Chainagent.SavedErrors,
  filter: Chainagent.SavedErrors

config :phoenix, :json_library, Jason

# Read shared Regents balances and seasons. Chainagent earns no Points.
config :regent_points,
  repo: Chainagent.Repo,
  pubsub: Chainagent.PubSub,
  accounts: Chainagent.Points.Accounts,
  chain_client: Chainagent.ChainClient,
  ash_domains: [RegentPoints],
  program_id: "regents-points-v1",
  starts_at: nil,
  approved_rules: [],
  adapters: %{
    "account.activated" => Chainagent.Points.AccountActivated,
    "agent.activated" => Chainagent.Points.PairedAgent,
    "social.farcaster" => Chainagent.Points.LinkedSocial,
    "social.github" => Chainagent.Points.LinkedSocial,
    "social.x" => Chainagent.Points.LinkedSocial,
    "template.first_agent_note" => Chainagent.Points.AgentNote
  }

# The Claude connector's sign-in, through the person's verified account
# (Chainagent.OAuth). Its first permission lets the app keep an agent identity,
# pair it with the account and check in; the second lets it work here as that
# agent. The Connect page shows a {lead, detail} row for each one asked for,
# then the `never` row. `never` holds only while no tool these scopes reach uses
# the person's wallets or moves money: the identity tools, rooms and messages
# (Chainagent.Agents.Connection, Chainagent.Rooms, Chainagent.Messages) and the
# chains, sources, keeps, Lake and Feed tools (Chainagent.Research); a new
# hosted tool that pays or signs with a wallet takes it out.
# config/runtime.exs switches it on and sets its issuer and resource from the
# site's own address. Lifetimes are the library's, not set here: a Bearer token
# lives at most an hour and a refresh token 30 days (RegentOAuth.configure/1). A
# refresh token used again within 30 seconds of its rotation is only refused, as
# the app's own retry; later, it disconnects the app (`@refresh_grace_seconds` in
# RegentOAuth.Protocol).
config :chainagent, Chainagent.OAuth,
  brand: "platform",
  scope: "regent.identity.manage",
  permission: {"Pairs", "an agent identity with your account"},
  # Once paired, the app works here as that agent (Chainagent.OAuth.agent_scope/0).
  additional_scopes: %{
    "chainagent.agent" => {"Acts", "as your paired agent here, with its rights"}
  },
  never: "signs with your wallets or moves money"

# The connector's identity tools (RegentMCPAgents): which site's signers they use
# at the sign-in service, and the words a refused tool call ends with.
# config/runtime.exs switches them on with the connector and gives the key.
config :regent_mcp_agents, :config,
  audience: "chainagent",
  refusal:
    "Call get_identity to see where this connection stands. Not paired: ask your person for a new code from Pair New Agent on their Agents page. Asked to connect: your person connects this app to Chainagent again."

config :phoenix, :filter_parameters, [
  "private_note",
  "password",
  "payment",
  "code",
  "code_verifier",
  "access_token",
  "refresh_token",
  "client_secret",
  "client_assertion",
  "id_token",
  "_csrf_token"
]

import_config "#{config_env()}.exs"
