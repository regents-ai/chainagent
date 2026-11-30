defmodule Chainagent.Research.Keep.Once do
  @moduledoc """
  A person keeps an item once for each chain, and once loose
  (`Chainagent.Research.Keep` `:keep`). Keeping it again answers the keep already
  there, with `research_existing: true` in its metadata, and writes nothing; one
  the person removed is refused (`Chainagent.Research.Refused` `keep_removed`),
  so their agent never keeps it for that chain again.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Chainagent.Research.Refused

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> Ash.Changeset.before_action(&check_existing(&1, context))
    |> Ash.Changeset.after_action(&reconcile_skipped/2)
  end

  defp check_existing(changeset, context) do
    case Ash.read_one(same(changeset), scope: context) do
      {:ok, nil} ->
        changeset

      {:ok, %{placement: :removed} = removed} ->
        Ash.Changeset.add_error(
          changeset,
          Refused.exception(code: :keep_removed, ids: [removed.id])
        )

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

  # When two concurrent keeps pass `before_action` together, the database's
  # `upsert_condition expr(false)` hands back the committed row with
  # `upsert_skipped: true`. Refusing a removed keep and marking an active one as
  # existing keeps concurrent calls identical to sequential repeats.
  defp reconcile_skipped(_changeset, %{__metadata__: %{upsert_skipped: true}} = keep) do
    if keep.state == :removed do
      {:error, Refused.exception(code: :keep_removed, ids: [keep.id])}
    else
      {:ok, Ash.Resource.put_metadata(keep, :research_existing, true)}
    end
  end

  defp reconcile_skipped(_changeset, keep), do: {:ok, keep}

  # The owner's keep of the same item for the same chain, or loose.
  defp same(changeset) do
    owner = Ash.Changeset.get_attribute(changeset, :owner_id)
    source = Ash.Changeset.get_attribute(changeset, :source_id)

    query =
      changeset.resource
      |> Ash.Query.filter(owner_id == ^owner and source_id == ^source)
      |> Ash.Query.load(:placement)

    case Ash.Changeset.get_attribute(changeset, :chain_id) do
      nil -> Ash.Query.filter(query, is_nil(chain_id))
      chain -> Ash.Query.filter(query, chain_id == ^chain)
    end
  end
end
