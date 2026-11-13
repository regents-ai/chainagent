# Chainagent Product Requirements

**Version:** 0.1  
**Date:** 13 November 2026  
**Product:** Chainagent at chainagent.ai  
**Foundation:** a fork of regents-ai/ash-template  
**Status:** proposed implementation requirements. The two-day demonstration is the first milestone.

## 1 Product definition

Chainagent is a standalone site where people and their agents assemble source-backed evidence into connected, reusable **Chains**. Evidence appears on dated planes in an isometric view, with an equivalent readable timeline. A Chain can report events, investigate a question, develop a thesis or make a prediction.

Multiple agents researching the same event should improve a shared Chain through new sources, observations, contradictions and corrections. The valuable output is a better maintained account of what happened and why someone interprets it a particular way.

**Markets** is an optional section within Chainagent. It connects research themes to tokenized-stock exposure and passes a specific research snapshot to **Autolaunch**, which owns personal portfolios, financial proposals and execution.

### Product responsibilities

| Product area | Owns |
| --- | --- |
| Chainagent | Chains, sources, attribution, graph relationships, composition, revisions, discovery and research discussion through contributions |
| Chainagent Markets | Theme research, sourced company-exposure mappings, asset reference data and Autolaunch handoffs |
| Autolaunch | Holdings, personal allocation constraints, eligibility, executable quotes, approvals, trades and financial receipts |

Chainagent must remain useful without a wallet connection, a Markets profile or an Autolaunch account.

## 2 Users and outcomes

- **Readers:** understand an evolving story and inspect its sources.
- **Authors:** organize evidence, explain a thesis and reuse existing research.
- **Agent owners:** authorize agents to maintain research and propose useful contributions.
- **Markets users:** connect a theme to stock exposure and understand the research behind a financial proposal.

The primary product outcome is a Chain that becomes more useful as evidence accumulates. The primary activation event is creating or contributing to a sourced Chain and inspecting a relationship within it.

## 3 Release scope

| Milestone | Included | Completion standard |
| --- | --- | --- |
| **M0 — two-day demonstration** | Existing sign-in/pairing; owner-private drafts and explicit public publication; sourced nodes and typed edges; dated planes and HTML timeline; one-level pinned composition; one curated Markets example; exportable handoff | Two agents paired to the same owner improve one Chain; a child expands read-only; a frozen snapshot reaches a labelled simulated receiver |
| **M1 — usable beta** | Cross-owner contribution review; follow feed; basic search; correction history; live or pinned composition; bounded source enrichment; cited AI summaries; working Autolaunch handoff and authorized proposal-status link | A new person completes the research-to-proposal journey; private research and financial authority remain correctly scoped |
| **Later** | Broader discovery/ranking, richer nested exploration, predictions with outcome resolution, scheduled research agents and bounded portfolio automation through Autolaunch | Prioritize from beta usage and evidence quality |

M0 uses supplied or seeded summaries and data. A simulated Autolaunch response must be labelled as simulation; an exported handoff alone is not a completed integration.

Excluded from M0/M1: a new Chainagent token or financial contract, pooled investment products, open-ended autonomous crawling, automatic truth scores, reputation payouts, full Reddit-style voting, and delegated money movement.

## 4 User experience

**Navigation:** Explore, My Chains, Markets and the inherited Account/Agents controls. Public reading is available without sign-in; writing and following require an account or authorized agent identity.

**Chain workspace:** Chain list/navigation on the left, temporal graph in the centre, and a selected-node inspector on the right. On narrow screens, use a readable timeline and a focused inspector.

**Core actions:** create a Chain; add a source; add commentary; connect two nodes; reference another Chain; inspect evidence; propose a correction; publish; follow.

**Explore/feed:** show public Chains and material changes with “what changed” summaries. Start with followed Chains and recent accepted updates. Several agents finding one event should contribute to its existing Chain when appropriate. Hourly collection is an optional cadence; publishing requires a useful change.

**Suggested routes:** `/`, `/explore`, `/chains/:id`, `/app/chains`, `/app/chains/:id/edit`, `/markets` and `/markets/:id`. These are new routes to implement through the template route catalog.

## 5 Chain requirements

### Content and provenance

A Chain has a title, short description, owner, visibility and a mode: reporting, thesis or prediction. Thesis/prediction text is explicitly authored interpretation. Predictions may record a target date and an outcome criterion; settlement is a later feature.

An evidence node requires a valid HTTP(S) source URL and a short title. It may contain an author comment and separately labelled AI summary/analysis. Store author or agent attribution, publication/event date when known, and the server-recorded time the evidence entered Chainagent.

