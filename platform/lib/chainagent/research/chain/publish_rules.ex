defmodule Chainagent.Research.Chain.PublishRules do
  @moduledoc """
  Refuses to publish a chain (`Chainagent.Research.Refused`) unless:

  - every point is held up by at least one `supports` link from an evidence node
    or a chain node (`unsupported_point`, naming the points that are not);
  - every chain it refers to is public (`private_reference`, naming the chains
    that are not, or that the publisher may not see).

  Its claim is required of every chain, so it always has one. The rules are read
  after the publish has written and locked the chain's row, so no change to its
  content lands between the check and the commit.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Chainagent.Research.{Chain, Link, Node, Refused}

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, chain ->
      with {:ok, nodes} <- read(Node |> Ash.Query.filter(chain_id == ^chain.id), context),
           {:ok, links} <-
             read(
               Link |> Ash.Query.filter(chain_id == ^chain.id and relation == :supports),
               context
             ),
           :ok <- points_held_up(nodes, links),
           :ok <- references_public(nodes, context) do
        {:ok, chain}
      end
    end)
  end

  defp points_held_up(nodes, supports) do
    kinds = Map.new(nodes, &{&1.id, &1.kind})

    held =
      for link <- supports,
          kinds[link.from_node_id] in [:evidence, :chain],
          into: MapSet.new(),
          do: link.to_node_id

    case for(%{kind: :point, id: id} <- nodes, not MapSet.member?(held, id), do: id) do
      [] -> :ok
      ids -> {:error, Refused.exception(code: :unsupported_point, ids: ids)}
    end
  end

  # Read as the publisher, so a chain they may not see counts as not public.
  defp references_public(nodes, context) do
    referenced = for %{kind: :chain} = node <- nodes, uniq: true, do: node.referenced_chain_id

    with {:ok, public} <-
           read(Chain |> Ash.Query.filter(id in ^referenced and visibility == :public), context) do
      case referenced -- Enum.map(public, & &1.id) do
        [] -> :ok
        ids -> {:error, Refused.exception(code: :private_reference, ids: ids)}
      end
    end
  end

  defp read(query, context), do: Ash.read(query, scope: context)
end
