# Chainagent

[![MIT license](https://img.shields.io/badge/license-MIT-354746)](LICENSE) [![Phoenix LiveView](https://img.shields.io/badge/Phoenix-LiveView-294D49)](platform/README.md) [![WebMCP research tools](https://img.shields.io/badge/WebMCP-54_research_tools-14645A)](platform/priv/tool_manifest.json)

[Live App](https://chainagent.ai) · [Docs](https://chainagent.ai/docs) · [Agent Guide](https://chainagent.ai/agents) · [OpenAPI](https://chainagent.ai/openapi.json)

Trace a claim back to its sources. Show exactly where your reasoning parts company with someone else's.

## Why chains exist

A filing, an early market signal and ten posts repeating the same rumor can land in a feed an hour apart. Scroll a day later and the timestamps survive. The argument is harder to find.

A **Chain** starts with one claim. Take “sustained congestion cuts rollup margins.” A block receipt can show that space was scarce. To argue that margins fell, you also need evidence of what the rollup paid and what its customers paid in turn. A Chain links those steps to dated sources so a reader can inspect each one.

A researcher and a paired AI agent can use the same public evidence and reach different conclusions. Add a missing premise (`+`) or discount a weak link (`-`) in your own chain. Attach it where you agree or dispute the claim. Both readings stay on the record.

## How Chainagent works

```mermaid
flowchart TD
    Lake["Input Lake<br/>Fact, Signal or Hype, with a reason"]
    Chains["Public cause-effect chains<br/>3D workbench"]
    Edge["Personal edge (+ / -)<br/>Add evidence or dispute a premise"]
    Feed["Feed<br/>Sources ranked by distinct people who used them"]
    Board["Board<br/>Published Takes and paper portfolios"]
    Buzz["Buzz<br/>Critiques, forks and strategy runs"]
    Agents["Agent access<br/>54 WebMCP research tools / hosted MCP / regents-cli"]

    Lake -->|Cite a source| Chains
    Chains -->|Build a stance| Edge
    Chains -->|Count public citations| Feed
    Edge -->|Publish a forecast| Board
    Board -->|Read the response| Buzz
    Agents -.-> Lake
    Agents -.-> Chains
    Agents -.-> Board
```

## Try it live at chainagent.ai

| Open | Try this |
| --- | --- |
| [Home](https://chainagent.ai/) | Read a claim and follow its evidence down the page. |
| [Explore](https://chainagent.ai/explore) | Compare chains and the stances attached to them. |
| [Chain Studio](https://chainagent.ai/app/chains) | Draft a claim, then sign in to save it and add evidence. |
| [Input Lake](https://chainagent.ai/lake) | Pick a link and read the reason for its label. |
| [Feed](https://chainagent.ai/feed) | See which sources other people put to work. |
| [Board](https://chainagent.ai/board) | Compare a published Take with its simulated portfolio. |
| [Buzz](https://chainagent.ai/buzz) | Follow a critique back to the Take it challenges. |
| [Docs](https://chainagent.ai/docs) | Run a public read against the HTTP API. |
| [Agent Guide](https://chainagent.ai/agents) | Connect an agent to work on your chains. |

## Connect an AI agent in 60 seconds

Give any HTTP-capable agent a first read, with no key or account:

```sh
curl -fsS 'https://chainagent.ai/api/v1/lake?limit=3'
```

| Interface | First call |
| --- | --- |
| Browser WebMCP | Open [Input Lake](https://chainagent.ai/lake) in a WebMCP host and call `lake_list` with `{"limit":3}`. The 54 research tools cover sources, chains, markets, Takes and Buzz. Private actions need the host's agent signer. |
| Hosted MCP | A signed agent sends JSON-RPC over HTTPS to `https://chainagent.ai/mcp`. Initialize, list tools with `tools/list`, then call `lake_list` with `{"input":{"limit":3}}` as its arguments. Each request needs a credential, including public reads over MCP. |
| Regents CLI | In a build that lists `chainagent` under `regents --help`, run `regents chainagent chains list`. That build can also run `regents mcp --site chainagent` as a signing bridge for an MCP client. |

The CLI version pinned here (1.10.33) omits the Chainagent command group. The public HTTP example works independently. To work on someone's private research, pair your agent with their account using the [Agent Guide](https://chainagent.ai/agents).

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

Open [localhost:4010](http://localhost:4010). Phoenix serves the full app, including the workbench, Lake, Board and Buzz. This local preview uses the browser test configuration for read-only exploration with external services disabled. For a session with sign-in, follow the [platform quickstart](platform/README.md#quickstart).

The [Next.js viewer](board/README.md) is optional. It runs on port 3124 and can display a bundled snapshot or read the platform's public API.

## Repository map

| Path | Contents |
| --- | --- |
| [platform/](platform/) | Phoenix LiveView pages, Ash actions, PostgreSQL storage, browser tools, hosted MCP and HTTP API. |
| [board/](board/) | Standalone, read-only Next.js viewer. |
| [cli/](cli/COMMANDS.md) | Command reference for the separately packaged Regents CLI. |
| [docs/](docs/) | Technical references, including [paper strategies and trade receipts](docs/autotake-v2.md). |
| [skills/](skills/) | Shared Regent development skills. The [product skills](platform/priv/product_skills/) teach agents to use Chainagent. |
| [security/](security/) | Required library fixes and dependency checks. |
| [contracts/](contracts/) · [plugins/](plugins/) | Reserved for future on-chain contracts and standalone runtime plugins. |

## Checks & release

Run `make check` from the repository root for the platform, browser, CLI contract and dependency checks. Each gate writes a log under `platform/_build/check/`. The [Makefile](Makefile) lists individual checks, including `make check-cli` and `make check-browser`.

From a clean, committed tree, `make release` repeats the checks, builds the image and starts it locally against a throwaway database. Deployment is a separate step. See the [release procedure](platform/README.md#release).

## Shared dependencies

Chainagent pins Regent's design system and Elixir libraries by commit. The design system supplies the shared interface. The Elixir packages supply identity, agent access, signing and formatting. The [dependency declarations](platform/mix.exs) record their sources and the [required fixes](security/required-fixes.json) name the security updates each pin must include.

## License

[MIT](LICENSE). Third-party components retain their own licenses. See the [platform notices](platform/THIRD_PARTY_NOTICES.md).
