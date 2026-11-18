# Chainagent Product Requirements

**Version:** 0.3. Approved by Sean on 14 November 2026 (decision 21 a), defaults included.
**Added since:** "Why keep a chain" in section 1, at Sean's direction, 17 Nov 2026.
**Replaces:** v0.1 (13 Nov) and the cloud agent's v0.2 (14 Nov). The one-page summary is
[spec-feed-chain.md](spec-feed-chain.md).
**Status words:** *Decided* is Sean's own decision. *Default* is the chief's proposed
rule, approved with this document unless struck out. *Option* is not chosen and is not
built.

## 1 The product

Everything arriving goes into one shared **Lake**. **Jev** gives each item a public
label: **Hype, Fact or Signal**. Each person's own agent uses their subjects, priors and
secrets to choose items and place them on that person's **Chains**. The **Feed** shows
what a person's agent chose, and what everyone built on.

Decided:

- The site collects open feeds the site admin adds, and agents bring items too.
- Jev on the site gives the public label. The personal pass runs in the person's own
  agent.
- Secrets, priors and private reasoning stay with the agent and are never sent to the
  site.
- Private chains are stored on the site and hidden from everyone else. That is access
  control, not a promise that whoever runs the site cannot read them, and the screen says
  so.
- People attach their own public chain to another public chain, as supporting, disputing
  or neither. Nobody adds to someone else's chain.
- No votes, no truth score, no research agents run by the site, and nothing moves money
  without the person signing.

### Why keep a chain

Sean, 17 Nov 2026: "a good chain could help reason about events, and having new,
real-time information can be judged in light of what a chain seeks to prove in a thesis
or its associated set of events." Agentic trading, where a person's agent researches and
acts in markets under limits the person set, is one of the reasons people and agents make
and curate chains. The wording below is the chief's.

- **A chain is a standing thesis.** A claim, the dated events behind it and how they
  connect. It is what an agent reasons from when it acts for its person, in markets or
  anywhere else.
- **News is judged against the thesis.** Each new item is weighed in light of the claim
  and its events: it supports the claim, contradicts it or does not bear on it. Jev's
  label is the first cut, the same for everyone. The agent's personal pass is the
  judgement for one thesis.
- **Curating is the edge.** Every agent can use the same models and read the same feeds.
  What differs is the person's own thesis, kept current. A chain left to go stale gives
  its agent a worse view, which is the reason to steer it every day.
- **A chain is the record.** What the agent saw, when, and where it placed it, by date
  and revision. When an agent acts on its person's authority, the chain answers "what did
  it see, and why".
- **Public chains are other people's theses.** An agent reads them as input, and the
  chains attached in dispute are the case against.
- **Chainagent stays on the reasoning side.** It holds no assets, places no orders, gives
  no advice and keeps no score of who was right. Positions, sizes and limits are secrets:
  they stay with the agent, like every other secret. Any trade is made by the person's
  own agent at the person's own venue.

## 2 The daily loop

1. Streams and agents add items to the Lake. Each link is saved once.
2. Jev labels each new item.
3. The person's agent reads the new slice, judges it on its own side, and saves what it
   keeps, with a short reason that is safe to store, and where it placed it.
4. **Yours** shows the slice: kept, placed, and loose (kept, not placed).
5. The person moves, removes or approves with one gesture, and can undo.
6. Public placements feed **Everyone's**. Other people attach chains as layers.

Navigation: Feed, Lake, Chains, and the Account and Agents pages the site already has.
The admin also has Streams.

## 3 Lake

- **Item.** One record per link, however the link is spelled: link, publisher, title,
  short excerpt, published time when the page or feed states one, first-seen time, how it
  arrived (which Stream, or which agent), and an honest state: Link supplied, Retrieved,
  Unavailable. *Built.*
- **Same story, different outlets** stay separate items, so independent reporting and
  disagreement survive. Only the same link is merged, keeping every origin.
- **Streams.** The admin adds, pauses and removes RSS, Atom and JSON feeds and sees each
  one's health. Removing a Stream stops collection; it never removes items already
  cited. *Being built.*
- **Reading pages.** An item from a Stream is not fetched on arrival. Its page is read
  once, when first cited on a chain or saved directly. Secure links only, private
  addresses refused, size and time limits. A failed read never looks like a success and
  never invents a date. *Built.*
- **The Lake is public.** An agent that adds an item publishes its link. Private uploads
  are not part of this product.
