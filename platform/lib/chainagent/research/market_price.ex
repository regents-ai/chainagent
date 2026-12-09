defmodule Chainagent.Research.MarketPrice do
  @moduledoc """
  A market's price for one UTC hour (`hour`, its first second), as its venue
  gave it: the probability of the market's outcome as a percentage
  (`Chainagent.Research.Market` `unit`), a `Decimal` from 0 to 100. The
  database holds one row a market an hour; reading an hour again writes the
  price read last over it (`:record`), so a read repeated changes nothing.

  Anyone reads the prices. Only the market's job writes them, as the system.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "research_market_prices"
    repo(Chainagent.Repo)
  end

  attributes do
    uuid_primary_key :id
    attribute :hour, :utc_datetime, allow_nil?: false, public?: true

    attribute :price, :decimal,
      allow_nil?: false,
      public?: true,
      constraints: [min: 0, precision: 16, scale: 4]
  end

  relationships do
    belongs_to :market, Chainagent.Research.Market do
      allow_nil? false
      public? true
      attribute_public? true
    end
  end

  identities do
    identity :hourly, [:market_id, :hour]
  end

  actions do
    defaults [:read]

    create :record do
      accept [:market_id, :hour, :price]
      upsert? true
      upsert_identity :hourly
      upsert_fields [:price]
    end

    # The market's prices from `since` to before `until`, oldest first.
    read :between do
      argument :market_id, :uuid, allow_nil?: false
      argument :since, :utc_datetime, allow_nil?: false
      argument :until, :utc_datetime, allow_nil?: false

      filter expr(market_id == ^arg(:market_id) and hour >= ^arg(:since) and hour < ^arg(:until))
      prepare build(sort: [hour: :asc])
    end

    # The market's price as it stood at `at`: the last hour read at or before it.
    read :as_of do
      get? true
      argument :market_id, :uuid, allow_nil?: false
      argument :at, :utc_datetime, allow_nil?: false

      filter expr(market_id == ^arg(:market_id) and hour <= ^arg(:at))
      prepare build(sort: [hour: :desc], limit: 1)
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if always()
    end

    policy action(:record) do
      authorize_if actor_attribute_equals(:role, :system)
    end
  end

  @doc "A price as every page and item shows it: percentage by default, or USD when `:usd` is given."
  @spec figure(Decimal.t() | number(), :percent | :usd | nil) :: String.t()
  def figure(price, unit \\ :percent)

  def figure(%Decimal{} = price, nil), do: figure(price, :percent)

  def figure(price, unit) when is_integer(price), do: figure(Decimal.new(price), unit)
  def figure(price, unit) when is_float(price), do: figure(Decimal.from_float(price), unit)

  def figure(%Decimal{} = price, :percent) do
    (price |> Decimal.round(1) |> Decimal.normalize() |> Decimal.to_string(:normal)) <> "%"
  end

  def figure(%Decimal{} = price, :usd) do
    f = Decimal.to_float(price)

    cond do
      f >= 1_000 ->
        "$" <> format_thousands(f, 2)

      f >= 1 ->
        "$" <> :erlang.float_to_binary(f, decimals: 2)

      true ->
        "$" <> :erlang.float_to_binary(f, decimals: 4)
    end
  end

  defp format_thousands(val, decimals) do
    [int_part, frac_part] =
      val |> :erlang.float_to_binary(decimals: decimals) |> String.split(".")

    formatted_int =
      int_part
      |> String.graphemes()
      |> Enum.reverse()
      |> Enum.chunk_every(3)
      |> Enum.map(&Enum.reverse/1)
      |> Enum.reverse()
      |> Enum.map_join(",", &Enum.join/1)

    formatted_int <> "." <> frac_part
  end

  @doc """
  The last price of each UTC day among `prices` (oldest first), by day: what a
  dated event on that day shows.
  """
  @spec closes([struct()]) :: %{Date.t() => struct()}
  def closes(prices), do: Map.new(prices, &{DateTime.to_date(&1.hour), &1})

  @doc "The market's last price on each day from `first` to `last` it has one for, by day (`closes/1`)."
  @spec closes_between(Ecto.UUID.t(), Date.t(), Date.t()) ::
          {:ok, %{Date.t() => struct()}} | {:error, term()}
  def closes_between(market_id, %Date{} = first, %Date{} = last) do
    with {:ok, prices} <-
           Chainagent.Research.list_market_prices(
             market_id,
             DateTime.new!(first, ~T[00:00:00]),
             DateTime.new!(Date.add(last, 1), ~T[00:00:00])
           ),
         do: {:ok, closes(prices)}
  end

  @doc """
  For each span `{id, market_id, first, last}`, its market's last price on each
  day from `first` to `last` it has one for, by day, under its `id`
  (`closes_between/3`); the first read that fails answers for them all.
  """
  @spec series_closes([{term(), Ecto.UUID.t(), Date.t(), Date.t()}]) ::
          {:ok, %{term() => %{Date.t() => Decimal.t()}}} | {:error, term()}
  def series_closes(spans) do
    Enum.reduce_while(spans, {:ok, %{}}, fn {id, market_id, first, last}, {:ok, read} ->
      case closes_between(market_id, first, last) do
        {:ok, closes} ->
          {:cont,
           {:ok, Map.put(read, id, Map.new(closes, fn {day, close} -> {day, close.price} end))}}

        {:error, _reason} = failed ->
          {:halt, failed}
      end
    end)
  end

  @doc "The market's last price on each of `days` it has one for, by day (`closes/1`)."
  @spec on_days(Ecto.UUID.t(), [Date.t()]) :: {:ok, %{Date.t() => struct()}} | {:error, term()}
  def on_days(_market_id, []), do: {:ok, %{}}

  def on_days(market_id, days) do
    {first, last} = Enum.min_max_by(days, & &1, Date)

    with {:ok, closes} <- closes_between(market_id, first, last),
         do: {:ok, Map.take(closes, days)}
  end

  @doc "A price's hour as every page and item shows it, such as \"17 Nov 2026, 14:00 UTC\"."
  @spec hour(DateTime.t()) :: String.t()
  def hour(%DateTime{} = at), do: Calendar.strftime(at, "%-d %b %Y, %H:%M UTC")
end
