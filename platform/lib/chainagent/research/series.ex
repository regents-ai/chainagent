defmodule Chainagent.Research.Series do
  @moduledoc """
  How a Series reads (`Chainagent.Research.Node` of kind `:series`): how far its
  market's price moved since its start day (`event_on`), and which way that move
  bears on its chain's claim.

  The start price is the market's price as it stood at the end of the start day,
  the last hour read up to its last second (UTC); the latest is the price as it
  stood at the moment read. The move is the latest less the start, in percentage
  points. A move under 2 points reads `:neither`, strength 0. A larger one reads
  the Series' `rise` when the price went up and the other side when it went
  down, its strength stepping up at 2, 5, 10, 20 and 35 points, from 1 to 5.

  It is worked out from the stored hourly prices on every read and never saved.
  A market that ended or was removed keeps its prices, so a Series on it keeps
  reading from them.
  """

  alias Chainagent.Research
  alias Chainagent.Research.MarketPrice

  # The moves, in percentage points, at which a reading's strength steps up.
  @steps [2, 5, 10, 20, 35]

  @type side :: :supports | :disputes | :neither
  @type reading :: %{
          start_price: Decimal.t(),
          start_hour: DateTime.t(),
          latest_price: Decimal.t(),
          latest_hour: DateTime.t(),
          move: Decimal.t(),
          side: side(),
          strength: 0..5
        }
  @type series :: %{
          required(:id) => term(),
          required(:market_id) => Ecto.UUID.t(),
          required(:event_on) => Date.t(),
          required(:rise) => :supports | :disputes,
          optional(atom()) => term()
        }

  @doc """
  Each of `series` read at the moment `at`, by its `id`: nil when its market has
  no price at the end of its start day or at `at`. Each market's price is read
  once for each moment, however many Series share it.
  """
  @spec readings([series()], DateTime.t()) :: %{term() => reading() | nil}
  def readings(series, %DateTime{} = at) do
    at = DateTime.truncate(at, :second)

    prices =
      series
      |> Enum.flat_map(&[{&1.market_id, start(&1.event_on)}, {&1.market_id, at}])
      |> Enum.uniq()
      |> Map.new(fn {market_id, moment} = key ->
        {key, Research.market_price_as_of!(market_id, moment)}
      end)

    Map.new(series, fn one ->
      {one.id,
       reading(
         prices[{one.market_id, start(one.event_on)}],
         prices[{one.market_id, at}],
         one.rise
       )}
    end)
  end

  @doc "The market's price as it stood at the end of the UTC day `day`, nil when it had none by then."
  @spec start_price(Ecto.UUID.t(), Date.t()) :: {:ok, MarketPrice.t() | nil} | {:error, term()}
  def start_price(market_id, %Date{} = day),
    do: Research.market_price_as_of(market_id, start(day))

  @doc """
  Which way a `move` of the price reads for a Series whose `rise` is `:supports`
  or `:disputes`: its `rise` when the price went up, the other side when it went
  down, and `:neither` under 2 points either way.
  """
  @spec side(Decimal.t(), :supports | :disputes) :: side()
  def side(move, rise) do
    cond do
      strength(move) == 0 -> :neither
      Decimal.positive?(move) -> rise
      true -> other(rise)
    end
  end

  @doc "How strongly a `move` reads, 0 under 2 points up to 5 from 35, either way."
  @spec strength(Decimal.t()) :: 0..5
  def strength(move), do: Enum.count(@steps, &Decimal.gte?(Decimal.abs(move), &1))

  defp reading(%MarketPrice{} = start, %MarketPrice{} = latest, rise) do
    move = Decimal.sub(latest.price, start.price)

    %{
      start_price: start.price,
      start_hour: start.hour,
      latest_price: latest.price,
      latest_hour: latest.hour,
      move: move,
      side: side(move, rise),
      strength: strength(move)
    }
  end

  defp reading(_start, _latest, _rise), do: nil

  defp other(:supports), do: :disputes
  defp other(:disputes), do: :supports

  # The last second of the UTC day `day`.
  defp start(day), do: day |> Date.add(1) |> DateTime.new!(~T[00:00:00]) |> DateTime.add(-1)
end
