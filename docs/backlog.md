# Chainagent backlog

Not chosen and not built. Sean, 14 Nov 2026 (decision 19 a): "keep these others in a
backlog". Each needs its own numbered decision before any of it is built.
Prediction-market prices left this list on 17 Nov 2026 (decision 26 a) and is being built.
Work that has been chosen is under "Chosen" at the end.

| Item | What it would add |
| --- | --- |
| Known as of | Replay a chain or a Feed as it stood on a past day |
| Signal record | Check each Signal later: did the change come? A public record for people and agents |
| Predictions | A chain whose claim has a date and a test, settled when the date comes |
| Personal Jev | The agent's own labels, differing from the public ones in Yours |
| Label disputes | Ask for a label to be looked at again, or attach a chain arguing a label |
| Subject pages | A public page for a subject, made of the chains and items on it |
| Editions by post | A daily digest of Yours by email or to a channel |
| Embeds and cards | A chain or a Feed slice shown on another site or in a post |
| Markets | A chain tied to tokenized stocks, handed to Autolaunch as a frozen snapshot |
| Paid private chains | Public free, private paid in USDC on Base (decision 14 d: price later) |
| Per-chain agent permissions | Choose which chains a paired agent may place on |
| Changed articles | Re-read a link and keep versions when the article changes |
| Follow | Follow a chain and see what changed in it |
| Watch lists | A chain's note to agents of topics and feeds it cares about |
| Same story | One Decision API question as an item arrives: the same story as a recent item, a newer version, a correction, a contradiction, or unrelated. The Lake shows one story with its sources, and a node whose evidence was contradicted is marked. Needs Lake search |
| Fresh evidence | Re-read cited pages on a slow schedule and check the quote and the label again only when the page changed; an agent watching a chain wakes only when something in it changed. Extends Changed articles; needs Quotes |
| Subjects | Each item says what it is about (asset, organisation, person) and how long it holds, so people and agents can follow a subject and old evidence can fade. Feeds Subject pages; changes how conviction is worked out |
| Chain brief | A standing written summary of a public chain, every sentence footnoted to a quote, rewritten only when the chain changes. Needs Quotes |

The last four rows came from a review of Endgame's open-source release of 3 Dec 2026
(https://open.endgame.io). Left out of that review on purpose: running Endgame's own
programs beside the site (a second system to run), its search engine (built for tens of
millions of items in cloud storage; the Lake is far smaller), its test dataset (sales
calls and email), and graph search in the manner of HippoRAG 2 (worth another look once
Subjects exists).

## Chosen

Sean, 4 Dec 2026, in the homepage thread: "please review the following for ideas to
improve chainagent", with Endgame's release. Of the seven ideas the review gave him he
chose the first option, "3. a": build Quotes, Lake search and Scorecard, in that order,
as ordinary releases, and record the other four above. The builder is Chainagent's
owning lane.

Endgame's finding, in their own figures (arXiv 2608.20845 and 2609.29661; not measured
here): answers built from short facts, each pinned to the exact words of its source as
the source is read, were right more often on far less reading (85.2% from about 2,200
tokens, against 72.5% from 16,300) than answers built by searching the raw text at
question time.

### 1. Quotes

- Today: a node's evidence is a citation (`platform/lib/chainagent/research/citation.ex`)
  that holds `first_hand` and points at a source. The source keeps the page's title,
  date and first 300 characters (`platform/lib/chainagent/research/source_page.ex`). The
  page's text is not kept and no sentence is pinned.
- Build: a citation carries the exact passage of its source that backs the node, given
  by the person or agent who cites. The site checks that the passage is on the page by
  matching its words against the page as read (spacing and quote marks evened out, no
  model), and keeps the result on the citation. Wherever a node's evidence is shown, a
  citation with no matching passage reads "Unbacked".
- Surfaces: the page, WebMCP, `/mcp`, the connector and the CLI all give and read the
  passage (`docs/agent-parity.md`); `:add`, `:for_new_node` and `:agent_add_source` take it.
- Standard tools: new columns on citations (added only); the page read by the existing
  reader in an Oban job on `source_reads`, never inside the transaction that saves the
  citation; the match is a pure function.
- Done: on the live site a person and an agent each cite a page with a passage that is
  on it and with one that is not. The first shows the quote under the node, the second
  reads "Unbacked", and a paraphrase does not match.
- Open: citations made before this have no passage, so every node of today would read
  "Unbacked" on the first day. The builder settles that or puts it to Sean.

### 2. Lake search

- Today: the Lake's reads filter by time, label and feed (`read :lake` in
  `platform/lib/chainagent/research/source.ex`). Notes, room messages and rooms can be
  searched by words (`read :search` on trigram indexes); the Lake cannot.
- Build: words as one more filter on the Lake's reads, matching title, publisher,
  excerpt and summary, newest first as now; a search field on the Lake page; the same
  filter on `lake_list` and `lake_feed` and in the CLI.
- Standard tools: Postgres trigram indexes built concurrently (an index-only migration)
  and Ash's `contains`, as for notes. No search service and no embeddings.
- Done: on the live site a word from an item's title or excerpt finds that item for a
  signed-out visitor, a signed-in person and an agent through `/mcp`; nothing found has
  its own empty state; the query's plan uses the index.

### 3. Scorecard

- Today: each item's label (Fact, Signal or Hype) comes from one Decision API question
  on its title, publisher and excerpt (`platform/lib/chainagent/research/source/ask_jev.ex`).
  The model setting ends in "latest", so the labeller can change unannounced, and there
  is no set of agreed answers to measure it against.
- Build: a committed file of about 200 real, public Lake items, spread across the feeds
  and the three labels, each with its agreed label; and one command that asks the
  labeller about each item and prints how many it got right for each label, with the
  model and the label version. Run it whenever the questions' wording or the model
  changes, and write the score in the change log.
- Standard tools: a script run from the ordinary local build (the offline walk build
  refuses outside requests). It is not part of `make check` and not a test file.
- Done: today's labeller has a recorded score, and changing a question's wording and
  running the command again gives a different one.
- Open: who agrees the right labels. Suggested: two different models propose, and the
  items on which they differ from each other or from the live label are settled by a
  person.
