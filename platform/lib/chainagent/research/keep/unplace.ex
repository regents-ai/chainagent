defmodule Chainagent.Research.Keep.Unplace do
  @moduledoc """
  Takes a placed keep's node off its chain when the person removes or moves the
  keep (`Chainagent.Research.Keep` `:remove`, `:move`). The keep, already locked,
  is written without its node first; then the node is removed through the
  chain's own remove (`Chainagent.Research.Node` `:remove`), as the person, at
  the chain's revision now, in the keep's transaction. So the keep is locked
  before the chain, as in every change to a keep, and the node's remove finds no
  keep on it.
  """

  use Ash.Resource.Change

  alias Chainagent.Research.{Chain, Node}

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, &off_node(&1, &1.data.node_id, context))
  end

  defp off_node(changeset, nil, _context), do: changeset

  defp off_node(changeset, node_id, context) do
    changeset
    |> Ash.Changeset.force_change_attribute(:node_id, nil)
    |> Ash.Changeset.after_action(fn _changeset, keep ->
      with :ok <- unplace(node_id, context), do: {:ok, keep}
    end)
  end

  defp unplace(node_id, context) do
    with {:ok, node} <- Ash.get(Node, node_id, scope: context),
         {:ok, chain} <- Ash.get(Chain, node.chain_id, scope: context) do
      node
      |> Ash.Changeset.for_destroy(:remove, %{expected_revision: chain.revision}, scope: context)
      |> Ash.destroy()
    end
  end
end
