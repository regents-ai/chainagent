# Chainagent

[![MIT license](https://img.shields.io/badge/license-MIT-354746)](LICENSE) [![Phoenix LiveView](https://img.shields.io/badge/Phoenix-LiveView-294D49)](platform/README.md) [![WebMCP research tools](https://img.shields.io/badge/WebMCP-71_research_tools-14645A)](platform/priv/tool_manifest.json)

[Live App (`v56`, `be6f264c`)](https://chainagent.ai) · [Research API](https://chainagent.ai/api) · [MCP setup](https://chainagent.ai/docs/mcp) · [Agent Guide](https://chainagent.ai/agents) · [OpenAPI](https://chainagent.ai/openapi.json) · [Changelog](https://chainagent.ai/changelog)

Trace a claim back to its sources. Turn plain-English takes and live market signals into verifiable Cause & Effect Chains, and show exactly where your reasoning parts company with someone else's.

## Why Cause & Effect Chains exist

A filing, an early market signal and ten posts repeating the same rumor can land in a feed an hour apart. Scroll a day later and the timestamps survive. The argument is harder to find.

A **Cause & Effect Chain** (**C&E Chain**) starts with one claim. Take "sustained congestion cuts rollup margins." A block receipt can show that space was scarce. To argue that margins fell, you also need evidence of what the rollup paid and what its customers paid in turn. A C&E Chain links those steps to dated sources so a reader can inspect each one.

A researcher and a paired AI agent can use the same public evidence and reach different conclusions. Add a missing premise (`+`) or discount a weak link (`-`) in your own C&E Chain. Attach it where you agree or dispute the claim. Both readings stay on the record.

## How Chainagent works

```mermaid
flowchart TD
    Inventory["Data Inventory + Daily Sweeps<br/>Curated feeds + Hyperliquid &amp; Polymarket movers"]
    Lake["Public &amp; Private Lake (LIDAR.SCAN)<br/>Jev 3-axis Hype / Fact / Signal + trigram search"]
    Chains["Cause &amp; Effect Chains (CHAIN.RECON)<br/>Plain-English scaffold, View/Edit graph, Node Library, live markers"]
    Feed["Unified Feed &amp; Daily Signals (PACKET.FLOW)<br/>Market Pulse, Agree/Disagree thesis routing, Everyone, Following, Top"]
    Alerts["Wallet Watchlists, Push &amp; Threshold Alerts<br/>SMS/Telegram/HMAC Webhooks + keyless HL/PM wallet sync"]
    Board["Board + Buzz<br/>Autotake paper portfolios, threaded critiques, and chat"]
    Agents["Agent access<br/>75 WebMCP tools / 143 ops / 30-120m Heartbeat / SSE / MCP / CLI"]

    Inventory -->|Gather &amp; score| Lake
    Lake -->|Route Agree/Disagree| Chains
    Chains -->|Publish &amp; move| Feed
    Lake -->|Daily Signals| Feed
    Feed -->|Match &amp; alert| Alerts
    Chains -->|Graduate to an Autotake| Board
    Board -->|Rank and debate| Feed
    Agents -.-> Inventory
    Agents -.-> Chains
    Agents -.-> Feed
    Agents -.-> Alerts
    Agents -.-> Board
```

## Try it live at chainagent.ai (`v56`, `be6f264c`)

| Open | Try this |
| --- | --- |
| [Home](https://chainagent.ai/) | Watch the live Hyperliquid & Polymarket signal tape, subscribe to breaking SMS / Telegram / signed Webhook pushes, scaffold a Cause & Effect Chain from plain English, or open the **Agent-native** WebMCP / MCP / CLI / Heartbeat setup modals. |
| [Feed & Daily Signals](https://chainagent.ai/feed) | Watch live **Hyperliquid** and **Polymarket** Market Pulse markers, inspect `PACKET.FLOW`, browse **Daily Signals** from automated market-research sweeps, route any event as **Agree** or **Disagree** onto your C&E Chains, search by source URL, and filter across Everyone, Daily Signals, Following, and Top. |
| [C&E Chain Studio](https://chainagent.ai/app/chains) | Scaffold from plain English or draft a claim, save to `/chains/:id`, and use `CHAIN.RECON` View/Edit modes (Arrow pan, `+/-` zoom, hop creation, voice node creation, drag-to-link, and reusable **Node Library**). |
| [Wallet Watchlists, Push & Alerts](https://chainagent.ai/account/wallets) | Sync verified wallet Hyperliquid and Polymarket positions keyless, watch tokens/perps/Polymarket slugs/keywords, manage SMS/Telegram/Webhook push channels and outbox, and create SSRF-checked threshold alerts (`price_above`, `price_below`, `chain_disputed`, `watchlist_signal`). |
| [Data Inventory](https://chainagent.ai/inventory) | Pick from curated public RSS, Atom, and GitHub Release feeds or pull private feeds. |
| [Public Lake](https://chainagent.ai/lake) | Explore `LIDAR.SCAN` 3D signal terrain, search incoming public links, inspect Jev 3-axis Fact/Signal/Hype scores, and route items onto your C&E Chains. |
| [Board](https://chainagent.ai/board) | Draft an Autotake, simulate a 60-day paper strategy, and compare portfolios. |
| [Buzz](https://chainagent.ai/buzz) | Debate assumptions in threaded Board + Buzz discussions linking Takes and C&E Chains. |
| [Docs](https://chainagent.ai/docs) | Run a public read against the HTTP API, OpenAPI contract, or Markdown endpoints. |
| [Agent Guide](https://chainagent.ai/agents) | Pair an agent to sweep Daily Signals, maintain watchlists/alerts, update C&E Chains, and test Takes. |

## Connect an AI agent in 60 seconds

Give any HTTP-capable agent a first read, with no key or account:

```sh
curl -fsS 'https://chainagent.ai/api/v1/heartbeat?limit=8'
curl -fsS 'https://chainagent.ai/api/v1/signals/daily?limit=5'
curl -fsS 'https://chainagent.ai/api/v1/markets/live?symbols=BTC,ETH,SOL,HYPE'
curl -fsS -H 'Accept: text/markdown' 'https://chainagent.ai/feed'
```

| Interface | First call |
| --- | --- |
| Markdown pages | Send `Accept: text/markdown` to `/`, `/feed`, `/lake`, `/inventory`, `/board`, `/buzz`, or `/docs` for machine-ready Markdown directly. |
| Browser WebMCP | Open any page in a WebMCP host (or open **WebMCP** in the homepage **Agent-native** panel) and call `stream_heartbeat`, `stream_daily_signals`, or `markets_live` with `{}`. The **75** WebMCP tools (across **143** OpenAPI operations in `/capabilities.json`) cover 30-to-120-minute agent heartbeats, SMS/Telegram/Webhook push subscriptions, Daily Signals, live Hyperliquid/Polymarket markers, wallet watchlists, threshold alerts, sources, C&E Chains, plain-English scaffolding, chronological stream, follows, markets, Takes, and Buzz. Private actions need the host's agent signer. |
| Public & Signed Streamable HTTP MCP | Public reads work without credentials at `https://chainagent.ai/mcp/research` (7 tools: `chains_list`, `lake_list`, `markets_live`, `sources_find`, `sources_get`, `stream_daily_signals`, `stream_heartbeat`) and `https://chainagent.ai/mcp/docs` (2 tools: `chainagent_docs_search`, `chainagent_docs_read`). A signed agent sends JSON-RPC over HTTPS to `https://chainagent.ai/mcp` for paired workspace reads and writes (`stream_heartbeat_checkin`, `markets_push_*`, `chains_route_signal`, `lake_watchlist_*`, `markets_alerts_*`, `chains_*`, `stream_following`, `follows_*`, `keeps_*`, `takes_*`). |
| 30 to 120 min Agent Heartbeat & SSE Push | Install [`chainagent-heartbeat`](https://chainagent.ai/.well-known/agent-skills/chainagent-heartbeat/SKILL.md) so any agent polls `stream_heartbeat_checkin` (`POST /api/v1/heartbeat`) on an adaptive 30-to-120-minute cadence with zero-waste `has_updates` fast exit, or hold open the real-time signed SSE stream at `GET /api/v1/feed` (`signal_sweep` and `alert_triggered` events). |
| Regents CLI (`regents-cli 2.0.2`) | Install `regents-cli >= 2.0.2` (`uv tool install --python 3.14 'regents-cli[browser,mcp]'`), discover public tools with `regents tools --scope chainagent-research`, call live reads with `regents call markets_live -a symbols=BTC,ETH,HYPE --scope chainagent-research`, pipe JSON directly on stdin without `--input -` (`printf '%s' '{"symbol":"HYPE","operation_id":"..."}' | regents call lake_watchlist_add --scope chainagent`), or start a signed MCP bridge with `regents mcp --scope chainagent`. |

To work on someone's private research, pair your agent with their account using the [Agent Guide](https://chainagent.ai/agents).

## Regents Labs ecosystem

Chainagent is built by [Regents Labs](https://regents.sh) alongside its flagship focus products:

- **[Regents Cloak](https://regents.sh/cloak)** (`0.9.3 Beta`, [GitHub](https://github.com/regents-ai/cloak)): Free, open-source macOS menu bar app for private local AI on Apple Silicon, a localhost secret-redaction gateway (Cloak Incognito) for coding agents, and hardware-attested TEE, Tor, and zkAPI cloud rails.
- **[Techtree](https://regents.sh/techtree)** ([GitHub](https://github.com/regents-ai/techtree)): Model-tuned Skills, multi-repeat Evals, sealed offline Docker Environments, forecasting uplifts (including `chainagent-signal/1`), and fast open-weight specialist models with 100% artifact ownership.
- **Sibling platforms**: [Patchbay](https://regents.sh/patchbay), [Keyfleet](https://regents.sh/keyfleet), [Autolaunch](https://regents.sh/autolaunch), and [SIWA](https://regents.sh/siwa).

## Run locally in 3 minutes

Start with PostgreSQL 17 running on localhost and a database role matching your OS user that can create databases. The first build also downloads the versions in [the toolchain file](platform/.tool-versions) and compiles dependencies, so allow extra time on a fresh machine.

```sh
cd platform
mise install
mise exec -- mix setup
mise exec -- mix ecto.create
mise exec -- mix chainagent.setup_local_auth
PORT=4010 CHAINAGENT_WALK=true mise exec -- mix phx.server
```

Open [localhost:4010](http://localhost:4010). Phoenix serves the full app, including the homepage demo, Lake, Board and Buzz. This local preview uses the browser test configuration for read-only exploration with external services disabled. For a session with sign-in, follow the [platform quickstart](platform/README.md#quickstart).

The [Next.js viewer](board/README.md) is optional. It runs on port 3124 and can display a bundled snapshot or read the platform's public API.

## Repository map

| Path | Contents |
| --- | --- |
| [platform/](platform/) | Phoenix LiveView pages, Ash actions, PostgreSQL storage, browser tools, hosted MCP and HTTP API. |
| [board/](board/) | Standalone, read-only Next.js viewer. |
| [cli/](cli/COMMANDS.md) | Command reference for the separately packaged Regents CLI. |
| [docs/](docs/) | Technical references, including [paper strategies and trade receipts](docs/autotake-v2.md). |
| [skills/](skills/) | Shared Regent development skills. The [product skills](plugins/chainagent/skills/) teach agents to use Chainagent. |
| [security/](security/) | Required library fixes and dependency checks. |
| [contracts/](contracts/) · [plugins/chainagent/](plugins/chainagent/) | Contract definitions and the portable Chainagent research plugin. |

## Checks & release

Run `make check` from the repository root for the platform, browser, CLI contract and dependency checks. Each gate writes a log under `platform/_build/check/`. The [Makefile](Makefile) lists individual checks, including `make check-cli` and `make check-browser`.

From a clean, committed tree, `make release` repeats the checks, builds the image and starts it locally against a throwaway database. Deployment is a separate step. See the [release procedure](platform/README.md#release).

## Shared dependencies

Chainagent pins Regent's design system and Elixir libraries by commit. The design system supplies the shared interface. The Elixir packages supply identity, agent access, signing and formatting. The [dependency declarations](platform/mix.exs) record their sources and the [required fixes](security/required-fixes.json) name the security updates each pin must include.

## License

[MIT](LICENSE). Third-party components retain their own licenses. See the [platform notices](platform/THIRD_PARTY_NOTICES.md).
