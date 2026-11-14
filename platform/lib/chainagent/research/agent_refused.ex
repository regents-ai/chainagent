defmodule Chainagent.Research.AgentRefused do
  @moduledoc """
  An agent's chain read or change refused, named by the `code` every surface
  answers with (`ChainagentWeb.ChainsController` holds its words):

  - `agent_not_paired`, `person_not_here`: the agent is not acting for a person;
  - `chain_not_found`, `node_not_found`, `citation_not_found`, `link_not_found`,
    `suggestion_not_found`, `dispute_not_found`, `referenced_chain_not_found`:
    nothing the agent may read has that id, in that chain;
  - `not_chain_owner`: the chain is someone else's;
  - `chain_not_public`: only a public chain takes disputes;
  - `not_suggester`, `not_disputer`: the suggestion or dispute is someone
    else's to withdraw;
  - `not_open`: the suggestion or dispute was answered or withdrawn already;
  - `revision_conflict`: the chain is no longer at the `expected_revision` sent,
    with the `revision` it is at;
  - `idempotency_conflict`: the `operation_id` was already spent on another change;
  - `too_many_requests`: past the writer's allowance, for `retry_after` seconds;
  - one of a chain's rules (`Chainagent.Research.Refused`), with the `ids` it
    concerns;
  - `invalid_change`: input the change cannot take, with the `cause` that says why;
  - `invalid_url`, `invalid_limit`, `invalid_cursor`, `invalid_input`: a read's
    input it cannot take.
  """
  use Splode.Error, fields: [:code, :revision, :ids, :cause, :retry_after], class: :invalid

  def message(%{code: code}), do: "Refused: #{code}"
end
