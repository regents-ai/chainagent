defmodule Chainagent.Research.ChartSliceRouter do
  @moduledoc """
  Clips any selected candlestick range from `/desk` (`ChartAttribution` + sliced
  OHLC candles) directly onto an owner's Cause & Effect Chain as a dated
  `:evidence` (when backed by cited URLs) or `:point` node carrying a compact
  `chart_slice` snapshot and verified citations.
  """

  alias Chainagent.Research
  alias Chainagent.Research.StrategyDesk

  @max_slice_candles 40

  @doc """
  Persists a dragged/clicked chart slice onto `chain_id` on behalf of `actor`.

  Options:
  - `:timeframe` - `"1H"` | `"1D"` | `"1W"` (default `"1D"`)
  - `:stance` - `"supports"` | `"disputes"` (default `"supports"`)
  """
  @spec add_slice(map(), Ecto.UUID.t(), map(), [map()], keyword()) ::
          {:ok, %{chain: struct(), node: struct(), slice: map()}} | {:error, term()}
  def add_slice(actor, chain_id, attribution, candles, opts \\ []) do
    timeframe = Keyword.get(opts, :timeframe, "1D")
    stance = normalize_stance(Keyword.get(opts, :stance, "supports"))

    with {:ok, chain} when not is_nil(chain) <- Research.get_chain(chain_id, actor: actor),
         slice = build_slice_payload(attribution, candles, timeframe, stance),
         params = build_node_params(chain, attribution, slice, timeframe, stance),
         {:ok, node} <- Research.add_node(chain.id, params, actor: actor) do
      {:ok, %{chain: chain, node: node, slice: slice}}
    else
      {:ok, nil} -> {:error, :chain_not_found}
      {:error, _} = err -> err
      other -> {:error, other}
    end
  end

  @doc """
  Builds the normalized JSON-safe `chart_slice` map stored on `Research.Node`.
  """
  @spec build_slice_payload(map(), [map()], String.t(), String.t()) :: map()
  def build_slice_payload(attribution, candles, timeframe, stance) do
    sliced =
      candles
      |> Enum.slice(attribution.from_idx..attribution.to_idx)
      |> downsample(@max_slice_candles)
      |> Enum.map(fn c ->
        %{
          "d" => c.date,
          "o" => Float.round(c.open * 1.0, 4),
          "h" => Float.round(c.high * 1.0, 4),
          "l" => Float.round(c.low * 1.0, 4),
          "c" => Float.round(c.close * 1.0, 4)
        }
      end)

    %{
      "symbol" => String.upcase(to_string(attribution.symbol)),
      "timeframe" => timeframe,
      "from_date" => attribution.from_date,
      "to_date" => attribution.to_date,
      "date_label" => attribution.date_label,
      "from_price" => Float.round(attribution.from_price * 1.0, 4),
      "to_price" => Float.round(attribution.to_price * 1.0, 4),
      "pct_change" => attribution.pct_change,
      "pct_label" => attribution.pct_label,
      "stance" => stance,
      "candles" => sliced
    }
  end

  @doc "Builds the `/desk` deep-link URL that re-opens this exact chart slice."
  @spec desk_url(map()) :: String.t()
  def desk_url(slice) when is_map(slice) do
    params =
      URI.encode_query(%{
        "mode" => "data",
        "asset" => Map.get(slice, "symbol", "BTC"),
        "tf" => Map.get(slice, "timeframe", "1D"),
        "from" => Map.get(slice, "from_date", ""),
        "to" => Map.get(slice, "to_date", "")
      })

    "/desk?" <> params
  end

  defp build_node_params(chain, attribution, slice, timeframe, stance) do
    sources = cited_sources(attribution.news)
    event_on = parse_iso_date(attribution.to_date)
    stance_word = if stance == "disputes", do: "Disputes claim", else: "Supports claim"

    base = %{
      expected_revision: chain.revision,
      title: build_title(attribution),
      comment:
        sanitize_text(
          "#{attribution.summary}\n\nChart slice (#{timeframe}, #{stance_word}): #{attribution.date_label}, #{StrategyDesk.format_price(attribution.from_price)} to #{StrategyDesk.format_price(attribution.to_price)} (#{attribution.pct_label})."
        ),
      event_on: event_on,
      importance: 4,
      chart_slice: slice,
      reason:
        sanitize_text(
          "Clipped #{attribution.symbol} #{timeframe} slice (#{attribution.date_label}) from Strategy Desk"
        )
    }

    if sources == [] do
      Map.put(base, :kind, :point)
    else
      base |> Map.put(:kind, :evidence) |> Map.put(:sources, sources)
    end
  end

  defp build_title(attribution) do
    prefix = "#{attribution.symbol} #{attribution.pct_label} (#{attribution.date_label})"

    raw =
      case attribution.news do
        [%{title: lead} | _] when is_binary(lead) and lead != "" ->
          "#{prefix}: #{lead}"

        _ ->
          prefix
      end

    raw |> sanitize_line() |> String.slice(0, 280)
  end

  defp cited_sources(news) when is_list(news) do
    news
    |> Enum.filter(&(Map.get(&1, :from_lake?, false) and https_url?(&1.url)))
    |> Enum.uniq_by(& &1.url)
    |> Enum.take(5)
    |> Enum.map(fn item ->
      %{
        url: item.url,
        title: item.title |> sanitize_line() |> String.slice(0, 280),
        publisher: (item.domain || "source") |> sanitize_line() |> String.slice(0, 180)
      }
    end)
  end

  defp cited_sources(_), do: []

  defp https_url?("https://" <> rest) when byte_size(rest) > 3, do: true
  defp https_url?(_), do: false

  defp downsample(list, max_len) do
    if Enum.count_until(list, max_len + 1) <= max_len do
      list
    else
      len = length(list)
      stride = max(div(len, max_len), 1)
      sampled = list |> Enum.take_every(stride) |> Enum.take(max_len - 1)
      sampled ++ [List.last(list)]
    end
  end

  defp normalize_stance("disputes"), do: "disputes"
  defp normalize_stance(:disputes), do: "disputes"
  defp normalize_stance("contradicts"), do: "disputes"
  defp normalize_stance(_), do: "supports"

  defp parse_iso_date(str) when is_binary(str) do
    case Date.from_iso8601(str) do
      {:ok, d} -> d
      _ -> Date.utc_today()
    end
  end

  defp parse_iso_date(_), do: Date.utc_today()

  defp sanitize_line(text) do
    text
    |> to_string()
    |> String.replace(~r/[\x00-\x1F\x7F]+/u, " ")
    |> String.trim()
  end

  defp sanitize_text(text) do
    text
    |> to_string()
    |> String.replace(~r/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]+/u, " ")
    |> String.trim()
  end
end
