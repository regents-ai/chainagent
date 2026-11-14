defmodule Chainagent.Research.Changes.ReturnExisting do
  @moduledoc """
  Answers an add with the row already there when one has the same `fields` (a
  link with the same ends and relation, a citation of the same source on the same
  node), as the actor reads it. That add changes nothing: its revision is not
  checked or moved on and nothing is recorded, so a repeat of an add that already
  landed gets the row it made. That row carries `research_existing: true` in its
  metadata, so the caller can tell it apart from a row the add wrote
  (`Chainagent.Research.AgentChange`).

  The database holds one row for those fields, so two identical adds at once
  cannot both write; the one that loses the race on the chain's revision fails
  with `Chainagent.Research.Conflict`, and finds the row when sent again.
  """

  use Ash.Resource.Change

  @impl true
  def init(opts), do: {:ok, Keyword.fetch!(opts, :fields)}

  @impl true
  def change(changeset, fields, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      filter = for field <- fields, do: {field, Ash.Changeset.get_attribute(changeset, field)}

      case Ash.read_one(Ash.Query.filter_input(changeset.resource, filter), scope: context) do
        {:ok, nil} ->
          changeset

        {:ok, existing} ->
          changeset
          |> Ash.Changeset.put_context(:research_existing, true)
          |> Ash.Changeset.set_result(
            {:ok, Ash.Resource.put_metadata(existing, :research_existing, true)}
          )

        {:error, error} ->
          Ash.Changeset.add_error(changeset, error)
      end
    end)
  end
end
