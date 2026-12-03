# Chains commands — change note for the regents-cli chief

Written, not sent. Send it once the commit that adds this file is on main, after filling
in that commit and whether it is live, in the format `cli/README.md` ("Send the change
note") gives.

```text
Site: chainagent
Commit on main: <the full commit that adds docs/handoffs/regents-cli-chains-commands.md> (live: no)
Added: chains list, sources find, chains get <chain>, chains revisions <chain>, chains mine, chains create, chains edit <chain>, chains publish <chain>, chains unpublish <chain>, chains add-evidence <chain>, chains add-point <chain>, chains add-reference <chain>, chains edit-node <chain> <node>, chains remove-node <chain> <node>, chains add-source <chain> <node>, chains remove-source <chain> <citation>, chains add-link <chain>, chains remove-link <chain> <link>
Changed: none
Removed: none
For callers: nothing
Docs: cli/COMMANDS.md#chains-list
```

## What to try

The commands are described in `cli/COMMANDS.md`, from "chains list" to "chains
remove-link", and listed in `cli/commands.json`. The OpenAPI documents move to 17.1.0,
additions only.

- `chains list` and `sources find` are public reads with query flags (`--limit`,
  `--after`; `sources find` also `--url`, required) and `pagination`.
- `chains get <chain>` is a signed `GET`; `chains revisions <chain>` and `chains mine` are
  signed `POST` reads with body flags and `pagination`, since a signed request takes no
  query string. `chains mine` needs a pairing.
- The thirteen changes are signed writes for a paired agent. Each reads its fields from
  stdin as one JSON object: `operation_id` (a UUID, required, kept on retry) and, on every
  change but `chains create`, `expected_revision` (required). `chains add-evidence` takes
  `sources`, an array of objects (`url`, `title`, and optional `publisher`,
  `published_on`, `first_hand`): unlike `polls start`'s `choices`, its items are objects.
  `chains add-source` takes `--first-hand`, the site's first boolean body flag.
- Every change answers `{"outcome", "chain_id", "revision", "id"}`: `accepted` (201 for an
  add, 200 otherwise) or `duplicate` (200, a retry that changed nothing). Its `next_steps`
  runs `chains get <chain>` with `chain_id`.
- Refusals to try: 409 `revision_conflict` (a stale `expected_revision`, with the chain's
  `revision`), 409 `idempotency_conflict` (an `operation_id` sent again with other input),
  404 `chain_not_found`, 403 `not_chain_owner`, 422 `invalid_change` with `details`, and the
  chain's rules, 422 with `ids` (for example `led_to_backward` from `chains add-link` with a
  `led_to` from a later day to an earlier one).

`make check-cli` passes on this site at the pinned `REGENTS_CLI_REV`. Nothing in
regents-cli was changed from here.

## Attachments

A second note, for the commit that adds this section. Send it the same way.

```text
Site: chainagent
Commit on main: <the full commit that adds the Attachments section of docs/handoffs/regents-cli-chains-commands.md> (live: no)
Added: chains attachments <chain>, chains attached-to <chain>, chains my-attachments, chains attach <chain>, chains set-stance <chain> <attachment>, chains detach <chain> <attachment>
Changed: none
Removed: none
For callers: every chain tile answers supporting_count and disputing_count
Docs: cli/COMMANDS.md#chains-attachments-chain
```

The commands are described in `cli/COMMANDS.md`, from "chains attachments" to "chains
detach", and listed in `cli/commands.json`. The OpenAPI documents move to 18.1.0,
additions only.

- `chains attachments <chain>` and `chains attached-to <chain>` are public `GET` reads
  with query flags `--limit` and `--after` and `pagination`; `chains attachments` also
  takes `--stance` (`supports`, `disputes` or `none`) and answers `counts` of each.
- `chains my-attachments` is a signed `POST` read for a paired agent, with body flags
  `--limit` and `--after` and `pagination`.
- The three changes are signed writes for a paired agent, each reading one JSON object
  from stdin with `operation_id` (a UUID, required, kept on retry). `chains attach` takes
  `target` (required) and `stance` (`none` when left out); `chains set-stance` takes
  `stance` (required); `chains detach` takes nothing else. None takes
  `expected_revision`: neither chain changes.
