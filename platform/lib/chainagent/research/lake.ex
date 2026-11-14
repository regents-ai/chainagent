defmodule Chainagent.Research.Lake do
  @moduledoc """
  What the Lake and Feed pages and every agent surface read alike
  (`Chainagent.Research.Source` `:lake` and `:feed`): how many items arrived in a
  slice and how many of each label, and the public chains that placed each item
  of a Feed page.
  """

  alias Chainagent.Research
  alias Chainagent.Research.{Slice, Source}

  @tile [:first_on, :last_on, :source_count, :owner_person, :supporting_count, :disputing_count]
  @shown_chains 3

  @type counts :: %{
          arrived: non_neg_integer(),
          hype: non_neg_integer(),
          fact: non_neg_integer(),
          signal: non_neg_integer()
        }

  @doc "How many items arrived in `slice`, of the Stream `stream_id` when given, and of each label."
  @spec counts(Slice.t(), Ecto.UUID.t() | nil) :: {:ok, counts()} | {:error, term()}
  def counts(%Slice{} = slice, stream_id) do
    Enum.reduce_while([arrived: nil, hype: :hype, fact: :fact, signal: :signal], {:ok, %{}}, fn
      {name, label}, {:ok, counts} ->
        case count(slice, stream_id, label) do
          {:ok, count} -> {:cont, {:ok, Map.put(counts, name, count)}}
          {:error, error} -> {:halt, {:error, error}}
        end
    end)
  end

  defp count(slice, stream_id, label) do
    Source
    |> Ash.Query.for_read(:lake, %{
      since: slice.starts_at,
      until: slice.ends_at,
      stream_id: stream_id,
      label: label
    })
    |> Ash.count()
  end

  @doc """
  The public chains shown for each item of a Feed page, at most #{@shown_chains} an
  item, as tiles by their ids, read as a signed-out reader reads them.
  """
  @spec placing_chains([Source.t()]) ::
          {:ok, %{Ecto.UUID.t() => [Ash.Resource.record()]}} | {:error, term()}
  def placing_chains(sources) do
    shown =
      Map.new(sources, &{&1.id, &1.placing_chain_ids |> Enum.sort() |> Enum.take(@shown_chains)})

    with {:ok, chains} <-
           Research.list_public_chains_listed(Enum.uniq(Enum.concat(Map.values(shown))),
             load: @tile
           ) do
      by_id = Map.new(chains, &{&1.id, &1})
      {:ok, Map.new(shown, fn {id, ids} -> {id, Enum.flat_map(ids, &List.wrap(by_id[&1]))} end)}
    end
  end
end