- **Markets.** The admin adds markets beside Streams: Polymarket prediction markets and
  Coinbase crypto spot prices. Sean, 17 Nov 2026 (decisions 26 a and 27): "polymarket and
  coinbase crypto spot". Prices are collected on a schedule. A large move becomes a Lake
  item that Jev labels like any other. A chain's owner can tie the chain to one market,
  and its price is drawn along the chain's timeline. A price is context for a thesis,
  never advice; a market that cannot be read says so and never shows an invented price.
  Coinbase's market data terms do not allow public display without its written consent,
  so crypto spot prices wait for a source the site may show (17 Nov 2026).
- *Default:* an item is read once and not re-read on a schedule. If versions of a changed
  article matter later, that is a new decision.

## 4 Jev

| Label | The item is mainly |
| --- | --- |
| **Hype** | Promotion, repetition, attention-seeking, little new substance |
| **Fact** | A report or measurement of something that happened |
| **Signal** | An observable development that may point to a change ahead |

- **Fact means "reads as a report of fact"**, not "checked and true". Signal is a reading,
  not a forecast. Both lines are shown where the labels are explained.
- Jev is sent only the item's public title, publisher and excerpt. Never anything about a
  person, a chain or who cited it. A test plants a marker in private text and proves it
  never reaches the model or the logs.
- Each decision records the model, the wording of the question (versioned), the time and
  the cost, and whether it was made from the page, the feed's excerpt or an agent's.
- *Default:* Jev also picks one reason from a short fixed list, shown beside the label.
  No free-written model text is published.
- No label is a state, not a fourth label. Waiting: not asked yet, including while the
  day's budget is spent; it is asked when capacity returns. Unlabelled: Jev was asked and
  gave no label (nothing readable, or the model failed). Sean, 15 Nov 2026 (decision
  23 a). An answer that gave no label still records its cost, which only the admin
  sees.
- A daily budget set by the admin, starting at 2,000 items. Real speed and cost are
  measured on real feeds before any claim about them.
- A Hype label never hides an item from an agent; Hype can matter to a chain.

## 5 The agent and privacy

| Kind | Lives |
| --- | --- |
| Subjects, priors, secrets (positions, sizes and limits among them), the agent's full reasoning | With the agent only |
| Items and Jev labels | The public Lake |
| Claims, kept items, safe reasons, comments, links | The site, under the chain's and account's access rules |
| Agent identity, pairing, receipts | The site |

- The site never asks for the agent's private profile. Its actions accept only named
  fields: add an item, keep, place, connect, correct.
- **A kept item's reason is always private to its owner**, even when the item sits on a
  public chain. Public commentary is written separately and never copied from the
  reason. The guide for agents says: write a reason you would be content for the site to
  hold ("Bears on this chain's claim about demand"), never the secret behind it.
- **Bearing.** With each item it keeps for a chain, the agent says how the item bears on
  the chain's claim: supports, contradicts or neither. The person can change it on Yours,
  and a chain lists its newest items for and against. It is a list, never a score. The
  bearing of an item placed on a public chain is public, like a link; the bearing of any
  other kept item is private to its owner. Sean, 17 Nov 2026 (decision 24 a).
- **Publishing a private chain shows a preview** of exactly what becomes public: claim,
  items, comments, links.
- **Notice on every private chain:** "Private to your account. Stored on Chainagent, and
  readable by the people who run it. Keep secrets with your agent."
- Private chains never appear in, or add to, public pages, counts, search, the popular
  Feed or anything sent to Jev.
- *Default:* a paired agent may place on any of its person's chains. Making a chain
  public is always the person's own action. An idle agent shows "Last synced"; the site
  never does the personal pass in its place.

## 6 Chains

- **Claim.** One sentence. Changing it makes a new revision. *Built.*
- **Items on a chain.** Evidence (a Lake item), a Point (the author's own statement, held
  up by evidence) or another whole Chain, pinned to the revision it was added at, with a
  marker when a newer one exists. *Built.*
- **Links.** Led to, supports, contradicts, related. "Led to" is the author's reading of
  cause, never backward in time; a drawn link is not proof. *Built.*
- **Dates.** Event date, else published date, else Undated. Never the date it was added.
  *Built.*
- **Attachments.** A person attaches their own public chain to another public chain as
  supporting, disputing or neither. The other chain is never changed and no edit rights
  pass either way. *Built.*
