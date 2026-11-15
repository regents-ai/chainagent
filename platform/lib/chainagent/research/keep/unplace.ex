defmodule Chainagent.Research.Keep.Unplace do
  @moduledoc """
  Takes a placed keep's node off its chain when the person removes or moves the
  keep (`Chainagent.Research.Keep` `:remove`, `:move`), through the chain's own
  remove (`Chainagent.Research.Node` `:remove`), as the person, at the chain's
  revision now, in the keep's transaction. The keep then waits to be placed.
  """

  use Ash.Resource.Change

  alias Chainagent.Research.{Chain, Node}

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      case changeset.data.node_id do
        nil -> changeset
        node_id -> unplace(changeset, node_id, context)
      end
    end)
  end

  defp unplace(changeset, node_id, context) do
    with {:ok, node} <- Ash.get(Node, node_id, scope: context),
         {:ok, chain} <- Ash.get(Chain, node.chain_id, scope: context),
         :ok <-
           node
           |> Ash.Changeset.for_destroy(:remove, %{expected_revision: chain.revision},
             scope: context
           )
           |> Ash.destroy() do
      Ash.Changeset.force_change_attribute(changeset, :node_id, nil)
    else
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end
end
