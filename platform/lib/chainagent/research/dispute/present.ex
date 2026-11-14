defmodule Chainagent.Research.Dispute.Present do
  @moduledoc """
  Refuses an answer to, or a withdrawal of, a dispute whose node or link has
  been removed since (`target_removed`, `Chainagent.Research.Refused`), checked
  inside the change's transaction. Such a dispute is no longer open and stays
  readable.

  `target/2` reads what a dispute names, in its chain, as the reader: the node,
  the link, or nil when it is not there.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Chainagent.Research.{Link, Node, Refused}

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      case target(changeset.data, context) do
        {:ok, nil} ->
          Ash.Changeset.add_error(
            changeset,
            Refused.exception(code: :target_removed, ids: [named(changeset.data)])
          )

        {:ok, _target} ->
          changeset

        {:error, error} ->
          Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  @doc "The node or link a dispute names, in its chain; nil when it is not there."
  def target(%{node_id: nil, link_id: id, chain_id: chain_id}, context),
    do: Link |> Ash.Query.filter(id == ^id and chain_id == ^chain_id) |> Ash.read_one(scope: context)

  def target(%{node_id: id, chain_id: chain_id}, context),
    do: Node |> Ash.Query.filter(id == ^id and chain_id == ^chain_id) |> Ash.read_one(scope: context)

  @doc "The id of what a dispute names."
  def named(dispute), do: dispute.node_id || dispute.link_id
end
