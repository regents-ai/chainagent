defmodule Chainagent.Research.Changes.TakeTurn do
  @moduledoc """
  The first step of every change to a chain's content (a node, a citation or a
  link): inside the change's transaction, moves the chain on from the
  `expected_revision` argument to the next revision (`Chainagent.Research.Chain`
  `:advance`), as the actor, so only the chain's owner gets past it.

  The chain's row stays locked until the change commits, so each later step reads
  the chain as it is and no other change to the same chain lands in between. A
  chain no longer at `expected_revision` fails the change with
  `Chainagent.Research.Conflict` before anything is written.

  The chain moved on is kept in the changeset's context for
  `Chainagent.Research.Changes.RecordRevision`. A change answered by a row already
  there (`Chainagent.Research.Changes.ReturnExisting`) changes nothing and skips
  this.
  """

  use Ash.Resource.Change

  alias Chainagent.Research.{Chain, Changes, Citation, Node}

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      if Changes.existing?(changeset), do: changeset, else: take_turn(changeset, context)
    end)
  end

  defp take_turn(changeset, context) do
    expected = Ash.Changeset.get_argument(changeset, :expected_revision)

    with {:ok, chain_id} <- chain_id(changeset, context),
         {:ok, chain} <- Ash.get(Chain, chain_id, scope: context),
         {:ok, chain} <-
           Ash.update(chain, %{expected_revision: expected}, action: :advance, scope: context) do
      Ash.Changeset.put_context(changeset, :research_chain, chain)
    else
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  defp chain_id(%{resource: Citation} = changeset, context) do
    with {:ok, node} <-
           Ash.get(Node, Ash.Changeset.get_attribute(changeset, :node_id), scope: context) do
      {:ok, node.chain_id}
    end
  end

  defp chain_id(changeset, _context), do: {:ok, Ash.Changeset.get_attribute(changeset, :chain_id)}
end
