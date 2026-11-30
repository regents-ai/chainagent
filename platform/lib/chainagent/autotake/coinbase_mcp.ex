defmodule Chainagent.Autotake.CoinbaseMcp do
  @moduledoc """
  Coinbase MCP JSON-RPC 2.0 client and keyless Coinbase Advanced Trade v3 public
  fallback for Autotake market data.

  Supports two workflows without ever storing raw CDP API keys in PostgreSQL:
  1. Direct agent pass-through: agents connected to a Coinbase MCP server locally
     (or via CloakDoor) forward raw `products_candles` output under
     `coinbase_mcp_candles` on `POST /api/v1/strategies`.
  2. Server-side MCP bridge: when `COINBASE_MCP_URL` (or `:coinbase_mcp_url`) is
     configured, Autotake calls `products_candles` / `get_spot_price` over
     JSON-RPC 2.0 and falls back to Coinbase's keyless Advanced Trade public API.
  """

  @default_advanced_trade_url "https://api.coinbase.com/api/v3/brokerage"
  @supported_tools ["products_candles", "products_book", "get_spot_price", "list_products"]

  @doc "Returns true when a server-side Coinbase MCP endpoint URL is configured."
  @spec configured?() :: boolean()
  def configured? do
    url = mcp_url()
    is_binary(url) and url != ""
  end

  @doc "Public metadata describing the Coinbase MCP bridge for asset discovery."
  @spec metadata() :: map()
  def metadata do
    %{
      configured: configured?(),
      protocol: "jsonrpc-2.0",
      supported_tools: @supported_tools,
      public_fallback: "coinbase_advanced_trade_v3",
      direct_ingest_field: "coinbase_mcp_candles",
      granularity: "ONE_DAY",
      custody_policy: "paper_only_no_db_keys"
    }
  end

  @doc """
  Fetches daily candles via a configured Coinbase MCP server (`products_candles`).
  Returns `:error` immediately when `COINBASE_MCP_URL` is not configured.
  """
  @spec fetch_candles(String.t(), pos_integer(), keyword()) :: {:ok, [map()]} | :error
  def fetch_candles(product_id, days, opts \\ []) do
    url = Keyword.get(opts, :mcp_url) || mcp_url()

    if is_binary(url) and url != "" do
      request_mcp_candles(url, product_id, days, opts)
    else
      :error
    end
  end

  defp request_mcp_candles(url, product_id, days, opts) do
    now = Keyword.get(opts, :now_unix, System.os_time(:second))
    start_unix = now - max(days, 1) * 86_400

    args = %{
      "product_id" => product_id,
      "start" => Integer.to_string(start_unix),
      "end" => Integer.to_string(now),
      "granularity" => "ONE_DAY"
    }

    with {:ok, result} <- call_tool(url, "products_candles", args, opts),
         {:ok, bars} <- normalize_mcp_candles(product_id, result) do
      {:ok, Enum.take(bars, -days)}
    else
      _other -> :error
    end
  end

  @doc """
  Fetches spot price via a configured Coinbase MCP server (`get_spot_price`).
  """
  @spec fetch_spot_price(String.t(), keyword()) :: {:ok, float()} | :error
  def fetch_spot_price(product_id, opts \\ []) do
    url = Keyword.get(opts, :mcp_url) || mcp_url()

    if is_binary(url) and url != "" do
      case call_tool(url, "get_spot_price", %{"currency_pair" => product_id}, opts) do
        {:ok, result} -> parse_spot_price(result)
        :error -> :error
      end
    else
      :error
    end
  end

  @doc """
  Fetches daily candles from Coinbase's keyless Advanced Trade v3 public endpoint
  (`/market/products/:product_id/candles`), mirroring `Regents.Keyfleet.Seasons.Coinbase`.
  """
  @spec fetch_advanced_trade_candles(String.t(), pos_integer(), keyword()) ::
          {:ok, [map()]} | :error
  def fetch_advanced_trade_candles(product_id, days, opts \\ []) do
    base_url =
      (Keyword.get(opts, :advanced_trade_url) || advanced_trade_url())
      |> String.trim_trailing("/")

    now = Keyword.get(opts, :now_unix, System.os_time(:second))
    start_unix = now - max(days, 1) * 86_400
    url = "#{base_url}/market/products/#{URI.encode(product_id)}/candles"

    case Req.get(url,
           params: [start: start_unix, end: now, granularity: "ONE_DAY"],
           headers: [accept: "application/json"],
           redirect: false,
           connect_options: [timeout: 3_000],
           receive_timeout: 5_000,
           retry: false
         ) do
      {:ok, %{status: 200, body: %{"candles" => candles}}}
      when is_list(candles) and candles != [] ->
        parse_candle_list(product_id, candles, "coinbase_advanced", days)

      _unavailable ->
        :error
    end
  end

  @doc """
  Normalizes raw Coinbase MCP `products_candles` output into Autotake price bars.
  Accepts full JSON-RPC envelopes, MCP `content` text blocks, `structuredContent`,
  `%{"candles" => [...]}`, or bare lists of candle maps / Exchange arrays.
  """
  @spec normalize_mcp_candles(String.t(), term()) ::
          {:ok, [map()]} | {:error, :invalid_market_data, String.t()}
  def normalize_mcp_candles(product_id, payload) do
    case unwrap_mcp_payload(payload) do
      {:ok, candles} when is_list(candles) and candles != [] ->
        case parse_candle_list(product_id, candles, "coinbase_mcp", 365) do
          {:ok, bars} ->
            {:ok, bars}

          :error ->
            {:error, :invalid_market_data,
             "coinbase_mcp_candles for #{product_id} contained no valid candles with positive close."}
        end

      _other ->
        {:error, :invalid_market_data,
         "coinbase_mcp_candles for #{product_id} must be a Coinbase MCP products_candles result or candle list."}
    end
  end

  defp call_tool(url, tool_name, arguments, opts) do
    token = Keyword.get(opts, :bearer_token) || mcp_bearer_token()

    headers =
      [{"accept", "application/json"}, {"content-type", "application/json"}]
      |> maybe_put_auth_header(token)

    body = %{
      "jsonrpc" => "2.0",
      "id" => "autotake-#{tool_name}",
      "method" => "tools/call",
      "params" => %{"name" => tool_name, "arguments" => arguments}
    }

    case Req.post(url,
           json: body,
           headers: headers,
           redirect: false,
           connect_options: [timeout: 3_000],
           receive_timeout: 5_000,
           retry: false
         ) do
      {:ok, %{status: 200, body: %{"error" => _err}}} -> :error
      {:ok, %{status: 200, body: %{"result" => %{"isError" => true}}}} -> :error
      {:ok, %{status: 200, body: %{"result" => result}}} -> {:ok, result}
      _unavailable -> :error
    end
  end

  defp unwrap_mcp_payload(%{"result" => inner}), do: unwrap_mcp_payload(inner)
  defp unwrap_mcp_payload(%{"structuredContent" => inner}), do: unwrap_mcp_payload(inner)
  defp unwrap_mcp_payload(%{"candles" => candles}) when is_list(candles), do: {:ok, candles}

  defp unwrap_mcp_payload(%{"data" => %{"candles" => candles}}) when is_list(candles),
    do: {:ok, candles}

  defp unwrap_mcp_payload(%{"content" => blocks}) when is_list(blocks) do
    blocks
    |> Enum.find_value(:error, &decode_text_block/1)
  end

  defp unwrap_mcp_payload(list) when is_list(list), do: {:ok, list}
  defp unwrap_mcp_payload(_other), do: :error

  defp decode_text_block(%{"type" => "text", "text" => text}) when is_binary(text) do
    case Jason.decode(text) do
      {:ok, decoded} ->
        case unwrap_mcp_payload(decoded) do
          {:ok, list} -> {:ok, list}
          :error -> nil
        end

      {:error, _reason} ->
        nil
    end
  end

  defp decode_text_block(_other), do: nil

  defp parse_candle_list(_product_id, candles, source, days) do
    bars =
      candles
      |> Enum.flat_map(&parse_candle_entry(&1, source))
      |> Enum.sort_by(&DateTime.to_unix(&1.timestamp))
      |> Enum.uniq_by(& &1.date)
      |> Enum.take(-days)

    if bars == [], do: :error, else: {:ok, bars}
  end

  defp parse_candle_entry(%{"start" => start_val, "close" => close_val}, source) do
    with {:ok, ts} <- parse_epoch_or_iso(start_val),
         {:ok, close} <- parse_positive_float(close_val) do
      [
        %{
          date: Date.to_iso8601(DateTime.to_date(ts)),
          timestamp: ts,
          close: Float.round(close, 4),
          source: source
        }
      ]
    else
      _invalid -> []
    end
  end

  defp parse_candle_entry([epoch, _low, _high, _open, close | _rest], source) do
    with {:ok, ts} <- parse_epoch_or_iso(epoch),
         {:ok, price} <- parse_positive_float(close) do
      [
        %{
          date: Date.to_iso8601(DateTime.to_date(ts)),
          timestamp: ts,
          close: Float.round(price, 4),
          source: source
        }
      ]
    else
      _invalid -> []
    end
  end

  defp parse_candle_entry(_other, _source), do: []

  defp parse_spot_price(%{"amount" => amount}), do: parse_positive_float(amount)
  defp parse_spot_price(%{"price" => price}), do: parse_positive_float(price)
  defp parse_spot_price(%{"data" => %{"amount" => amount}}), do: parse_positive_float(amount)
  defp parse_spot_price(%{"structuredContent" => inner}), do: parse_spot_price(inner)

  defp parse_spot_price(%{"content" => [%{"type" => "text", "text" => text} | _]})
       when is_binary(text) do
    case Jason.decode(text) do
      {:ok, decoded} -> parse_spot_price(decoded)
      {:error, _reason} -> :error
    end
  end

  defp parse_spot_price(_other), do: :error

  defp parse_epoch_or_iso(val) when is_integer(val) and val > 0 do
    DateTime.from_unix(val)
  end

  defp parse_epoch_or_iso(val) when is_binary(val) do
    trimmed = String.trim(val)

    case Integer.parse(trimmed) do
      {epoch, ""} when epoch > 0 ->
        DateTime.from_unix(epoch)

      _not_int ->
        case DateTime.from_iso8601(trimmed) do
          {:ok, dt, _offset} -> {:ok, dt}
          _invalid -> :error
        end
    end
  end

  defp parse_epoch_or_iso(_other), do: :error

  defp parse_positive_float(val) when is_number(val) and val > 0, do: {:ok, val * 1.0}

  defp parse_positive_float(val) when is_binary(val) do
    case Float.parse(String.trim(val)) do
      {num, ""} when num > 0 -> {:ok, num}
      _invalid -> :error
    end
  end

  defp parse_positive_float(_other), do: :error

  defp maybe_put_auth_header(headers, token) when is_binary(token) and token != "" do
    [{"authorization", "Bearer #{token}"} | headers]
  end

  defp maybe_put_auth_header(headers, _token), do: headers

  defp mcp_url do
    Application.get_env(:chainagent, :coinbase_mcp_url) || System.get_env("COINBASE_MCP_URL")
  end

  defp mcp_bearer_token do
    Application.get_env(:chainagent, :coinbase_mcp_bearer_token) ||
      System.get_env("COINBASE_MCP_BEARER_TOKEN")
  end

  defp advanced_trade_url do
    Application.get_env(:chainagent, :coinbase_advanced_api_url, @default_advanced_trade_url)
  end
end
