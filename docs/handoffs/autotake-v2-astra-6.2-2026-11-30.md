# Autotake V2 — Review Handoff for Astra 6.2

Facts read at: `2026-11-30T01:15:36Z`

## Current assignment

- **Owner handing off:** Antigravity implementation pass → **Astra 6.2** for independent code, security, spec, and agent-UX review before commit/push.
- **Checkout:** `/Users/sean/Documents/regent/repos/chainagent` on `main` (uncommitted working tree on top of `616d5ee5789b36b7f2b1d979e267616d0b6c472e`) **[checked live via `git rev-parse HEAD` and `git status --porcelain` at `2026-11-30T01:15:36Z`]**.
- **Candidate commit:** Uncommitted working tree (no commit created yet so Astra 6.2 can review and adjust before committing to `main`).
- **Last verified result:** All Autotake ExUnit tests (15/15), WebMCP schema transport tests (`assets/test/autotake_webmcp.test.ts`, 2/2), full static/security/contract gates (`mix compile --warnings-as-errors`, `mix format --check-formatted`, `mix credo --strict` [0 issues across 386 files], `mix sobelow --exit` [0 findings], `mix xref graph --label compile-connected --fail-above 82`, `mix ash.codegen --check`, `mix chainagent.sync_api_contract --check`, `mix chainagent.route_handoff --check`, `make check-cli` [`cli/commands.json: ok`]), and `board/` (`pnpm typecheck && pnpm build`) passed on the current tree **[checked live at `2026-11-30T01:05Z`–`01:15Z`]**. The full 493-test platform ExUnit suite passed prior to the final controller/policy hardening pass (`493 passed`) **[checked live at `2026-11-30T00:47:55Z`]**.
- **Last observed live version:** Not observed (no Fly/Vercel deploy or production read was performed) **[checked live]**.
- **Next action for Astra 6.2:** Verify the Section 1 git facts, run the targeted review checks in Section 3 (including a clean full `mix test` and `npm test` run under low host load, plus `make check` / headless Chromium walk if desired), check the open design/scope questions, and commit/push to `main` (or report blockers).
- **Specific authority still needed:** None for reviewing, fixing, committing, or running local checks. Any production deploy or publishing `regents-cli` to PyPI waits on the usual rules (`skills/regent-workflow/SKILL.md`).

---

## 1. Facts

```text
repository:   /Users/sean/Documents/regent/repos/chainagent   (origin: github.com/regents-ai/chainagent)
branch:       main
HEAD:         616d5ee5789b36b7f2b1d979e267616d0b6c472e
base:         616d5ee5789b36b7f2b1d979e267616d0b6c472e   ahead 0 / behind 0
live:         not observed (local development only)
dirty paths:
  M README.md
  M cli/COMMANDS.md
  M cli/commands.json
  M docs/agent-parity.md
  M platform/config/config.exs
  M platform/contracts/api-contract.openapiv3.yaml
  M platform/lib/chainagent_web/router.ex
  M platform/mix.exs
  M platform/priv/capabilities.json
  M platform/priv/public/llms.md
  M platform/priv/public/openapi.json
  M platform/priv/static/api-contract.openapiv3.yaml
  M platform/priv/tool_manifest.json
  ?? board/
  ?? docs/handoffs/autotake-v2-astra-6.2-2026-11-30.md
  ?? platform/assets/test/autotake_webmcp.test.ts
  ?? platform/lib/chainagent/autotake.ex
  ?? platform/lib/chainagent/autotake/
  ?? platform/lib/chainagent_web/controllers/autotake_controller.ex
  ?? platform/lib/chainagent_web/controllers/autotake_json.ex
  ?? platform/lib/mix/tasks/chainagent.autotake_demo.ex
  ?? platform/priv/repo/migrations/20261129181909_autotake_v2.exs
  ?? platform/priv/resource_snapshots/repo/autotake_buzz_posts/
  ?? platform/priv/resource_snapshots/repo/autotake_evidence/
  ?? platform/priv/resource_snapshots/repo/autotake_portfolios/
  ?? platform/priv/resource_snapshots/repo/autotake_strategies/
  ?? platform/priv/resource_snapshots/repo/autotake_takes/
  ?? platform/priv/resource_snapshots/repo/autotake_trade_receipts/
  ?? platform/test/chainagent/autotake/
  ?? platform/test/chainagent_web/autotake_api_test.exs
worktrees:    /Users/sean/Documents/regent/repos/chainagent 616d5ee5 [main]
```

Receiver verification commands:

