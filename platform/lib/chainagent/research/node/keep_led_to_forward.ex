defmodule Chainagent.Research.Node.KeepLedToForward do
  @moduledoc """
  Refuses a new `event_on` that would make one of the node's `led_to` links point
  from a later date to an earlier one (`Chainagent.Research.Refused`,
  `led_to_backward`, naming the links). A link with an undated end points neither
  way.

  It runs after `Chainagent.Research.Changes.TakeTurn` has locked the chain, so no
  link or date in the chain changes before the edit commits.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Chainagent.Research.{Link, Refused}

  @impl true
  def change(changeset, _opts, context),
    do: Ash.Changeset.before_action(changeset, &check(&1, context))

  defp check(changeset, context) do
    id = changeset.data.id
    on = Ash.Changeset.get_attribute(changeset, :event_on)

    with {:ok, links} <-
           Link
           |> Ash.Query.filter(relation == :led_to and (from_node_id == ^id or to_node_id == ^id))
           |> Ash.Query.load([:from_node, :to_node])
           |> Ash.read(scope: context),
         [_ | _] = ids <- for(link <- links, backward?(link, id, on), do: link.id) do
      Ash.Changeset.add_error(changeset, Refused.exception(code: :led_to_backward, ids: ids))
    else
      [] -> changeset
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  defp backward?(_link, _id, nil), do: false

  defp backward?(%{from_node_id: id, to_node: %{event_on: to}}, id, on),
    do: not is_nil(to) and Date.after?(on, to)

  defp backward?(%{to_node_id: id, from_node: %{event_on: from}}, id, on),
    do: not is_nil(from) and Date.after?(from, on)
end
