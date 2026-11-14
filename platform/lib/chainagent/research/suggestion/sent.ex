defmodule Chainagent.Research.Suggestion.Sent do
  @moduledoc """
  Fills a new suggestion from its chain as the sender reads it, inside the
  suggestion's transaction:

  - `chain_revision` is the revision the chain is at;
  - every node it names is a node of the chain (`not_in_chain`), and the node a
    further source is for is evidence (`not_evidence`)
    (`Chainagent.Research.Refused`);
  - its source is the one already here for its link in any spelling, or a new one
    (`Chainagent.Research.Source` `:find_or_create`); new evidence gives its
    source its own title.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Chainagent.Research.{Chain, Node, Refused, Source}

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      chain_id = Ash.Changeset.get_attribute(changeset, :chain_id)

      with {:ok, chain} <- Ash.get(Chain, chain_id, scope: context),
           :ok <- named(changeset, chain, context),
           {:ok, changeset} <- source(changeset, context) do
        Ash.Changeset.force_change_attribute(changeset, :chain_revision, chain.revision)
      else
        {:error, error} -> Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  defp named(changeset, chain, context) do
    ids =
      [:node_id, :from_node_id, :to_node_id]
      |> Enum.map(&Ash.Changeset.get_attribute(changeset, &1))
      |> Enum.reject(&is_nil/1)

    with {:ok, nodes} <-
           Node
           |> Ash.Query.filter(chain_id == ^chain.id and id in ^ids)
           |> Ash.read(scope: context) do
      kinds = Map.new(nodes, &{&1.id, &1.kind})
      target = Ash.Changeset.get_attribute(changeset, :node_id)

      cond do
        Enum.any?(ids, &(not Map.has_key?(kinds, &1))) ->
          {:error, Refused.exception(code: :not_in_chain, ids: ids)}

        target && kinds[target] != :evidence ->
          {:error, Refused.exception(code: :not_evidence, ids: [target])}

        true ->
          :ok
      end
    end
  end

  defp source(changeset, context) do
    case Ash.Changeset.get_argument(changeset, :url) do
      nil ->
        {:ok, changeset}

      url ->
        input = %{
          url: url,
          title: Ash.Changeset.get_attribute(changeset, :title),
          publisher: Ash.Changeset.get_argument(changeset, :publisher),
          published_on: Ash.Changeset.get_argument(changeset, :published_on)
        }

        with {:ok, source} <- Ash.create(Source, input, action: :find_or_create, scope: context),
             do: {:ok, Ash.Changeset.force_change_attribute(changeset, :source_id, source.id)}
    end
  end
end