```sh
git -C /Users/sean/Documents/regent/repos/chainagent fetch origin
git -C /Users/sean/Documents/regent/repos/chainagent rev-parse HEAD
git -C /Users/sean/Documents/regent/repos/chainagent rev-list --left-right --count origin/main...HEAD
git -C /Users/sean/Documents/regent/repos/chainagent status --porcelain
git -C /Users/sean/Documents/regent/repos/chainagent worktree list
```

> **Note on superseded standalone repo:** `/Users/sean/Documents/regent/repos/autotake` remains untouched on disk as historical V1 reference; all Autotake V2 backend, contract, CLI, and read-only Vercel Board code now lives inside `/Users/sean/Documents/regent/repos/chainagent` **[checked live]**.

---

## 2. State

What works locally today **[checked live]**:

1. **Ash/Phoenix Backend (`platform/lib/chainagent/autotake*`)**:
   - New Ash domain `Chainagent.Autotake` with six AshPostgres resources under schema prefix `chainagent_app`: `Take` (`AshStateMachine` `:draft` → `:published` → `:archived`, PubSub, sorted `has_many`), `Strategy`, `Portfolio` (paper-only), `TradeReceipt` (immutable append-only with unique `[:portfolio_id, :execution_id, :sequence]`), `Evidence`, and `BuzzPost` (PubSub, `@mention` extraction, optional Nostr metadata).
   - Migration `platform/priv/repo/migrations/20261129181909_autotake_v2.exs` and six resource snapshots generated cleanly (`mix ash.codegen --check` passes) and applied to both local dev and test databases via `mise exec -- mix chainagent.setup_local_auth`.
   - Strategy DSL (`dsl.ex`: JSON + simple YAML, long-only enforcement rejecting `allow_short: true`, cadences `daily`, `weekly`, `biweekly`, `monthly`), deterministic no-lookahead simulation engine (`engine.ex`: `buy_and_hold`, `dca`, `periodic_rebalance`, `threshold_rebalance`, `momentum`, `volatility_target`, `event_driven`, fees/slippage, `max_drawdown_pct`/`stop_loss_pct` risk stops, `walk_forward/3`), Coinbase/CoinGecko/offline snapshot market feed with fail-closed `verify_freshness/3` (`market_feed.ex`), idempotent execution runner (`runner.ex`), Oban worker (`workers/run_strategy.ex` on `:autotake_runs`), and idempotent demo walkthrough (`demo.ex` + `mix chainagent.autotake_demo --offline`).
   - 12 `/api/v1` endpoints in `AutotakeController` & `Router`, reusing `ChainagentWeb.Plugs.PersonOrAgent` (Privy session or SIWA paired agent), `Chainagent.Limits.LimitWrites`, and `RegentFormat` sanitization. No raw API keys or credentials stored in Postgres.

2. **Contracts, WebMCP, CLI & Parity**:
   - All 12 operations (`listTakes`, `listMyTakes`, `getTake`, `createTake`, `updateTake`, `publishTake`, `forkTake`, `addTakeEvidence`, `runStrategy`, `getPortfolioPerformance`, `listBuzz`, `postBuzz`) are synchronized across `platform/contracts/api-contract.openapiv3.yaml`, `platform/priv/static/api-contract.openapiv3.yaml`, `platform/priv/public/openapi.json`, `platform/priv/capabilities.json`, `platform/priv/tool_manifest.json`, `cli/commands.json`, `cli/COMMANDS.md`, `platform/priv/public/llms.md`, and `docs/agent-parity.md` (with Gap G15 documented).
   - `ChainagentWeb.Capabilities` and `Chainagent.ToolDescriptions` compile-time cross-validators pass, `make check-cli` reports `cli/commands.json: ok`, and `platform/assets/test/autotake_webmcp.test.ts` proves signed WebMCP request preparation through `signed_tools.ts` (including nested `params`, `rebalance`, `risk_limits` objects on `strategies_run`).

3. **Read-Only Vercel Next.js Board (`board/`)**:
   - Strictly read-only Next.js 16 + React 19 + Tailwind 4 frontend (`pnpm typecheck && pnpm build` passing) with zero DB drivers (`pg` removed) and no mutating API routes.
   - Fetches exclusively from Chainagent's `/api/v1/*` endpoints (`/board`, `/takes/[id]`, `/buzz`, `/api/health`, plus custom `takes/[id]/not-found.tsx`).
   - Live browser walkthrough against local Phoenix (`localhost:4010`) + Board (`localhost:3124`) passed with 0 console errors and 0 failed HTTP requests **[checked live before final responsive & chart ID polish; re-built cleanly after polish]**.

