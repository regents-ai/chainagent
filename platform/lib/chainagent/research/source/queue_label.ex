defmodule Chainagent.Research.Source.QueueLabel do
  @moduledoc """
  Queues a new Lake item's one question to Jev (`Chainagent.Research.Source`
  `:label`) in the transaction that saves it, so the job exists exactly when the
  item does. An item already here is answered as it is and queues nothing, and a
  server with no Jev key queues nothing (`Chainagent.Research.LakeLabels`).
  """

  use Ash.Resource.Change

  alias Chainagent.Research.LakeLabels

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn
      _changeset, %{__metadata__: %{upsert_skipped: true}} = source ->
        {:ok, source}

      _changeset, source ->
        if LakeLabels.asking?(), do: AshOban.run_trigger(source, :label)
        {:ok, source}
    end)
  end
end
