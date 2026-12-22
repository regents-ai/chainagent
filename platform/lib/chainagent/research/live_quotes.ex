defmodule Chainagent.Research.LiveQuotes do
  @moduledoc """
  Lightweight ETS-cached live market quotes for Hyperliquid perps and Polymarket
  prediction markets (60-second TTL).

  Keeps page renders instant and prevents upstream rate-limit bursts. In `:test`
  and `CHAINAGENT_WALK=true`, outbound fetches stay disabled unless
  `config :regent_http, :public_client` is explicitly stubbed, so tests and browser
  walks never hit external networks.
  """

  use GenServer

  alias Chainagent.Actors.System, as: SystemActor
  alias Chainagent.Research
  alias Chainagent.Research.{Hyperliquid, MarketPrice, Polymarket}

  @table :chainagent_live_quotes
  @ttl_ms 60_000
  @pulse_coins ~w(BTC ETH SOL HYPE LINK AAVE)

  # Maps onchain token symbols (including *c wrappers) to Hyperliquid perp symbols.
  @hl_aliases %{
    "BTC" => "BTC",
    "WBTC" => "BTC",
    "CBBTC" => "BTC",
    "ETH" => "ETH",
    "WETH" => "ETH",
    "STETH" => "ETH",
    "SOL" => "SOL",
    "GOLD" => "PAXG",
    "XAU" => "PAXG",
    "PAXG" => "PAXG",
    "HYPE" => "HYPE",
    "LINK" => "LINK",
    "AAVE" => "AAVE",
    "ARB" => "ARB",
    "OP" => "OP",
    "SUI" => "SUI",
    "AVAX" => "AVAX",
    "DOGE" => "DOGE",
    "XRP" => "XRP",
    "UNI" => "UNI",
    "ENA" => "ENA",
    "PENDLE" => "PENDLE",
    "MKR" => "MKR",
    "LDO" => "LDO",
    "TAO" => "TAO",
    "RENDER" => "RENDER",
    "FET" => "FET",
    "NEAR" => "NEAR",
    "ONDO" => "ONDO",
    "WIF" => "WIF",
    "PEPE" => "kPEPE",
    "BONK" => "kBONK"
  }

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    table =
      case :ets.whereis(@table) do
        :undefined -> :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
        ref -> ref
      end

    if auto_bootstrap_sweep?() do
      Process.send_after(self(), :maybe_enqueue_initial_sweep, 8_000)
    end

    {:ok, %{table: table}}
  end

  @impl true
  def handle_info(:maybe_enqueue_initial_sweep, state) do
    maybe_enqueue_initial_sweep()
    {:noreply, state}
  end

  defp auto_bootstrap_sweep? do
    Phoenix.Endpoint.server?(:chainagent, ChainagentWeb.Endpoint) and
      not Application.get_env(:chainagent, :disable_live_quotes, false) and
      System.get_env("CHAINAGENT_WALK") != "true"
  end

  defp maybe_enqueue_initial_sweep do
    recent? =
      case Research.latest_sweep_run(actor: %SystemActor{}) do
        {:ok, %{finished_at: %DateTime{} = at}} ->
          DateTime.diff(DateTime.utc_now(), at, :second) < 900

        _ ->
          false
      end

    unless recent? do
      _ = Chainagent.Research.Workers.DailySweep.new(%{trigger: "cron"}) |> Oban.insert()
    end
  rescue
    _ -> :ok
  end

  @doc "Clears all cached live quotes (useful in tests)."
  @spec clear() :: :ok
  def clear do
    if :ets.whereis(@table) != :undefined, do: :ets.delete_all_objects(@table)
    :ok
  end

  @doc "Seeds cached live quotes directly (useful in tests and offline checks)."
  @spec put_cache(term(), term(), pos_integer()) :: :ok
  def put_cache(key, value, ttl_ms \\ @ttl_ms) do
    if :ets.whereis(@table) != :undefined do
      expires_at = System.monotonic_time(:millisecond) + ttl_ms
      :ets.insert(@table, {key, value, expires_at})
    end

    :ok
  end

  @doc "Returns a map `%{symbol => quote}` of all live Hyperliquid perps."
  @spec hyperliquid_quotes() :: %{String.t() => map()}
  def hyperliquid_quotes do
    cached(:hl_all, fn ->
      try do
        case Hyperliquid.all_markets() do
          {:ok, list} -> Map.new(list, &{&1.symbol, &1})
          _ -> %{}
        end
      rescue
        FunctionClauseError -> %{}
      end
    end)
  end

  @doc "Returns one live Hyperliquid perp quote by symbol (or mapped alias), or `nil`."
  @spec hyperliquid_quote(String.t()) :: map() | nil
  def hyperliquid_quote(symbol) when is_binary(symbol) do
    up = symbol |> String.trim() |> String.replace(~r/^\$/, "") |> String.upcase()
    mapped = Map.get(@hl_aliases, up, up)
    quotes = hyperliquid_quotes()
    Map.get(quotes, mapped) || Map.get(quotes, up)
  end

  def hyperliquid_quote(_), do: nil

  @doc """
  Returns ETS-cached Hyperliquid OHLCV candles for `symbol` and timeframe
  (`"1H"`, `"1D"`, or `"1W"`). Returns `[]` when live network fetches are disabled
  or upstream is unavailable (callers may blend deterministic preview candles).
  """
  @spec hyperliquid_ohlc(String.t(), String.t()) :: [Hyperliquid.ohlc_candle()]
  def hyperliquid_ohlc(symbol, timeframe \\ "1D") when is_binary(symbol) do
    up = symbol |> String.trim() |> String.replace(~r/^\$/, "") |> String.upcase()
    mapped = Map.get(@hl_aliases, up, up)
    {interval, days} = ohlc_window(timeframe)

    cached({:hl_ohlc, mapped, interval}, fn ->
      now = DateTime.utc_now()
      from = DateTime.add(now, -days * 86_400, :second)

      try do
        case Hyperliquid.ohlc_candles(mapped, interval, from, now) do
          {:ok, list} when is_list(list) -> list
          _ -> []
        end
      rescue
        FunctionClauseError -> []
      end
    end)
  end

  defp ohlc_window("1H"), do: {"1h", 7}
  defp ohlc_window("1W"), do: {"1w", 730}
  defp ohlc_window(_), do: {"1d", 180}

  @doc "Returns active high-volume Polymarket live markets and odds."
  @spec polymarket_movers() :: [map()]
  def polymarket_movers do
    cached(:pm_movers, fn ->
      try do
        case Polymarket.top_movers(limit: 80) do
          {:ok, list} -> list
          _ -> []
        end
      rescue
        FunctionClauseError -> []
      end
    end)
  end

  @doc "Returns one live Polymarket market quote by slug, or `nil`."
  @spec polymarket_quote(String.t()) :: map() | nil
  def polymarket_quote(slug) when is_binary(slug) and slug != "" do
    norm = String.downcase(String.trim(slug))
    Enum.find(polymarket_movers(), &(&1.slug == norm)) || fetch_pm_slug(norm)
  end

  def polymarket_quote(_), do: nil

  defp fetch_pm_slug(norm) do
    cached({:pm_slug, norm}, fn ->
      try do
        case Polymarket.live_quote(norm) do
          {:ok, quote} -> quote
          _ -> nil
        end
      rescue
        FunctionClauseError -> nil
      end
    end)
  end

  @doc """
  Live Market Pulse strip for `/feed`: liquid Hyperliquid majors (plus any watched
  perps) alongside top non-sports macro/crypto Polymarket catalyst markets.
  """
  @spec pulse([String.t()]) :: %{hyperliquid: [map()], polymarket: [map()]}
  def pulse(watched_symbols \\ []) do
    hl_map = hyperliquid_quotes()

    wanted_hl =
      (watched_symbols ++ @pulse_coins)
      |> Enum.map(&String.upcase/1)
      |> Enum.uniq()
      |> Enum.take(8)

    hl_markers =
      wanted_hl
      |> Enum.flat_map(fn sym ->
        case Map.get(hl_map, Map.get(@hl_aliases, sym, sym)) do
          nil -> []
          q -> [format_hl_marker(q, sym in watched_symbols)]
        end
      end)
      |> Enum.take(6)

    pm_markers =
      polymarket_movers()
      |> Enum.reject(&(Polymarket.sports_or_esports?(&1) or Polymarket.ended?(&1)))
      |> Enum.sort_by(&{abs(&1.change_24h_pts), &1.volume_24h_usd}, :desc)
      |> Enum.take(4)
      |> Enum.map(&format_pm_marker/1)

    %{hyperliquid: hl_markers, polymarket: pm_markers}
  end

  @doc """
  Builds live Hyperliquid & Polymarket price markers for a C&E Chain (combining its
  tied market, any affected tokens from `TakeScaffold`, and top matching Polymarket
  prediction markets).
  """
  @spec markers_for_chain(map(), map() | nil) :: [map()]
  def markers_for_chain(chain, impact \\ nil) do
    tied = tied_market_marker(chain)

    token_symbols =
      case impact do
        %{tokens_up: up, tokens_down: down} ->
          Enum.map(up ++ down, & &1.symbol)

        _ ->
          []
      end

    hl_markers =
      token_symbols
      |> Enum.uniq()
      |> Enum.flat_map(fn sym ->
        case hyperliquid_quote(sym) do
          nil -> []
          q -> [format_hl_marker(q, false)]
        end
      end)
      |> Enum.take(5)

    pm_matched = match_polymarket_for_text("#{chain.title} #{chain.claim}", 2)

    (List.wrap(tied) ++ hl_markers ++ pm_matched)
    |> Enum.uniq_by(&{&1.venue, &1.id})
    |> Enum.take(6)
  end

  @doc """
  Returns live Hyperliquid markers for a list of ticker symbols (used on Daily Event
  cards and TakeWorkbench).
  """
  @spec markers_for_tokens([String.t()], pos_integer()) :: [map()]
  def markers_for_tokens(symbols, limit \\ 3) when is_list(symbols) do
    hl_map = hyperliquid_quotes()

    symbols
    |> Enum.uniq()
    |> Enum.flat_map(fn sym ->
      up = String.upcase(sym)

      case Map.get(hl_map, Map.get(@hl_aliases, up, up)) do
        nil -> []
        q -> [format_hl_marker(q, false)]
      end
    end)
    |> Enum.take(limit)
  end

  @doc "Enriches a list of TakeWorkbench token maps with live Hyperliquid price/delta when available."
  @spec enrich_tokens([map()]) :: [map()]
  def enrich_tokens(tokens) when is_list(tokens) do
    hl_map = hyperliquid_quotes()
    if map_size(hl_map) == 0, do: tokens, else: Enum.map(tokens, &enrich_token(&1, hl_map))
  end

  defp enrich_token(token, hl_map) do
    sym = String.upcase(token.symbol || "")

    case Map.get(hl_map, Map.get(@hl_aliases, sym, sym)) do
      nil ->
        token

      q ->
        Map.merge(token, %{
          live_price: MarketPrice.figure(q.mark_px, :usd),
          live_delta: format_pct_delta(q.change_24h_pct),
          live_delta_dir: delta_dir(q.change_24h_pct),
          live_venue: "Hyperliquid",
          live_url: q.url
        })
    end
  end

  @doc "Formats a Hyperliquid quote into a display-ready live price marker."
  @spec format_hl_marker(map(), boolean()) :: map()
  def format_hl_marker(q, watched? \\ false) do
    %{
      id: q.symbol,
      venue: :hyperliquid,
      venue_label: "HL",
      label: q.symbol,
      price_text: MarketPrice.figure(q.mark_px, :usd),
      raw_price: q.mark_px,
      change_24h_pct: q.change_24h_pct,
      delta_text: format_pct_delta(q.change_24h_pct),
      delta_dir: delta_dir(q.change_24h_pct),
      funding_text: format_funding(q.funding_apr),
      url: q.url,
      watched?: watched?
    }
  end

  @doc "Formats a Polymarket live quote into a display-ready live price marker."
  @spec format_pm_marker(map()) :: map()
  def format_pm_marker(q) do
    %{
      id: q.slug,
      venue: :polymarket,
      venue_label: "PM",
      label: truncate_label(q.name, 42),
      outcome: q.outcome,
      price_text: "#{q.outcome} #{MarketPrice.figure(q.price, :percent)}",
      raw_price: q.price,
      delta_text: format_pts_delta(q.change_24h_pts),
      delta_dir: delta_dir(q.change_24h_pts),
      funding_text: nil,
      closed: Polymarket.ended?(q),
      ends_at: Map.get(q, :ends_at),
      url: q.url,
      watched?: false
    }
  end

  defp tied_market_marker(%{market: %{venue: :polymarket, slug: slug} = market})
       when is_binary(slug) do
    case polymarket_quote(slug) do
      nil ->
        if market.latest_price do
          %{
            id: market.slug,
            venue: :polymarket,
            venue_label: "PM",
            label: truncate_label(market.name, 42),
            outcome: market.outcome,
            price_text: "#{market.outcome} #{MarketPrice.figure(market.latest_price, :percent)}",
            raw_price: market.latest_price,
            delta_text: nil,
            delta_dir: :flat,
            funding_text: nil,
            url: market.url,
            watched?: false
          }
        end

      q ->
        format_pm_marker(q)
    end
  end

  defp tied_market_marker(%{market: %{venue: :hyperliquid, token: sym} = market})
       when is_binary(sym) do
    case hyperliquid_quote(sym) do
      nil ->
        if market.latest_price do
          %{
            id: sym,
            venue: :hyperliquid,
            venue_label: "HL",
            label: sym,
            price_text: MarketPrice.figure(market.latest_price, :usd),
            raw_price: market.latest_price,
            delta_text: nil,
            delta_dir: :flat,
            funding_text: nil,
            url: market.url,
            watched?: false
          }
        end

      q ->
        format_hl_marker(q, false)
    end
  end

  defp tied_market_marker(_), do: nil

  defp match_polymarket_for_text(text, limit) do
    tokens =
      text
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9\s]/, " ")
      |> String.split()
      |> Enum.filter(&(String.length(&1) >= 4))
      |> MapSet.new()

    if MapSet.size(tokens) == 0 do
      []
    else
      polymarket_movers()
      |> Enum.reject(&(Polymarket.sports_or_esports?(&1) or Polymarket.ended?(&1)))
      |> Enum.map(fn m ->
        m_tokens =
          m.name
          |> String.downcase()
          |> String.replace(~r/[^a-z0-9\s]/, " ")
          |> String.split()
          |> Enum.filter(&(String.length(&1) >= 4))
          |> MapSet.new()

        overlap = MapSet.intersection(tokens, m_tokens) |> MapSet.size()
        {overlap, m}
      end)
      |> Enum.filter(fn {overlap, _} -> overlap >= 2 end)
      |> Enum.sort_by(fn {overlap, m} -> {overlap, m.volume_24h_usd} end, :desc)
      |> Enum.take(limit)
      |> Enum.map(fn {_overlap, m} -> format_pm_marker(m) end)
    end
  end

  defp cached(key, loader) do
    now = System.monotonic_time(:millisecond)

    case lookup_cache(key, now) do
      {:hit, value} ->
        value

      :miss ->
        if live_fetch_allowed?() do
          value = loader.()
          put_cache(key, value, @ttl_ms)
          value
        else
          empty_default(key)
        end
    end
  end

  defp lookup_cache(key, now) do
    if :ets.whereis(@table) != :undefined do
      case :ets.lookup(@table, key) do
        [{^key, value, expires_at}] when expires_at > now -> {:hit, value}
        _ -> :miss
      end
    else
      :miss
    end
  end

  defp live_fetch_allowed? do
    cond do
      Application.get_env(:chainagent, :disable_live_quotes, false) ->
        false

      System.get_env("CHAINAGENT_WALK") == "true" ->
        not is_nil(Application.get_env(:regent_http, :public_client))

      true ->
        true
    end
  end

  defp empty_default(:hl_all), do: %{}
  defp empty_default(:pm_movers), do: []
  defp empty_default({:hl_ohlc, _, _}), do: []
  defp empty_default(_), do: nil

  defp format_pct_delta(pct) when is_number(pct) do
    sign = if pct > 0, do: "+", else: ""
    "#{sign}#{:erlang.float_to_binary(pct * 1.0, decimals: 1)}%"
  end

  defp format_pts_delta(pts) when is_number(pts) and pts != 0.0 do
    sign = if pts > 0, do: "+", else: ""
    "#{sign}#{:erlang.float_to_binary(pts * 1.0, decimals: 1)}pt"
  end

  defp format_pts_delta(_), do: nil

  defp format_funding(apr) when is_number(apr) do
    sign = if apr > 0, do: "+", else: ""
    "#{sign}#{:erlang.float_to_binary(apr * 1.0, decimals: 1)}% APR"
  end

  defp delta_dir(val) when is_number(val) and val > 0.05, do: :up
  defp delta_dir(val) when is_number(val) and val < -0.05, do: :down
  defp delta_dir(_), do: :flat

  defp truncate_label(text, max) do
    if String.length(text) <= max, do: text, else: String.slice(text, 0, max - 1) <> "…"
  end
end
