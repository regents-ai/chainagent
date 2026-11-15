defmodule Chainagent.Research.Keep.Place do
  @moduledoc """
  Places a keep's item on its chain (`Chainagent.Research.Keep` `:place`) through
  the chain's own add (`Chainagent.Research.Node` `:add`), as the actor, in the
  keep's transaction: an evidence node titled as the item, citing it, dated by
  the day it was published when the item says, at the `expected_revision` given
  and under every rule of a change to the chain, so a stale revision fails with
  `Chainagent.Research.Conflict` and nothing is written. The keep records the
  node. Its reason is the keep's own and goes nowhere near the node.
  """

  use Ash.Resource.Change

  alias Chainagent.Research.{Node, Source}

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      keep = changeset.data
      expected = Ash.Changeset.get_argument(changeset, :expected_revision)

      with {:ok, source} <- Ash.get(Source, keep.source_id, scope: context),
           {:ok, node} <- Ash.create(Node, node(keep, source, expected), scope: context) do
        Ash.Changeset.force_change_attribute(changeset, :node_id, node.id)
      else
        {:error, error} -> Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  defp node(keep, source, expected) do
    %{
      chain_id: keep.chain_id,
      kind: :evidence,
      title: source.title,
      event_on: source.published_on,
      expected_revision: expected,
      sources: [
        %{
          url: source.url,
          title: source.title,
          publisher: source.publisher,
          published_on: source.published_on
        }
      ]
    }
  end
end