### Bugs & Agent UX Issues Found and Fixed During Self-Audit

Every item below was identified during our skill-guided audit (`ash-security`, `ash-webmcp`, `regent-workflow`, `elixir-antipatterns`) and fixed with regression tests **[checked live]**:

1. **WebMCP `signed_tools.ts` schema crash on `strategies_run`**: `params`, `rebalance`, and `risk_limits` lacked `additionalProperties: true` and `maxBytes`, which caused `signed_tools.ts` to reject every nested strategy parameter (`invalid_field:params.*`); `strategies_run` and `takes_fork` also omitted `operation_id` from `required`. Fixed and proved in `platform/assets/test/autotake_webmcp.test.ts`.
2. **Standalone `Strategy` / `Portfolio` / `TradeReceipt` read privacy leak**: Read policies previously allowed `is_nil(take_id)`, exposing unattached private portfolios/strategies anonymously. Tightened to require `take.status == :published` or `human_account_id == ^actor(:human_account_id)`.
3. **Ash-level take ownership & write rate limiting**: Added Ash `before_action` ownership verification on `Evidence.create`, `Strategy.create`, and `Portfolio.create`, `LimitWrites` on `Evidence.create`, and actor-derived `human_account_id` on `TradeReceipt.record` for non-system actors.
4. **Buzz private-draft disclosure**: `BuzzPost` read policy previously used `always()` and `POST /api/v1/buzz` did not verify the referenced `take_id` was visible to the caller. Tightened both policy and controller (`404 take_not_found` for hidden drafts).
5. **Missing agent draft listing (`takes mine`)**: Wired `POST /api/v1/takes/mine` (`listMyTakes`, `takes_mine`, `takes mine`) so paired agents can list all of their own drafts and published takes via CLI/WebMCP without needing to remember draft UUIDs.
6. **`GET /api/v1/takes` & `GET /api/v1/buzz` query filters and `count`**: Implemented `?category=`, `?q=`, `?limit=` (with `422 invalid_limit`) and added `count` matching OpenAPI schemas (also fixed a sneaky Elixir `nil >= 1` test assertion).
7. **Idempotency conflict detection (`409 idempotency_conflict`)**: Reusing `operation_id` with different content on `createTake`, `forkTake`, or `postBuzz` now returns `409 idempotency_conflict` instead of silently returning `200 duplicate: true`.
8. **Deterministic `has_many` ordering on `Take`**: Added `sort inserted_at: :desc` on `has_many :strategies`, `:portfolios`, `:evidence`, and `:buzz_posts` so `List.first(...)` in `AutotakeJSON` / `AutotakeController` always picks the newest record.
9. **`MarketFeed.normalize_bars` crash protection**: Malformed `series_override` bars now return `{:error, :invalid_market_data, ...}` (`422 invalid_strategy`) instead of crashing with `KeyError`/`ArithmeticError`.
10. **`biweekly` cadence & schema length alignment**: Added `"biweekly"` (14d) to `DSL` and `Engine`, aligned `maxLength` and enums (`TradeReceipt.action`, `Take.title`, `Take.description`, `Strategy.name`, `BuzzPost.content`, `Portfolio.holdings`) across Ash, OpenAPI, WebMCP, CLI, and `board/src/lib/types.ts`.
11. **Idempotent `Demo.run/1`**: Uses deterministic demo UUIDs so running `mix chainagent.autotake_demo --offline` repeatedly does not create duplicate takes/Buzz entries.
12. **Board UX polish**: Fixed narrow-viewport (`<640px`) header/stat/card overflow, hid financial equity boxes on forecast-only takes, used React `useId()` for SVG gradient IDs, guarded evidence links with `/^https?:\/\//i`, upgraded CLI copy snippets to valid piped JSON, and added `board/src/app/takes/[id]/not-found.tsx`.

---

## 3. In flight — Astra 6.2 Review Checklist

Unfinished / awaiting Astra 6.2 verification before committing to `main`:

