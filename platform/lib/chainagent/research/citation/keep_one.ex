defmodule Chainagent.Research.Citation.KeepOne do
  @moduledoc """
  Refuses to remove an evidence node's last source (`Chainagent.Research.Refused`,
  `last_citation`). It counts after `Chainagent.Research.Changes.TakeTurn` has
  locked the chain, so two removals at once cannot each leave the other's
  citation as the last and remove it.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Chainagent.Research.Refused

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      node_id = changeset.data.node_id

      case changeset.resource
           |> Ash.Query.filter(node_id == ^node_id)
           |> Ash.count(scope: context) do
        {:ok, count} when count > 1 ->
          changeset

        {:ok, _count} ->
          Ash.Changeset.add_error(
            changeset,
            Refused.exception(code: :last_citation, ids: [node_id])
          )

        {:error, error} ->
          Ash.Changeset.add_error(changeset, error)
      end
    end)
  end
end
