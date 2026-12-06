defmodule Chainagent.Autotake.MarketFeed do
  @moduledoc """
  Read-only market data adapter for Autotake strategies:
  - Crypto spot pairs: Coinbase MCP (`COINBASE_MCP_URL` or agent-supplied
    `coinbase_mcp_candles`) -> keyless Coinbase Advanced Trade v3 -> legacy
    Coinbase Exchange -> CoinGecko -> deterministic `historical_snapshot`.
  - Onchain stocks (Autolaunch Base 8453 `*c` & Robinhood 4663): GeckoTerminal
    pool daily OHLCV -> optional Chainlink `latestRoundData()` oracle refresh
    -> deterministic `historical_snapshot`.

  No raw CDP API keys are stored in the database, and freshness validation fails
  closed whenever `enforce_freshness: true`.
  """

  alias Chainagent.Autotake.{CoinbaseMcp, DSL, OnchainStocks}

  @default_base_url "https://api.exchange.coinbase.com"
  @default_max_staleness_seconds 900

  @coingecko_ids %{
    "BTC-USD" => "bitcoin",
    "ETH-USD" => "ethereum",
    "SOL-USD" => "solana",
    "LINK-USD" => "chainlink",
    "AAVE-USD" => "aave"
  }

  @baseline_prices %{
    "BTC-USD" => 60_000.0,
    "ETH-USD" => 3_200.0,
    "SOL-USD" => 150.0,
    "LINK-USD" => 18.0,
    "AAVE-USD" => 180.0
  }

  @crypto_catalog [
    %{
      pair: "BTC-USD",
      symbol: "BTC",
      name: "Bitcoin",
      venue: "Coinbase",
      quote: "USD",
      baseline_price: 60_000.0
    },
    %{
      pair: "ETH-USD",
      symbol: "ETH",
      name: "Ethereum",
      venue: "Coinbase",
      quote: "USD",
      baseline_price: 3_200.0
    },
    %{
      pair: "SOL-USD",
      symbol: "SOL",
      name: "Solana",
      venue: "Coinbase",
      quote: "USD",
      baseline_price: 150.0
    },
    %{
      pair: "LINK-USD",
      symbol: "LINK",
      name: "Chainlink",
      venue: "Coinbase",
      quote: "USD",
      baseline_price: 18.0
    },
    %{
      pair: "AAVE-USD",
      symbol: "AAVE",
      name: "Aave",
      venue: "Coinbase",
      quote: "USD",
      baseline_price: 180.0
    }
  ]

  @type price_bar :: %{
          date: String.t(),
          timestamp: DateTime.t(),
          close: float(),
          source: String.t()
        }

  @doc "Public catalog of Coinbase crypto pairs, Autolaunch onchain stocks, and Coinbase MCP capabilities."
  @spec supported_assets() :: map()
  def supported_assets do
    stocks = OnchainStocks.list_public()

    %{
      crypto: @crypto_catalog,
      onchain_stocks: stocks,
      coinbase_mcp: CoinbaseMcp.metadata(),
      counts: %{
        crypto: length(@crypto_catalog),
        onchain_stocks: length(stocks),
        base_stocks: Enum.count(stocks, &(&1.chain == "base")),
        robinhood_stocks: Enum.count(stocks, &(&1.chain == "robinhood"))
      },
      paper_only: true
    }
  end

  @doc """
  Fetches daily historical close bars for every asset in `universe`.
  Accepts `series_override: %{asset => [bar]}` for deterministic replays,
  `coinbase_mcp_candles: %{asset => raw_mcp_result}` for direct Coinbase MCP
  ingestion, and `max_staleness_seconds` when `enforce_freshness: true`.
  """
  @spec fetch_universe_series([String.t()], keyword()) ::
          {:ok, %{String.t() => [price_bar()]}} | {:error, atom(), String.t()}
  def fetch_universe_series(universe, opts \\ []) do
    override = normalize_asset_key_map(Keyword.get(opts, :series_override))
    mcp_candles = normalize_asset_key_map(Keyword.get(opts, :coinbase_mcp_candles))
    days = Keyword.get(opts, :days, 90)
    enforce_freshness? = Keyword.get(opts, :enforce_freshness, false)
    max_staleness = Keyword.get(opts, :max_staleness_seconds, @default_max_staleness_seconds)
    now = Keyword.get(opts, :now, DateTime.utc_now())

    with {:ok, series_map} <- load_universe_bars(universe, override, mcp_candles, days, opts) do
      if enforce_freshness? do
        verify_freshness(series_map, now, max_staleness)
      else
        {:ok, series_map}
      end
    end
  end

  defp load_universe_bars(universe, override, mcp_candles, days, opts) do
    if match?([_, _ | _], universe) and Process.whereis(Chainagent.Autotake.MarketReads) do
      load_universe_parallel(universe, override, mcp_candles, days, opts)
    else
      load_universe_sequential(universe, override, mcp_candles, days, opts)
    end
  end

  defp load_universe_parallel(universe, override, mcp_candles, days, opts) do
    Chainagent.Autotake.MarketReads
    |> Task.Supervisor.async_stream_nolink(
      universe,
      fn asset -> {asset, resolve_asset_bars(asset, override, mcp_candles, days, opts)} end,
      max_concurrency: 5,
      timeout: 6_000,
      on_timeout: :kill_task,
      ordered: true
    )
    |> Enum.reduce_while({:ok, %{}}, &collect_parallel_bars/2)
  end

  defp collect_parallel_bars({:ok, {asset, {:ok, bars}}}, {:ok, acc}),
    do: {:cont, {:ok, Map.put(acc, asset, bars)}}

  defp collect_parallel_bars({:ok, {_asset, {:error, _code, _msg} = err}}, _acc),
    do: {:halt, err}

  defp collect_parallel_bars({:exit, reason}, _acc),
    do:
      {:halt,
       {:error, :market_data_unavailable,
        "Market data request did not complete (#{inspect(reason)})."}}

  defp load_universe_sequential(universe, override, mcp_candles, days, opts) do
    Enum.reduce_while(universe, {:ok, %{}}, fn asset, {:ok, acc} ->
      case resolve_asset_bars(asset, override, mcp_candles, days, opts) do
        {:ok, bars} -> {:cont, {:ok, Map.put(acc, asset, bars)}}
        {:error, _code, _msg} = err -> {:halt, err}
      end
    end)
  end

  defp resolve_asset_bars(asset, override, mcp_candles, days, opts) do
    cond do
      is_map(mcp_candles) and Map.has_key?(mcp_candles, asset) ->
        CoinbaseMcp.normalize_mcp_candles(asset, Map.fetch!(mcp_candles, asset))

      is_map(override) and Map.has_key?(override, asset) ->
        resolve_override_bars(asset, Map.fetch!(override, asset))

      true ->
        {:ok, fetch_asset_bars(asset, days, opts)}
    end
  end

  defp resolve_override_bars(asset, custom_bars)
       when is_list(custom_bars) and custom_bars != [] do
    normalize_bars(asset, custom_bars)
  end

  defp resolve_override_bars(asset, _invalid) do
    {:error, :invalid_market_data,
     "series_override for #{asset} must be a non-empty list of price bars."}
  end

  @doc "Checks that every asset's newest bar is within `max_staleness_seconds` of `now`."
  @spec verify_freshness(%{String.t() => [price_bar()]}, DateTime.t(), pos_integer()) ::
          {:ok, %{String.t() => [price_bar()]}} | {:error, :stale_market_data, String.t()}
  def verify_freshness(series_map, now, max_staleness_seconds) do
    stale =
      Enum.find(series_map, fn {_asset, bars} ->
        case List.last(bars) do
          nil -> true
          %{timestamp: ts} -> DateTime.diff(now, ts, :second) > max_staleness_seconds
        end
      end)

    case stale do
      nil ->
        {:ok, series_map}

      {asset, _bars} ->
        {:error, :stale_market_data,
         "Market data for #{asset} is older than #{max_staleness_seconds}s; failing closed."}
    end
  end

  defp fetch_asset_bars(asset, days, opts) do
    cond do
      Keyword.get(opts, :offline, false) ->
        synthetic_series(asset, days)

      OnchainStocks.stock?(asset) ->
        fetch_onchain_stock_bars(asset, days, opts)

      true ->
        fetch_crypto_bars(asset, days, opts)
    end
  end

  defp fetch_onchain_stock_bars(asset, days, opts) do
    case OnchainStocks.fetch_daily_ohlcv(asset, days, opts) do
      {:ok, bars} -> bars
      :error -> synthetic_series(asset, days)
    end
  end

  defp fetch_crypto_bars(asset, days, opts) do
    with :error <- CoinbaseMcp.fetch_candles(asset, days, opts),
         :error <- CoinbaseMcp.fetch_advanced_trade_candles(asset, days, opts),
         :error <- fetch_coinbase_candles(asset, days),
         :error <- fetch_coingecko_chart(asset, days) do
      synthetic_series(asset, days)
    else
      {:ok, bars} -> bars
    end
  end

  defp fetch_coinbase_candles(asset, days) do
    base_url =
      Application.get_env(:chainagent, :coinbase_api_base_url, @default_base_url)
      |> String.trim_trailing("/")

    url = "#{base_url}/products/#{URI.encode(asset)}/candles?granularity=86400"

    case Req.get(url, receive_timeout: 4_000, retry: false) do
      {:ok, %{status: 200, body: body}} when is_list(body) and body != [] ->
        bars = parse_exchange_candles(body, days)
        if bars == [], do: :error, else: {:ok, bars}

      _other ->
        :error
    end
  end

  defp parse_exchange_candles(body, days) do
    body
    |> Enum.take(days)
    |> Enum.reverse()
    |> Enum.flat_map(fn
      [epoch, _low, _high, _open, close | _rest]
      when is_integer(epoch) and is_number(close) and close > 0 ->
        ts = DateTime.from_unix!(epoch)

        [
          %{
            date: Date.to_iso8601(DateTime.to_date(ts)),
            timestamp: ts,
            close: close * 1.0,
            source: "coinbase"
          }
        ]

      _other ->
        []
    end)
  end

  defp fetch_coingecko_chart(asset, days) do
    case Map.get(@coingecko_ids, asset) do
      nil -> :error
      id -> fetch_coingecko_id(id, days)
    end
  end

  defp fetch_coingecko_id(id, days) do
    url =
      "https://api.coingecko.com/api/v3/coins/#{id}/market_chart?vs_currency=usd&days=#{days}&interval=daily"

    case Req.get(url, receive_timeout: 4_000, retry: false) do
      {:ok, %{status: 200, body: %{"prices" => prices}}}
      when is_list(prices) and prices != [] ->
        case Enum.flat_map(prices, &parse_coingecko_point/1) do
          [] -> :error
          bars -> {:ok, bars}
        end

      _other ->
        :error
    end
  end

  defp parse_coingecko_point([ms, price])
       when is_number(ms) and is_number(price) and price > 0 do
    ts = DateTime.from_unix!(trunc(ms), :millisecond)

    [
      %{
        date: Date.to_iso8601(DateTime.to_date(ts)),
        timestamp: ts,
        close: price * 1.0,
        source: "coingecko"
      }
    ]
  end

  defp parse_coingecko_point(_other), do: []

  @doc "Deterministic historical series for sandbox/offline backtesting."
  @spec synthetic_series(String.t(), pos_integer()) :: [price_bar()]
  @spec synthetic_series(String.t(), pos_integer(), Date.t()) :: [price_bar()]
  def synthetic_series(asset, days, ending_on \\ Date.utc_today()) do
    base = OnchainStocks.baseline_price(asset) || Map.get(@baseline_prices, asset, 100.0)
    seed = :erlang.phash2(asset, 100) / 100.0

    for idx <- (days - 1)..0//-1 do
      step = days - 1 - idx
      date = Date.add(ending_on, -idx)
      {:ok, ts} = DateTime.new(date, ~T[00:00:00.000000], "Etc/UTC")
      trend = 1.0 + step * (0.0018 + seed * 0.0006)
      wave = 1.0 + 0.045 * :math.sin(step / 5.5 + seed * 3.14)
      close = Float.round(base * trend * wave, 4)

      %{
        date: Date.to_iso8601(date),
        timestamp: ts,
        close: close,
        source: "historical_snapshot"
      }
    end
  end

  defp normalize_asset_key_map(map) when is_map(map) do
    Map.new(map, fn {k, v} ->
      {DSL.normalize_pair(to_string(k)), v}
    end)
  end

  defp normalize_asset_key_map(_other), do: nil

  defp normalize_bars(asset, bars) do
    Enum.reduce_while(bars, {:ok, []}, fn bar, {:ok, acc} ->
      case normalize_bar(asset, bar) do
        {:ok, parsed} -> {:cont, {:ok, [parsed | acc]}}
        {:error, _code, _msg} = err -> {:halt, err}
      end
    end)
    |> case do
      {:ok, list} -> {:ok, Enum.reverse(list)}
      err -> err
    end
  end

  defp normalize_bar(asset, bar) when is_map(bar) do
    normalized = stringify_top_keys(bar)
    ts = parse_bar_timestamp(Map.get(normalized, "timestamp"))

    case parse_positive_close(Map.get(normalized, "close")) do
      {:ok, close} ->
        {:ok,
         %{
           date: Map.get(normalized, "date") || Date.to_iso8601(DateTime.to_date(ts)),
           timestamp: ts,
           close: close,
           source: Map.get(normalized, "source") || "historical_snapshot"
         }}

      :error ->
        {:error, :invalid_market_data,
         "Each price bar for #{asset} must include a positive numeric close."}
    end
  end

  defp normalize_bar(asset, _other) do
    {:error, :invalid_market_data, "Each price bar for #{asset} must be a map with close."}
  end

  defp parse_positive_close(val) when is_number(val) and val > 0, do: {:ok, val * 1.0}

  defp parse_positive_close(val) when is_binary(val) do
    case Float.parse(String.trim(val)) do
      {num, ""} when num > 0 -> {:ok, num}
      _other -> :error
    end
  end

  defp parse_positive_close(_other), do: :error

  defp stringify_top_keys(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  defp parse_bar_timestamp(%DateTime{} = dt), do: dt

  defp parse_bar_timestamp(iso) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, dt, _offset} -> dt
      _other -> DateTime.utc_now()
    end
  end

  defp parse_bar_timestamp(_other), do: DateTime.utc_now()
end