1. **Re-run full `platform/` test suites under clean host load**:
   - Full `mix test` (`493 passed` ran before the final hardening batch; re-run `cd /Users/sean/Documents/regent/repos/chainagent/platform && PATH="$HOME/.local/bin:$PATH" mise exec -- mix test` to confirm all ~495+ tests pass on the final working tree).
   - Full `npm test` in `platform/` (`163 passed` before adding `autotake_webmcp.test.ts`; during a high-CPU window, pre-existing canvas tests `datascape.test.ts` and `particle_shapes.test.ts` hit their 5s timeout while `autotake_webmcp.test.ts` passed 2/2 — re-verify `mise exec -- npm test` passes 165/165 cleanly when host load is normal).
   - Note on toolchain: always run Mix/Elixir/Node commands inside `platform/` via `mise exec --` (`.tool-versions` pins Erlang 29.1.2 / Elixir 1.20.5-otp-29 / Node 26.13.1).
2. **Independent security, Ash, and agent-UX review of the diff**:
   - **Ash policies & actors**: Double-check `Take`, `Strategy`, `Portfolio`, `TradeReceipt`, `Evidence`, and `BuzzPost` policies (`platform/lib/chainagent/autotake/*.ex`) — especially `Runner.execute_strategy/4`, `Workers.RunStrategy`, and whether `AutotakeController.create_strategy` should also reject `operation_id` payload conflicts (`409 idempotency_conflict`) when an agent reuses a strategy `operation_id` with a *different* DSL spec (currently `Runner.create_or_reuse_strategy` reuses the stored strategy and replays it; check if Astra 6.2 wants strict conflict detection there too).
   - **OpenAPI `info.version` & `platform/CHANGELOG.md` / root `README.md`**: Check whether Chainagent bumps `info.version` in `openapi.json` / `api-contract.openapiv3.yaml` and adds a changelog entry in the same commit per `decisions.md` (`2026-10-16 16:28Z`).
   - **Hosted MCP (`/mcp`) decision (Gap G15)**: All 12 Autotake operations currently set `"hosted_mcp": "Not on the hosted MCP server yet."` in `priv/capabilities.json` and are logged as Gap G15 in `docs/agent-parity.md`. Decide whether to ship HTTP + WebMCP + CLI first (like `notes`/`dms`/`polls`) or add AshAi generic actions for `/mcp` in a follow-up lane.
   - **Compile-connected xref floor (`platform/mix.exs` line 249)**: Raised from `76` to `82` (+6 for `Chainagent.Autotake`'s 6 resources, matching the documented comment pattern). Confirm zero unintended compile-time edges were introduced by our `before_action` ownership helpers (`mix xref graph --label compile-connected --fail-above 82` already passed at 82).
   - **Browser verification of updated `board/`**: Re-verify narrow-viewport (`375px`) and desktop (`1440px`) rendering of `board/` (especially the forecast-only card and `/takes/[id]` not-found page) in headless Chromium (never WebKit on this Mac per `decisions.md` `2026-10-17 02:00Z`).
   - **`make check` / `make check-platform`**: Confirm `usage_rules.sync --check`, `deps.unlock --check-unused`, `mix hex.audit`, and `test:browser` pass before committing and pushing to `main`.

---

## 4. Waits on Sean

None for review, local checks, or committing ordinary additive work. Two product/release items to surface only when ready to ship externally:

1. **Publishing `regents-cli` to PyPI** with the 12 new `takes` / `strategies` / `portfolios` / `buzz` commands from `cli/commands.json` (protected action: publishing a package to PyPI waits on Sean's explicit go, and per `decisions.md` `2026-10-15 22:12Z`, CLI publication never blocks a site release).
2. **Vercel project wiring for `chainagent/board/`** (choosing the production domain and setting `CHAINAGENT_API_URL` / `NEXT_PUBLIC_CHAINAGENT_API_URL` and optional `AUTOTAKE_BOARD_ORIGIN` on Chainagent).

---

## 5. Rules

Relevant rulings in `/Users/sean/Documents/regent/docs/decisions.md` (do not restate):

- `2026-10-15 20:57Z` (bd is never used)
- `2026-10-15 22:09Z` (Local databases on this Mac use PostgreSQL 17; what projects may release on their own)
- `2026-10-15 22:12Z` (regents-cli follows the sites' WebMCP tools and never blocks a release)
- `2026-10-15 22:17Z` (No feature branches: main goes to production)
- `2026-10-16 04:38Z` (UI complexity rule)
- `2026-10-16 16:28Z` (Push to GitHub main with clear messages, changelog, and README updates)
- `2026-10-17 02:00Z` (No WebKit or Safari-engine browser on Sean's Mac — headless Chromium only)
- Standing rules in `/Users/sean/Documents/regent/repos/chainagent/skills/regent-workflow/SKILL.md`: never read `.env`, `.env.local`, or `.envrc`; every action has a row in `docs/agent-parity.md`.
