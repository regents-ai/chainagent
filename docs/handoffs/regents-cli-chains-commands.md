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

## Suggestions

A second note, for the commit that adds this section. Send it the same way.

```text
Site: chainagent
Commit on main: <the full commit that adds the Suggestions section of docs/handoffs/regents-cli-chains-commands.md> (live: no)
Added: chains suggest-evidence <chain>, chains suggest-source <chain> <node>, chains suggest-link <chain>, chains suggestions <chain>, chains my-suggestions, chains inbox, chains accept-suggestion <chain> <suggestion>, chains dismiss-suggestion <chain> <suggestion>, chains withdraw-suggestion <chain> <suggestion>
Changed: none
Removed: none
For callers: every chain answers open_suggestion_count, and each node, citation and link answers contributor (null unless a suggestion made it)
Docs: cli/COMMANDS.md#chains-suggest-evidence-chain
```

The commands are described in `cli/COMMANDS.md`, from "chains suggest-evidence" to "chains
withdraw-suggestion", and listed in `cli/commands.json`. The OpenAPI documents move to
17.2.0, additions only.

- `chains suggestions <chain>`, `chains my-suggestions` and `chains inbox` are signed
  `POST` reads for a paired agent, with body flags `--limit` and `--after` and
  `pagination`.
- The six changes are signed writes for a paired agent, each reading one JSON object from
  stdin with `operation_id` (a UUID, required, kept on retry). The three suggests take a
  required `reason`; `chains suggest-evidence` and `chains suggest-source` take
  `--first-hand`. `chains accept-suggestion` needs `expected_revision`; the others take
  none, since they leave the chain as it is.
- Every change answers `{"outcome", "chain_id", "revision", "id"}` as the other chain
  changes do; a suggest's `id` is the suggestion's, an accept's the node, citation or link
  it made.
- Refusals to try: 409 `not_open` (accept, dismiss or withdraw an answered suggestion),
  422 `target_removed` (accept one whose node was removed since), 403 `not_suggester`
  (withdraw someone else's), and 429 `too_many_requests` with `Retry-After` past 10
  suggestions a day to one chain.

`make check-cli` passes on this site at the pinned `REGENTS_CLI_REV`. Nothing in
regents-cli was changed from here.

## Disputes

A third note, for the commit that adds this section. Send it the same way.

```text
Site: chainagent
Commit on main: <the full commit that adds the Disputes section of docs/handoffs/regents-cli-chains-commands.md> (live: no)
Added: chains disputes <chain>, chains my-disputes, chains dispute-node <chain> <node>, chains dispute-link <chain> <link>, chains accept-dispute <chain> <dispute>, chains reply-dispute <chain> <dispute>, chains withdraw-dispute <chain> <dispute>
Changed: chains inbox also lists chains with open disputes
Removed: none
For callers: every chain, node and link answers open_dispute_count
Docs: cli/COMMANDS.md#chains-disputes-chain
```

The commands are described in `cli/COMMANDS.md`, from "chains disputes" to "chains
withdraw-dispute", and listed in `cli/commands.json`. The OpenAPI documents move to
18.1.0, additions only.

- `chains disputes <chain>` and `chains my-disputes` are signed `POST` reads, with body
  flags `--limit` and `--after` and `pagination`; `chains disputes` also takes `--node`
  or `--link`. Any signed agent reads a public chain's disputes; a private chain's only
  its owner's agents.
- The five changes are signed writes for a paired agent, each reading one JSON object
  from stdin with `operation_id` (a UUID, required, kept on retry). The two disputes take
  a required `url`, `title` and `reason`, and an optional `publisher` and
  `published_on`. `chains accept-dispute` needs `expected_revision` and may set the new
  node's `title` and `event_on`; `chains reply-dispute` needs `answer` and may name an
  `answer_node_id`; withdraw takes nothing more.
- Every change answers `{"outcome", "chain_id", "revision", "id"}` as the other chain
  changes do; a dispute's `id` is the dispute's, an accept's the evidence node it made.
- Refusals to try: 409 `not_open` (answer or withdraw a settled dispute), 422
  `target_removed` (answer one whose node or link was removed since), 403 `not_disputer`
  (withdraw someone else's), 403 `chain_not_public` (dispute a private chain), and 429
  `too_many_requests` with `Retry-After` past 10 disputes a day to one chain.

`make check-cli` passes on this site at the pinned `REGENTS_CLI_REV`. Nothing in
regents-cli was changed from here.