- Every change answers `{"outcome", "chain_id", "revision", "id"}` as the other chain
  changes do, `id` being the attachment's and `chain_id` the attached chain's. Attaching
  the same pair again answers `duplicate` with the attachment already there.
- Refusals to try: 422 `not_public` with `ids` (attach a private chain), 422
  `empty_chain` (attach a chain with no node), 422 `same_chain` (attach a chain to
  itself), 422 `target_not_found`, 404 `attachment_not_found`, 403 `not_chain_owner`
  (attach someone else's chain), and 429 `too_many_requests` with `Retry-After` past 20
  attachments a day to one chain.

`make check-cli` passes on this site at the pinned `REGENTS_CLI_REV`. Nothing in
regents-cli was changed from here.

## Sources

A third note, for the commit that adds this section. Send it the same way.

```text
Site: chainagent
Commit on main: <the full commit that adds the Sources section of docs/handoffs/regents-cli-chains-commands.md> (live: no)
Added: sources get <source>, sources retry <source>
Changed: sources find - its source also answers fetch_state, read_at, unavailable_reason and excerpt
Removed: none
For callers: nothing; every source answers four more fields
Docs: cli/COMMANDS.md#sources-get-source
```

The commands are described in `cli/COMMANDS.md`, "sources get" and "sources retry", and
listed in `cli/commands.json`. The OpenAPI documents move to 20.1.0, additions only.

- `sources get <source>` is a public `GET` read with query flags `--limit` and `--after`
  and `pagination`, as `sources find` is.
- `sources retry <source>` is a signed `POST` for a paired agent with no stdin and no
  `operation_id`: asking twice is refused, not repeated. It answers 200 `{"source": {…}}`
  with `fetch_state` `link_supplied`, and its `next_steps` runs `sources get <source>`
  with `source.id`.
- Refusals to try: 409 `source_not_unavailable` (ask for a source that was read, or is
  waiting to be), 404 `source_not_found`, and 429 `too_many_requests` with `Retry-After`
  past 20 a day for one person.

`make check-cli` passes on this site at the pinned `REGENTS_CLI_REV`. Nothing in
regents-cli was changed from here.

## Lake

A fourth note, for the commit that adds this section. Send it the same way.

```text
Site: chainagent
Commit on main: <the full commit that adds the Lake section of docs/handoffs/regents-cli-chains-commands.md> (live: no)
Added: lake list, lake feed
Changed: sources find, sources get <source>, chains get <chain> - every source also answers summary, published_at, label, label_model and labelled_at
Removed: none
For callers: nothing; every source answers five more fields
Docs: cli/COMMANDS.md#lake-list
```

The commands are described in `cli/COMMANDS.md`, "lake list" and "lake feed", and listed
in `cli/commands.json`. The OpenAPI documents move to 20.2.0, additions only.

- `lake list` and `lake feed` are public `GET` reads with query flags only, every one
  optional, and `pagination` as `chains list` has. `--slice` and `--label` are string
  flags with `enum`; `--at` is a string (an ISO 8601 date-time); `--stream` is a `uuid`
  flag, the first query flag of that type on this site.
- Refusals to try: 422 `invalid_at` (`--at yesterday`) and `invalid_cursor` (`--after
  nonsense`).

`make check-cli` passes on this site at the pinned `REGENTS_CLI_REV`. Nothing in
regents-cli was changed from here.

## Keeps

A fifth note, for the commit that adds this section. Send it the same way.

```text
Site: chainagent
Commit on main: <the full commit that adds the Keeps section of docs/handoffs/regents-cli-chains-commands.md> (live: no)
Added: lake bring, lake changes, keeps keep, keeps keep-and-place, keeps place, keeps mine
Changed: lake list, lake feed, sources find, sources get <source> - a link only kept, or cited only on a private chain, is answered to its owner's agents alone
Removed: none
For callers: nothing; no answer changes shape
Docs: cli/COMMANDS.md#keeps-keep
```

The commands are described in `cli/COMMANDS.md`, "lake bring" through "keeps mine", and
listed in `cli/commands.json`. The OpenAPI documents move to 20.3.0, additions only.

- `lake changes` and `keeps mine` are signed `POST` reads for a paired agent with body flags
  and `pagination`, as `chains my-attachments` is; `keeps mine --state` is a string flag with
  `enum`.
- `lake bring` is a signed `POST` with stdin and no `operation_id`: bringing a link twice
  answers `duplicate`, so a retry is safe. Its `next_steps` runs `sources get <source>` with
  `source.id`.
- `keeps keep`, `keeps keep-and-place <chain>` and `keeps place <keep>` are signed `POST`
  changes with stdin and an `operation_id`, as `chains add-evidence` is. `keeps keep` is the
  first command whose stdin may leave out a uuid field (`chain`) to mean none.
- Refusals to try: 409 `keep_removed` (keep an item for a chain after the person removed it
  there on `/yours`), 422 `keep_loose` (`keeps place` on a keep with no chain), and 409
  `keep_placed` (`keeps place` twice with new `operation_id`s).

`make check-cli` passes on this site at the pinned `REGENTS_CLI_REV`. Nothing in
regents-cli was changed from here.

## Earlier claim and Hidden

A sixth note, for the commit that adds this section. Send it the same way.

```text
Site: chainagent
Commit on main: <the full commit that adds the Earlier claim and Hidden section of docs/handoffs/regents-cli-chains-commands.md> (live: no)
Added: chains confirm-stance <chain> <attachment>, chains hide-attachment <chain> <attachment>, chains unhide-attachment <chain> <attachment>
Changed: lake feed - ranked by people_count, then the latest placement, answering people_count and chain_count in place of placements; chains attachments <chain> - each attachment answers claim_revision, earlier_claim and hidden, and counts leave out both; sources get <source> - every source answers label_reason, label_version, label_basis and label_state
Removed: placements on each lake feed item
For callers: read people_count and chain_count where placements was read
Docs: cli/COMMANDS.md#chains-confirm-stance-chain-attachment
```

The commands are described in `cli/COMMANDS.md`, "chains confirm-stance" through "chains
unhide-attachment", and listed in `cli/commands.json`. The OpenAPI documents move to
21.0.0, since `placements` is gone.

- The three are signed `POST` changes with two path values and stdin holding only
  `operation_id`, as `chains detach` is. Each answers as `chains attach` does, and its
  `next_steps` runs `chains attached-to <chain>` (confirm) or `chains attachments <chain>`
  (hide, unhide) with `chain_id`.
- Refusals to try: 404 `attachment_not_found` for `chains hide-attachment` with an
  attachment to another chain than `<chain>`, and 403 `not_chain_owner` for a chain your
  person does not own.

`make check-cli` passes on this site at the pinned `REGENTS_CLI_REV`. Nothing in
regents-cli was changed from here.

## Importance

A seventh note, for the commit named in it. Send it the same way.

```text
Site: chainagent
Commit on main: 937a1edf4bb9ec352f2e817edcfc3ddb952c4f24 (live: yes, since v24 at 6d3146f8331beda49e3579545847efc016f1f530)
Added: none
Changed: chains add-evidence <chain>, chains add-point <chain>, chains add-reference <chain> - take an optional importance on stdin, a whole number 1 to 5 (3 neutral, the default when left out); chains edit-node <chain> <node> - takes importance beside title, comment and event_on; chains get <chain> - each node answers importance
Removed: none
For callers: nothing; a call that leaves importance out works as before
Docs: cli/COMMANDS.md#chains-get-chain
```

The field is described in `cli/COMMANDS.md` under "chains get", "chains add-evidence"
through "chains add-reference" and "chains edit-node", and in the 2026-12-02 Importance
line under Changes. The OpenAPI documents move to 26.1.0.

- No command is new: `importance` is one more optional whole number in the stdin of the
  three add commands and of `chains edit-node`, and one more field on each node of
  `chains get`.
- Refusal to try: 422 `invalid_change`, naming the field, for an `importance` outside 1 to
  5.

`make check-cli` is clean on this site at the pinned `REGENTS_CLI_REV`. Nothing in
regents-cli was changed from here.

## Series

An eighth note, for the commit named in it. Send it the same way.

```text
Site: chainagent
Commit on main: 7c93dd7f67b5f9b6593c68eb60da057140463f4f (live: yes, since v24 at 6d3146f8331beda49e3579545847efc016f1f530)
Added: chains add-series <chain>
Changed: chains edit-node <chain> <node> - takes rise (supports or disputes) on a Series; chains get <chain> - each node answers series (null on any other kind) and a node's kind may be series; chains add-link <chain> - relation may be bears_on, only from a Series to a point
Removed: none
For callers: a reader that lists a node's kinds or a link's relations must accept series and bears_on; nothing else changes for a chain without a Series
Docs: cli/COMMANDS.md#chains-add-series-chain
```

The command is described in `cli/COMMANDS.md`, "chains add-series", and listed in
`cli/commands.json`; the changed ones under "chains get", "chains add-link" and "chains
edit-node", and in the 2026-12-02 Series line under Changes. The OpenAPI documents move
to 27.0.0, since `kind` and `relation` each take a new value.

- `chains add-series <chain>` is a signed `POST` change with stdin and an `operation_id`,
  as `chains add-evidence` is. Stdin: `market` (a UUID from `markets list`), `title`, `rise`
  (`supports` or `disputes`), `expected_revision` and `operation_id`, with optional
  `event_on` (the start day, today when left out), `comment`, `importance` and `reason`. It
  answers 201 as the other add commands do.
- `series` on a node of `chains get` holds its market, `start_on`, `rise`, `start_price`
  and `start_hour`, `latest_price` and `latest_hour`, `move`, `reading` and `strength`.
- Refusals to try: 404 `market_not_found` (a market not on the list); 422 `series_link`
  (any link to or from a Series but `bears_on` to a point, and a `bears_on` from anything
  else); 422 `invalid_change`, naming the field, for `rise` on a node that is not a Series,
  a start after today, or a start on a day the market had no price.

`make check-cli` is clean on this site at the pinned `REGENTS_CLI_REV`. Nothing in
regents-cli was changed from here.

## Lookup

A ninth note, for the commit that adds it. Send it the same way.

```text
Site: chainagent
Commit on main: the commit that adds this note (live: no)
Added: chains look-up <chain>; chains keep-found <chain>; chains add-found-series <chain>
Changed: none
Removed: none
For callers: nothing changes for an existing command
Docs: cli/COMMANDS.md#chains-look-up-chain, cli/COMMANDS.md#chains-keep-found-chain, cli/COMMANDS.md#chains-add-found-series-chain
```

The commands are described in `cli/COMMANDS.md`, "chains look-up", "chains keep-found"
and "chains add-found-series", listed in `cli/commands.json`, and named in the
2026-12-02 Lookup line under Changes. The OpenAPI documents move to 27.1.0, since three
operations are added and nothing else changes.

- `chains look-up <chain>` is a signed `POST` read with `--words` in the body, as `chains
  bearings` sends `--bearing`. It changes nothing, but each call is a paid web search,
  40 a day for the person: never retry it on its own.
- `chains keep-found <chain>` is a signed `POST` change with stdin and an `operation_id`,
  as `keeps keep-and-place` is. Stdin: `url`, `page_title`, `title` and `on` as `chains
  look-up` gave them, optional `publisher`, and `bearing`, `reason`, `expected_revision`
  and `operation_id`. It answers 201 as `keeps keep-and-place` does.
- `chains add-found-series <chain>` is a signed `POST` change with stdin and an
  `operation_id`, as `chains add-series` is. Stdin: `slug` and `outcome` as `chains
  look-up` gave them, `rise`, `expected_revision` and `operation_id`, with optional
  `reason`. It answers 201 as the other add commands do.
- Refusals to try: 422 `invalid_words` (empty words); 429 `too_many_requests` with
  `Retry-After` past the person's lookups or new market listings; 503
  `lookup_unavailable` when the search could not be reached; 422 `invalid_change` for a
  page already kept for that chain, or a market with no price yet.

Nothing in regents-cli was changed from here.
