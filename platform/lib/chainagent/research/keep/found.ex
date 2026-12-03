defmodule Chainagent.Research.Keep.Found do
  @moduledoc """
  Keeps and places a find in one transaction (`Chainagent.Research.Keep`
  `:keep_found`), as the actor. Before the keep is written, the found page
  becomes its source, found or made through `Chainagent.Research.Source`
  `:find_or_create`, titled by the page (`page_title`), with its `publisher`,
  and dated by the event's day (`on`). Once the keep is written, it is placed
  at `expected_revision` as an evidence node titled by the event (`title`) and
  dated by its day (`:place`, `Chainagent.Research.Keep.Place`). Any refusal,
  a stale revision included, rolls back all three.
  """

  use Ash.Resource.Change

  alias Chainagent.Research

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> Ash.Changeset.before_action(&source(&1, context))
    |> Ash.Changeset.after_action(&place(&1, &2, context))
  end

  defp source(changeset, context) do
    page = %{
      url: Ash.Changeset.get_argument(changeset, :url),
      title: Ash.Changeset.get_argument(changeset, :page_title),
      publisher: Ash.Changeset.get_argument(changeset, :publisher),
      published_on: Ash.Changeset.get_argument(changeset, :on)
    }

    case Research.find_or_create_source(page, scope: context) do
      {:ok, source} -> Ash.Changeset.force_change_attribute(changeset, :source_id, source.id)
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  defp place(changeset, keep, context) do
    Research.place_keep(
      keep,
      Map.take(changeset.arguments, [:expected_revision, :title, :on]),
      scope: context
    )
  end
end