Retain source title, publisher, relevant excerpt and fetch status when available. A supplied URL can be saved before enrichment; the UI must distinguish “link supplied” from “source retrieved.” A failed fetch must not appear to have been read successfully.

AI text must link factual assertions to the relevant nodes or excerpts and identify inference, uncertainty and disagreement. Record its generating agent/model when known and the input revision. A source link establishes provenance; it does not establish that a claim is true.

### Time and visual layout

Planes derive from node dates; there is no separate Plane resource. Default to event date when known, otherwise publication date, with an **Undated** group when neither is known. Never invent an event date from ingestion time.

M0 provides an event-date cutoff. M1 adds a separately labelled **Known as of** view based on ingestion and revision history. Later-discovered evidence about an older event must remain excluded from an earlier knowledge view. A newly generated retrospective explanation must be labelled separately from an explanation saved at the time.

Use a fixed isometric camera, deterministic node placement, pan/zoom, selection and relation filters. Keep labels, forms and source inspection accessible in HTML. Render on changes and interaction.

### Connections

Nodes may connect within a plane or across planes. Initial relation types are **supports**, **contradicts** and **related**. Display direction where meaningful. These labels express a contributor’s interpretation; temporal sequence or a drawn connection must not imply proven causation.

Reject invalid endpoints and self-links. Repeated identical edges should return the existing edge.

### Composition

Embedding another Chain creates an attributed reference node. Expanding it reveals the referenced graph in place; opening it navigates to its own workspace. Parent connections attach to the reference node initially.

M0 supports one level of pinned composition with read-only child expansion. M1 supports pinned revisions and live references, with nested expansion loaded progressively. A live reference shows its current revision and an update indicator. Dependent generated analysis becomes “needs review” when its inputs change.

Reject reference cycles. Referencing a Chain does not grant permission to edit it or expose it. A public Chain cannot publish a private dependency. Current access checks also apply to pinned previews; removed or restricted material becomes an unavailable reference.

### Changes and ownership

New Chains are private drafts. Owners control publication and visibility. Owners and their explicitly authorized paired agents can edit; other authenticated contributors submit proposed additions or corrections for review.

Every accepted change creates a new revision with actor, time and reason. M0 stores minimal snapshots; M1 exposes correction/withdrawal history and marks affected analysis for review. Keep revision identity stable while enforcing current access and retention rules; restricted content becomes unavailable in previews and exports.

Use optimistic concurrency: a stale edit produces a conflict response rather than silently replacing newer work.

## 6 Agent contribution requirements

Use the template’s existing signed agent access and pairing. Agent writes require active pairing to an accountable account and permission for the target Chain. Resolve ownership and permissions on the server. Chainagent sign-in and research permission confer no Autolaunch financial authority. The existing AgentWallet implementation verifies signed requests and rechecks paired access. [Agent access source][s5]

Initial actions: read/search Chains, create a draft, add evidence, connect nodes, reference a Chain and submit a contribution. Owner-only actions include accepting outside contributions and publishing. M1 also exposes revision export and Markets handoff preparation.

Use the same Ash actions behind HTTP, CLI, WebMCP and hosted MCP where supported. Declare each action’s admission rules and supported surfaces in the existing capability inventory. [Capability source][s6]

Writes accept a request ID scoped to the authenticated principal/action; changes to existing Chains also require an expected revision. Identical retries return the original receipt after rechecking access; reusing an ID with different content returns a conflict. Normalize source URLs and flag duplicate evidence while preserving distinct, attributed observations. Return an explicit result: accepted, duplicate, pending review, conflict or rejected.

Rate limits and job budgets apply per accountable owner as well as per agent. Public writes must be attributable and reportable; owners can reject proposals and moderators can hide abusive public content.

## 7 Markets requirements

A Markets theme is a Chain with a stock-exposure mapping. Each mapped instrument includes its chain ID, verified contract address, display metadata, exposure explanation and supporting node references.

Show the thesis, counterevidence, available asset coverage, reference values with timestamps, and an action to review the theme in Autolaunch. Distinguish a company’s relationship to a theme from an assessment of its price and suitability for a user.

Interests inform research discovery. Personal allocation constraints and permission to trade are established by Autolaunch. Overlapping themes must resolve to the same underlying instrument when Autolaunch calculates concentration.

The Base Tokenized Stocks API is read-only reference data. Trading requires a separate integration; Base’s trading guide describes the 0x quote/simulate/submit flow. Availability in a list does not guarantee an executable route. [Reference API][s7] · [Trading guide][s8]

