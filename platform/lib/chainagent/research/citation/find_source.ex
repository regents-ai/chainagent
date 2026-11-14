defmodule Chainagent.Research.Citation.FindSource do
  @moduledoc """
  The source a citation names: the one already here for its link in any spelling,
  or a new one with the title, publisher and date given
  (`Chainagent.Research.Source` `:find_or_create`).
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      input = Map.take(changeset.arguments, [:url, :title, :publisher, :published_on])

      case Ash.create(Chainagent.Research.Source, input, action: :find_or_create, scope: context) do
        {:ok, source} -> Ash.Changeset.force_change_attribute(changeset, :source_id, source.id)
        {:error, error} -> Ash.Changeset.add_error(changeset, error)
      end
    end)
  end
end