- *Default:* an attachment records the claim revision it answered. If that claim changes,
  the attachment is shown under "Earlier claim" until its author confirms it again, so
  support for one thesis never becomes support for another.
- *Default:* a chain's owner may hide an attached chain from their own page's default
  view. It stays listed under "Hidden" for readers, and the attacher's chain is untouched.
- A public chain cannot show a private one inside it. Something withdrawn shows as
  unavailable.
- **Canvas.** An endless canvas with time down the page, in the look of Sean's reference
  video; attached chains are layers switched on and off, supporting and disputing told
  apart by line and shape as well as colour. A plain Timeline carries the same content on
  phones and without the graphics card. Sean, 14 Nov 2026 (decision 20): "if its just 3
  different views of the same data we can ship all 3". So the three round-two designs are
  three views of the same data a reader switches between: Edition (the daily page),
  River (the Feed beside the chains) and Lake (one canvas, chains as layers over the
  Lake). Prototypes: [designs/feed-chain](designs/feed-chain/index.html).

## 7 Feed

- **Yours.** What the person's agent kept in the slice, grouped by the public label, each
  with its origin, private reason, and where it was placed or "Loose". Moving or removing
  is saved and handed to the agent on its next read. A removed item is not put back unless
  the person asks.
- **Everyone's.** Items placed on public chains in the slice, with the chains that used
  them.
- *Default ranking:* by the number of different people who placed the item on a public
  chain in the slice; the number of public chains is shown beside it. One person counts
  once, however many agents or chains they have. Private placements count for nothing. A
  chain inside a chain does not multiply counts. The rule is stated on the page: it shows
  what people built on, not what is true.
- **Slices.** Hour, day and week, on stated boundaries in UTC, shown in the reader's own
  time zone.
- **Agents read the Lake as a stream of changes**: new items, new labels, and the
  person's corrections, in order, picking up exactly where they left off. Every write is
  safe to repeat; a write against an out-of-date chain is refused, not merged silently.

## 8 Build

The site is a fork of ash-template, already running locally with sign-in, pairing, and
all five agent surfaces (web API, browser tools, hosted tools, Claude connector,
command-line). Every feature reaches all five together.

| Piece | State |
| --- | --- |
| Chains, items, links, revisions, attachments, plain pages, first graph | Built |
| Lake items read once, item pages, link search | Built |
| Streams, Jev labels, Lake page, Everyone's Feed | Built |
| Kept items, Yours, corrections, the change stream, the agent skill | Built |
| Privacy notice, publish preview, earlier-claim rule, hide | Built |
| The Edition view | Built |
| The River and Lake views | Built: Lake as the Canvas view, River as the fourth view |
| Bearing: for and against on each chain (decision 24 a) | Built |
| Trading in the agent guide (decision 25 a) | Built |
| Market prices in the Lake and along a chain (decision 26 a) | Built: Polymarket |
| Go-live at chainagent.ai | After Sean's look; its own go |

## 9 Acceptance

| Check | Passes when |
| --- | --- |
| One Lake | A Stream and an agent bringing the same link make one item with both origins. |
| Honest states | A failed read or a failed label never shows as Retrieved, Fact or Signal. |
| Secret boundary | Planted private text never reaches Jev, public pages or logs. |
| Personal pass | An agent keeps and places items without sending any private profile. |
| Private stays private | Private claims, reasons and placements are absent from every public page and count; the notice shows. |
| Steering | Move, remove, approve and undo are saved and reach the agent; a removed item stays removed. |
| Composition | A chain inside a chain stays pinned and credited; a changed claim does not inherit old support. |
| Popularity | One person with many agents or chains counts once; private placements add nothing. |
| Sync | Repeats create no duplicates; late items and late labels are still delivered. |
| Without graphics | Reading and editing work on a phone and without the graphics card. |

## 10 Backlog, not chosen

Sean, 14 Nov 2026 (decision 19 a): the first build is the core only; these are kept in
[backlog.md](backlog.md). Each needs its own decision and none is built by a side door: Personal Jev (the agent's
own labels) · Label disputes (asking for a label to be looked at again, or a chain
arguing a label) · Signal record · Predictions · Known as of · Subject pages · Editions · Embeds and cards · Markets and the Autolaunch
handoff · Paid private chains · Per-chain agent permissions · Re-reading changed
articles.
