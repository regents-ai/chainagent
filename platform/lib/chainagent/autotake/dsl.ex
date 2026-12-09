defmodule Chainagent.Autotake.DSL do
  @moduledoc """
  Parses and validates the Autotake V2 Strategy DSL (JSON maps or simple YAML).
  Enforces long-only paper portfolios by default and bounded fee/slippage inputs.
  """

  alias Chainagent.Autotake.OnchainStocks

  @type_map %{
    "buy_and_hold" => :buy_and_hold,
    "dca" => :dca,
    "periodic_rebalance" => :periodic_rebalance,
    "threshold_rebalance" => :threshold_rebalance,
    "momentum" => :momentum,
    "volatility_target" => :volatility_target,
    "event_driven" => :event_driven
  }

  @cadences ~w(daily weekly biweekly monthly)

  @type parsed :: %{
          name: String.t(),
          strategy_type: atom(),
          universe: [String.t()],
          params: map(),
          rebalance: map(),
          fees: Decimal.t(),
          slippage: Decimal.t(),
          risk_limits: map(),
          schedule_enabled: boolean()
        }

  @spec parse(map() | String.t()) :: {:ok, parsed()} | {:error, atom(), String.t()}
  def parse(yaml) when is_binary(yaml) do
    case parse_simple_yaml(yaml) do
      {:ok, map} -> parse(map)
      {:error, reason} -> {:error, :invalid_dsl, reason}
    end
  end

  def parse(raw) when is_map(raw) do
    data = stringify_keys(raw)

    with :ok <- reject_short_selling(data),
         {:ok, strategy_type} <- parse_type(data["type"] || data["strategy_type"]),
         {:ok, universe} <- parse_universe(data["universe"]),
         {:ok, fees} <- parse_rate(data["fees"], Decimal.new("0.001"), "fees"),
         {:ok, slippage} <- parse_rate(data["slippage"], Decimal.new("0.0005"), "slippage"),
         {:ok, rebalance} <- parse_rebalance(data["rebalance"]),
         {:ok, params} <- parse_map_field(data["params"], "params"),
         {:ok, risk_limits} <- parse_map_field(data["risk_limits"], "risk_limits") do
      name =
        case data["name"] do
          n when is_binary(n) and byte_size(n) >= 2 -> String.trim(n)
          _other -> default_name(strategy_type, universe)
        end

      {:ok,
       %{
         name: String.slice(name, 0, 120),
         strategy_type: strategy_type,
         universe: universe,
         params: normalize_params(params),
         rebalance: rebalance,
         fees: fees,
         slippage: slippage,
         risk_limits: risk_limits,
         schedule_enabled: data["schedule_enabled"] == true
       }}
    end
  end

  def parse(_other),
    do: {:error, :invalid_dsl, "Strategy DSL must be a JSON object or YAML text."}

  defp reject_short_selling(data) do
    params = if is_map(data["params"]), do: data["params"], else: %{}
    limits = if is_map(data["risk_limits"]), do: data["risk_limits"], else: %{}

    if data["allow_short"] == true or params["allow_short"] == true or
         limits["allow_short"] == true or data["short"] == true do
      {:error, :short_selling_not_supported,
       "Autotake V2 enforces long-only, cash-bounded paper portfolios."}
    else
      :ok
    end
  end

  defp parse_type(type) when is_atom(type) and not is_nil(type),
    do: parse_type(Atom.to_string(type))

  defp parse_type(type) when is_binary(type) do
    case Map.fetch(@type_map, type |> String.trim() |> String.downcase()) do
      {:ok, atom} ->
        {:ok, atom}

      :error ->
        {:error, :invalid_strategy_type,
         "type must be one of: #{Enum.join(Map.keys(@type_map), ", ")}."}
    end
  end

  defp parse_type(_other),
    do: {:error, :invalid_strategy_type, "type is required in the strategy DSL."}

  defp parse_universe(nil), do: {:ok, ["BTC-USD"]}

  defp parse_universe(list) when is_list(list) and list != [] do
    cleaned =
      list
      |> Enum.filter(&is_binary/1)
      |> Enum.map(&normalize_pair/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.uniq()

    cond do
      cleaned == [] or Enum.count_until(cleaned, 11) > 10 ->
        {:error, :invalid_universe, "universe must list 1 to 10 asset pairs such as BTC-USD."}

      Enum.any?(cleaned, &(String.length(&1) > 32)) ->
        {:error, :invalid_universe,
         "Each asset pair must be at most 32 characters (such as BTC-USD)."}

      true ->
        {:ok, cleaned}
    end
  end

  defp parse_universe(_other),
    do: {:error, :invalid_universe, "universe must be a non-empty list of trading pairs."}

  @doc """
  Normalizes a trading pair string, preserving Base Coinbase onchain stock
  casing (e.g. `"NVDAc-USD"`) while uppercasing spot crypto tickers.
  """
  @spec normalize_pair(String.t()) :: String.t()
  def normalize_pair(raw) when is_binary(raw) do
    case String.trim(raw) do
      "" -> ""
      trimmed -> normalize_non_empty_pair(trimmed)
    end
  end

  def normalize_pair(_other), do: ""

  defp normalize_non_empty_pair(trimmed) do
    case OnchainStocks.canonical_pair(trimmed) do
      {:ok, pair} ->
        pair

      :error ->
        clean = trimmed |> String.upcase() |> String.replace("/", "-")
        if String.contains?(clean, "-"), do: clean, else: "#{clean}-USD"
    end
  end

  defp normalize_params(%{"target_weights" => weights} = params) when is_map(weights) do
    normalized =
      Map.new(weights, fn {asset, weight} ->
        {normalize_pair(to_string(asset)), weight}
      end)

    Map.put(params, "target_weights", normalized)
  end

  defp normalize_params(params), do: params

  defp parse_rate(nil, default, _field), do: {:ok, default}

  defp parse_rate(val, _default, field) do
    case to_decimal(val) do
      {:ok, dec} ->
        if Decimal.compare(dec, Decimal.new("0")) != :lt and
             Decimal.compare(dec, Decimal.new("0.05")) != :gt do
          {:ok, dec}
        else
          {:error, :invalid_rate, "#{field} must be between 0 and 0.05 (5%)."}
        end

      :error ->
        {:error, :invalid_rate, "#{field} must be a non-negative decimal."}
    end
  end

  defp parse_rebalance(nil), do: {:ok, %{"cadence" => "weekly"}}

  defp parse_rebalance(map) when is_map(map) do
    cadence = Map.get(map, "cadence", "weekly")

    if is_binary(cadence) and cadence in @cadences do
      {:ok, map}
    else
      {:error, :invalid_rebalance,
       "rebalance.cadence must be one of: #{Enum.join(@cadences, ", ")}."}
    end
  end

  defp parse_rebalance(_other),
    do: {:error, :invalid_rebalance, "rebalance must be an object with cadence or threshold."}

  defp parse_map_field(nil, _field), do: {:ok, %{}}
  defp parse_map_field(map, _field) when is_map(map), do: {:ok, map}
  defp parse_map_field(_other, field), do: {:error, :invalid_dsl, "#{field} must be an object."}

  defp to_decimal(%Decimal{} = d), do: {:ok, d}
  defp to_decimal(v) when is_integer(v), do: {:ok, Decimal.new(v)}
  defp to_decimal(v) when is_float(v), do: {:ok, Decimal.from_float(v)}

  defp to_decimal(v) when is_binary(v) do
    case Decimal.parse(String.trim(v)) do
      {dec, ""} -> {:ok, dec}
      _other -> :error
    end
  end

  defp to_decimal(_other), do: :error

  defp default_name(strategy_type, universe) do
    label = strategy_type |> Atom.to_string() |> String.replace("_", " ") |> String.capitalize()
    "#{label} (#{Enum.join(Enum.take(universe, 2), ", ")})"
  end

  defp stringify_keys(map) when is_map(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), stringify_keys(v)}
      {k, v} -> {k, stringify_keys(v)}
    end)
  end

  defp stringify_keys(list) when is_list(list), do: Enum.map(list, &stringify_keys/1)
  defp stringify_keys(val), do: val

  # Minimal safe parser for flat/one-level-nested YAML DSL snippets.
  defp parse_simple_yaml(yaml) do
    lines =
      yaml
      |> String.split(~r/\r?\n/)
      |> Enum.map(&strip_comment/1)
      |> Enum.reject(&(String.trim(&1) == ""))

    {acc, _section} = Enum.reduce(lines, {%{}, nil}, &reduce_yaml_line/2)

    if map_size(acc) == 0, do: {:error, "Empty strategy YAML."}, else: {:ok, acc}
  end

  defp reduce_yaml_line(line, {acc, section}) do
    if String.starts_with?(line, " ") and is_binary(section) do
      put_nested_yaml_kv(acc, section, split_kv(String.trim(line)))
    else
      put_root_yaml_kv(acc, section, split_kv(String.trim(line)))
    end
  end

  defp put_nested_yaml_kv(acc, section, {k, v}) do
    nested = Map.get(acc, section, %{})
    {Map.put(acc, section, Map.put(nested, k, parse_scalar(v))), section}
  end

  defp put_nested_yaml_kv(acc, section, nil), do: {acc, section}

  defp put_root_yaml_kv(acc, _section, {k, ""}), do: {Map.put_new(acc, k, %{}), k}
  defp put_root_yaml_kv(acc, _section, {k, v}), do: {Map.put(acc, k, parse_scalar(v)), nil}
  defp put_root_yaml_kv(acc, section, nil), do: {acc, section}

  defp strip_comment(line) do
    case String.split(line, "#", parts: 2) do
      [head | _] -> head
      _other -> line
    end
  end

  defp split_kv(line) do
    case String.split(line, ":", parts: 2) do
      [k, v] -> {String.trim(k), String.trim(v)}
      _other -> nil
    end
  end

  defp parse_scalar("true"), do: true
  defp parse_scalar("false"), do: false

  defp parse_scalar(val) do
    cond do
      String.starts_with?(val, "[") and String.ends_with?(val, "]") ->
        val
        |> String.slice(1..-2//1)
        |> String.split(",")
        |> Enum.map(&(String.trim(&1) |> unquote_str()))
        |> Enum.reject(&(&1 == ""))

      Regex.match?(~r/^-?\d+$/, val) ->
        String.to_integer(val)

      Regex.match?(~r/^-?\d+\.\d+$/, val) ->
        String.to_float(val)

      true ->
        unquote_str(val)
    end
  end

  defp unquote_str(s) do
    if (String.starts_with?(s, "\"") and String.ends_with?(s, "\"")) or
         (String.starts_with?(s, "'") and String.ends_with?(s, "'")) do
      String.slice(s, 1..-2//1)
    else
      s
    end
  end
end
