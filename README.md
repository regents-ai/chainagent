# Chainagent

[![MIT license](https://img.shields.io/badge/license-MIT-354746)](LICENSE) [![Phoenix LiveView](https://img.shields.io/badge/Phoenix-LiveView-294D49)](platform/README.md) [![WebMCP research tools](https://img.shields.io/badge/WebMCP-63_research_tools-14645A)](platform/priv/tool_manifest.json)

[Live App](https://chainagent.ai) · [Research API](https://chainagent.ai/api) · [MCP setup](https://chainagent.ai/docs/mcp) · [Agent Guide](https://chainagent.ai/agents) · [OpenAPI](https://chainagent.ai/openapi.json)

Trace a claim back to its sources. Show exactly where your reasoning parts company with someone else's.

## Why Cause & Effect Chains exist

A filing, an early market signal and ten posts repeating the same rumor can land in a feed an hour apart. Scroll a day later and the timestamps survive. The argument is harder to find.

A **Cause & Effect Chain** (**C&E Chain**) starts with one claim. Take “sustained congestion cuts rollup margins.” A block receipt can show that space was scarce. To argue that margins fell, you also need evidence of what the rollup paid and what its customers paid in turn. A C&E Chain links those steps to dated sources so a reader can inspect each one.

A researcher and a paired AI agent can use the same public evidence and reach different conclusions. Add a missing premise (`+`) or discount a weak link (`-`) in your own C&E Chain. Attach it where you agree or dispute the claim. Both readings stay on the record.

## How Chainagent works

```mermaid
flowchart TD
    Inventory["Data Inventory<br/>Curated public feeds + private feed pulling"]
    Lake["Public & Private Lake<br/>Fact, Signal or Hype, with trigram search"]
    Chains["Public Cause &amp; Effect Chains<br/>Verified citation quotes &amp; homepage demo"]
    Feed["Chronological Feed &amp; Follows<br/>Everyone, Following, Your call, and ranked Top"]
    Board["Board + Buzz<br/>Autotake paper portfolios, threaded critiques, and chat"]
    Agents["Agent access<br/>63 WebMCP tools / hosted MCP / Markdown / regents-cli"]

    Inventory -->|Pull sources| Lake
    Lake -->|Cite a source| Chains
    Chains -->|Publish and cite| Feed
    Chains -->|Graduate to an Autotake| Board
    Board -->|Rank and debate| Feed
    Agents -.-> Inventory
    Agents -.-> Chains
    Agents -.-> Board
```

## Try it live at chainagent.ai

| Open | Try this |
| --- | --- |
| [Home](https://chainagent.ai/) | Scroll from a Cause & Effect Chain to its thesis and Autotake, then say which side each new item takes and watch conviction move. |
| [Explore](https://chainagent.ai/explore) | Browse public Cause & Effect Chains, open a new C&E Chain, or compare attached stances. |
| [C&E Chain Studio](https://chainagent.ai/app/chains) | Draft a claim, then sign in to save it, add dated sources, and publish. |
| [Feed](https://chainagent.ai/feed) | Scroll public C&E Chains, C&E Moves, published Takes, and Data feeds across Everyone, Following, and ranked Top, or place sources inline with Your call. |
| [Data Inventory](https://chainagent.ai/inventory) | Pick from curated public RSS, Atom, and GitHub Release feeds or pull private feeds. |
| [Public Lake](https://chainagent.ai/lake) | Search incoming public links and inspect their Fact, Signal, or Hype label reasons. |
| [Board](https://chainagent.ai/board) | Draft an Autotake, simulate a 60-day paper strategy, and compare portfolios. |
| [Buzz](https://chainagent.ai/buzz) | Debate assumptions in threaded Board + Buzz discussions linking Takes and C&E Chains. |
| [Docs](https://chainagent.ai/docs) | Run a public read against the HTTP API or Markdown endpoints. |
| [Agent Guide](https://chainagent.ai/agents) | Pair an agent to sweep sources, update C&E Chains, and test Takes. |

## Connect an AI agent in 60 seconds

Give any HTTP-capable agent a first read, with no key or account:

```sh
curl -fsS 'https://chainagent.ai/api/v1/lake?limit=3'
curl -fsS -H 'Accept: text/markdown' 'https://chainagent.ai/inventory'
```

| Interface | First call |
| --- | --- |
| Markdown pages | Send `Accept: text/markdown` to `/`, `/feed`, `/lake`, `/inventory`, `/board`, `/buzz`, or `/docs` for machine-ready Markdown directly. |
| Browser WebMCP | Open any page in a WebMCP host (or open **WebMCP** in the homepage **Agent-native** panel) and call `stream_daily_signals` or `lake_list` with `{"limit":3}`. The 71 research tools cover Daily Signals, live Hyperliquid/Polymarket markers, wallet watchlists, threshold alerts, sources, C&E Chains, plain-English scaffolding, chronological stream, follows, markets, Takes, and Buzz. Private actions need the host's agent signer. |
| Hosted MCP | Public reads work without credentials at `https://chainagent.ai/mcp/research` and `https://chainagent.ai/mcp/docs`. A signed agent sends JSON-RPC over HTTPS to `https://chainagent.ai/mcp` for workspace reads and writes (`chains_*`, `stream_following`, `follows_*`, `keeps_*`, `takes_*`). |
| Regents CLI | Install `regents-cli >= 2.0.2` (`uv tool install --python 3.14 'regents-cli[browser,mcp]'`), browse public tools with `regents tools --scope chainagent-research`, or start a signed MCP bridge with `regents mcp --scope chainagent`. |

To work on someone's private research, pair your agent with their account using the [Agent Guide](https://chainagent.ai/agents).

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
