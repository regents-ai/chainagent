defmodule Chainagent.Research.LakeChange.Note do
  @moduledoc """
  Writes the change stream's entry (`Chainagent.Research.LakeChange`) for the
  change it is on, of the `kind` given, in that change's transaction, after its
  row is written and holding the stream's lock until it commits.

  An item answered as it already was (a skipped upsert) writes none, and nor does
  a label question that left the item unlabelled.
  """

  use Ash.Resource.Change

  alias Chainagent.Actors.System
  alias Chainagent.Research.LakeChange

  @impl true
  def init(opts), do: {:ok, Keyword.fetch!(opts, :kind)}

  @impl true
  def change(changeset, kind, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, record ->
      if noted?(kind, record), do: note(kind, record), else: {:ok, record}
    end)
  end

  defp noted?(_kind, %{__metadata__: %{upsert_skipped: true}}), do: false
  defp noted?(_kind, %{__metadata__: %{already_brought: true}}), do: false
  defp noted?(:labelled, source), do: not is_nil(source.label)
  defp noted?(_kind, _record), do: true

  defp note(kind, record) do
    :ok = LakeChange.lock()

    with {:ok, _entry} <-
           Ash.create(LakeChange, entry(kind, record), action: :note, actor: %System{}),
         do: {:ok, record}
  end

  defp entry(:steered, keep), do: %{kind: :steered, source_id: keep.source_id, keep_id: keep.id}
  defp entry(kind, source), do: %{kind: kind, source_id: source.id}
end
