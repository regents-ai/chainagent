defmodule Chainagent.Research.Dispute.Answered do
  @moduledoc """
  Holds a reply's `answer_node` to an evidence node of the dispute's chain,
  checked inside the reply's transaction: one elsewhere is `not_in_chain`, one
  of another kind `not_evidence` (`Chainagent.Research.Refused`).
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Chainagent.Research.{Node, Refused}

  @impl true
  def change(changeset, _opts, context) do
    case Ash.Changeset.get_attribute(changeset, :answer_node_id) do
      nil -> changeset
      id -> Ash.Changeset.before_action(changeset, &check(&1, id, context))
    end
  end

  defp check(changeset, id, context) do
    Node
    |> Ash.Query.filter(id == ^id and chain_id == ^changeset.data.chain_id)
    |> Ash.read_one(scope: context)
    |> case do
      {:ok, %Node{kind: :evidence}} -> changeset
      {:ok, %Node{}} -> refuse(changeset, :not_evidence, id)
      {:ok, nil} -> refuse(changeset, :not_in_chain, id)
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  defp refuse(changeset, code, id),
    do: Ash.Changeset.add_error(changeset, Refused.exception(code: code, ids: [id]))
end
