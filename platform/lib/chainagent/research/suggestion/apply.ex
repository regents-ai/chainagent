defmodule Chainagent.Research.Suggestion.Apply do
  @moduledoc """
  Takes an accepted suggestion into its chain, once its row is written and
  locked, through the chain's own changes and in the same transaction, as the
  actor, against the `expected_revision` the owner sent:

  - **evidence** adds its node with its source (`Chainagent.Research.Node`
    `:add`), and its link to the node it was placed on, in one revision;
  - **source** adds the citation to its node (`Chainagent.Research.Citation`
    `:add`);
  - **link** adds the link (`Chainagent.Research.Link` `:add`).

  What it makes is credited to the person who sent it
  (`Chainagent.Research.Changes.Credit`), and the revision keeps the
  suggestion's reason. A node it names that is gone is `target_removed`, and a
  citation or link the chain already has is `already_in_chain`
  (`Chainagent.Research.Refused`); then, as on any other refusal, nothing is
  written and the suggestion stays open. The suggestion answered carries what
  was made as `made` in its metadata.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Chainagent.Research
  alias Chainagent.Research.{Node, Refused, Source}

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn changeset, suggestion ->
      expected = Ash.Changeset.get_argument(changeset, :expected_revision)

      with :ok <- still_there(suggestion, context),
           {:ok, made} <- take(suggestion, expected, context),
           :ok <- new(made),
           do: {:ok, Ash.Resource.put_metadata(suggestion, :made, made)}
    end)
  end

  defp still_there(suggestion, context) do
    ids =
      Enum.reject([suggestion.node_id, suggestion.from_node_id, suggestion.to_node_id], &is_nil/1)

    with {:ok, nodes} <-
           Node
           |> Ash.Query.filter(chain_id == ^suggestion.chain_id and id in ^ids)
           |> Ash.read(scope: context) do
      if length(nodes) == length(ids),
        do: :ok,
        else:
          {:error, Refused.exception(code: :target_removed, ids: ids -- Enum.map(nodes, & &1.id))}
    end
  end

  defp take(%{kind: :evidence} = suggestion, expected, context) do
    with {:ok, source} <- Ash.get(Source, suggestion.source_id, scope: context) do
      params =
        %{
          kind: :evidence,
          title: suggestion.title,
          comment: suggestion.comment,
          event_on: suggestion.event_on,
          sources: [cited(source, suggestion)],
          expected_revision: expected,
          reason: suggestion.reason
        }
        |> placed(suggestion)

      Research.add_node(suggestion.chain_id, params, credited(suggestion, context))
    end
  end

  defp take(%{kind: :source} = suggestion, expected, context) do
    with {:ok, source} <- Ash.get(Source, suggestion.source_id, scope: context) do
      params =
        source
        |> cited(suggestion)
        |> Map.merge(%{expected_revision: expected, reason: suggestion.reason})

      Research.add_citation(suggestion.node_id, params, credited(suggestion, context))
    end
  end

  defp take(%{kind: :link} = suggestion, expected, context) do
    params = %{
      from_node_id: suggestion.from_node_id,
      to_node_id: suggestion.to_node_id,
      relation: suggestion.relation,
      expected_revision: expected,
      reason: suggestion.reason
    }

    Research.add_link(suggestion.chain_id, params, credited(suggestion, context))
  end

  defp cited(source, suggestion) do
    %{
      url: source.url,
      title: source.title,
      publisher: source.publisher,
      published_on: source.published_on,
      first_hand: suggestion.first_hand
    }
  end

  defp placed(params, %{to_node_id: nil}), do: params

  defp placed(params, suggestion),
    do:
      Map.put(params, :link, %{
        chain_id: suggestion.chain_id,
        to_node_id: suggestion.to_node_id,
        relation: suggestion.relation
      })

  defp credited(suggestion, context) do
    [
      actor: context.actor,
      context: %{
        shared: %{
          research_credit: %{by: suggestion.suggested_by_id, via: suggestion.via_agent_id}
        }
      }
    ]
  end

  # A citation or link the chain already had is answered unchanged
  # (`Chainagent.Research.Changes.ReturnExisting`); an accept of it writes nothing.
  defp new(made) do
    if made.__metadata__[:research_existing],
      do: {:error, Refused.exception(code: :already_in_chain, ids: [made.id])},
      else: :ok
  end
end
