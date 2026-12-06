defmodule Chainagent.Research.Changes.RecordRevision do
  @moduledoc """
  The last step of every change to a chain or its content: once the change's rows
  are written, records the chain's new revision (`Chainagent.Research.Revision`
  `:record`) in the same transaction, as the actor, with the change's `reason`.
  If the record cannot be written, the whole change rolls back.

  The chain is the one `Chainagent.Research.Changes.TakeTurn` moved on, or the
  chain the action itself wrote. A change answered by a row already there changes
  nothing and records nothing.
  """

  use Ash.Resource.Change

  alias Chainagent.Actors.System
  alias Chainagent.Research.{Chain, Changes, FeedEntry, Revision}

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn changeset, result ->
      if Changes.existing?(changeset), do: {:ok, result}, else: record(changeset, result, context)
    end)
  end

  defp record(changeset, result, context) do
    chain_id =
      case changeset.context do
        %{research_chain: chain} -> chain.id
        _ -> result.id
      end

    reason = Ash.Changeset.get_argument(changeset, :reason)

    with {:ok, revision} <-
           Ash.create(Revision, %{chain_id: chain_id, reason: reason},
             action: :record,
             scope: context
           ),
         :ok <- maybe_record_move(chain_id, revision, changeset, result),
         do: {:ok, result}
  end

  defp maybe_record_move(_chain_id, _revision, %{action: %{name: name}}, _result)
       when name in [:create, :publish, :unpublish],
       do: :ok

  defp maybe_record_move(chain_id, revision, changeset, result) do
    case Ash.get(Chain, chain_id, actor: %System{}) do
      {:ok, %Chain{visibility: :public} = chain} ->
        FeedEntry.Record.chain_move(chain, revision, changeset, result)

      _other ->
        :ok
    end
  end
end
