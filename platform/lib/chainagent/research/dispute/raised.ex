defmodule Chainagent.Research.Dispute.Raised do
  @moduledoc """
  Fills a new dispute from its chain as the sender reads it, inside the
  dispute's transaction:

  - `chain_revision` is the revision the chain is at;
  - the node or link it disputes is in the chain (`not_in_chain`,
    `Chainagent.Research.Refused`);
  - its source is the one already here for its link in any spelling, or a new one
    with the title sent (`Chainagent.Research.Source` `:find_or_create`).
  """

  use Ash.Resource.Change

  alias Chainagent.Research.{Chain, Dispute, Refused, Source}
  alias Chainagent.Research.Dispute.Present

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      chain_id = Ash.Changeset.get_attribute(changeset, :chain_id)

      with {:ok, chain} <- Ash.get(Chain, chain_id, scope: context),
           :ok <- in_chain(changeset, chain, context),
           {:ok, source} <- source(changeset, context) do
        changeset
        |> Ash.Changeset.force_change_attribute(:source_id, source.id)
        |> Ash.Changeset.force_change_attribute(:chain_revision, chain.revision)
      else
        {:error, error} -> Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  defp in_chain(changeset, chain, context) do
    disputed = %Dispute{
      chain_id: chain.id,
      node_id: Ash.Changeset.get_attribute(changeset, :node_id),
      link_id: Ash.Changeset.get_attribute(changeset, :link_id)
    }

    case Present.target(disputed, context) do
      {:ok, nil} ->
        {:error, Refused.exception(code: :not_in_chain, ids: [Present.named(disputed)])}

      {:ok, _target} ->
        :ok

      {:error, error} ->
        {:error, error}
    end
  end

  defp source(changeset, context) do
    input = %{
      url: Ash.Changeset.get_argument(changeset, :url),
      title: Ash.Changeset.get_argument(changeset, :title),
      publisher: Ash.Changeset.get_argument(changeset, :publisher),
      published_on: Ash.Changeset.get_argument(changeset, :published_on)
    }

    Ash.create(Source, input, action: :find_or_create, scope: context)
  end
end
