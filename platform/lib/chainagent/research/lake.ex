defmodule Chainagent.Research.Lake do
  @moduledoc """
  What the Lake and Feed pages and every agent surface read alike
  (`Chainagent.Research.Source` `:lake` and `:feed`): how many items arrived in a
  slice and how many of each label, and the public chains that placed each item
  of a Feed page; how many items a person's agents kept in a slice, for their
  Yours page (`kept/2`); and what Jev's answers cost in a slice, for the
  admins' Streams page (`jev_cost/2`).
  """

  require Ash.Query

  alias Chainagent.Research
  alias Chainagent.Research.{Keep, LabelAnswer, Slice, Source}

  @tile [:first_on, :last_on, :source_count, :owner_person, :supporting_count, :disputing_count]
  @shown_chains 3

  @type counts :: %{
          arrived: non_neg_integer(),
          hype: non_neg_integer(),
          fact: non_neg_integer(),
          signal: non_neg_integer()
        }

  @doc "How many items arrived in `slice`, of the Stream `stream_id` and search words `q` when given, and of each label."
  @spec counts(Slice.t(), Ecto.UUID.t() | nil, String.t() | nil) ::
          {:ok, counts()} | {:error, term()}
  def counts(%Slice{} = slice, stream_id, q \\ nil) do
    Enum.reduce_while([arrived: nil, hype: :hype, fact: :fact, signal: :signal], {:ok, %{}}, fn
      {name, label}, {:ok, counts} ->
        case count(slice, stream_id, label, q) do
          {:ok, count} -> {:cont, {:ok, Map.put(counts, name, count)}}
          {:error, error} -> {:halt, {:error, error}}
        end
    end)
  end

  defp count(slice, stream_id, label, q) do
    Source
    |> Ash.Query.for_read(:lake, %{
      since: slice.starts_at,
      until: slice.ends_at,
      stream_id: stream_id,
      label: label,
      q: q
    })
    |> Ash.count()
  end

  @type kept :: %{kept: non_neg_integer(), placed: non_neg_integer(), loose: non_neg_integer()}

  @doc """
  How many items the reader's agents kept in `slice` that the reader has not
  removed (`Chainagent.Research.Keep` `:in_slice`), how many of those are placed
  and how many are loose.
  """
  @spec kept(Slice.t(), Ash.Resource.record()) :: {:ok, kept()} | {:error, term()}
  def kept(%Slice{} = slice, actor) do
    kept =
      Keep
      |> Ash.Query.for_read(:in_slice, %{since: slice.starts_at, until: slice.ends_at},
        actor: actor
      )
      |> Ash.Query.filter(placement != :removed)

    with {:ok, count} <- Ash.count(kept, actor: actor),
         {:ok, placed} <- Ash.count(Ash.Query.filter(kept, placement == :on), actor: actor),
         {:ok, loose} <- Ash.count(Ash.Query.filter(kept, placement == :loose), actor: actor),
         do: {:ok, %{kept: count, placed: placed, loose: loose}}
  end

  @doc """
  What Jev's answers given in `slice` cost, in US dollars, labelled or not
  (`Chainagent.Research.LabelAnswer`), as the admin `actor` reads them.
  """
  @spec jev_cost(Slice.t(), Ash.Resource.record()) :: {:ok, Decimal.t()} | {:error, term()}
  def jev_cost(%Slice{} = slice, actor) do
    answered =
      Ash.Query.for_read(
        LabelAnswer,
        :answered,
        %{since: slice.starts_at, until: slice.ends_at},
        actor: actor
      )

    case Ash.sum(answered, :cost_usd, actor: actor) do
      {:ok, nil} -> {:ok, Decimal.new(0)}
      summed -> summed
    end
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
