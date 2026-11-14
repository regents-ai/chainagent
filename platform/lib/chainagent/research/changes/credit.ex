defmodule Chainagent.Research.Changes.Credit do
  @moduledoc """
  Credits a node, citation or link to the person who sent it in, when the owner
  accepts their suggestion or dispute (`Chainagent.Research.Suggestion`,
  `Chainagent.Research.Dispute`): `contributed_by` is their account and
  `contributed_via_agent` the agent that sent it for them, nil when they did.

  The credit travels only in the shared context of the accept, `%{research_credit:
  %{by: account_id, via: agent_id}}`, which reaches the citations a new node adds
  with it and which no input can set. Without it nothing is credited.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    case changeset.context do
      %{shared: %{research_credit: %{by: by, via: via}}} ->
        changeset
        |> Ash.Changeset.force_change_attribute(:contributed_by_id, by)
        |> Ash.Changeset.force_change_attribute(:contributed_via_agent_id, via)

      _owner_alone ->
        changeset
    end
  end
end
