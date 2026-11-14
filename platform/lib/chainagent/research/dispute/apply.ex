defmodule Chainagent.Research.Dispute.Apply do
  @moduledoc """
  Takes an accepted dispute's source into its chain, once its row is written
  and locked, through the chain's own changes and in the same transaction, as
  the actor, against the `expected_revision` the owner sent: one new evidence
  node citing the source, with a `contradicts` link to the disputed node, or to
  the disputed link's `to` node (`Chainagent.Research.Node` `:add`), in one
  revision.

  The node takes the `title` the owner gave, else the source's own, and the
  `event_on` they gave. It is credited to the person who sent the dispute
  (`Chainagent.Research.Changes.Credit`), and the revision keeps the dispute's
  reason. A node or link that is gone is `target_removed`
  (`Chainagent.Research.Refused`); then, as on any other refusal, nothing is
  written and the dispute stays open. The dispute accepted carries the node made
  as `made` in its metadata.
  """

  use Ash.Resource.Change

  alias Chainagent.Research
  alias Chainagent.Research.{Link, Node, Refused, Source}
  alias Chainagent.Research.Dispute.Present

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn changeset, dispute ->
      with {:ok, against} <- against(dispute, context),
           {:ok, source} <- Ash.get(Source, dispute.source_id, scope: context),
           {:ok, made} <-
             Research.add_node(
               dispute.chain_id,
               evidence(changeset, dispute, source, against),
               credited(dispute, context)
             ),
           do: {:ok, Ash.Resource.put_metadata(dispute, :made, made)}
    end)
  end

  # The node the new evidence contradicts.
  defp against(dispute, context) do
    case Present.target(dispute, context) do
      {:ok, %Node{id: id}} -> {:ok, id}
      {:ok, %Link{to_node_id: id}} -> {:ok, id}
      {:ok, nil} -> {:error, Refused.exception(code: :target_removed, ids: [Present.named(dispute)])}
      {:error, error} -> {:error, error}
    end
  end

  defp evidence(changeset, dispute, source, against) do
    %{
      kind: :evidence,
      title: Ash.Changeset.get_argument(changeset, :title) || source.title,
      event_on: Ash.Changeset.get_argument(changeset, :event_on),
      sources: [
        %{
          url: source.url,
          title: source.title,
          publisher: source.publisher,
          published_on: source.published_on
        }
      ],
      link: %{chain_id: dispute.chain_id, to_node_id: against, relation: :contradicts},
      expected_revision: Ash.Changeset.get_argument(changeset, :expected_revision),
      reason: dispute.reason
    }
  end

  defp credited(dispute, context) do
    [
      actor: context.actor,
      context: %{
        shared: %{research_credit: %{by: dispute.disputed_by_id, via: dispute.via_agent_id}}
      }
    ]
  end
end
