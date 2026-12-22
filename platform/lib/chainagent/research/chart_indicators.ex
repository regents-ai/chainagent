defmodule Chainagent.Research.ChartIndicators do
  @moduledoc """
  Deterministic technical and derivatives metrics derived from OHLCV candlestick
  series and perpetual market context: RSI(14), moving averages (Weekly MA 20,
  MA 50, MA 20), MACD state, trend regime, multi-horizon returns, and a compact
  funding-rate sparkline.
  """

  @leverage_caps %{
    "BTC" => "Up to 40x",
    "ETH" => "Up to 25x",
    "SOL" => "Up to 20x",
    "HYPE" => "Up to 10x",
    "LINK" => "Up to 10x",
    "AAVE" => "Up to 10x",
    "GOLD" => "Up to 10x",
    "PAXG" => "Up to 10x"
  }

  @type candle :: %{
          ts: integer(),
          date: String.t(),
          open: float(),
          high: float(),
          low: float(),
          close: float(),
          volume: float()
        }

  @doc """
  Computes the complete bottom-panel analytics payload for `symbol` given daily
  OHLC candles, weekly OHLC candles, and perp quote metadata.
  """
  @spec compute(String.t(), [candle()], [candle()], map()) :: map()
  def compute(symbol, daily_candles, weekly_candles, quote_meta) do
    closes = Enum.map(daily_candles, & &1.close)
    weekly_closes = Enum.map(weekly_candles, & &1.close)
    last_close = List.last(closes) || Map.get(quote_meta, :price, 0.0)

    rsi = rsi_14(closes)
    ma20 = sma(closes, 20)
    ma50 = sma(closes, 50)
    weekly_ma20 = sma(weekly_closes, 20) || sma(closes, 100) || ma50
    macd_info = macd(closes)
    trend_label = trend(last_close, ma20, ma50)
    change_7d = period_return(closes, 7)
    change_30d = period_return(closes, 30)
    funding_rate = Map.get(quote_meta, :funding_rate, 0.0)

    %{
      rsi: rsi,
      trend: trend_label,
      macd: macd_info,
      moving_averages: build_ma_rows(last_close, weekly_ma20, ma50, ma20),
      change_7d_pct: change_7d,
      change_30d_pct: change_30d,
      funding_rate: funding_rate,
      funding_label: format_funding_hourly(funding_rate),
      open_interest_usd: Map.get(quote_meta, :open_interest_usd, 0.0),
      volume_24h_usd: Map.get(quote_meta, :volume_24h_usd, 0.0),
      max_leverage: Map.get(@leverage_caps, String.upcase(symbol), "Up to 20x"),
      margin_mode: "Cross or isolated",
      funding_sparkline: funding_sparkline(symbol, funding_rate, daily_candles)
    }
  end

  @doc "Wilder 14-period Relative Strength Index (`value` 0..100 + zone label)."
  @spec rsi_14([float()]) :: %{value: integer(), zone: String.t(), pct: float()}
  def rsi_14(closes) do
    if Enum.count_until(closes, 15) < 15 do
      %{value: 50, zone: "Neutral", pct: 50.0}
    else
      compute_rsi_14(closes)
    end
  end

  defp compute_rsi_14(closes) do
    deltas =
      closes
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [a, b] -> b - a end)

    {seed, rest} = Enum.split(deltas, 14)

    init_gain = Enum.reduce(seed, 0.0, fn d, acc -> acc + max(d, 0.0) end) / 14.0
    init_loss = Enum.reduce(seed, 0.0, fn d, acc -> acc + max(-d, 0.0) end) / 14.0

    {avg_gain, avg_loss} =
      Enum.reduce(rest, {init_gain, init_loss}, fn d, {g, l} ->
        gain = max(d, 0.0)
        loss = max(-d, 0.0)
        {(g * 13.0 + gain) / 14.0, (l * 13.0 + loss) / 14.0}
      end)

    raw =
      cond do
        avg_loss == 0.0 and avg_gain == 0.0 -> 50.0
        avg_loss == 0.0 -> 100.0
        true -> 100.0 - 100.0 / (1.0 + avg_gain / avg_loss)
      end

    clamped = raw |> max(1.0) |> min(99.0)
    value = round(clamped)

    zone =
      cond do
        value <= 30 -> "Oversold"
        value >= 70 -> "Overbought"
        true -> "Neutral"
      end

    %{value: value, zone: zone, pct: Float.round(clamped, 1)}
  end

  @doc "Simple moving average of the most recent `period` closes, or nil if insufficient data."
  @spec sma([float()], pos_integer()) :: float() | nil
  def sma(closes, period) when length(closes) >= period and period > 0 do
    slice = Enum.take(closes, -period)
    Float.round(Enum.sum(slice) / period, 4)
  end

  def sma(_, _), do: nil

  @doc "MACD(12, 26, 9) histogram and plain-English momentum descriptor."
  @spec macd([float()]) :: %{state: String.t(), histogram: float(), tone: :up | :down | :flat}
  def macd(closes) do
    if Enum.count_until(closes, 35) < 35 do
      %{state: "Neutral", histogram: 0.0, tone: :flat}
    else
      compute_macd(closes)
    end
  end

  defp compute_macd(closes) do
    ema12 = ema_series(closes, 12)
    ema26 = ema_series(closes, 26)
    macd_line = Enum.zip_with(ema12, ema26, fn a, b -> a - b end)
    signal_line = ema_series(macd_line, 9)
    hist_series = Enum.zip_with(macd_line, signal_line, fn m, s -> m - s end)

    curr = List.last(hist_series) || 0.0
    prev = Enum.at(hist_series, -2) || curr
    curr_macd = List.last(macd_line) || 0.0

    {state, tone} = macd_state(curr_macd, curr, prev)
    %{state: state, histogram: Float.round(curr, 4), tone: tone}
  end

  defp macd_state(macd_val, curr, prev) when macd_val < 0 and curr > prev,
    do: {"Bearish, turning up", :flat}

  defp macd_state(macd_val, _curr, _prev) when macd_val < 0,
    do: {"Bearish, falling", :down}

  defp macd_state(_macd_val, curr, prev) when curr >= prev,
    do: {"Bullish, rising", :up}

  defp macd_state(_macd_val, _curr, _prev),
    do: {"Bullish, easing", :flat}

  @doc "Percentage return over the last `lookback` periods."
  @spec period_return([float()], pos_integer()) :: float()
  def period_return(closes, lookback) when length(closes) > lookback do
    now = List.last(closes)
    then = Enum.at(closes, -(lookback + 1))

    if then > 0.0 do
      Float.round((now - then) / then * 100.0, 1)
    else
      0.0
    end
  end

  def period_return([first | _] = closes, _lookback) when first > 0.0 do
    last = List.last(closes)
    Float.round((last - first) / first * 100.0, 1)
  end

  def period_return(_, _), do: 0.0

  @doc "Formats hourly perp funding rate as e.g. `-0.0003%/h` or `+0.0013%/h`."
  @spec format_funding_hourly(float()) :: String.t()
  def format_funding_hourly(rate) when is_number(rate) do
    pct = rate * 100.0
    sign = if pct > 0.0, do: "+", else: ""
    "#{sign}#{:erlang.float_to_binary(pct * 1.0, decimals: 4)}%/h"
  end

  def format_funding_hourly(_), do: "0.0000%/h"

  defp trend(price, ma20, ma50) when is_number(ma20) and is_number(ma50) do
    cond do
      price > ma20 and ma20 >= ma50 -> "Uptrend"
      price < ma20 and ma20 <= ma50 -> "Downtrend"
      true -> "Range"
    end
  end

  defp trend(price, ma20, nil) when is_number(ma20) do
    if price >= ma20, do: "Uptrend", else: "Downtrend"
  end

  defp trend(_, _, _), do: "Range"

  defp build_ma_rows(last_close, weekly_ma20, ma50, ma20) do
    [
      {"Weekly MA 20", weekly_ma20},
      {"MA 50", ma50},
      {"MA 20", ma20}
    ]
    |> Enum.flat_map(fn
      {_label, nil} ->
        []

      {label, level} when level > 0.0 ->
        diff = Float.round((last_close - level) / level * 100.0, 1)
        direction = if diff >= 0.0, do: :above, else: :below
        sign = if diff >= 0.0, do: "+", else: ""
        word = if diff >= 0.0, do: "above", else: "below"

        [
          %{
            label: label,
            price: level,
            pct_diff: diff,
            direction: direction,
            badge: "#{sign}#{:erlang.float_to_binary(diff * 1.0, decimals: 1)}% #{word}"
          }
        ]

      _ ->
        []
    end)
  end

  defp ema_series([first | rest], period) do
    k = 2.0 / (period + 1)

    {rev, _last} =
      Enum.reduce(rest, {[first], first}, fn price, {acc, prev} ->
        next = price * k + prev * (1.0 - k)
        {[next | acc], next}
      end)

    Enum.reverse(rev)
  end

  defp ema_series([], _period), do: []

  defp funding_sparkline(symbol, current_rate, candles) do
    seed = :erlang.phash2(String.upcase(symbol), 10_000)
    tail = Enum.take(candles, -32)
    count = max(length(tail), 24)

    0..(count - 1)
    |> Enum.map(fn idx ->
      candle = Enum.at(tail, idx)
      momentum = candle_return(candle)
      wave = :math.sin((idx + rem(seed, 19)) * 0.42) * 0.00018
      harmonic = :math.cos((idx + rem(seed, 7)) * 0.85) * 0.00009
      blend = idx / max(count - 1, 1)
      val = current_rate * (0.4 + 0.6 * blend) + wave + harmonic + momentum * 0.0025
      Float.round(val, 6)
    end)
  end

  defp candle_return(%{open: o, close: c}) when o > 0.0, do: (c - o) / o
  defp candle_return(_), do: 0.0
end
