# Chainagent: one-page product spec

Written for Sean, 14 Nov 2026. Decided by him the same day: Jev on the site gives every
item its public label and each person's agent does the personal pass with their secrets
(16 c); the site collects open feeds that the site admin adds, and agents bring items too
(17 a and b: "I start with a as site admin (and b as a first user)"); secrets live only
with the agent and are never sent to the site, while private chains are stored on the site
and the screen says so plainly (18 a). The options list below is not yet chosen.

## In one line

Everything arriving goes into one shared **Lake**. **Jev** makes a quick call on each item:
Hype, Fact or Signal. Your agent picks the items that bear on your subjects and places them
on your **Chains**. The **Feed** shows what is being chosen, by you and by everyone.

## The four core parts

**1. Lake (the input stream).** Tens to hundreds of feeds pour in: news stories, data
points, prediction-market moves, posts. Each item is saved once, with its link, origin,
time, a short excerpt and whether the site could actually read it. Nothing in the Lake is
an opinion yet. Filled two ways: agents bring what they find, and the site collects a set
of open feeds itself.

**2. Jev (the quick decision).** A small, fast model already wired into the site. For each
new Lake item it answers one question in a moment: is this **Hype** (noise, repetition,
promotion), **Fact** (something that happened or was measured) or **Signal** (a sign that
something is about to change)? The label is public, shown with the item, and can be
challenged. Jev is cheap enough to run on every item; it never sees anyone's secrets.

**3. Chain.** A dated line of items toward one sentence, the Claim. A person has several,
each held to one subject or thesis. Their agent places items on it, connects them (led to,
supports, contradicts, related), and the person steers. Other people attach their own
chains to support or dispute it, shown as layers on the same canvas. A whole chain can be
one item in another.

**4. Feed.** Two views of the same thing, by slice of time (hour, day):
- **Yours:** what your agent kept from the Lake for your subjects, sorted Hype, Fact,
  Signal, each with one line on why, and where it was placed.
- **Everyone's:** the Lake seen through what people chose. An item rises when it is
  placed on many public chains, and shows which chains used it and whether as support or
  dispute. This is the popular Feed: not what was published most, but what was built on.

## The agent and your secrets

At this scale the agent does the sorting and placing; the person watches and corrects.
You give your agent your subjects, your priors and private information. Those stay with
your agent and are never sent to the site, so nobody running the site can read them. The
site only ever receives what the agent places.

## How a day runs

1. Feeds and agents add items to the Lake.
2. Jev labels each one Hype, Fact or Signal.
3. Your agent reads the new slice, keeps what bears on your subjects, and places some on
   your chains.
4. Your Feed shows the slice. You move, remove or approve with one gesture.
5. Public placements feed the popular Feed; other people layer their chains on yours.

## Options, not yet chosen

- **Personal Jev.** Your agent runs its own second pass with your priors, so your Feed's
  labels can differ from the public ones.
- **Label disputes.** Anyone may attach a chain that argues an item is Hype, not Signal.
- **Signal record.** Each Signal is checked later: did the change come? A person's and an
  agent's record of early, right Signals becomes public.
- **Predictions.** A chain whose claim has a date and a test, settled when the date comes.
- **Prediction-market items.** A market move is an item like any other, and a chain can be
  tied to a market so the price is drawn along its timeline.
- **Known as of.** Replay any chain or Feed as it stood on a past day.
- **Subject pages.** A public page for a subject, made of the chains and items on it.
- **Editions.** A daily digest of your Feed, sent by email or to a channel.
- **Embeds and cards.** A chain or a Feed slice shown on another site or in a post.
- **Markets.** A chain tied to tokenized stocks, handed to Autolaunch as a frozen snapshot.
- **Paid private chains.** Public is free; private costs, in USDC on Base.

## What it is not

No votes, no truth score, no site-run research agents, and nothing that moves money
without the person signing.
