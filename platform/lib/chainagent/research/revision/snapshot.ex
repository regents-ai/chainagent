defmodule Chainagent.Research.Revision.Snapshot do
  @moduledoc """
  Fills a new revision from its chain as it stands inside the change being
  recorded: `number` is the chain's revision, and `snapshot` is

      %{
        "chain" => %{"title", "claim", "description", "mode", "visibility", "market_id"},
        "nodes" => [%{"id", "kind", "title", "comment", "event_on", "importance",
                      "referenced_chain_id", "referenced_revision", "market_id",
                      "rise"}],
        "citations" => [%{"id", "node_id", "source_id", "url", "first_hand"}],
        "links" => [%{"id", "from_node_id", "to_node_id", "relation"}]
      }

  with text keys and values as the database keeps them, each list in the order
  its rows were added. The chain is read as the actor, its owner.
  """

  use Ash.Resource.Change

  alias Chainagent.Research.Chain

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      chain_id = Ash.Changeset.get_attribute(changeset, :chain_id)

      case Ash.get(Chain, chain_id, load: [:links, nodes: [citations: :source]], scope: context) do
        {:ok, chain} ->
          changeset
          |> Ash.Changeset.force_change_attribute(:number, chain.revision)
          |> Ash.Changeset.force_change_attribute(:snapshot, snapshot(chain))

        {:error, error} ->
          Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  defp snapshot(chain) do
    nodes = in_order(chain.nodes)

    %{
      "chain" => %{
        "title" => chain.title,
        "claim" => chain.claim,
        "description" => chain.description,
        "mode" => to_string(chain.mode),
        "visibility" => to_string(chain.visibility),
        "market_id" => chain.market_id
      },
      "nodes" => Enum.map(nodes, &node_entry/1),
      "citations" =>
        for(node <- nodes, citation <- in_order(node.citations), do: citation_entry(citation)),
      "links" => chain.links |> in_order() |> Enum.map(&link_entry/1)
    }
  end

  defp node_entry(node) do
    %{
      "id" => node.id,
      "kind" => to_string(node.kind),
      "title" => node.title,
      "comment" => node.comment,
      "event_on" => node.event_on && Date.to_iso8601(node.event_on),
      "importance" => node.importance,
      "referenced_chain_id" => node.referenced_chain_id,
      "referenced_revision" => node.referenced_revision,
      "market_id" => node.market_id,
      "rise" => node.rise && to_string(node.rise)
    }
  end

  defp citation_entry(citation) do
    %{
      "id" => citation.id,
      "node_id" => citation.node_id,
      "source_id" => citation.source_id,
      "url" => citation.source.url,
      "first_hand" => citation.first_hand,
      "quote" => citation.quote
    }
  end

  defp link_entry(link) do
    %{
      "id" => link.id,
      "from_node_id" => link.from_node_id,
      "to_node_id" => link.to_node_id,
      "relation" => to_string(link.relation)
    }
  end

  defp in_order(rows),
    do: Enum.sort_by(rows, &{DateTime.to_unix(&1.inserted_at, :microsecond), &1.id})
end
