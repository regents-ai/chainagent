defmodule Chainagent.Research.Source.ReadOnce do
  @moduledoc """
  Queues a source's one read (`Chainagent.Research.Source` `:retrieve`) when a
  person or agent first cites or saves it, in the transaction that saves it, so
  the job exists exactly when it is needed.

  A new link is queued at once. A link already here is answered as it is, and
  queued then only while it is still `link_supplied`: an item a Stream brought,
  which waits unread until someone uses it. Its read job is one a source, so a
  link waiting for its read is never queued twice.

  Each new source counts against its writer's `source` allowance
  (`Chainagent.Limits`); past it, the save is refused with the seconds left of
  the day as `retry_after`, and nothing is written. Citing a link already here
  spends none of it.
  """

  use Ash.Resource.Change

  alias Ash.Error.Changes.InvalidAttribute
  alias Chainagent.Limits

  @spent "That is as many new links as a day allows. Cite a link already here, or try again tomorrow."

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    Ash.Changeset.after_action(changeset, fn
      _changeset,
      %{__metadata__: %{upsert_skipped: true}, fetch_state: :link_supplied} = source ->
        AshOban.run_trigger(source, :retrieve)
        {:ok, source}

      _changeset, %{__metadata__: %{upsert_skipped: true}} = source ->
        {:ok, source}

      _changeset, source ->
        case Limits.spend_until(:source, Limits.writer(actor)) do
          :ok ->
            AshOban.run_trigger(source, :retrieve)
            {:ok, source}

          {:limited, seconds} ->
            {:error,
             InvalidAttribute.exception(
               field: :url,
               message: @spent,
               vars: [retry_after: seconds]
             )}
        end
    end)
  end
end
