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
- `make check` runs every gate side by side, each writing its output to
  `platform/_build/check/<gate>.log`, then prints every gate's log, the failed ones
  last, and one line per gate, and fails when any gate failed. The gates: the
  design system's style check (`make check-style`) and the platform's `mix
  precommit` (which ends with the TypeScript typecheck, the script tests and the
  browser walk), which two run in turn because they share the build and the copied
  assets; `mix test`, which builds its own copy of the scripts; the required-fixes
  check; the command description check against the site's OpenAPI documents
  (regents-cli's checker at the commit the `Makefile` pins); the SIWA check; and
  the contracts.
  `make check-style`, `check-platform`, `check-required-fixes`, `check-cli` and
  `check-contracts` run one component.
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
