defmodule Chainagent.Research.Citation.OnEvidence do
  @moduledoc """
  Refuses a source for a node that is not evidence (`Chainagent.Research.Refused`,
  `not_evidence`). The node is read as the actor, so a node they may not see is
  not found. A node's kind never changes, so this needs no lock.
  """

  use Ash.Resource.Change

  alias Chainagent.Research.{Node, Refused}

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      node_id = Ash.Changeset.get_attribute(changeset, :node_id)

      case Ash.get(Node, node_id, scope: context) do
        {:ok, %{kind: :evidence}} ->
          changeset

        {:ok, _node} ->
          Ash.Changeset.add_error(
            changeset,
            Refused.exception(code: :not_evidence, ids: [node_id])
          )

        {:error, error} ->
          Ash.Changeset.add_error(changeset, error)
      end
    end)
  end
end
