defmodule Chainagent.Research.Node.PinReference do
  @moduledoc """
  Pins a new chain node to the referenced chain's current revision, once the
  reference is known not to close a loop.

  The referenced chain is read as the actor: one they may not see is not found,
  so a reference neither reveals nor pins a private chain of someone else's. A
  reference closes a loop when the referenced chain is this chain or already
  reaches it through references, at any depth (`Chainagent.Research.Refused`,
  `reference_cycle`).

  Two references added at once in different chains could each close half of a
  loop, so every reference is added under one transaction-scoped Postgres
  advisory lock: the second waits for the first to commit and then sees its
  reference. The walk reads every chain's references, those of chains the actor
  may not see included, since a loop through them is still a loop; only whether
  there is one leaves it.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Chainagent.Research.{Chain, Node, Refused}

  # The advisory lock every chain reference is added under; any fixed number
  # nothing else on the database locks.
  @references_lock 7_310_442_918_031

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      chain_id = Ash.Changeset.get_attribute(changeset, :chain_id)
      referenced_id = Ash.Changeset.get_attribute(changeset, :referenced_chain_id)
      Chainagent.Repo.query!("SELECT pg_advisory_xact_lock($1)", [@references_lock])

      with {:ok, referenced} <- Ash.get(Chain, referenced_id, scope: context),
           {:ok, false} <- walk([referenced_id], chain_id, MapSet.new([referenced_id])) do
        Ash.Changeset.force_change_attribute(changeset, :referenced_revision, referenced.revision)
      else
        {:ok, true} ->
          Ash.Changeset.add_error(
            changeset,
            Refused.exception(code: :reference_cycle, ids: [referenced_id])
          )

        {:error, error} ->
          Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  # Whether the chains in `frontier` reach `target` through references, one hop
  # of chains read at a time.
  defp walk([], _target, _seen), do: {:ok, false}

  defp walk(frontier, target, seen) do
    if target in frontier do
      {:ok, true}
    else
      with {:ok, referenced} <- references(frontier) do
        frontier = referenced |> Enum.uniq() |> Enum.reject(&MapSet.member?(seen, &1))
        walk(frontier, target, MapSet.union(seen, MapSet.new(frontier)))
      end
    end
  end

  # The chains the given chains refer to, whoever may read them: the walk needs
  # them all, and only yes or no leaves this module.
  defp references(chain_ids) do
    Node
    |> Ash.Query.filter(kind == :chain and chain_id in ^chain_ids)
    |> Ash.Query.select([:referenced_chain_id])
    |> Ash.read(authorize?: false)
    |> case do
      {:ok, nodes} -> {:ok, Enum.map(nodes, & &1.referenced_chain_id)}
      {:error, error} -> {:error, error}
    end
  end
end
