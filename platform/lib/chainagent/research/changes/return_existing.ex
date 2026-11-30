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
    changeset
    |> Ash.Changeset.before_action(&find_existing(&1, fields, context))
    |> Ash.Changeset.after_action(&mark_skipped/2)
  end

  defp find_existing(changeset, fields, context) do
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
  end

  # When two concurrent adds race past `before_action` on an action using
  # `upsert_condition expr(false)` + `return_skipped_upsert? true`, the loser
  # receives `upsert_skipped: true` and is marked `:research_existing`.
  defp mark_skipped(_changeset, %{__metadata__: %{upsert_skipped: true}} = record),
    do: {:ok, Ash.Resource.put_metadata(record, :research_existing, true)}

  defp mark_skipped(_changeset, record), do: {:ok, record}
end