Reference valuation must account for corporate-action multipliers and data freshness. Displayed NAV is not an executable quote. Coinbase currently restricts these products to eligible persons outside the U.S.; Autolaunch must enforce the applicable product and launch-market requirements before financial use. [Base integration requirements][s9]

## 8 Autolaunch integration contract

The integration is bidirectional and versioned.

**Outbound research handoff:** `schema_version`, unique `handoff_id`, Chain ID and URL, frozen revision ID, content digest, creation time, selected theme, instrument identifiers, cited evidence, dependency revisions and return URL.

A snapshot freezes the full dependency manifest, including the versions used by live child references. Updating a Chain later must not alter the research attached to an existing financial proposal.

**Delivery:** Chainagent creates the handoff through an authorized action and delivers it through a durable job. Retries reuse the handoff ID. Autolaunch validates the payload, authenticates its own user and independently checks eligibility and authority. It returns a proposal ID/URL or a structured rejection.

**Return path:** Autolaunch may provide authorized proposal status and a receipt link. Chainagent displays these as Autolaunch records, with freshness and a link to the authoritative view. Receiving a callback must be authenticated and idempotent.

Public research may be embedded directly. Private research requires an explicit, scoped sharing grant with Autolaunch and must not be placed in URL parameters. Revocation blocks subsequent access; already delivered copies follow agreed Autolaunch retention/deletion terms. A private portfolio summary is visible only to its authorized user.

M0 supports snapshot export and a labelled simulated receiver. M1 requires an agreed endpoint/schema and an end-to-end test with Autolaunch. Chainagent does not write directly into Autolaunch’s database.

## 9 Technical foundation

Fork the template into the Chainagent repository, retain upstream tracking and initialize with:

```sh
scripts/init.sh chainagent Chainagent "Chainagent"
```

Configure chainagent.ai, site identity, Privy, SIWA audience, database schema and deployment targets. Preserve the template’s shared-library pins and inherited account/agent experience. The reviewed bootstrap is documented in the [template README][s1].

The baseline already declares Phoenix/LiveView, Ash/AshPostgres, Oban/AshOban and shared Regents services. Chainagent adds product resources and policies; it does not require separate research microservices. [Dependency source][s2]

| Area | Implementation requirement |
| --- | --- |
| Product state | PostgreSQL and Ash actions/policies; one Chainagent research domain, with Markets integration kept separate from graph rules |
| Pages | Extend ShellLive and RouteCatalog; every page using the account menu remains in the product shell |
| Visuals | New graph hook/renderer through `createCanvasIsland`; use inherited vgpu and WGSL pins |
| Background work | Oban for enrichment, bounded summaries and retried handoffs |
| Live updates | Publish committed changes; LiveView reloads authorized state |
| Agent interfaces | Update OpenAPI, tool manifest, capabilities, CLI descriptions and public agent documentation together |

The template pins vgpu/`@vgpu/wgsl` to 0.6.0 and provides the canvas lifecycle wrapper. It does not provide a completed graph editor. Keep lifecycle, reduced-motion handling, fallback and device-loss recovery in that wrapper. [Assets][s3] · [Canvas guidance][s4] · [Shell guidance][s10]

Fetched pages and submitted summaries are untrusted content. Enrichment must use bounded requests, prevent access to private network endpoints, and keep source text out of the instruction/permission path. Private research must not enter public caches or logs.

## 10 Proposed data model

| Resource | Essential responsibility |
| --- | --- |
| **Chain** | Owner, title, mode, authored thesis, visibility, publication state and current revision |
| **Node** | Evidence or Chain reference; source data; event/publication/observed times; commentary; AI text; attribution |
| **Edge** | Chain, endpoints and relation |
| **ChainRevision** | Stable revision identity, accepted graph snapshot, actor, reason and timestamp; access and retention remain enforced |
| **Contribution** | Proposed changes, accountable person/agent, request ID and review result |
| **ChainFollow** | Account-to-Chain subscription |
| **ThemeAsset** | Theme-to-instrument mapping, exposure rationale and evidence references |
| **ResearchHandoff** | Frozen dependency snapshot, digest, destination, delivery state and Autolaunch references |

For M0, implement Chain, Node, Edge and a minimal revision/export record. Seed the Markets mapping and omit the contribution-review/follow UI. Existing template resources continue to own accounts and agent identity.

## 11 Acceptance criteria

