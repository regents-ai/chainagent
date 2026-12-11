# Chainagent

- `platform/`: Phoenix/Ash application. Read its instructions for web changes.
- `cli/`: `COMMANDS.md` and `commands.json`, the description of every
  `regents chainagent` command; the code lives in `regents-cli`. Docs first in
  `COMMANDS.md`, then the route, its OpenAPI operation and `commands.json` in one
  commit, then `make check-cli`, then the change note to the regents-cli chief
  (`cli/README.md`).
- `contracts/`: optional Foundry workspace, empty until contracts are needed.
- `plugins/chainagent/`: the portable research plugin and the product skills the site serves.
- `skills/`: a copy of the shared skills Regent writes in ash-template (each
  product's own agent skill lives in that product's repository); the Regent
  workspace's `.agents/skills` and `.claude/skills` link to ash-template's, not
  to this copy. `regent-workflow` is the entry point
  for Regent work; `regent-notion` covers the Notion data room and `checkpoint`
  a local handoff. For code, load `regent-workflow`, `ash-stack` and
  `elixir-stack` first: `elixir-stack` names the standard Elixir, Phoenix, Ecto
  and Oban tool for each job and runs the design check, and `ash-stack` routes to
  `ash-backend`, `ash-frontend`, `ash-data`, `ash-security`, `ash-testing` and
  `ash-webmcp` (agent readiness and WebMCP tools), and `ash-signals` covers
  one resource reacting to another's action. `animejs` covers Anime.js in
  LiveView hooks, `vgpu-island` every GPU picture (vgpu inside the shared canvas island), `onchain-buttons` wallet and on-chain buttons, and
  `chain-events` watching a chain and saving its events; load `ash-stack` and
  `ash-frontend` before each. Change a shared skill in ash-template, never in
  this copy. The web app serves the `ash-*`, `animejs`,
  `onchain-buttons` and `chain-events` skills publicly as its build skills
  (`ChainagentWeb.AgentSkills` names them), so a change to one is published
  with the app's next release.
- Motion: every Regent site shares the kit in `platform/assets/js/hooks/motion/`
  and `platform/assets/js/motion.ts`, with the standard version of each part in
  `ChainagentWeb.Motion`. Pages join in through markup (`data-press-label` on
  wallet buttons, `data-panel`, `data-cascade`, `data-variant`, and every live
  figure drawn with `Regent.Primitives.figure` inside a part marked
  `phx-hook="MotionCount"`; the shared segmented control and tabs with
  `phx-hook="MotionTravel"`, the breadcrumb with `MotionCrumbs`, an agent's
  activity with `MotionActivity`, the line chart with `MotionChart` and the light and
  dark switch (`Shell.theme_toggle/1`) with `ThemeSwitch`; a list that keeps its
  place as rows come and go with `MotionList`, the message for a refused action
  with `MotionRefusal` and `data-refused`, and, Chainagent's own, a word the
  server swaps in place on a row already on the page (a Lake label, a keep's
  Approved) with `MotionSwap` on the list, `data-swap` naming each row's state
  and `data-part` naming the word, `hooks/motion/swaps.ts`;
  `data-sheet-handle` on the part a window is pulled down by, `data-dismiss` on
  the close control of a `data-panel="drawer"` or a `data-toast` a finger may
  swipe away, `hooks/motion/gestures.ts`), never with their own motion code.
  Moving from page to page has no motion: the next page is simply there.
  `/animations` is the lab where every version that was tried sits side by side;
  `skills/animejs/references/liveview-islands.md` explains it.
- There is no `identity/` folder. The shared profile domain comes from the
  `regents/identity` package. It and the `design-system` and `elixir-utils`
  libraries are git dependencies pinned to one commit each in `platform/mix.exs`.
- `security/required-fixes.json` is a copy of ash-template's list of every shared
  library (app, repository and folder), including Regent's own copy of
  ash_postgres, and the security fixes every Regent site must carry: a `git` fix
  is a commit the pin must contain, a `hex` fix is a version requirement the
  locked Hex version must meet (`>= 3.34.3`).
  The list is kept in ash-template, which adds an entry the day such a fix is
  published; `make check-required-fixes` here reads ash-template's `main` and
  fails until this site takes it. A new shared library is listed there before
  any site can use it.
