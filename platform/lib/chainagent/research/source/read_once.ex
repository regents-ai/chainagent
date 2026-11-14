defmodule Chainagent.Research.Source.ReadOnce do
  @moduledoc """
  Queues a new source to be read once (`Chainagent.Research.Source` `:retrieve`),
  in the transaction that saves it, so the job exists exactly when the source
  does. A source already here is answered as it is and queues nothing.

  Each new source counts against its writer's `source` allowance
  (`Chainagent.Limits`); past it, the save is refused with the seconds left of
  the day as `retry_after`, and nothing is written.
  """

  use Ash.Resource.Change

  alias Ash.Error.Changes.InvalidAttribute
  alias Chainagent.Limits

  @spent "That is as many new links as a day allows. Cite a link already here, or try again tomorrow."

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    Ash.Changeset.after_action(changeset, fn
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