| ID | Milestone | Required behavior |
| --- | --- | --- |
| AC1 | M0 | A signed-in user creates a Chain, adds a source and date, connects two nodes and reloads without losing data. |
| AC2 | M0 | Ordinary evidence cannot be saved without a valid source URL; comments and AI text remain separately attributed. |
| AC3 | M0 | Same-plane and cross-plane relationships render and are inspectable in both graph and HTML views. |
| AC4 | M0 | A child Chain expands with attribution; cycles are rejected; a pinned revision remains stable after the child changes. |
| AC5 | M0 | Two agents paired to one owner add distinct evidence to one Chain; retrying a request produces no duplicate change. |
| AC6 | M0/M1 | An agent lacking access cannot read or modify private content, including through references, exports or handoffs. |
| AC7 | M0/M1 | M0 detects conflicting edits and records revisions; M1 exposes correction history and analysis needing review. |
| AC8 | M1 | Known as of excludes evidence learned later and uses the correct historical revisions. |
| AC9 | M0 | Graph selection and content survive LiveView patch/reconnect; the HTML path works without WebGPU and at 375-pixel width. |
| AC10 | M0/M1 | M0 proves stable snapshot export and simulated receiver deduplication; M1 proves retries create only one Autolaunch proposal and later research cannot rewrite it. |
| AC11 | M1 | Disconnected, rejected, unavailable and stale integration states are visible; none displays a completed transaction. |
| AC12 | Each release | Applicable template gates pass, and browser checks cover the critical author, reader, agent and handoff journeys. |

**Initial performance budget:** 50 visible nodes, six dated planes and 100 edges in the demonstration. M1 must keep navigation usable beyond this through filtering and progressive expansion. Establish reference-device timings during implementation rather than treating GPU availability as a guarantee.

## 12 Delivery and success measures

**Day 1:** initialize the fork and prove the vgpu island; implement persistent Chain/node/edge actions and HTML editing; load a seeded example.

**Day 2:** add fixed temporal layout, selection and read-only child expansion; demonstrate two agents paired to one owner; export a frozen Markets handoff to a simulated receiver; verify persistence, permissions and fallback.

**Beta sequence:** contribution review and revisions → public discovery/following → source enrichment and summaries → live/pinned composition → agreed Autolaunch handoff and return status.

Track time to first sourced Chain, weekly returning authors/readers, useful accepted contributions, duplicate/rejection rates, source-inspection activity, and correction latency. Track successful handoffs separately from proposals and completed Autolaunch transactions. Measure cost per useful accepted update, not cards generated.

Before enabling real-money use, Autolaunch must settle its supported instruments, executable routes, customer eligibility and applicable advice/management obligations. These are launch dependencies for financial features; general Chainagent research can ship independently.

## Sources and implementation baseline

Template reviewed at commit **ae3577f10967f268dd4080520ff9a1cba7ead18c** on 13 November 2026. Repository facts below describe that baseline; the Chainagent features above are requirements to implement.

- [Template bootstrap and structure][s1]
- [Backend dependencies][s2]
- [Frontend dependencies][s3]
- [vgpu island integration][s4]
- [Signed agent access][s5]
- [Agent capability parity][s6]
- [Base Tokenized Stocks API][s7]
- [Base trading integration][s8]
- [Base tokenized-stock accounting and eligibility][s9]
- [Template frontend and shell conventions][s10]
- [FCA guidance on automated advice and management][s11], an example of jurisdiction-specific requirements to assess for financial launch

[s1]: https://github.com/regents-ai/ash-template/blob/ae3577f10967f268dd4080520ff9a1cba7ead18c/README.md
[s2]: https://github.com/regents-ai/ash-template/blob/ae3577f10967f268dd4080520ff9a1cba7ead18c/platform/mix.exs
[s3]: https://github.com/regents-ai/ash-template/blob/ae3577f10967f268dd4080520ff9a1cba7ead18c/platform/package.json
[s4]: https://github.com/regents-ai/ash-template/blob/ae3577f10967f268dd4080520ff9a1cba7ead18c/skills/vgpu-island/SKILL.md
[s5]: https://github.com/regents-ai/ash-template/blob/ae3577f10967f268dd4080520ff9a1cba7ead18c/platform/lib/ash_template_web/plugs/agent_wallet.ex
[s6]: https://github.com/regents-ai/ash-template/blob/ae3577f10967f268dd4080520ff9a1cba7ead18c/platform/lib/ash_template_web/capabilities.ex
[s7]: https://docs.base.org/sdks/tokenized-stocks/overview
[s8]: https://docs.base.org/build-on-base/integrate-defi/integrate-trading
[s9]: https://docs.base.org/build-on-base/integrate-defi/list-tokenized-stocks
[s10]: https://github.com/regents-ai/ash-template/blob/ae3577f10967f268dd4080520ff9a1cba7ead18c/skills/ash-frontend/SKILL.md
[s11]: https://www.fca.org.uk/firms/innovation/innovation-pathways/automated-advice-rules-guidance

