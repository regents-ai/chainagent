defmodule Chainagent.Research.Attachment.Rules do
  @moduledoc """
  The rules a new attachment keeps, checked inside its transaction against the
  chains as the attacher reads them (`Chainagent.Research.Refused`):

  - `same_chain`: a chain is not attached to itself;
  - `not_public`: both chains are public, with the ids of those that are not;
  - `empty_chain`: the attached chain has at least one node.

  A new attachment answers the target's claim as read here (`claim_revision`). An
  attach answered by the attachment already there
  (`Chainagent.Research.Changes.ReturnExisting`) is not checked again.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Chainagent.Research.{Chain, Changes, Node, Refused}

  @impl true
  def change(changeset, _opts, context),
    do: Ash.Changeset.before_action(changeset, &keep(&1, context))

  defp keep(changeset, context) do
    if Changes.existing?(changeset),
      do: changeset,
      else: settle(changeset, check(changeset, context))
  end

  defp settle(changeset, {:ok, target}),
    do: Ash.Changeset.force_change_attribute(changeset, :claim_revision, target.claim_revision)

  defp settle(changeset, {:error, error}), do: Ash.Changeset.add_error(changeset, error)

  defp check(changeset, context) do
    attached = Ash.Changeset.get_attribute(changeset, :attached_chain_id)
    target = Ash.Changeset.get_attribute(changeset, :target_chain_id)

    with :ok <- different(attached, target),
         {:ok, chains} <- public([attached, target], context),
         :ok <- has_node(attached, context),
         do: {:ok, Enum.find(chains, &(&1.id == target))}
  end

  defp different(id, id), do: {:error, Refused.exception(code: :same_chain, ids: [id])}
  defp different(_attached, _target), do: :ok

  # Lock both chain rows in deterministic id order with FOR SHARE so a
  # concurrent unpublish or last-node removal cannot slip past the public and
  # non-empty checks, while concurrent attaches to the same target do not block.
  defp public(ids, context) do
    ordered = Enum.sort(ids)

    with {:ok, chains} <-
           Chain
           |> Ash.Query.filter(id in ^ordered and visibility == :public)
           |> Ash.Query.sort(id: :asc)
           |> Ash.Query.lock("FOR SHARE")
           |> Ash.read(scope: context) do
      case ids -- Enum.map(chains, & &1.id) do
        [] -> {:ok, chains}
        private -> {:error, Refused.exception(code: :not_public, ids: private)}
      end
    end
  end

  defp has_node(chain_id, context) do
    case Node |> Ash.Query.filter(chain_id == ^chain_id) |> Ash.exists(scope: context) do
      {:ok, true} -> :ok
      {:ok, false} -> {:error, Refused.exception(code: :empty_chain, ids: [chain_id])}
      {:error, error} -> {:error, error}
    end
  end
end
