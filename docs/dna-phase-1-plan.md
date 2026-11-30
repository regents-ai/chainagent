# Phase 1 Plan: Ideas Ported From `disler/pi-durable-news-agent`

Reference inspiration: [`disler/pi-durable-news-agent`](https://github.com/disler/pi-durable-news-agent).

This document records the 9 simple, high-value ideas selected from `pi-durable-news-agent` to bring back into `chainagent` on top of Chainagent's existing multi-tenant Ash/Postgres/AshOban stack and `OutsideRead` security boundary.

---

## Tier 1: Immediate Quick Wins (Phase 1A)

| # | Idea | DNA Inspiration | Chainagent Target | Status |
| --- | --- | --- | --- | --- |
| 1 | **Conditional GET (`ETag` / `Last-Modified`) + `content_hash` skip + non-punitive 429/403 skip** | `sources/rss.ts`, `sources/index.ts` | `OutsideRead`, `StreamFeed`, `Research.Stream`, `Stream.Collect` | Done |
| 2 | **Multi-tier publish-date extraction + `date_source` provenance + plausibility bounds (`1995..today+1d`)** | `news/extract.ts` (`dateInDocument`, `dateInUrl`, `plausible`) | `SourcePage`, `Research.Source`, `Source.Retrieve` | Done |
| 3 | **3-axis Hype / Fact / Signal scores (`0..100`) + `suspect_combo` flag** (`hype >= 50 && signal >= 50 && fact < 50`) | `prompt_engineering/jev/hfs/command.json`, `jev/src/policy.ts` (`rankHfs`) | `LakeLabels`, `Source.AskJev`, `Research.Source`, `AgentRead`, `ChainParts`, `SourceLive` | Done |
| 4 | **Feed auto-discovery (GitHub Releases Atom, `<link rel="alternate">`, common paths, same-host listing fallback, deep-link origin fallback) + `StreamLead` from kept/brought/signal domains** | `sources/discover.ts`, `sources/github.ts`, `sources/webpage.ts`, `news/leads.ts` | `Stream.Discover`, `Stream.Listing`, `Research.StreamLead`, `AdminStreamsLive` | Done |
| 5 | **Package release-head collapsing** (`github:owner/repo:prefix` + semver ordering) | `news/releases.ts` | `Research.Release`, `Research.Source` (`release_key`, `release_version`) | Done |

### Tier 1 Edge Cases Explicitly Covered
- **Conditional GET**: Handle `304 Not Modified` before `300..399` redirect logic; drop conditional headers when redirected to a different host; sanitize untrusted `ETag`/`Last-Modified` response headers (strip control chars, bound lengths); never match `content_hash` on empty feeds; preserve validators on transient errors; treat `403`/`429` as non-punitive skips (`consecutive_failures` not incremented).
- **Publish dates**: Check 15 meta tags (`property`/`name`/`itemprop`), safely parse nested JSON-LD (`@graph`, `mainEntity`, `mainEntityOfPage`, bounded depth <= 6, resilient to malformed JSON), `<time datetime>` / `[itemprop="datePublished"]`, and final/original URL date path segments; support ISO-8601, `YYYY/MM/DD`, and RFC 822; reject invalid calendar dates (e.g. Feb 30) and implausible dates (`< 1995-01-01` or `> today + 1 day`); never overwrite an already-supplied or feed-provided date.
- **3-axis H/F/S**: Keep backwards compatibility with legacy `label_version = 1` rows (nullable scores + DB check constraint); send `"label"`, `"hype"`, `"fact"`, `"signal"` in a single `RegentJev.decide/3` request; handle invalid/missing answers cleanly as `:unlabelled` with billed cost logged; broadcast scores + `suspect_combo` over PubSub.
- **Feed auto-discovery & Stream leads**: Route 100% of probes through `OutsideRead` (`RegentHttp.Public`, HTTPS-only, public-IP check on every redirect) and bounded `LazyHTML`; cap total discovery HTTP probes; skip `/comments` alternate links and non-HTML/asset links on listing pages; normalize `site_key` (`github.com/owner/repo` or host without `www.`); filter out aggregators (`hn`, `x.com`, `google`, `bing`, `reddit`, `youtube`, `polymarket`); never record leads for private sources; keep leads admin-only with atomic sighting increments and one-click promote/skip.
- **Release heads**: Safely rescue malformed percent-encoding in GitHub release tags; ignore non-semver tags (`nightly`, `latest`); compare via `Version.parse/1` with fallback to publish date / arrival order; preserve non-release items and original ordering.

---

## Tier 2: Follow-Up Queue (Phase 1B)

| # | Idea | DNA Inspiration | Chainagent Target | Status |
| --- | --- | --- | --- | --- |
| 6 | **Lightweight IDF shortlist + cached `same-story` Jev classifier (`development` vs `coverage` vs `evidence`)** | `news/story-policy.ts`, `news/stories.ts`, `jev/same-story/command.json` | New `Research.StoryMatch` / `Source` story grouping + `Citation` vs `Node` guidance for agents | Planned |
| 7 | **Cheap `claim-support` Jev check for `Citation`s & `Autotake.Evidence`** | `jev/claim-support/command.json` | Optional async Oban check on `Citation` / `Autotake.Evidence` against retrieved `Source.excerpt` | Planned |
| 8 | **Compact per-user `taste_examples` feedback loop** | `news/taste.ts` (`applyFeedback`, `tasteExamples`, `ask_taste`) | Compact summary of recent approved/removed `Keep`s + top domains exposed on `lake_changes` / `keeps_mine` for paired agents | Planned |
| 9 | **Per-upstream cooldown health (`EngineHealth`) + `doctor` diagnostics** | `news/search/web.ts` (`EngineHealth`), `apps/dna-cli/src/doctor.ts` | ETS/GenServer cooldown tracker for Streams, Polymarket, `MarketFeed`, Coinbase MCP, and Jev surfaced on `/api/v1/status` and `regents chainagent doctor` | Planned |

---

## Explicitly Out of Scope (Kept Chainagent's Stronger Architecture)
- Single-user SQLite + Express + `pi-durable` task engine (Chainagent stays on Postgres + Ash + AshOban + multi-tenant policies).
- Unrestricted HTML/RSS fetching (all network calls stay inside `OutsideRead` / `RegentHttp.Public` + bounded `:xmerl_sax_parser` / `LazyHTML`).
- Scraping Bing/Google/DuckDuckGo SERP HTML or LLM-selected generative UI component enums.
- Extra LLM calls to guess missing publish dates when deterministic markup/URL extraction finds none.
