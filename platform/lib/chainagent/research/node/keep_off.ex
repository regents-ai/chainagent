defmodule Chainagent.Research.Node.KeepOff do
  @moduledoc """
  The first step of a node's remove (`Chainagent.Research.Node` `:remove`): locks
  the keep that placed the node, if one did, before the chain is locked
  (`Chainagent.Research.Changes.TakeTurn`), so every change to a keep and its
  chain takes the two locks in the same order.

  When the person removes the node, that is a correction of what their agent
  placed, as removing the keep on Yours is: the keep is removed with it
  (`Chainagent.Research.Keep` `:node_removed`), stays removed until the person
  puts it back, and its agent hears of it. When their agent removes the node,
  the keep is only left waiting to be placed again.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Chainagent.Actors.Human
  alias Chainagent.Research.Keep

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      case keep_off(changeset.data.id, context) do
        :ok -> changeset
        {:error, error} -> Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  defp keep_off(node_id, context) do
    keeps =
      Keep
      |> Ash.Query.filter(node_id == ^node_id)
      |> Ash.Query.lock(:for_update)

    with {:ok, keeps} <- Ash.read(keeps, scope: context) do
      if is_struct(context.actor, Human), do: remove(keeps, context), else: :ok
    end
  end

  defp remove(keeps, context) do
    Enum.reduce_while(keeps, :ok, fn keep, :ok ->
      case Ash.update(keep, %{}, action: :node_removed, scope: context) do
        {:ok, _removed} -> {:cont, :ok}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end
end
