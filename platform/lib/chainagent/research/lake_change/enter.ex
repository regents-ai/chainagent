defmodule Chainagent.Research.LakeChange.Enter do
  @moduledoc """
  Writes the change stream's `:arrived` entry (`Chainagent.Research.LakeChange`)
  for each item a public chain brings into the Lake by citing it
  (`Chainagent.Research.Source` `in_lake`), in the change's own transaction and
  holding the stream's lock until it commits:

  - on `Chainagent.Research.Chain` `:publish` (`from: :chain`), each item the
    chain cites that nobody brought and no other public chain cites;
  - on a new `Chainagent.Research.Citation` (`from: :citation`), its item, when
    its chain is public, nobody brought the item and no other citation in a
    public chain names it.

  A citation answered as it already was writes none.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Chainagent.Actors.System
  alias Chainagent.Research.{LakeChange, Source}

  @impl true
  def init(opts), do: {:ok, Keyword.fetch!(opts, :from)}

  @impl true
  def change(changeset, from, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, record ->
      with {:ok, sources} <- entering(from, record),
           :ok <- note(sources),
           do: {:ok, record}
    end)
  end

  defp entering(:citation, %{__metadata__: %{research_existing: true}}), do: {:ok, []}

  defp entering(:citation, %{id: id, source_id: source_id}) do
    Source
    |> Ash.Query.filter(
      id == ^source_id and is_nil(brought_at) and
        exists(citations, id == ^id and node.chain.visibility == :public) and
        not exists(citations, id != ^id and node.chain.visibility == :public)
    )
    |> Ash.read(actor: %System{})
  end

  defp entering(:chain, %{id: chain_id}) do
    Source
    |> Ash.Query.filter(
      is_nil(brought_at) and exists(citations, node.chain_id == ^chain_id) and
        not exists(citations, node.chain_id != ^chain_id and node.chain.visibility == :public)
    )
    |> Ash.read(actor: %System{})
  end

  defp note([]), do: :ok

  defp note(sources) do
    :ok = LakeChange.lock()

    sources
    |> Enum.map(&%{kind: :arrived, source_id: &1.id})
    |> Ash.bulk_create(LakeChange, :note, actor: %System{}, return_errors?: true)
    |> case do
      %Ash.BulkResult{status: :success} -> :ok
      %Ash.BulkResult{errors: errors} -> {:error, errors}
    end
  end
end
