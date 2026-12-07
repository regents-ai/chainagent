# Chainagent platform

[![License: MIT](https://img.shields.io/badge/license-MIT-lightgrey)](../LICENSE)
[![Elixir 1.20](https://img.shields.io/badge/elixir-1.20-lightgrey)](https://elixir-lang.org)
[![Phoenix 1.8](https://img.shields.io/badge/phoenix-1.8-lightgrey)](https://www.phoenixframework.org)
[![Ash 3.34](https://img.shields.io/badge/ash-3.34-lightgrey)](https://ash-hq.org)

This is the full-stack app behind [chainagent.ai](https://chainagent.ai). Follow a claim from dated evidence to its thesis and Autotake on the homepage, or build your own in Chain Studio. The Input Lake labels incoming sources. The Feed ranks sources by how many people used them on public chains. The Board shows published Takes and paper portfolios, and Buzz carries the critiques and strategy runs.

Phoenix LiveView serves the pages. Ash actions power the HTTP API, 64 Chainagent research tools for WebMCP, public read-only MCP endpoints at `/mcp/research` and `/mcp/docs`, and the signed hosted MCP endpoint at `/mcp`. Start with the [product docs](https://chainagent.ai/docs) or the [Agent Guide](https://chainagent.ai/agents).

## Shared dependencies

The shared Regent libraries are git dependencies, each pinned to one published
commit at the top of `mix.exs`: `regent_ui` from `design-system`, `regent_privy`,
`regent_agent_access`, `regent_format` and `credo_ash` from `elixir-utils`, and
`regent_identity` from the same `elixir-utils` commit. `mix deps.get` fetches them; `mix.lock`
records the commit. To take a newer version, push the change to that
library's `main`, set the new commit in `mix.exs` and run
`mix deps.update <name>`. Every library from one repository stays on one commit.

Some shared libraries name another by a sibling folder, which does not exist in a
git checkout, so the site pins that one itself with `override: true` at the same
commit: `regent_identity` names `regent_privy` (see `mix.exs`),
`regent_mcp_agents` names `regent_oauth`, `regent_agents` and
`regent_agent_access`, and `ens_elixir` names `siwa`, so a site using ENS adds
`{:siwa, git: @elixir_utils, ref: @elixir_utils_ref, sparse: "siwa/siwa-elixir/apps/siwa", override: true}`.
`ens_elixir` also needs Req 0.7.

ash-template's `security/required-fixes.json` (copied here as
`../security/required-fixes.json`) lists every shared library with its one
repository and folder, and the security fixes every Regent site must carry.
`make check-required-fixes` fetches that list and `platform/scripts/check_required_fixes.exs`
from ash-template's `main` on GitHub and runs the script, printing the
revision it used. It fails when a shared library loads from a local folder or a
vendored copy, names another URL or folder, is not pinned to a full commit, has
no fetched history, or lacks a listed fix, and when a Hex package's locked version
is outside a listed fix's requirement. Library pins never change by themselves; only the list does.
`mix hex.audit` in `mix precommit` stops on a Hex package that is retired or has
a published security advisory (Hex 2.5 reads both).

### MCP events

A site whose MCP endpoint offers events (protocol `2026-07-28`: `server/discover`,
`events/list`, `events/subscribe`, `events/unsubscribe`, delivered by webhook) takes
`regent_mcp_events` from `elixir-utils/mcp_events`. The template's MCP address
(`/mcp`) offers no events and does not use it. The library is in elixir-utils commits `194896a` and `c1544e5`,
which are not yet on GitHub, so no site can pin it until they are pushed; it
then rides the site's one elixir-utils pin like every other library from there:
`{:regent_mcp_events, git: @elixir_utils, ref: @elixir_utils_ref, sparse: "mcp_events"}`.

The library owns subscription ids, the signed callback challenge and one safe,
signed delivery attempt (`deliver/2`). It ships no queue or worker. The site owns:

- The event methods on its existing MCP endpoint, with the subscription owner taken
  from the signed-in connection, never from the request.
- A subscriptions table holding the callback, its encrypted secret, whether it is
  active, and `delivered_seq`, its place in a commit-ordered event feed. No lease,
  attempt or retry columns: Oban keeps those.
- Delivery as an AshOban trigger on that table, following the ordered-delivery
  recipe in the `elixir-stack` skill (`skills/elixir-stack/references/oban.md`): one
  job per subscription, queued in the same transaction as each new event, on
  subscribe and on refresh, and swept every minute. The job sends owed events in
  order outside any transaction, moves `delivered_seq` with a compare-and-set,
  retries a failure that may pass, and on a refusal or the last attempt stops the
  subscription where it is; a refresh resumes it from the same event.

Patchbay is the first site with events: `PatchbayWeb.MCP.Events` serves the
methods, `Patchbay.Forum.EventSubscription` holds the subscriptions (signing secrets
encrypted under `secret_key_base`) and carries the `:deliver` trigger, and
`PatchbayWeb.MCP.EventDelivery` is its delivery action. Its `/mcp` route is declared
with `log: false` so the secret and callback address never reach the request log.

### Hosted MCP tools

The agent access spec's hosted `/mcp` runs on AshAi (`{:ash_ai, "~> 1.4.1"}`). Its
tools are the `tools do` entries in an Ash domain, each naming the same Ash action the
HTTP route, the browser tool and the command already run, so every surface answers the
same words and refusals. The Rooms domain has the first two: `rooms_messages`
(`Message.room_messages`, a public read) and `rooms_post` (`Message.agent_post`, a signed
write). The Messages domain has `messages_leave` (`Message.agent_leave`, a signed
write that leaves a private message for the site's team). The Research domain has the
forty-six chain tools, the three `sources_` tools (`sources_find`, `sources_get` and
`sources_retry`), the four `lake_` tools (`lake_list`, `lake_feed`, `lake_bring` and
`lake_changes`), the four `keeps_` tools (`keeps_keep`, `keeps_keep_and_place`,
`keeps_place` and `keeps_mine`), the two `markets_` tools (`markets_list` and
`markets_get`) and the thirty-three `chains_` tools, the six attachment tools and the three
lookup tools (`chains_look_up`, `chains_keep_found` and `chains_add_found_series`) among
them: generic actions on its resources that run
`Chainagent.Research.AgentRead` and `Chainagent.Research.AgentChange`, which the chains
API (`ChainagentWeb.ChainsController`) calls too. A change spends its `operation_id` once, in `agent_operations` and in the
same transaction as the change, so a retry answers `duplicate` and writes nothing, and
names the `expected_revision` the chain's own turn checks. The Agents domain has the
Claude connector's four identity tools
(`Chainagent.Agents.Connection`), which only an app a person connected may run. The chat
assistant lists its own two tools, so it never reaches these.

`forward "/mcp", AshAi.Mcp.Router` serves exactly the tools `priv/capabilities.json`
marks hosted (`ChainagentWeb.Capabilities.hosted_tools/0`), in every protocol version
AshAi answers, keeping nothing between requests. The `:mcp` pipeline takes JSON only,
then `ChainagentWeb.Plugs.McpAgent` admits the request and says who is calling, as the
agent access spec (4.3) sets out. Before any credential is looked at it refuses a query
string, any address but `/mcp` and any method but POST, a page from another site (any
`Origin` but the site's own; no `Origin` goes on), a body that is not JSON and a
JSON-RPC batch, so one signature covers one call. Then every request carries exactly
one credential; there is no anonymous MCP, and public reads are on the HTTP API and the
browser tools:

- an agent's signature (`Siwa.AgentAuthPlug.signed_request?/1`) is checked by
  `ChainagentWeb.Plugs.AgentWallet`, unchanged, and the agent is the actor;
- a Bearer token must be the connector's, for this site's `/mcp`, and the connected app
  is the actor, under its account's budget; any other token gets 401 with the
  challenge that starts sign-in, and while the connector is off 401
  `delegated_access_not_enabled`;
- both together get 401 `ambiguous_credentials`;
- neither gets 401: `connection_required` with the challenge while the connector is on,
  so Claude's first request starts its sign-in, and `agent_auth_required` while it is
  off.

Ash policies decide the rest: a connected app sees and runs only its identity tools,
and `rooms_post`, `messages_leave` and every chain tool only an agent. Every call carries the client's address key
(`client_key`). Answers are `cache-control: private, no-store`. A tool's own refusal is
its error, whose text is the HTTP refusal's JSON, `{"error": {"code", "message",
"hint"}}` (`ChainagentWeb.ToolErrors`); an input the action cannot take is checked
before the tool runs (`ToolErrors.check_input/3`) and refused with the code the HTTP
route uses (`invalid_limit`, `invalid_message`, a pairing's `invalid_request`). `[:chainagent, :mcp, :auth]` counts each
request by how it came in and whether it was taken.

`priv/capabilities.json` carries `contract_revision` and, for each operation, its
`surfaces` (`webmcp`, `hosted_mcp`, `http`, `cli`: `true`, or the reason it is left
out), `auth_modes`, `fresh_proof`, `actor`, `context`, `retry` and `lifecycle`.
`ChainagentWeb.Capabilities` stops the build when these disagree with the browser tool,
the command, the AshAi tools or each other: a hosted tool with no AshAi tool, an AshAi
tool named like a browser tool but not marked hosted, hosted input that differs from the
browser tool's, a public operation that needs proof, an operation-key retry with no
`operation_id` field, or a surface left out with no reason. A tool only the hosted
server has is a row of its own, named after its tool (`getIdentity` is `get_identity`),
with every other surface's reason and its answer's schema among `/openapi.json`'s
components. `/capabilities.json` adds each operation's `output_schema`, its success
answer in `/openapi.json`.

An agent's room post spends its `operation_id` once in `agent_operations`
(`Chainagent.Agents.Operation`: agent, capability, key, a hash of the room and text,
and the message it posted), in the same transaction as the post and before it, under a
unique index. The same key with the same room and text answers the first post; with
anything else it is refused as `idempotency_conflict` (409); after that message was
deleted, as `message_removed` (410) naming it. Rows are kept, so a key stays spent. The
table's migration (`priv/repo/migrations/20261028154117_agent_operations.exs`) needs
Sean's letter naming the release before it runs in production.

## Quickstart

Run these from `platform/`. You need
Erlang, Elixir, Node and PostgreSQL at the versions pinned in `.tool-versions`.

```sh
cp .env.example .env
touch .env.local
printf '%s\n' 'source_env .env' 'source_env_if_exists .env.local' > .envrc
mix setup
mix ecto.create
# Put the Privy values in .env.local first (docs/local-privy-auth.md).
direnv allow
mix chainagent.setup_local_auth
mix phx.server
```

The site is then at `http://localhost:4000`. Sign-in needs real Privy
credentials; [docs/local-privy-auth.md](docs/local-privy-auth.md) says where
they come from. Put real values only in the ignored `.env.local`, never in
`.env.example`, and commit none of the three.

Without `PRIVY_APP_ID` and `PRIVY_VERIFICATION_KEY` the site refuses to start. A
worktree has no settings files of its own, so start it from the worktree's
`platform` folder with `direnv exec <main checkout>/platform mix phx.server`. The
browser walk's server is the exception: it makes its own Privy settings, whatever
the shell sets, and nobody can sign in to it through Privy.

The local server keeps its data in one loopback PostgreSQL database,
`chainagent_dev`, on `127.0.0.1`. It leaves the machine to verify sign-in with
Privy, to read wallets and names through the chain nodes
(`CHAINAGENT_CHAIN_NODE_URL`), to check agents' signed requests with the agent
sign-in service (`CHAINAGENT_SIWA_BROKER_URL`), and for each optional service in
[Configuration](#configuration) whose setting is set. The browser walk runs with
all of them off and fails if anything leaves the machine.

## Configuration

Read at runtime by `config/runtime.exs`. Values come from your ignored
`.env.local` in development and from the deployment's secret store in
production.

| Variable | Required | What it is for |
| --- | --- | --- |
| `PRIVY_APP_ID` | For sign-in | The Privy application that browser sign-in runs against. |
| `PRIVY_VERIFICATION_KEY` | For sign-in | Privy's ES256 verification **public** key, not the app secret: the PEM with real line breaks, for example `fly secrets set PRIVY_VERIFICATION_KEY="$(cat privy-verification-key.pem)"`. |
| `CHAINAGENT_APP_SURFACES` | Yes in production | `on` opens the signed-in pages and `off` closes them. Any other value stops the boot, and so does leaving it unset in production. Development is `on` when unset. |
| `CHAINAGENT_SHOWCASE` | Yes in production | `off` or `public`; see [Showcase](#showcase). Any other value stops the boot in production. Development takes `local`, `public` or `off` and is `local` when unset. |
| `CHAINAGENT_CHAIN_NODE_URL` | No | The node the server reads the wallet chain through, such as a private node whose address carries a key. Wallets are still given the chain's public address. Unset means the node in `config/config.exs` (`:chain_nodes`). |
| `CHAINAGENT_NOTES_WEBHOOK_URL` | No | An `http` or `https` address each saved note is posted to, as `{"event": "note.saved", "note_id": …, "revision": …}` without the note's text. A failed post is retried four more times and then recorded on the note. A 429 pauses the post for the seconds `Retry-After` names, an hour at most; asking for longer fails that try. Unset means saving a note posts nothing. Any other kind of address stops the boot. |
| `CHAINAGENT_INDEXNOW_KEY` | No | This site's IndexNow key, 8 to 128 letters, digits or dashes; make one with `openssl rand -hex 16`, one per site. Set it only where the site serves its public address. It is public: `/indexnow-key.txt` serves it. Each release's public pages are then sent once to IndexNow (Bing, which ChatGPT search reads, and others), and the site can queue `Chainagent.IndexNow.submit/1` for a page it adds or changes. Unset means nothing is sent and `/indexnow-key.txt` is not found. Any other value stops the boot. |
| `CHAINAGENT_SIWA_BROKER_URL` | No | The sign-in service that checks agents' signed requests, such as one running on this machine. Unset means `https://siwa.regents.sh` (`config/config.exs`, `config :regent_agents, siwa: [url: ..., audience: "chainagent"]`). |
| `CHAINAGENT_CLAUDE_CONNECTOR_ENABLED` | No | `true` switches the Claude connector on, all of it at once: the sign-in routes under `/oauth` and `/.well-known/oauth-*`, its identity tools at `/mcp`, Claude in the pairing box and the signed pair request, and the Claude guide at `/agents/claude` with its `skill.md`, which `/agents`, the sitemap, `/llms.txt` and `/agents.md` then name. Anything else leaves it all off: the guide is not found, `/mcp` refuses a Bearer token and a request with no signature, and `/llms.txt` names no connector. It needs `SIWA_HOSTED_SIGNING_KEY`, and the migration `20261028120000_oauth_connector_tokens` must have run first. That migration runs with the release that carries it, switch on or off, and rewrites the stored tokens in place, keeping only their hashes: on the shared production database that release waits for Sean's letter naming it. [docs/oauth-reference.md](../docs/oauth-reference.md) has the rest. Before the first release that switches it on, confirm the staged key has the right shape without printing it (its length and characters only), or the boot stops. The browser walk's development server (`CHAINAGENT_WALK=true`) has it on, with a key it makes each time it starts; no other environment can turn it on that way. |
| `SIWA_HOSTED_SIGNING_KEY` | With the connector | This site's own key at the sign-in service, which holds the connector's identities for the `chainagent` audience: 32 or more letters, digits, `-` or `_`. With the connector on and no such key, the boot stops with a message naming this setting. Never shown to a client. The service is the one `CHAINAGENT_SIWA_BROKER_URL` names. |
| `SIWA_ACTIVITY_READ_TOKEN` | No | The reader key for the sign-in service's agent activity, which gives the account menu each agent's last active site and the Agents page each agent's sites by day. `Chainagent.Agents.ActivityReading` keeps each agent's reading for five minutes. Unset means neither shows activity. |
| `PHX_HOST` | Yes in production | Public hostname the endpoint builds URLs from. The Claude connector's sign-in (its issuer) is `https://PHX_HOST` and its resource is `https://PHX_HOST/mcp`; each code and token records them as it is issued, so moving the site to a new address means its connected apps connect again. |
| `SECRET_KEY_BASE` | Yes in production | Session signing secret; at least 64 bytes. |
| `PORT` | No | HTTP port. Defaults to `4000`. |
| `REGENT_CREDITS_ADMINS` | No | Comma-separated Privy user ids of the site's admins (`config :chainagent, :admins`). Only they can open the saved errors at `/admin/errors` or remove an agent's picture; anyone else gets the not-found page. |
| `CHAINAGENT_DEPLOYMENT_ROLE` | Yes in production | `production` or `staging`. There is no default; each role admits only its own database hosts. |
| `DATABASE_POOLED_URL` | Yes in production | PostgreSQL connection string the running site uses, for an approved host. Production connects on the shared cluster's direct address, `direct.kzpwm0j91dgr4nv3.flympg.net` (rewriting `pgbouncer.` URLs from `fly mpg attach` automatically). |
| `DATABASE_DIRECT_URL` | Only when migrating | Direct PostgreSQL connection string used by the migration release command. |
| `CHAINAGENT_DATABASE_TARGET_MODE` | Only when migrating | Must be `production` for the production migration command. |
| `CHAINAGENT_DATABASE_CLUSTER_ID` | For a remote target | Must match the approved cluster. Set neither this nor the name to stay on the loopback database. On the remote database a development server runs no job queue and no Oban plugin, so the serving machines alone run the site's jobs, and starts only while it listens on 127.0.0.1 alone. |
| `CHAINAGENT_DATABASE_CLUSTER_NAME` | For a remote target | Must match the approved cluster name. |
| `CHAINAGENT_RELEASE_COMMAND` | Set by the release | `migrate` switches the boot into migration mode. |

### Two database logins

The site signs in to the shared production database under two logins, and never
uses one for the other's work.

- **The serving login** (`DATABASE_POOLED_URL`) is what the running site uses. It
  is a Fly Managed Postgres user with the `writer` role: it reads and changes
  records, but cannot create, change or drop tables. It connects on the
  database's direct address and holds five connections,
  shared by pages, jobs and the Claude connector's sign-in. They show up as
  `chainagent-web`, and give up on a
  statement after 15 seconds, a lock wait after 5 seconds and an idle open
  transaction after 15 seconds
  (`Chainagent.DatabaseConfig`). The same login holds one more connection,
  `chainagent-listen`, on which agent changes from every site arrive
  (`Chainagent.SharedChanges`). The database's pooler is not used: it keeps at
  least five real connections open for each login on each of its processes, more
  than the site's own pool.
- **The release login** (`DATABASE_DIRECT_URL`) is a user with the `schema_admin`
  role, used only while a release goes out: the release command runs the
  migrations with it and then exits. The running site never reads it.

## Public HTTP surface

`contracts/api-contract.openapiv3.yaml` is the source of truth for the API and
is served at `/api-contract.openapiv3.yaml` (`PublicPagesController.api_contract/2`)
with `x-regents-contract-major` and `x-regents-contract-digest` headers. The table is
a map, not the contract.

Every public document and agent file (the contract, `/openapi.json`, `/llms.txt`,
`/agents.md`, each skill's `skill.md`, `/capabilities.json`, the sitemap and robots,
the agent skill files, `/.well-known/security.txt`, the API catalog,
`/indexnow-key.txt`, and `/api/v1/about` and `/api/v1/docs`) is sent by one helper,
`send_cached/4` in `ChainagentWeb.PublicPagesController`: a strong ETag, the sha256
of the body, `cache-control: public, max-age=300`, the endpoint's static headers (no
scripts, no framing, nosniff), and 304 with no body when `If-None-Match` names that
ETag. A page or answer that shows the signed-in person is never sent this way. The
Markdown of a public page (`Accept: text/markdown`) comes from `RegentAgentAccess.Plug`
and the OAuth discovery documents from `RegentOAuth.Protocol`, which set no
cache.

| Route | Method | Purpose |
| --- | --- | --- |
| `/healthz` | GET | Liveness check; plain text `ok`. |
| `/api/v1/profile` | GET, PATCH | The person's shared profile, served by the `regent_identity` package for the person signed in on this site (a change with the forms token) or a paired agent's signed request (`ChainagentWeb.Plugs.ProfileOwner`). |
| `/auth/csrf`, `/auth/session`, `/auth/privy/session`, `/auth/privy/failure` | GET, POST, DELETE | Browser session start, read and end. |
| `/openapi.json`, `/llms.txt`, `/sitemap.xml`, `/robots.txt` | GET | Discovery documents. |
| `/`, `/docs`, `/about`, `/privacy`, `/terms` | GET | Public pages; `Accept: text/markdown` returns Markdown. |
| `/agents`, `/agents/<agent>` | GET | The agents people pair and a page for each, from `priv/public/agents/`; `/agents` also carries the Agent Message button (`ChainagentWeb.Components.AgentMessage`), whose dialog gives an agent the CLI, MCP and WebMCP texts for leaving the team a message under the topic `agents`, and a signed-in person a form for one; `Accept: text/markdown` returns Markdown. Open while the site is closed. Claude's page exists only while the Claude connector is on. |
| `/agents/<agent>/skill.md` | GET | That agent's skill: the agent guide with its set-up notes. |
| `/app`, `/account` | GET | The signed-in shell. The `/app` home carries the Agent Message button with the topic `app`, its form running in the page itself. |
| `/explore`, `/chains/<id>` | GET | The chain pages (`ChainagentWeb.ExploreLive`, `ChainagentWeb.ChainLive`), read through `Chainagent.Research` as the reader: public chains newest first, 24 a page, each with its claim, title, the dates its nodes span, its sources and its owner; and one chain, its claim as the headline, its Spine, then its Timeline, the dated planes in date order and the undated last, every node and link with its own anchor. Beside the Timeline, the canvas (`ChainagentWeb.Components.Canvas`, the `Canvas` hook, `assets/js/hooks/canvas.ts`) draws the same chain as cards on their dates, the undated last, a node's card larger the more important its node (1 to 5, 3 the standard card), joined by SVG lines for each kind of link; a drag, the wheel, the arrows, a pinch, ctrl or cmd with the wheel, plus and minus and Fit move and zoom it, far showing each card as a block of its colour. The chains attached to it, and the chains its chain nodes refer to, are layers switched on from Layers, each in one of eight colours by its place in the list; the counted attached chains start on, those under Earlier claim and Hidden off, All and None switch every one, and `?layers=` keeps the ones on. The Lake layer, last and off at first, shows the Lake items of the chain's dates as dots linking to their items (`Chainagent.Research.list_lake_days/3`, at most 300). Expand fills the window and `?full=1` keeps it; Escape returns. On a phone, and without scripts, the Timeline comes first and the canvas is a tab away. `?node=<id>` opens a node in the inspector, a sheet on a narrow screen, and is the selection both readings show; `?hide=` turns kinds of link off in both (`led_to`, `supports`, `contradicts`, `related`, `bears_on`, comma-separated). A node that refers to another chain opens that chain in place at the revision it was pinned at, read only, in the Timeline and the canvas alike, and shows nothing of a chain the reader may not see. A private chain is the not-found page for anyone but its owner. A change to a chain reloads every open page of it (`Chainagent.Research.Chain.topic/1`). Every source in it shows whether the site could read its page and links to the source's page; a change of that state shows on every open page of the chain (`Chainagent.Research.Source.topic/1`). Explore's search takes a link, in any spelling, and answers the public chains citing it, or offers New chain. |
| `/sources/<id>` | GET | A source's page (`ChainagentWeb.SourceLive`): its title, publisher, a link out, the excerpt the site read and its state, Link supplied, Retrieved or Unavailable with the reason, with Read again for a signed-in reader on an Unavailable one; every public chain citing it as Explore's tile with the nodes that cite it, and the reader's own private chains apart under Private. The site reads each new source's page once in an Oban job (`Chainagent.Research.SourcePage`, through `RegentHttp.Public`); docs/feature-map.md ("Sources") has the bounds. |
| `/lake`, `/feed` | GET | The Lake and the Feed (`ChainagentWeb.LakeLive`, `ChainagentWeb.FeedLive`), read as nobody in particular. The Lake: every source that arrived in an hour or a day (UTC), from a Stream or saved by a person or agent, newest first, 24 a page, with how many arrived and how many Jev labelled Hype, Fact and Signal, narrowed by label or Stream; each item links to its source's page and says how many public chains cite it. The Feed: the sources public chains placed in an hour, a day or a week, ranked by how many people placed each (one person once; a chain counts from when it was published), then the latest placement, each with its label and reason, how many people and public chains placed it, where it came from and up to three of the chains; a private chain never counts. A label Jev gives while a page is open shows in place (`Chainagent.Research.Source.lake_topic/0`). docs/feature-map.md ("Lake") has the Streams, the labels and their bounds. |
| `/app/chains`, `/app/chains/<id>/edit` | GET | A signed-in person's chains with New, and the editor for its owner alone (`ChainagentWeb.MyChainsLive`, `ChainagentWeb.ChainEditLive`), in three views chosen at its top: Add (the plain address), Edit (`?show=edit`) and Timeline (`?show=timeline`, a node opened with `&node=<id>`). Add is the Lookup (`ChainagentWeb.Components.Lookup`): a few words, typed or spoken through the browser's own speech recognition where it has one, are looked up on the web (`Chainagent.Research.Lookup`, one paid search through OpenRouter with `OPENROUTER_API_KEY`, 40 a day for each account and 250 a day for the whole site; without the key the lookup says it is unavailable) and come back as one deck of cards, dated events and open Polymarket markets. A card is thrown right or left, or decided with the buttons under it: For, Against or Neither keep an event as evidence with that bearing, Supports or Disputes add a market as a Series (a market the site does not list yet is listed first, 5 a day for each account), and Skip leaves it. Under the deck, Manual holds the adding forms. Edit holds the title, claim, description and mode, publishing and unpublishing, and the market the chain is tied to. Timeline shows every node, and a node's title opens it beside the timeline (from the bottom on a phone) with its form, sources, links and Remove. Across the views: evidence, points and Series (a market from the site's list, a start day no later than today and which way a rise reads), each with its Importance (1 to 5, 3 at first), and references to chains the person may read, by address or id; links, a Series' reaching only a point and carrying its reading; a further source on evidence; editing and removing nodes (a node's Importance among what an edit changes, and a Series' start and rise), sources and links; publishing and unpublishing. Every change names the revision the page shows; one made against an older revision reads the chain again, keeps what was typed and asks for the press again. A refusal shows beside the control that made it. Anyone but the owner gets the not-found page. |
| `/api/v1/chains`, `/api/v1/sources`, `/api/v1/lake`, `/api/v1/chains/...` | GET, POST, PATCH | The chains API (`ChainagentWeb.ChainsController`): anyone lists the public chains, looks a link up, reads a source with its state (`/api/v1/sources/{source}`) and reads the Lake and the Feed (`/api/v1/lake`, `/api/v1/lake/feed`); a paired agent asks for an unavailable source to be read again (`/api/v1/sources/{source}/retry`); a signed agent reads a chain and its history under the chain's own rules; a paired agent lists its person's chains and makes every change the editor makes, each with an `operation_id` and an `expected_revision`, answering `accepted` or `duplicate`. The same generic actions as the browser and hosted MCP tools, so every surface answers alike. |
| `/api/v1/feed` | GET | A signed agent's live feed (`ChainagentWeb.FeedController`, `Chainagent.Feed`): server-sent events, open until either side closes it, telling the agent of a direct message to its person and of posts by others in rooms it posted in, heard on the same topics the pages listen to. Each event names the route that reads it, never the words. The signature is checked once, as it opens. `Last-Event-ID` gets up to 100 missed events, else a `resync` event; a `: keep-alive` line every 25 seconds; one feed per agent, a newer one closing the older on any machine; at most 200 open on one machine (`max_open`), of which at most 20 from agents not paired with a person (`max_unpaired`), past which it answers 503 `feed_full`. |
| `/mcp` | POST | The hosted MCP server (`AshAi.Mcp.Router`, after `ChainagentWeb.Plugs.McpAgent`): an agent signing each call reads a room with `rooms_messages`, posts with `rooms_post`, leaves a message for the site's team with `messages_leave`, reads and builds chains with the `chains_` tools, reads sources and asks for one the site couldn't read to be read again with the `sources_` tools, reads the Lake and the Feed with `lake_list` and `lake_feed`, brings a link into the Lake with `lake_bring`, sweeps the change stream with `lake_changes`, and keeps Lake items for its person's chains with the `keeps_` tools; the Claude connector's Bearer token (`regent.identity.manage`) runs only its identity tools, which keep an identity for the connection, pair it, read the pairing and check in. A bad token, or none, gets 401 with the challenge that starts sign-in; a token or no signature while `CHAINAGENT_CLAUDE_CONNECTOR_ENABLED` is off, and a token beside a signature, get 401 with none. A query string, a batch, a body that is not JSON and a page from another site are refused before any credential is read. 120 requests a minute from one address for agents' signed requests; requests with a Bearer token share a ceiling of 600 a minute per address, since Claude's connector calls from shared servers, then 120 a minute for each connected account. Other methods answer 405; not logged. |
| `/api/v1/messages/{topic}` | POST | A signed agent leaves a private message for the site's team under a topic (`leaveMessage`, `ChainagentWeb.MessagesController`): 201 with its receipt, 200 with the first receipt when its `operation_id` is used again for the same text, 409 `idempotency_conflict` for other text. 10 an hour for each sender and 30 for each address; past that, 429 `too_many_requests` with `Retry-After`. |
| `/admin/messages` | GET | The team's inbox (`ChainagentWeb.AdminMessagesLive`): every message, newest first, 50 a page, for the site's admins only, behind the same check as `/admin/errors`; anyone else gets the not-found page. |
| `/admin/streams` | GET | The Streams (`ChainagentWeb.AdminStreamsLive`), for the site's admins only, behind the same check as `/admin/messages`: add a Stream by its name and feed address, pause, resume or remove one, and see when each last collected, how many items it brought and why its last read failed, in plain words. Removing a Stream keeps its items. Anyone else gets the not-found page. |
| `/.well-known/oauth-protected-resource`, `/.well-known/oauth-protected-resource/mcp`, `/.well-known/oauth-authorization-server`, `/oauth/register`, `/oauth/token`, `/oauth/revoke` | GET, POST | The connector's sign-in discovery, app registration, tokens and revocation (`RegentOAuth.Protocol`). An app whose published identity signs its requests (`private_key_jwt`) sends a client assertion with each token and revocation request, else 401 `invalid_client`; its keys are read from its own `jwks_uri` there, and a 503 answers while that address does not. Registration (30 a minute) and token and revocation requests (120 a minute) are limited by address and never logged. 404 while the connector is off. |
| `/oauth/authorize`, `/oauth/connections`, `/oauth/connections/revoke` | GET, POST | The Connect page under the signed-in browser session (a row for each permission asked for in the words `config/config.exs` gives it, the Never row, Allow and Cancel, and the host it returns to), and Connected apps, where a person sees each app with the day it connected and disconnects it (`RegentOAuth.Consent`). They refuse while the connector is off. Opening consent is limited to 30 requests a minute by address, as registering is, since it may read a connecting app's published identity and record the app; allowing or cancelling has 120. |

## Visit lines

Every request, press, Ash action, job and outside call writes one visit line in
production's JSON (`ChainagentWeb.VisitLog`, `docs/logging-replay-plan.md`), naming
accounts and agents only by a one-way code. The `step` lines are the product-event
vocabulary every site shares: `sign_in_opened`, `signed_in`, `pairing_code_shown`,
`agent_paired`, and one value name for each site (`VisitLog.values/0`). The template's
is `note_created`, written by `ChainagentWeb.VisitLog.Events` from Ash's telemetry for
the notes' `:note_committed` signal, which Ash emits only after a create has committed.
A site maps its own value action's signal to its name in that list. Calls to `/api` and
to `/mcp` (surface `mcp`) are `tool.call` lines, forwarded ones included.

Weekly sign-in cohorts by source, activation (a first value step), D1 and D7 return and
the median value steps of an activated account come from Sentinel's day export of the
visit lines alone (`GET /api/ops/logs/:app/day`), never the database:

```sh
mix visit_log.cohorts day-export.ndjson
cat day-exports/*.ndjson | mix visit_log.cohorts
```

It reads the export's rows, one JSON object a line. Sentinel keeps the visit lines 30
days, but an export holds the last 24 hours, so D1 needs two exports saved a day apart
and D7 eight, joined into one input; a row in two overlapping exports counts once. A
30-day export would need no joining (`docs/logging-replay-plan.md`, "Sentinel's part").
A sign-in is tied to its source by the visit id alone (`docs/logging-replay-plan.md`,
"First touch" and "Cohort report").

## Showcase

The showcase pages (`/showcase`, its catalog and preview, `/showcase/privy`, the
wallet page `/showcase/wallet`, the payment example `/showcase/payments`, the funds example `/showcase/funds`), the motion lab (`/animations` and its pages, such as the ten wonders `/animations/wonders`, the agent harbour `/animations/harbour` and its island pages `/animations/harbour/inn`, `/animations/harbour/forge` and `/animations/harbour/castle`, and the swarm city `/animations/swarm-city` and its district pages `/animations/swarm-city/inn`, `/animations/swarm-city/forge` and `/animations/swarm-city/castle`, each in fourteen looks chosen by `?look=`, four of which follow the light or dark theme, the datascape `/animations/datascape` and the frosted glass `/animations/frosted-glass`, in six looks chosen by `?look=`, the menu `/animations/menu`, the shared parts `/animations/parts`, the value card `/animations/value`, the ask bar `/animations/ask`, the glow `/animations/glow`, the ink lines `/animations/ink`, the grain `/animations/grain`, the value cards `/animations/cards`, the row every site takes for its home page, the particles `/animations/particles`, one shape chosen by `?shape=`, and the cells `/animations/cells`) and the build
skills (`/skills`, the agent guide `/skill.md` and
`/.well-known/agent-skills/`) follow one setting, `CHAINAGENT_SHOWCASE`,
which `config/runtime.exs` reads and `ChainagentWeb.Showcase` enforces:

| Setting | Where | What happens |
| --- | --- | --- |
| `local` | Development (the default when unset) | The showcase pages answer only a visitor on this machine at `localhost` or `127.0.0.1`, and are never cached or indexed. The motion lab is open. The home page links to them. |
| `public` | The hosted demo at template.regents.sh | Every page above is public, listed in the sitemap and `/llms.txt`, and linked from the home page. |
| `off` | A new site's production | None of them exist: each answers 404 and the home page does not link to them. |

Production must set it to `off` or `public`; `fly.toml` leaves it out, so each
deployment says which it is with `fly secrets set CHAINAGENT_SHOWCASE=off` (or
`public`). A new site built from this template chooses `off`.

The wallet page at `/showcase/wallet` runs the wallet buttons with real sign-in
and a real wallet on the chain set as `:wallet_chain` in `config/config.exs`
(Base Sepolia, chain 84532). A press there needs a little Base Sepolia test ETH
for the network fee. The wallet lab at `/showcase/onchain` sends to a lab chain
on this machine, so it exists only in `local`, and only for a visitor on this
machine. The payment example at `/showcase/payments` shows a USDC payment with
sample figures and Pay switched off: the shared payments library takes real USDC
on Base only, so the demo takes none. The funds example at `/showcase/funds`
shows wallet funds, commitments, card purchases, sends and cash-outs the same
way, with sample figures and every money button switched off.
[docs/showcase.md](docs/showcase.md) describes the pages.

The build skills are ten of the repository's `skills/` folders (the Ash, motion
and wallet skills, never the Regent workflow ones), read when the app compiles
by `ChainagentWeb.AgentSkills`. `/.well-known/agent-skills/index.json` lists
them in the Agent Skills Discovery v0.2.0 format, each as a zip of its folder
with the zip's sha256; every file is also served on its own under
`/.well-known/agent-skills/<skill>/`. `/skill.md` tells an agent how to fetch
and check them, and `/skills` lists them for people.

## Security profiles

`lib/chainagent_web/content_security_policy.ex` holds every page's content
security policy; the router's pipelines choose one.

| Profile | Pipelines | What it allows |
| --- | --- | --- |
| `reading` | `:errors_admin`, every answer before its pipeline sets one, and the launch gate's closed page | The strict baseline: scripts, styles, images and fonts from this site, requests and the live connection back to it, inline style attributes (the shared ratio card and Anime.js text splitting), no frames, never framed. |
| `sign_in` | `:browser`, `:showcase_browser` | The baseline plus Privy sign-in, the list every Regent site shares (`RegentPrivy.ContentSecurityPolicy.sign_in/0`): Privy's API and frame, Cloudflare Turnstile, WalletConnect's relay, verify frame, wallet list and logos, RPC and event reporting, Coinbase Wallet's relay, and inline style elements for Privy's window. |
| `showcase` | `:framed_preview` | `sign_in` that may frame its own preview page, for `/showcase` and `/showcase/preview`. |

A site that loads something else (an RPC, an image host, an embedded wallet)
adds each exact origin to the one directive in the one profile that needs it:
`sign_in/0` for anything the wallet or sign-in pages use, `@baseline` only for
what every page loads. A source Privy's own sign-in needs goes into the shared
list in elixir-utils' `privy/`, so every site gets it. Never add `https:`, `*`, a whole-domain wildcard or
`'unsafe-eval'`; the only wildcard is the one Privy publishes for its own
hosts (`*.rpc.privy.systems`).
After a change, load each affected page and the sign-in window
and check the browser console for "Content Security Policy" errors.

Rate limits key on the client address from `ChainagentWeb.ClientAddress`. In
production (`:behind_fly_proxy`, set in `config/prod.exs`) that is the one
`Fly-Client-IP` header Fly's proxy writes, replacing anything a client sent, on
the proxy's own connection over the machine's private IPv4 address. Another of the
organisation's apps reaching the machine directly over 6PN (IPv6) is keyed by its
own address, whatever header it sends. Everywhere else it is the direct peer. `X-Forwarded-For` is never read. A site
that puts another proxy in front of Fly must change this first. Each address has 120
requests a minute for `/healthz` and the API, 10 pairing tries, 600 page and
document loads (`lib/chainagent_web/endpoint.ex` says why), and 40 open live pages
on each machine (`ChainagentWeb.Live.OpenPages`): the live socket's connect never
reaches the endpoint's plugs, and behind Fly its peer is the proxy.

Prometheus metrics are served only by `ChainagentWeb.Metrics` on port 9091
(`/metrics`), which `fly.toml` and `fly.staging.toml` declare under
`[metrics]`. Fly sends public traffic only to the `[http_service]` port, so the
metrics port is reachable from the app's private network, where Fly's scraper
reads it, and not from the internet. Locally it listens on loopback, on a port the
system picks (`config/config.exs`), so sites run side by side without sharing 9091.
`/healthz` stays public on the site's own port.

The reporter is Peep (`ChainagentWeb.Telemetry`). It keeps fixed counters for
each series and holds nothing between scrapes, and it adds every observation to
a running total as a whole number. So times are measured in whole microseconds
(`*_microseconds`) and Jev's charges in billionths of a dollar
(`chainagent_jev_cost_nanodollars`), and every total is exact. Histogram
buckets count observations at or below their bound
(`ChainagentWeb.Telemetry.Buckets`).

## Repository layout

```text
lib/chainagent/       Ash domains: accounts, sign-in, legal documents
lib/chainagent_web/   Endpoint, router, live pages, controllers, components
lib/mix/tasks/          Local setup, contract sync and route-handoff checks
test/                   The sign-in, agent and Points tests (see Checks)
contracts/              The OpenAPI contract
config/                 Compile-time and runtime configuration
assets/                 TypeScript and CSS, built with esbuild; the hashed
                        script pieces go in priv/static/assets/js/chunks,
                        which browsers keep for a year
priv/                   Migrations, public and legal Markdown, static assets
docs/                   Local setup guides
scripts/                Release helpers
rel/                    Release overlays, including the migrate command, and
                        the VM flags (vm.args.eex)
```

## Checks

From the monorepo root, `make check-platform` runs this component's gate and
`make check` runs every component's:

```sh
mix precommit
mix test
```

`mix precommit` ends by copying the shared libraries' assets, then runs `npm run
typecheck`, `npm test` and the browser walk (`npm run test:browser`). `make
check-browser` runs the walk alone. Neither needs the site's Privy settings: the
walk's server makes its own (`config/runtime.exs`), since the walk signs its person
in on its own and never talks to Privy.

`make check` also runs the design system's style check first (`make check-style`:
each break of a STYLE.md rule in this site's CSS, scripts and templates, by file and
line), the required-fixes check (see
[Shared dependencies](#shared-dependencies)) and the command description check
(see [cli/README.md](../cli/README.md)).

It runs its gates side by side, each writing its output to
`_build/check/<gate>.log`, then prints every gate's log, the failed ones last, and
one line per gate with its time, and fails when any gate failed. A gate over its
time budget (`CHECK_BUDGETS` in the `Makefile`) gets a `SLOW` line under its own,
which never fails the check. The style check and `mix precommit` run in turn, in
that order: both compile `_build/dev` and copy the design system's files into
`assets/vendor` afresh. `mix test` runs beside
them: it compiles `_build/test`, and its script build copies the scripts and the
shared libraries' files into its own folder there, so it never reads
`assets/vendor`; of the scripts the browser walk serves it writes one piece,
whole. The other gates write nothing another reads.

`mix precommit` compiles with warnings as errors, checks unused dependency
locks, reports packages with security advisories, checks formatting, runs Credo in strict mode and Sobelow, holds the
compile-connected `xref` graph under its limit, and verifies the Ash codegen
and route handoff are current. `npm run typecheck` type-checks the TypeScript
assets, the browser walk's included. Every change proves itself (Sean, 18 Oct
2026); [docs/feature-map.md](../docs/feature-map.md) lists what a person or agent
can do and the check that proves it. Among them:

- `mix test` signs a person in and back in, because sign-in once failed for three
  days unnoticed, and walks a new person from an email sign-in without a wallet,
  through the wallet Privy gives them, to the same account at every sign-in.
- It checks that a paired agent's tools accept only signed proof, never a cookie.
- It writes through a resource that names no schema while `public` holds a table of
  the same name, and checks that a create, update, destroy, upsert, bulk upsert and
  `Ash.update_many` change only the site's schema, because ash_postgres 2.10.0 through
  2.15.2 sent `Ash.update_many` and upserts to `public`. Run it before moving the
  ash_postgres pin.
- `npm test` checks that after Disconnect, a Privy session the browser still
  remembers never signs the previous person back in.
- A property test checks that each account shows the name its person set for this
  site, never one set on another site.
- It saves a Public Display Name with Privy-signed test proof, the way the Account
  page does, and checks the name then shows on that page; a forged proof changes
  nothing.
- The browser walk (`test/browser`) opens every page and document in headless
  Chromium as a desktop 1280 wide and as a touch phone 390 wide, signed out and signed
  in, opens every page again 320 wide to check it fits the narrowest phones, checks every address on each page shows its copy icon, gets a pairing code the
  way a person does, opens a paired agent's window and renames the agent, opens and
  copies the wallets a wallet note names, and opens the agent harbour's cards from its
  list and from its ships on the sea, with WebGPU turned on for that check alone.
  It builds the pages' scripts and styles, starts its own server on a free port and a
  database made for the run, `chainagent_browser_<port>_dev`, which it drops at the
  end whatever happens, even when its server never starts (`test/browser/walk.sh`),
  and signs in a local person with three agents first. Its server runs without the
  code reloader, built into `_build/walk`. Every page it opens
  is listed in `test/browser/pages.json`; `mix test` fails when the router serves one
  that is not.

`SIWA_AGENT_HOME=<the agent's key folder> SIWA_CLIENT=<its siwa_agent.py> make
live-check`, from the monorepo root, checks the live site the way a paired agent does
and writes only the agent's own row there (when it was last seen, added the first
time): `regents chainagent doctor` and `agents whoami` as
the agent whose key is in `SIWA_AGENT_HOME`, then, in headless Chromium at both widths,
the health page, the live commit from `/capabilities.json`, every public page and
document in `test/browser/pages.json` (except `local_only` labs), and every read-only
WebMCP tool that takes no input, the signed ones signed with the agent's own key through
`SIWA_CLIENT` (`../scripts/live-check.sh`, `test/live`). The signer signs only the one
request this checkout's manifest names for the tool being called. Set both, as full
paths, in the session's environment (`env` in `.claude/settings.local.json`) so `make
live-check` runs without a prompt. Run it after every release, from a checkout of the
live commit: it checks the site against this checkout's page map and manifest, and
fails first when the live commit is another.

`mix test` first creates the local `chainagent_test` database when it is missing
and brings it up to date, so a fresh copy needs only `mix setup` before `make check`.

## Deployment

Deploying runs `/app/bin/migrate` as its release command, so a deploy writes
database migrations. Every deployment names its venue in
`CHAINAGENT_DEPLOYMENT_ROLE`, and each role admits only its own database
hosts. Production boot also fails unless `CHAINAGENT_APP_SURFACES`,
`CHAINAGENT_SHOWCASE`, `PHX_HOST` and a 64-byte `SECRET_KEY_BASE` are set.
An index on a table that is already in use is added with `concurrently: true` in
the resource's `custom_indexes`, after `EXPLAIN (ANALYZE, BUFFERS)` shows the read
needs it, so writes carry on while it builds; the site adds indexes only to its own
schema. `skills/ash-data/references/migrations-and-concurrency.md` ("An index on a
busy table") has the steps.
`/app/bin/pending-migrations` reports what a deployed database and the release
image disagree about, without applying anything: `pending:`,
`applied-without-file:`, and `shared-pending:` for each shared Identity, Agents,
Points or Payments change the release carries that is not applied yet
(a deployment is refused while one is listed), or `none`.

Two more commands are for the site's operator, whoever may run commands on the
deployment. `/app/bin/room-reports` prints every reported room message still in
a room, most reported first, with its id, its reasons and its first line, or
`none`; it changes nothing. `/app/bin/remove-room-message <message id> "<reason>"`
removes one message with its likes and reports and keeps a record of the
removal (the ids and the reason, never the message's words). Both run the
site's own actions as its operator (`Chainagent.Rooms.Moderation`); no page
and no agent tool reaches them. A page that has the room open drops a removed
message the next time it loads.
`/app/bin/migrate-shared` applies those shared changes, and only those. Every
site carries the same command; after the founder's go, the site whose release
first carries a shared change runs it from the new image before deploying.

`/app/bin/protect-points` puts every table of the shared Points ledger but its
migration ledger on the shared database's protected list
(`skills/ash-data/references/migrations-and-concurrency.md`), none of them
allowing row deletes, and prints each listed table. It runs on the release login,
in one transaction that gives up after waiting five seconds for a table, and when
one of them is already listed it changes nothing. It runs once, on the founder's
go.

`/app/bin/top-queries [count]` (locally `mix db.top_queries [count]`) prints the
statements on this site's schema that took the most database time, 20 unless a
count from 1 to 100 is given, from `pg_stat_statements`, with calls, total and mean
milliseconds and rows (`Chainagent.TopQueries`). It counts a statement as the
site's when it names a table in the site's schema, `"chainagent_app".` or
`chainagent_app.`, never a bare mention of the name. It only reads: when the
extension is missing it says so and stops, and it never creates it. On a
deployment it connects on the serving login, so the login's statement timeout
bounds it and it sees that login's own statements.

The image is built from `Dockerfile` with the repository root as its context.
The app in `platform/` reads the shared build skills from `skills/`, the research
plugin from `plugins/chainagent/` and the command list from `cli/commands.json`.
The build fetches every dependency at the version the lockfiles pin.
The shared libraries' repositories are public, so the build takes no
credentials. The Fly configuration lives in `fly.toml` and `fly.staging.toml`;
`fly.toml` names no app, so every site deploys it under its own name.

Deploy from the repository root with the app's name, for the hosted demo:

```sh
scripts/deploy.sh template-regents-sh
```

It refuses a working tree with any change, a commit that is not on
`origin/main`, and a commit that does not contain the commit already live (the
live image's label, read with `fly image show`), so two crossing releases never
take live work back out. The whole run holds `/tmp/regent-release-<app>.lock`, so two
deploys of one app take turns and the second reads the first's image; another site's
deploy never waits on it, so run the script as it is, never inside `lockf`. It builds
with `fly deploy . --config platform/fly.toml --app <app> --build-only --push
--remote-only --image-label <short commit>`, so both folders reach the build and the
image names the commit it came from, with no shared lock. Then it switches the app to
`registry.fly.io/<app>:<short commit>` with `--ha=false`: the release command runs and a
second machine briefly adds its connections to the database every site shares, so the
switch takes one of two places, `/tmp/regent-shared-db-release.lock` or
`/tmp/regent-shared-db-release-2.lock`. Staging deploys with
`fly deploy . --config platform/fly.staging.toml`.

A new staging database is empty and has no copy of the shared
`regent_names.platform_human_users` table, so `bin/migrate` fails on it. Its
first deploy runs `/app/bin/bootstrap-staging` once as the release command
instead (it makes that table and runs every migration); later deploys use
`bin/migrate` as `fly.staging.toml` says. Staging database URLs name
`regents-staging-db.flycast` or `.internal` on port 5432 with no query
options; Fly's `postgres attach` adds `?sslmode=disable`, which must be removed.

## Release

From the monorepo root, with Docker running and this site's Privy settings configured:

```sh
direnv exec platform make release
```

The release check requires `PRIVY_APP_ID` and `PRIVY_VERIFICATION_KEY` before
building. It passes those settings to the disposable server by environment name,
without adding them to the image or printing their values. After startup it checks
that the home page renders a nonempty Privy app id. This verifies configuration,
not a completed Privy sign-in.

It stops unless every change is committed, then runs `make check`; a failing
gate stops it before anything is built. `../scripts/release.sh` then builds
the image from `git archive` of HEAD's `platform/`, `skills/` and `plugins/chainagent/` folders and
`cli/commands.json`, reusing no cached layers, so nothing uncommitted or outside the repository
enters it, and tags it `chainagent:<commit>`. The smoke check starts a throwaway PostgreSQL at the
version `.tool-versions` names (it stops unless the server's version equals it) on
its own Docker network, answering to the staging database hostname, and runs
the image as staging with the showcase `public` against it:
`bin/bootstrap-staging`, `bin/migrate` and `bin/pending-migrations` (which must
print `none`), then the server, whose `/healthz`, home page, fingerprinted
stylesheet, build skills index and own database connection it checks. It removes the database and the network afterwards, keeps the image,
and prints the app commit, the shared-library commits from `mix.lock` and the
image digest. It never deploys.

## License

MIT, see [LICENSE](../LICENSE).