- **Current live baseline (`https://chainagent.ai`; `/capabilities.json` names the live commit under `build`)**:
  - Agent contract: `75` site-scoped WebMCP tools across `143` operations (`/capabilities.json`, `platform/priv/tool_manifest.json`, `platform/priv/public/openapi.json`, `cli/commands.json`).
  - Public Streamable HTTP MCP: `/mcp/research` exposes 7 unauthenticated tools (`chains_list`, `lake_list`, `markets_live`, `sources_find`, `sources_get`, `stream_daily_signals`, `stream_heartbeat`); `/mcp/docs` exposes 2 tools (`chainagent_docs_search`, `chainagent_docs_read`). Signed paired workspace MCP lives at `/mcp`.
  - **Public MCP `@public_inputs` regression guard**: every tool listed in `ChainagentWeb.Plugs.PublicResearchMcp` (`/mcp/research`) or `ChainagentWeb.Plugs.GuideMcp` (`/mcp/docs`) MUST have a matching entry in `@public_inputs` inside `platform/lib/chainagent/tool_descriptions.ex` (`describe_public_input/3` calls `Map.fetch!/2`). Keep the ExUnit regression test exercising `POST /mcp/research` `tools/list` (`platform/test/chainagent/research/daily_signals_watchlist_alerts_test.exs`) covering every registered public tool so a missing key can never hit production.
  - CLI (`regents-cli 2.0.2`): discover public tools live with `regents tools --scope chainagent-research`; pass JSON request bodies by piping stdin directly without `--input -` (`printf '%s' '{...}' | regents call ...`).
  - Core live product areas: Daily Signals (Hyperliquid + Polymarket movers via durable `DailySweep`), private Wallet Watchlists with keyless Hyperliquid/Polymarket sync, SSRF-checked Threshold Alerts & HMAC-SHA256 signed HTTPS webhooks (`RegentHttp.Public`), `PACKET.FLOW` (`/feed`), `LIDAR.SCAN` (`/lake`), and `CHAIN.RECON` (`/chains/:id`, View/Edit + Node Library).
  - Regents Labs flagship focus products for ecosystem cross-links: **Regents Cloak** (`0.9.3 Beta`, `https://regents.sh/cloak`, `https://github.com/regents-ai/cloak`) and **Techtree** (`https://regents.sh/techtree`, `https://github.com/regents-ai/techtree`).
- **7-gate `make check` standard**: `make check` runs all 7 gates side by side, each writing its output to `platform/_build/check/<gate>.log`, then prints every gate's log, the failed ones last, and one line per gate, failing if any gate fails:
  1. `check-style`: Regents design-system CSS token check (`style-check.sh`).
  2. `platform-precommit` (`mix precommit`, run sequentially after `check-style` because both share `_build/dev` and copied vendor assets): `mix compile --warnings-as-errors`, `mix hex.audit`, `mix credo --strict`, `mix sobelow --config`, `mix xref graph --label compile-connected --fail-above 102`, `mix ash.codegen --check`, `mix usage_rules.sync --check`, `mix chainagent.route_handoff --check`, `mix chainagent.sync_api_contract --check`, vendor asset copies, TypeScript `tsc --noEmit`, `Vitest`, and the full `Playwright` browser walk on a throwaway local PG17 database (`WalkOffline`).
  3. `platform-test` (`mix test`): full `ExUnit` suite including the public MCP `tools/list` `@public_inputs` regression guard.
  4. `check-required-fixes`: shared library commit and Hex floor verification against `ash-template`.
  5. `check-cli`: `cli/commands.json` parity against `platform/priv/public/openapi.json` and `platform/priv/public/api-contract.openapiv3.yaml`.
  6. `check-siwa-latest`: SIWA / `regents-cli` release pin check.
  7. `check-contracts`: Foundry contract gate.
  Run `make check` wrapped with `mise exec -C platform --` so Erlang/OTP 29 and Elixir 1.20.5 are active. `make check-style`, `check-platform`, `check-required-fixes`, `check-cli`, `check-browser`, and `check-contracts` run individual components.
- **Zero `gh run watch`**: never invoke blocking `gh run watch` loops in agent turns; inspect CI status with non-blocking `gh run list` / `gh run view` instead.
- `make release` is the one release path: it refuses uncommitted changes, runs
  `make check`, builds HEAD's `platform/` into an image and starts it against a
  throwaway database (`scripts/release.sh`). It never deploys.
- Follow the workspace's `regent-workflow`; use one integrating owner for this
  repository. Scope verification to observable acceptance and preserve useful
  regression coverage.
- Preserve uncommitted work and public command/API shapes. Every distinct wallet
  press reaches the wallet. No signing, production access, deployment or
  publishing without applicable founder authority. Never read `.env`,
  `.env.local` or `.envrc`.

The public agent entry point is served at `/llms.txt` from
[platform/priv/public/llms.md](platform/priv/public/llms.md); keep it
consistent with the routes in `platform/lib/chainagent_web/router.ex` and the
HTTP contract in `platform/contracts/api-contract.openapiv3.yaml`.

<!-- BEGIN REGENT ROLLOUT REVIEW -->
## Code Review Rules

### Human and agent guidance drift

For every code review, read `skills/rollout-guidance-check/SKILL.md` and assess the diff's guidance
impact, even when no prose files changed. Trace affected behavior into public docs,
product/developer Skills, human-to-agent prompts, tooltips and other UI copy,
WebMCP/MCP schemas and descriptions, CLI help/errors/examples, OpenAPI, manifests
and generated or bundled copies. Shared behavior starts in ash-template and its
libraries; inspect affected consumers when available.

Report concrete mismatches introduced or made relevant by this change, with the
failing user/agent action and exact source locations. Distinguish source, packaged,
published and deployed versions; name missing cross-repository or live evidence.
Preserve dated history and avoid cosmetic findings. Do not inflate severity or
claim that no findings proves complete coverage. This is read-only review: never
sign, pay, activate earnings, publish or deploy to test an instruction.
<!-- END REGENT ROLLOUT REVIEW -->
