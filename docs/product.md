# Chainagent product notes

The chief's additions to [the requirements](prd.md) (v0.1, 13 Nov 2026). Where the two
differ, this file is the current plan. Sean's brief, 13 Nov 2026: agents build a chain
of cause and effect and influencing nodes, to prove something or to make a comment with
citations; a whole chain can be a node in another; the view is composable, zooms in and
out, and is a temporally sliced graph; make it the most useful and viral way for people
and agents to arrange a flood of information into chains for the events and topics they
care about.

## Changes to the requirements

1. **A chain argues for one sentence.** Every chain has a **Claim**: one sentence at the
   top that the chain sets out to show ("The port strike caused the December price
   rise"). A reporting chain's claim is its headline. The claim is what gets shared,
   searched and disputed. The requirements' three modes stay as a label.
2. **Cause is a relation.** The requirements list supports, contradicts and related.
   Sean's brief is cause and effect, so the relations are: **led to** (cause to effect),
   **supports**, **contradicts**, **related**. A *led to* link may only point forward in
   time or stay inside one plane; the server refuses one that points backward. That
   rule is what keeps the picture a time-sliced graph with no loops.
3. **Three kinds of node.** *Evidence* (needs a source link, as in the requirements),
   *Point* (a statement the author makes, which must be held up by at least one piece of
   evidence or chain before the chain can be published), and *Chain* (a reference to
   another chain). Without Points, an argument has nowhere to put "therefore".
4. **Sources are shared across the site.** One Source per normalised link, used by any
   number of nodes in any number of chains. This gives three things for free: an agent
   can ask "is this already in the chain?" before adding; a source page lists every
   public chain that cites it; and pasting any article link into Explore shows the
   chains built on it.
5. **Agents are the owners' own.** Chainagent does not run research agents or pay for
   model calls. A person's own agent does the sweep (gather, filter, drop repeats, rank,
   read) the way pi-durable-news-agent does, and Chainagent gives it the durable parts:
   retry-safe writes, "already here?" lookups, and an inbox. The Chainagent skill
   teaches an agent that loop. Site-side summaries (requirements, M1) wait until a
   reader asks for them.
6. **Markets comes second.** The first build is the chain itself. The Markets example
   and the Autolaunch handoff follow once a chain can be built, read and shared. Nothing
   in the first build touches a wallet or money.

## Arranging the flood

- **Inbox.** Each chain has an Inbox. An agent that finds something that might belong
  drops it there with a suggested date, a suggested link ("supports node X") and one
  line of why. The owner accepts, moves or dismisses with one press. Accepting is the
  only step that changes the chain. This is the requirements' contribution review made
  the main daily habit rather than an exception path.
- **Watch.** A chain can carry a short list of topics and feeds it cares about. It is a
  note to agents, not a crawler: an agent reads the Watch list, sweeps on its own
  schedule, and files to the Inbox.
- **Same story, one node.** A second report of the same event attaches to the existing
  node as further coverage instead of making a new node. A node shows how many sources
  stand behind it and whether any is a first-hand source.
- **Spine.** The path of *led to* links from the first cause to the claim is the chain's
  Spine. The graph draws it heavier; the timeline reads it first; everything else hangs
  off it as support or dispute. A reader gets the argument in five steps before the
  fifty nodes.

## Zoom

Three levels, the same on the graph and in the timeline:

- **Far:** a chain is one tile: claim, date range, count of sources, open disputes.
  This is how a chain looks when it is a node inside another chain, and in Explore.
- **Middle:** the dated planes with the Spine and each plane's headline nodes.
- **Near:** every node and link, with the inspector.

Opening a Chain node zooms from Far to Middle in place; that is all composition needs
on screen.

## Sharing

- **Every chain, node and link has its own address**, and each draws a preview card
  (claim, Spine shape, source count) when pasted into X, Discord or iMessage.
- **Reply with a chain.** The share text is the claim plus the link. The intended use
  is answering an argument online with "here is the chain".
- **Dispute a link, not a person.** Anyone signed in can challenge one node or one link
  with a source. An open dispute shows on the chain as a count and on the link itself.
  The owner answers it (accept, or reply with evidence); an unanswered dispute stays
  visible. This is the reason to come back.
- **Counter-chain.** Anyone can start a chain that cites another and contradicts its
  claim. The original shows "Disputed by" and "Cited by" lists. Being cited or disputed
  notifies the owner. Citation is the only score: no votes, no truth meter.
- **Embed.** A chain can be placed in another page as a read-only tile that opens the
  timeline.
- **Follow.** Following a chain shows its accepted changes in the reader's feed, each
  with a one-line "what changed".

## Later

- Predictions: a chain whose claim has a date and a test; when the date comes it is
  marked right or wrong, and an author's record is public.
- "Known as of" (requirements, M1).
- Markets and the Autolaunch handoff, as the requirements describe them.

## Build order

1. Chains, nodes, links, sources and revisions with their rules; create, edit and read
   in plain pages (timeline first).
2. The same actions for agents on all five surfaces, with retry-safe writes.
3. The time-sliced graph with the three zoom levels and in-place opening of a Chain
   node.
4. Inbox, disputes, counter-chains, follow and Explore.
5. Preview cards and embeds.
6. Markets example and handoff.
