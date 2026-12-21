defmodule Chainagent.Research.Hyperliquid do
  @moduledoc """
  Read-only keyless client for Hyperliquid's public `/info` API
  (`https://api.hyperliquid.xyz/info`), routed exclusively through `RegentHttp.Public`.

  Provides:
  - live perpetual market quotes (`all_markets/0`, `quote/1`, `top_movers/1`),
    including mark price, 24h change %, hourly & annualized funding rate, open
    interest, and 24h notional volume;
  - hourly candle history (`candles/3`) for `Chainagent.Research.Market` series;
  - keyless public wallet position inspection (`user_positions/1`) for Wallet
    Watchlist auto-sync (`clearinghouseState` and `spotClearinghouseState`).
  """

  @endpoint "https://api.hyperliquid.xyz/info"
  @max_bytes 2_000_000
  @timeout_ms 8_000
  @symbol_re ~r/\A[A-Z0-9]{1,16}\z/
  @wallet_re ~r/\A0x[a-fA-F0-9]{40}\z/

  @type market_quote :: %{
          symbol: String.t(),
          venue: :hyperliquid,
          unit: :usd,
          mark_px: Decimal.t(),
          prev_day_px: Decimal.t() | nil,
          change_24h_pct: float(),
          funding_rate: float(),
          funding_apr: float(),
          open_interest: float(),
          volume_24h_usd: float(),
          url: String.t()
        }

  @type point :: %{hour: DateTime.t(), price: Decimal.t()}
  @type ohlc_candle :: %{
          ts: integer(),
          date: String.t(),
          open: float(),
          high: float(),
          low: float(),
          close: float(),
          volume: float()
        }

  @doc """
  Parses an explicit Hyperliquid reference (`hl:BTC`, `hyperliquid:ETH`, or
  `https://app.hyperliquid.xyz/trade/SOL`) into `{:ok, "BTC"}` or `:error`.
  """
  @spec parse_ref(String.t()) :: {:ok, String.t()} | :error
  def parse_ref(text) when is_binary(text) do
    trimmed = String.trim(text)

    if Regex.match?(~r/\A(?:hl|hyperliquid):([A-Za-z0-9]{1,16})\z/i, trimmed) do
      [_, sym] = Regex.run(~r/\A(?:hl|hyperliquid):([A-Za-z0-9]{1,16})\z/i, trimmed)
      normalize_symbol(sym)
    else
      parse_uri_ref(trimmed)
    end
  end

  def parse_ref(_), do: :error

  defp parse_uri_ref(trimmed) do
    case URI.new(trimmed) do
      {:ok, %URI{scheme: scheme, host: host, path: path}}
      when scheme in ["http", "https"] and host in ["app.hyperliquid.xyz", "hyperliquid.xyz"] ->
        parse_trade_path(path)

      _ ->
        :error
    end
  end

  defp parse_trade_path(path) do
    case String.split(path || "", "/", trim: true) do
      ["trade", sym | _] -> normalize_symbol(sym)
      _ -> :error
    end
  end

  @doc "Normalizes a bare perp symbol such as `btc` or `$ETH` into `{:ok, \"BTC\"}`."
  @spec normalize_symbol(String.t()) :: {:ok, String.t()} | :error
  def normalize_symbol(sym) when is_binary(sym) do
    clean = sym |> String.trim() |> String.replace(~r/^\$/, "") |> String.upcase()
    if Regex.match?(@symbol_re, clean), do: {:ok, clean}, else: :error
  end

  def normalize_symbol(_), do: :error

  @doc "The market's trade page on app.hyperliquid.xyz."
  @spec url(String.t()) :: String.t()
  def url(symbol), do: "https://app.hyperliquid.xyz/trade/" <> String.upcase(symbol)

  @doc "Fetches all live Hyperliquid perp market quotes (`metaAndAssetCtxs`)."
  @spec all_markets() :: {:ok, [market_quote()]} | {:unavailable, atom()} | {:again, atom()}
  def all_markets do
    case post_info(%{type: "metaAndAssetCtxs"}) do
      {:ok, [%{"universe" => universe}, ctxs]} when is_list(universe) and is_list(ctxs) ->
        quotes = universe |> Enum.zip(ctxs) |> Enum.flat_map(&parse_asset_ctx/1)
        {:ok, quotes}

      {:ok, _unexpected} ->
        {:unavailable, :unreadable}

      other ->
        other
    end
  end

  @doc "Fetches a single Hyperliquid perp quote by symbol."
  @spec quote(String.t()) :: {:ok, market_quote()} | {:unavailable, atom()} | {:again, atom()}
  def quote(symbol) do
    with {:ok, norm} <- normalize_symbol(symbol),
         {:ok, markets} <- all_markets() do
      case Enum.find(markets, &(&1.symbol == norm)) do
        nil -> {:unavailable, :not_found}
        found -> {:ok, found}
      end
    else
      :error -> {:unavailable, :not_found}
      other -> other
    end
  end

  @doc """
  Top liquid Hyperliquid perp movers sorted by `abs(change_24h_pct)` descending.
  Filters to perps with at least `min_volume_usd` (default \$5,000,000) in 24h volume.
  """
  @spec top_movers(keyword()) ::
          {:ok, [market_quote()]} | {:unavailable, atom()} | {:again, atom()}
  def top_movers(opts \\ []) do
    limit = Keyword.get(opts, :limit, 8)
    min_volume = Keyword.get(opts, :min_volume_usd, 5_000_000.0)

    with {:ok, markets} <- all_markets() do
      movers =
        markets
        |> Enum.filter(&(&1.volume_24h_usd >= min_volume))
        |> Enum.sort_by(&abs(&1.change_24h_pct), :desc)
        |> Enum.take(limit)

      {:ok, movers}
    end
  end

  @doc "Fetches hourly candles (`candleSnapshot`) for `symbol` from `from` to `to`."
  @spec candles(String.t(), DateTime.t(), DateTime.t()) ::
          {:ok, [point()]} | {:unavailable, atom()} | {:again, atom()}
  def candles(symbol, %DateTime{} = from, %DateTime{} = to) do
    payload = %{
      type: "candleSnapshot",
      req: %{
        coin: String.upcase(symbol),
        interval: "1h",
        startTime: DateTime.to_unix(from, :millisecond),
        endTime: DateTime.to_unix(to, :millisecond)
      }
    }

    case post_info(payload) do
      {:ok, rows} when is_list(rows) ->
        points =
          rows
          |> Enum.flat_map(&parse_candle/1)
          |> Enum.uniq_by(& &1.hour)
          |> Enum.sort_by(& &1.hour, DateTime)

        {:ok, points}

      {:ok, _unexpected} ->
        {:unavailable, :unreadable}

      other ->
        other
    end
  end

  @doc """
  Fetches full OHLCV candles (`candleSnapshot`) for `symbol` at interval `"1h"`,
  `"1d"`, or `"1w"` from `from` to `to`.
  """
  @spec ohlc_candles(String.t(), String.t(), DateTime.t(), DateTime.t()) ::
          {:ok, [ohlc_candle()]} | {:unavailable, atom()} | {:again, atom()}
  def ohlc_candles(symbol, interval, %DateTime{} = from, %DateTime{} = to)
      when interval in ["1h", "1d", "1w"] do
    payload = %{
      type: "candleSnapshot",
      req: %{
        coin: String.upcase(symbol),
        interval: interval,
        startTime: DateTime.to_unix(from, :millisecond),
        endTime: DateTime.to_unix(to, :millisecond)
      }
    }

    case post_info(payload) do
      {:ok, rows} when is_list(rows) ->
        candles =
          rows
          |> Enum.flat_map(&parse_ohlc_candle/1)
          |> Enum.uniq_by(& &1.ts)
          |> Enum.sort_by(& &1.ts)

        {:ok, candles}

      {:ok, _unexpected} ->
        {:unavailable, :unreadable}

      other ->
        other
    end
  end

  @doc """
  Reads open Hyperliquid perpetual positions and non-zero spot balances for a public
  0x wallet address. Never sends credentials or modifies state.
  """
  @spec user_positions(String.t()) :: {:ok, [map()]} | {:unavailable, atom()} | {:again, atom()}
  def user_positions(wallet) when is_binary(wallet) do
    clean = String.trim(wallet)

    if Regex.match?(@wallet_re, clean) do
      perps = fetch_perp_positions(clean)
      spots = fetch_spot_balances(clean)
      {:ok, Enum.uniq_by(perps ++ spots, &{&1.symbol, &1.kind})}
    else
      {:unavailable, :invalid_wallet}
    end
  end

  def user_positions(_), do: {:unavailable, :invalid_wallet}

  defp fetch_perp_positions(wallet) do
    case post_info(%{type: "clearinghouseState", user: wallet}) do
      {:ok, %{"assetPositions" => positions}} when is_list(positions) ->
        Enum.flat_map(positions, &perp_position_row(&1, wallet))

      _ ->
        []
    end
  end

  defp perp_position_row(%{"position" => %{"coin" => coin, "szi" => szi} = pos}, wallet) do
    with {:ok, sym} <- normalize_symbol(coin),
         size = parse_float(szi),
         true <- abs(size) > 0.0 do
      side = if size > 0, do: "Long", else: "Short"
      lev = get_in(pos, ["leverage", "value"])
      lev_note = if lev, do: " #{lev}x", else: ""

      [
        %{
          symbol: sym,
          kind: :perp,
          wallet_address: wallet,
          note: "Hyperliquid #{side}#{lev_note} perp"
        }
      ]
    else
      _ -> []
    end
  end

  defp perp_position_row(_other, _wallet), do: []

  defp fetch_spot_balances(wallet) do
    case post_info(%{type: "spotClearinghouseState", user: wallet}) do
      {:ok, %{"balances" => balances}} when is_list(balances) ->
        for %{"coin" => coin, "total" => total} <- balances,
            {:ok, sym} <- [normalize_symbol(coin)],
            sym not in ["USDC", "USD", "USDT"],
            amt = parse_float(total),
            amt > 0.0001 do
          %{
            symbol: sym,
            kind: :token,
            wallet_address: wallet,
            note: "Hyperliquid spot balance"
          }
        end

      _ ->
        []
    end
  end

  defp post_info(payload) do
    body = Jason.encode!(payload)

    RegentHttp.Public.request(:post, @endpoint,
      body: body,
      headers: [{"content-type", "application/json"}, {"accept", "application/json"}],
      max_bytes: @max_bytes,
      timeout: @timeout_ms
    )
    |> handle_post_response()
  end

  defp handle_post_response({:ok, %{status: status, body: resp_body}})
       when status in 200..299 and is_binary(resp_body) do
    case Jason.decode(resp_body) do
      {:ok, decoded} -> {:ok, decoded}
      _ -> {:unavailable, :unreadable}
    end
  end

  defp handle_post_response({:ok, %{status: 429}}), do: {:again, :refused}
  defp handle_post_response({:ok, %{status: s}}) when s in 400..499, do: {:unavailable, :refused}
  defp handle_post_response({:ok, _}), do: {:again, :site_error}
  defp handle_post_response({:error, :timeout}), do: {:again, :timed_out}
  defp handle_post_response({:error, :too_large}), do: {:unavailable, :too_large}
  defp handle_post_response({:error, :non_public_address}), do: {:unavailable, :private_address}
  defp handle_post_response({:error, _}), do: {:again, :unreachable}

  defp parse_asset_ctx({%{"name" => name}, %{"markPx" => mark_str} = ctx})
       when is_binary(name) do
    with {:ok, sym} <- normalize_symbol(name),
         {:ok, mark_px} <- parse_decimal(mark_str),
         true <- Decimal.positive?(mark_px) do
      prev_px =
        case parse_decimal(ctx["prevDayPx"]) do
          {:ok, dec} -> dec
          _ -> nil
        end

      change_pct = compute_change_pct(mark_px, prev_px)
      funding = parse_float(ctx["funding"])
      funding_apr = Float.round(funding * 24.0 * 365.0 * 100.0, 2)
      oi = parse_float(ctx["openInterest"])
      vol = parse_float(ctx["dayNtlVlm"])

      [
        %{
          symbol: sym,
          venue: :hyperliquid,
          unit: :usd,
          mark_px: Decimal.round(mark_px, 4),
          prev_day_px: prev_px && Decimal.round(prev_px, 4),
          change_24h_pct: change_pct,
          funding_rate: funding,
          funding_apr: funding_apr,
          open_interest: oi,
          volume_24h_usd: vol,
          url: url(sym)
        }
      ]
    else
      _ -> []
    end
  end

  defp parse_asset_ctx(_), do: []

  defp parse_candle(%{"t" => ts_ms, "c" => close_str}) when is_integer(ts_ms) do
    with {:ok, close_dec} <- parse_decimal(close_str),
         true <- Decimal.compare(close_dec, 0) != :lt,
         {:ok, dt} <- DateTime.from_unix(div(ts_ms, 1_000)) do
      hour = %{dt | minute: 0, second: 0, microsecond: {0, 0}}
      [%{hour: hour, price: Decimal.round(close_dec, 4)}]
    else
      _ -> []
    end
  end

  defp parse_candle(_), do: []

  defp parse_ohlc_candle(
         %{
           "t" => ts_ms,
           "o" => o,
           "h" => h,
           "l" => l,
           "c" => c
         } = row
       )
       when is_integer(ts_ms) do
    open = parse_float(o)
    high = parse_float(h)
    low = parse_float(l)
    close = parse_float(c)
    vol = parse_float(row["v"])

    with true <- open > 0.0 and high > 0.0 and low > 0.0 and close > 0.0,
         ts_s = div(ts_ms, 1_000),
         {:ok, dt} <- DateTime.from_unix(ts_s) do
      [
        %{
          ts: ts_s,
          date: Date.to_iso8601(DateTime.to_date(dt)),
          open: Float.round(open, 4),
          high: Float.round(max(high, max(open, close)), 4),
          low: Float.round(min(low, min(open, close)), 4),
          close: Float.round(close, 4),
          volume: Float.round(max(vol, 0.0), 4)
        }
      ]
    else
      _ -> []
    end
  end

  defp parse_ohlc_candle(_), do: []

  defp compute_change_pct(_mark, nil), do: 0.0

  defp compute_change_pct(mark, prev) do
    prev_f = Decimal.to_float(prev)

    if prev_f > 0.0 do
      Float.round((Decimal.to_float(mark) - prev_f) / prev_f * 100.0, 2)
    else
      0.0
    end
  end

  defp parse_decimal(val) when is_binary(val) do
    case Decimal.parse(val) do
      {dec, ""} -> {:ok, dec}
      _ -> :error
    end
  end

  defp parse_decimal(val) when is_number(val), do: {:ok, Decimal.from_float(val * 1.0)}
  defp parse_decimal(_), do: :error

  defp parse_float(val) when is_float(val), do: val
  defp parse_float(val) when is_integer(val), do: val * 1.0

  defp parse_float(val) when is_binary(val) do
    case Float.parse(val) do
      {f, _} -> f
      :error -> 0.0
    end
  end

  defp parse_float(_), do: 0.0
end
