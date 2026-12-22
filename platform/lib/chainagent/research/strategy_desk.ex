defmodule Chainagent.Research.StrategyDesk do
  @moduledoc """
  Domain model and market-snapshot builder for the interactive Strategy & Chart
  Signals Desk (`/desk`).

  Combines a structured thesis (budget, catalyst prediction market, trigger
  condition, and multi-leg Hyperliquid execution plan) with live or offline-safe
  OHLC candlesticks, technical indicators (`ChartIndicators`), trade fills, and
  news/prediction-market move attribution (`ChartAttribution`). Also adapts any
  persisted Chainagent `Take` (`from_take/1`) directly into the same workspace.
  """

  alias Chainagent.Research.{
    ChartAttribution,
    ChartIndicators,
    LiveQuotes,
    Polymarket,
    TakeScaffold
  }

  @default_slug "ecb-hike-gold-short-crypto"

  @asset_baselines %{
    "GOLD" => %{
      name: "Gold",
      hl_symbol: "PAXG",
      price: 3_655.10,
      change_24h: -0.2,
      funding_rate: 0.000006,
      open_interest_usd: 213_800_000.0,
      volume_24h_usd: 4_700_000.0,
      vol: 0.009,
      accent: :gold
    },
    "BTC" => %{
      name: "Bitcoin",
      hl_symbol: "BTC",
      price: 46_562.00,
      change_24h: -1.1,
      funding_rate: -0.000003,
      open_interest_usd: 2_100_000_000.0,
      volume_24h_usd: 1_300_000_000.0,
      vol: 0.026,
      accent: :btc
    },
    "ETH" => %{
      name: "Ethereum",
      hl_symbol: "ETH",
      price: 1_555.00,
      change_24h: -0.4,
      funding_rate: 0.000013,
      open_interest_usd: 1_200_000_000.0,
      volume_24h_usd: 446_600_000.0,
      vol: 0.031,
      accent: :eth
    },
    "SOL" => %{
      name: "Solana",
      hl_symbol: "SOL",
      price: 59.98,
      change_24h: -0.6,
      funding_rate: 0.000013,
      open_interest_usd: 278_500_000.0,
      volume_24h_usd: 76_400_000.0,
      vol: 0.036,
      accent: :sol
    },
    "HYPE" => %{
      name: "Hyperliquid",
      hl_symbol: "HYPE",
      price: 24.40,
      change_24h: 2.8,
      funding_rate: 0.000018,
      open_interest_usd: 412_000_000.0,
      volume_24h_usd: 198_000_000.0,
      vol: 0.042,
      accent: :hype
    },
    "LINK" => %{
      name: "Chainlink",
      hl_symbol: "LINK",
      price: 17.85,
      change_24h: 1.4,
      funding_rate: 0.000009,
      open_interest_usd: 145_000_000.0,
      volume_24h_usd: 64_200_000.0,
      vol: 0.033,
      accent: :link
    }
  }

  @flagship_theses [
    %{
      slug: "ecb-hike-gold-short-crypto",
      title: "ECB hike odds: long gold, short crypto",
      summary:
        "Thesis: a hawkish ECB lifts the euro and gold while pressuring risk assets like crypto. Prediction markets price a 1-25bps hike in February at 9.5%.",
      detail:
        "Fires when the hike odds are at or over 40% and hold for 10 minutes, or print over 90% on a 1-minute tick. Then long GOLD ($2,500 margin, 2x isolated) and short BTC, ETH and SOL ($2,000 margin each, 2x isolated) with volatility-adjusted stops and profit targets.",
      budget_usd: 10_000,
      signal: %{
        title: "ECB hikes 1-25bps in February",
        venue: "Polymarket",
        odds_pct: 9.5,
        status: "Open",
        closes_on: ~D[2027-02-04],
        ends_label: "Ends Feb 4",
        volume_label: "$100k vol today",
        query_terms: ["ecb", "rate", "hike"]
      },
      trigger: %{
        threshold_pct: 40,
        hold_label: "10m",
        fast_pct: 90,
        summary: "Odds over 40% for 10m, or 1m over 90%",
        frequency: "Fires once"
      },
      legs: [
        %{
          symbol: "GOLD",
          side: :long,
          notional_usd: 5_000,
          margin_usd: 2_500,
          leverage: 2,
          margin_mode: "isolated",
          stop_loss_pct: 10.0,
          take_profit_pct: 20.0,
          rationale: "Hawkish ECB supports the euro and gold as a rate-sensitive hedge."
        },
        %{
          symbol: "BTC",
          side: :short,
          notional_usd: 4_000,
          margin_usd: 2_000,
          leverage: 2,
          margin_mode: "isolated",
          stop_loss_pct: 27.6,
          take_profit_pct: 30.0,
          rationale:
            "Tighter European liquidity drains risk appetite from crypto. BTC ATR 5.6% a day."
        },
        %{
          symbol: "ETH",
          side: :short,
          notional_usd: 4_000,
          margin_usd: 2_000,
          leverage: 2,
          margin_mode: "isolated",
          stop_loss_pct: 29.4,
          take_profit_pct: 30.0,
          rationale:
            "Same risk-asset channel as BTC with tighter L2 fee beta. ETH ATR 5.9% a day."
        },
        %{
          symbol: "SOL",
          side: :short,
          notional_usd: 4_000,
          margin_usd: 2_000,
          leverage: 2,
          margin_mode: "isolated",
          stop_loss_pct: 28.8,
          take_profit_pct: 57.6,
          rationale: "Same risk-asset channel, higher beta. SOL ATR 5.8% a day."
        }
      ]
    },
    %{
      slug: "post-quantum-hedge",
      title: "Post-quantum scare: long gold, short BTC & ETH",
      summary:
        "Thesis: credible elliptic-curve break headlines weaken blockchain settlement confidence while driving defensive flows into bullion and oracle infrastructure.",
      detail:
        "Watches federal post-quantum migration odds and protocol emergency-fork markets. Fires once odds cross 35% for 10 minutes, allocating 2x isolated hedges against BTC and ETH while rotating into GOLD and LINK.",
      budget_usd: 10_000,
      signal: %{
        title: "Emergency post-quantum Bitcoin proposal this year",
        venue: "Polymarket",
        odds_pct: 22.0,
        status: "Open",
        closes_on: ~D[2026-12-31],
        ends_label: "Ends Dec 31",
        volume_label: "$84k vol today",
        query_terms: ["quantum", "bitcoin", "cryptography"]
      },
      trigger: %{
        threshold_pct: 35,
        hold_label: "10m",
        fast_pct: 80,
        summary: "Odds over 35% for 10m, or 1m over 80%",
        frequency: "Fires once"
      },
      legs: [
        %{
          symbol: "GOLD",
          side: :long,
          notional_usd: 5_000,
          margin_usd: 2_500,
          leverage: 2,
          margin_mode: "isolated",
          stop_loss_pct: 8.0,
          take_profit_pct: 18.0,
          rationale: "Non-digital store-of-value beneficiary during cryptographic headlines."
        },
        %{
          symbol: "BTC",
          side: :short,
          notional_usd: 5_000,
          margin_usd: 2_500,
          leverage: 2,
          margin_mode: "isolated",
          stop_loss_pct: 22.0,
          take_profit_pct: 34.0,
          rationale:
            "ECDSA security headlines hit unmoved coin cohorts and treasury proxies first."
        },
        %{
          symbol: "ETH",
          side: :short,
          notional_usd: 4_000,
          margin_usd: 2_000,
          leverage: 2,
          margin_mode: "isolated",
          stop_loss_pct: 24.0,
          take_profit_pct: 32.0,
          rationale: "Smart-contract migration timelines widen drawdown correlation."
        },
        %{
          symbol: "LINK",
          side: :long,
          notional_usd: 3_000,
          margin_usd: 1_500,
          leverage: 2,
          margin_mode: "isolated",
          stop_loss_pct: 18.0,
          take_profit_pct: 28.0,
          rationale: "Cross-chain verification and enterprise security integration demand rises."
        }
      ]
    },
    %{
      slug: "fed-cut-liquidity",
      title: "Fed cut liquidity: long BTC, ETH, SOL & HYPE",
      summary:
        "Thesis: softer core inflation lets the Fed cut sooner, easing dollar liquidity and expanding perpetual open interest across liquid majors.",
      detail:
        "Watches next-meeting Fed cut odds on Polymarket. Triggers when cut odds cross 65% and hold for 10 minutes, scaling across BTC, ETH, SOL and HYPE with 2x isolated margin and staggered profit targets.",
      budget_usd: 12_000,
      signal: %{
        title: "Fed cuts 25bps+ at next FOMC meeting",
        venue: "Polymarket",
        odds_pct: 48.0,
        status: "Open",
        ends_label: "Next FOMC",
        volume_label: "$1.4M vol today",
        query_terms: ["fed", "fomc", "cut", "rate"]
      },
      trigger: %{
        threshold_pct: 65,
        hold_label: "10m",
        fast_pct: 90,
        summary: "Odds over 65% for 10m, or 1m over 90%",
        frequency: "Fires once"
      },
      legs: [
        %{
          symbol: "BTC",
          side: :long,
          notional_usd: 7_000,
          margin_usd: 3_500,
          leverage: 2,
          margin_mode: "isolated",
          stop_loss_pct: 16.0,
          take_profit_pct: 28.0,
          rationale: "Primary macro liquidity sponge as real yields compress."
        },
        %{
          symbol: "ETH",
          side: :long,
          notional_usd: 5_000,
          margin_usd: 2_500,
          leverage: 2,
          margin_mode: "isolated",
          stop_loss_pct: 20.0,
          take_profit_pct: 32.0,
          rationale: "Captures ETF inflow acceleration alongside lower discount rates."
        },
        %{
          symbol: "SOL",
          side: :long,
          notional_usd: 4_000,
          margin_usd: 2_000,
          leverage: 2,
          margin_mode: "isolated",
          stop_loss_pct: 24.0,
          take_profit_pct: 42.0,
          rationale: "High-beta retail orderflow accelerates into easing cycles."
        },
        %{
          symbol: "HYPE",
          side: :long,
          notional_usd: 4_000,
          margin_usd: 2_000,
          leverage: 2,
          margin_mode: "isolated",
          stop_loss_pct: 26.0,
          take_profit_pct: 48.0,
          rationale: "Perp venue volume and buyback flows scale with macro volatility."
        }
      ]
    }
  ]

  @doc "Default flagship thesis slug."
  @spec default_slug() :: String.t()
  def default_slug, do: @default_slug

  @doc "Lists all built-in flagship theses for the switcher."
  @spec list_theses() :: [map()]
  def list_theses, do: Enum.map(@flagship_theses, &hydrate_thesis/1)

  @doc "Fetches a built-in thesis by slug, defaulting to the flagship ECB macro thesis."
  @spec fetch_thesis(String.t() | nil) :: map()
  def fetch_thesis(slug) do
    raw =
      Enum.find(@flagship_theses, &(&1.slug == slug)) ||
        Enum.find(@flagship_theses, &(&1.slug == @default_slug))

    hydrate_thesis(raw)
  end

  @doc """
  Adapts a persisted Chainagent `Take` struct into a full Strategy Desk thesis so
  any Take on `/board` or `/takes/:id` opens seamlessly in `/desk?take=<id>`.
  """
  @spec from_take(map()) :: map()
  def from_take(take) do
    scaffold = TakeScaffold.build("#{take.title}. #{take.description}")
    legs = legs_from_take(take, scaffold)
    signal = signal_from_scaffold(scaffold, take)

    raw = %{
      slug: "take-#{take.id}",
      take_id: take.id,
      title: take.title,
      summary: take.description || "Chainagent thesis adapted into a live strategy desk.",
      detail:
        "Linked directly to Take #{take.id} (#{take.category}). Watch the catalyst probability and inspect candle-by-candle Lake evidence across every leg.",
      budget_usd: 10_000,
      signal: signal,
      trigger: %{
        threshold_pct: 55,
        hold_label: "10m",
        fast_pct: 85,
        summary: "Odds over 55% for 10m, or 1m over 85%",
        frequency: "Fires once"
      },
      legs: legs
    }

    hydrate_thesis(raw)
  end

  @doc "Applies inline edits (title, budget, trigger threshold) and recomputes risk totals."
  @spec apply_edit(map(), map()) :: map()
  def apply_edit(thesis, params) do
    title = clean_title(params["title"], thesis.title)
    budget = parse_int_clamped(params["budget_usd"], thesis.budget_usd, 1_000, 1_000_000)
    threshold = parse_int_clamped(params["threshold_pct"], thesis.trigger.threshold_pct, 5, 95)

    scale = if thesis.budget_usd > 0, do: budget / thesis.budget_usd, else: 1.0

    legs =
      Enum.map(thesis.legs, fn leg ->
        margin = max(round(leg.margin_usd * scale / 100) * 100, 100)
        notional = margin * leg.leverage
        %{leg | margin_usd: margin, notional_usd: notional}
      end)

    trigger = %{
      thesis.trigger
      | threshold_pct: threshold,
        summary:
          "Odds over #{threshold}% for #{thesis.trigger.hold_label}, or 1m over #{thesis.trigger.fast_pct}%"
    }

    %{thesis | title: title, budget_usd: budget, trigger: trigger, legs: legs}
    |> recompute_risk()
  end

  @doc """
  Loads OHLC candles, live/baseline quote metadata, technical indicators, notable
  news candles, and sample paper trade fills for one `symbol` at `timeframe`
  (`"1H"`, `"1D"`, or `"1W"`).
  """
  @spec asset_bundle(String.t(), String.t()) :: map()
  def asset_bundle(symbol, timeframe \\ "1D") do
    up = normalize_asset(symbol)
    base = baseline_for(up)
    live_q = LiveQuotes.hyperliquid_quote(base.hl_symbol)
    quote_meta = merge_quote(up, base, live_q)

    daily = resolve_candles(up, base.hl_symbol, "1D", quote_meta.price, base.vol)
    weekly = resolve_candles(up, base.hl_symbol, "1W", quote_meta.price, base.vol)

    candles =
      if timeframe == "1D",
        do: daily,
        else: resolve_candles(up, base.hl_symbol, timeframe, quote_meta.price, base.vol)

    indicators = ChartIndicators.compute(up, daily, weekly, quote_meta)
    notable = ChartAttribution.notable_moves(up, candles)
    fills = sample_fills(up, candles)

    %{
      symbol: up,
      name: base.name,
      hl_symbol: base.hl_symbol,
      accent: base.accent,
      timeframe: timeframe,
      price: quote_meta.price,
      change_24h_pct: quote_meta.change_24h_pct,
      change_7d_pct: indicators.change_7d_pct,
      funding_rate: quote_meta.funding_rate,
      funding_label: indicators.funding_label,
      open_interest_usd: quote_meta.open_interest_usd,
      volume_24h_usd: quote_meta.volume_24h_usd,
      candles: candles,
      mini_candles: Enum.take(daily, -48),
      indicators: indicators,
      notable_moves: notable,
      news_indices: Enum.map(notable, & &1.index),
      fills: fills
    }
  end

  @doc "Builds compact overview cards for all assets in `thesis`."
  @spec overview_cards(map()) :: [map()]
  def overview_cards(thesis) do
    thesis.legs
    |> Enum.map(& &1.symbol)
    |> Enum.uniq()
    |> Enum.map(&asset_bundle(&1, "1D"))
  end

  @doc """
  Evaluates whether `odds_pct` satisfies `thesis.trigger.threshold_pct`.
  """
  @spec trigger_met?(map(), number()) :: boolean()
  def trigger_met?(thesis, odds_pct) when is_number(odds_pct),
    do: odds_pct >= thesis.trigger.threshold_pct

  def trigger_met?(_, _), do: false

  @doc """
  Opens a simulated paper position across every leg of `thesis` at the current
  mark prices in `assets_by_sym`, computing quantity, stop price, and take-profit
  price per leg.
  """
  @spec open_paper_position(map(), map(), keyword()) :: map()
  def open_paper_position(thesis, assets_by_sym, opts \\ []) do
    now = Keyword.get(opts, :now, DateTime.utc_now())
    trigger_odds = Keyword.get(opts, :trigger_odds_pct, thesis.trigger.threshold_pct * 1.0)

    legs =
      Enum.map(thesis.legs, fn leg ->
        entry = current_leg_price(leg.symbol, assets_by_sym)
        qty = if entry > 0.0, do: Float.round(leg.notional_usd / entry, 5), else: 0.0

        {stop_px, tp_px} =
          bracket_prices(leg.side, entry, leg.leverage, leg.stop_loss_pct, leg.take_profit_pct)

        %{
          symbol: leg.symbol,
          side: leg.side,
          notional_usd: leg.notional_usd,
          margin_usd: leg.margin_usd,
          leverage: leg.leverage,
          entry_price: entry,
          mark_price: entry,
          qty: qty,
          stop_price: stop_px,
          take_profit_price: tp_px,
          unrealized_pnl_usd: 0.0,
          roe_pct: 0.0,
          status: :open
        }
      end)

    margin_used = Enum.reduce(legs, 0, &(&1.margin_usd + &2))
    notional_total = Enum.reduce(legs, 0, &(&1.notional_usd + &2))

    %{
      status: :open,
      opened_at: now,
      trigger_odds_pct: Float.round(trigger_odds * 1.0, 1),
      margin_used_usd: margin_used,
      notional_usd: notional_total,
      unrealized_pnl_usd: 0.0,
      roe_pct: 0.0,
      legs: legs
    }
  end

  @doc """
  Re-marks an open paper position either against fresh mark prices in
  `assets_by_sym` (`shock: nil`) or against a directional thesis scenario
  (`shock: :favor | :against`) while enforcing per-leg stop-loss and take-profit
  brackets.
  """
  @spec mark_paper_position(map(), map(), keyword()) :: map()
  def mark_paper_position(position, assets_by_sym, opts \\ [])

  def mark_paper_position(%{status: :open} = position, assets_by_sym, opts) do
    shock = Keyword.get(opts, :shock)

    legs =
      Enum.map(position.legs, fn leg ->
        mark_single_leg(leg, assets_by_sym, shock)
      end)

    total_pnl =
      legs
      |> Enum.reduce(0.0, &(&1.unrealized_pnl_usd + &2))
      |> Float.round(2)

    roe =
      if position.margin_used_usd > 0 do
        Float.round(total_pnl / position.margin_used_usd * 100.0, 1)
      else
        0.0
      end

    all_closed? = Enum.all?(legs, &(&1.status != :open))

    %{
      position
      | legs: legs,
        unrealized_pnl_usd: total_pnl,
        roe_pct: roe,
        status: if(all_closed?, do: :closed, else: :open)
    }
  end

  def mark_paper_position(position, _assets_by_sym, _opts), do: position

  @doc "Closes an open paper position and returns `{closed_position, realized_pnl_usd}`."
  @spec close_paper_position(map()) :: {map(), float()}
  def close_paper_position(%{status: :open} = position) do
    realized = Float.round(position.unrealized_pnl_usd * 1.0, 2)
    closed_legs = Enum.map(position.legs, &close_open_leg/1)
    {%{position | status: :closed, legs: closed_legs}, realized}
  end

  def close_paper_position(position), do: {position, 0.0}

  @doc "Builds a candlestick chart trade-fill marker for an active paper leg, if present."
  @spec paper_fill_for_asset(map() | nil, String.t(), [map()]) :: map() | nil
  def paper_fill_for_asset(nil, _symbol, _candles), do: nil
  def paper_fill_for_asset(_pos, _symbol, []), do: nil

  def paper_fill_for_asset(%{legs: legs}, symbol, candles) do
    up = String.upcase(symbol)

    case Enum.find(legs, &(&1.symbol == up)) do
      nil ->
        nil

      leg ->
        last_idx = max(length(candles) - 1, 0)
        last = Enum.at(candles, last_idx)
        verb = if leg.side == :long, do: "Paper long", else: "Paper short"
        side = if leg.side == :long, do: :buy, else: :sell

        %{
          index: last_idx,
          side: side,
          date: last.date,
          price: leg.entry_price,
          label: "#{verb} #{leg.qty} #{leg.symbol} at #{format_price(leg.entry_price)}"
        }
    end
  end

  @doc "Formats a USD price cleanly according to asset magnitude."
  @spec format_price(number()) :: String.t()
  def format_price(price) when is_number(price) do
    abs_p = abs(price * 1.0)

    cond do
      abs_p >= 1_000.0 -> "$" <> format_commas(round(abs_p))
      abs_p >= 100.0 -> "$" <> :erlang.float_to_binary(abs_p, decimals: 1)
      abs_p >= 1.0 -> "$" <> :erlang.float_to_binary(abs_p, decimals: 2)
      true -> "$" <> :erlang.float_to_binary(abs_p, decimals: 4)
    end
  end

  def format_price(_), do: "$0"

  @doc "Formats compact large dollar figures (`$2.1B`, `$213.8M`, `$4.7M`, `$10,000`)."
  @spec format_compact_usd(number()) :: String.t()
  def format_compact_usd(val) when is_number(val) do
    abs_v = abs(val * 1.0)

    cond do
      abs_v >= 1_000_000_000.0 ->
        "$#{:erlang.float_to_binary(abs_v / 1_000_000_000.0, decimals: 1)}B"

      abs_v >= 1_000_000.0 ->
        "$#{:erlang.float_to_binary(abs_v / 1_000_000.0, decimals: 1)}M"

      abs_v >= 1_000.0 ->
        "$" <> format_commas(round(abs_v))

      true ->
        "$#{round(abs_v)}"
    end
  end

  def format_compact_usd(_), do: "$0"

  @doc "Formats signed USD P&L (`+$2,852` / `-$1,966`)."
  @spec format_signed_usd(number()) :: String.t()
  def format_signed_usd(val) when is_number(val) do
    rounded = round(val)
    if rounded >= 0, do: "+$" <> format_commas(rounded), else: "-$" <> format_commas(abs(rounded))
  end

  def format_signed_usd(_), do: "$0"

  @doc "Formats signed percentages (`+20.0%`, `-1.1%`)."
  @spec format_signed_pct(number()) :: String.t()
  def format_signed_pct(val) when is_number(val) do
    sign = if val > 0.0, do: "+", else: ""
    "#{sign}#{:erlang.float_to_binary(val * 1.0, decimals: 1)}%"
  end

  def format_signed_pct(_), do: "0.0%"

  defp hydrate_thesis(raw) do
    signal = enrich_signal_live(raw.signal)
    %{raw | signal: signal} |> recompute_risk()
  end

  defp recompute_risk(thesis) do
    budget = max(thesis.budget_usd, 1)

    legs =
      Enum.map(thesis.legs, fn leg ->
        alloc_pct = Float.round(leg.margin_usd / budget * 100.0, 0) |> round()
        max_win = leg.margin_usd * (leg.take_profit_pct / 100.0)
        max_loss = leg.margin_usd * (leg.stop_loss_pct / 100.0)

        leg
        |> Map.put(:alloc_pct, alloc_pct)
        |> Map.put(:max_win_usd, round(max_win))
        |> Map.put(:max_loss_usd, round(max_loss))
      end)

    allocated = Enum.reduce(legs, 0, &(&1.margin_usd + &2))
    spare = max(budget - allocated, 0)
    total_win = Enum.reduce(legs, 0, &(&1.max_win_usd + &2))
    total_loss = Enum.reduce(legs, 0, &(&1.max_loss_usd + &2))

    thesis
    |> Map.put(:legs, legs)
    |> Map.put(:allocated_usd, allocated)
    |> Map.put(:spare_usd, spare)
    |> Map.put(:allocated_pct, min(100, round(allocated / budget * 100)))
    |> Map.put(:max_win_usd, total_win)
    |> Map.put(:max_loss_usd, -total_loss)
  end

  defp enrich_signal_live(signal) do
    terms = Map.get(signal, :query_terms, [])
    base = refresh_signal_deadline(signal)

    case match_live_signal(terms) do
      nil ->
        base

      pm ->
        odds =
          case pm.price do
            %Decimal{} = d -> d |> Decimal.to_float() |> Float.round(1)
            n when is_number(n) -> Float.round(n * 1.0, 1)
            _ -> base.odds_pct
          end

        ends_label =
          case Map.get(pm, :ends_at) do
            %DateTime{} = dt -> "Ends #{Calendar.strftime(dt, "%b %-d")}"
            _ -> base.ends_label
          end

        Map.merge(base, %{
          odds_pct: odds,
          status: if(Polymarket.ended?(pm), do: "Closed", else: "Open"),
          ends_label: ends_label,
          volume_label: "#{format_compact_usd(pm.volume_24h_usd)} vol 24h",
          url: pm.url
        })
    end
  end

  defp refresh_signal_deadline(%{closes_on: %Date{} = day} = signal) do
    today = Date.utc_today()

    if Date.before?(day, today) do
      %{
        signal
        | status: "Closed",
          ends_label: "Ended #{Calendar.strftime(day, "%b %-d, %Y")}"
      }
    else
      signal
    end
  end

  defp refresh_signal_deadline(signal), do: signal

  defp match_live_signal([]), do: nil

  defp match_live_signal(terms) do
    LiveQuotes.polymarket_movers()
    |> Enum.reject(&Polymarket.ended?/1)
    |> Enum.find(fn m ->
      q = String.downcase(Map.get(m, :name) || Map.get(m, :question) || "")
      Enum.count(terms, &String.contains?(q, &1)) >= 2
    end)
  rescue
    _ -> nil
  end

  defp legs_from_take(take, scaffold) do
    strategy_syms =
      take.strategies
      |> Enum.flat_map(& &1.universe)
      |> Enum.map(&normalize_asset/1)
      |> Enum.uniq()

    scaffold_legs =
      (Map.get(scaffold, :tokens_up, []) |> Enum.map(&{&1, :long})) ++
        (Map.get(scaffold, :tokens_down, []) |> Enum.map(&{&1, :short}))

    chosen =
      scaffold_legs
      |> Enum.map(fn {tok, side} -> {normalize_asset(tok.symbol), side, tok.why} end)
      |> Enum.filter(fn {sym, _, _} -> Map.has_key?(@asset_baselines, sym) end)
      |> Enum.uniq_by(fn {sym, _, _} -> sym end)
      |> Enum.take(4)

    pairs =
      cond do
        chosen != [] ->
          chosen

        strategy_syms != [] ->
          strategy_syms
          |> Enum.take(4)
          |> Enum.map(&{&1, :long, "Derived from the Take's configured strategy universe."})

        true ->
          [
            {"BTC", :long, "Primary market benchmark for this Take."},
            {"ETH", :long, "Secondary crypto liquidity expression."},
            {"SOL", :long, "High-beta layer-1 tracking leg."}
          ]
      end

    per_margin = div(8_000, max(length(pairs), 1))

    Enum.map(pairs, fn {sym, side, rationale} ->
      %{
        symbol: sym,
        side: side,
        notional_usd: per_margin * 2,
        margin_usd: per_margin,
        leverage: 2,
        margin_mode: "isolated",
        stop_loss_pct: 15.0,
        take_profit_pct: 30.0,
        rationale: rationale
      }
    end)
  end

  defp signal_from_scaffold(scaffold, take) do
    {status, ends_label} = take_signal_lifecycle(take)

    case Map.get(scaffold, :predictions, []) do
      [first | _] ->
        %{
          title: first.question,
          venue: "Polymarket",
          odds_pct: 38.0,
          status: status,
          ends_label: ends_label,
          volume_label: "Linked catalyst",
          query_terms:
            (Map.get(first, :query) || Map.get(first, :question) || "")
            |> String.downcase()
            |> String.split(~r/[^a-z0-9]+/u, trim: true)
            |> Enum.filter(&(String.length(&1) >= 4))
            |> Enum.take(6)
        }

      _ ->
        %{
          title: take.title,
          venue: "Polymarket",
          odds_pct: 42.0,
          status: status,
          ends_label: ends_label,
          volume_label: "Linked catalyst",
          query_terms: []
        }
    end
  end

  defp take_signal_lifecycle(%{forecast_outcome: :confirmed}),
    do: {"Confirmed", "Resolved · Confirmed"}

  defp take_signal_lifecycle(%{forecast_outcome: :falsified}),
    do: {"Falsified", "Resolved · Falsified"}

  defp take_signal_lifecycle(%{forecast_date: %Date{} = d}) do
    if Date.before?(d, Date.utc_today()),
      do: {"Past target", "Ended #{d}"},
      else: {"Open", "Ends #{d}"}
  end

  defp take_signal_lifecycle(_), do: {"Open", "Open market"}

  defp merge_quote(_symbol, base, nil) do
    %{
      price: base.price,
      change_24h_pct: base.change_24h,
      funding_rate: base.funding_rate,
      open_interest_usd: base.open_interest_usd,
      volume_24h_usd: base.volume_24h_usd
    }
  end

  defp merge_quote(_symbol, _base, live_q) do
    mark = Decimal.to_float(live_q.mark_px)

    %{
      price: Float.round(mark, 4),
      change_24h_pct: live_q.change_24h_pct,
      funding_rate: live_q.funding_rate,
      open_interest_usd: live_q.open_interest * mark,
      volume_24h_usd: live_q.volume_24h_usd
    }
  end

  defp resolve_candles(symbol, hl_symbol, timeframe, anchor_price, vol) do
    list = LiveQuotes.hyperliquid_ohlc(hl_symbol, timeframe)

    if is_list(list) and Enum.count_until(list, 20) == 20 do
      list
    else
      synthetic_ohlc(symbol, timeframe, anchor_price, vol)
    end
  end

  # Deterministic, regime-shaped OHLC series anchored to `anchor_price` so offline
  # dev, tests, and Playwright walks always display authentic market structure with
  # crisp trends, mid-August breakouts, and early-December drawdowns.
  defp synthetic_ohlc(symbol, timeframe, anchor_price, vol) do
    {count, step_seconds, scale_vol} =
      case timeframe do
        "1H" -> {96, 3_600, vol * 0.28}
        "1W" -> {96, 7 * 86_400, vol * 2.25}
        _ -> {168, 86_400, vol}
      end

    now = DateTime.utc_now() |> DateTime.truncate(:second)
    seed = :erlang.phash2({String.upcase(symbol), timeframe}, 9_973)
    raw_closes = build_regime_path(symbol, count, seed, scale_vol)
    last_raw = List.last(raw_closes) || 1.0
    factor = if last_raw > 0.0, do: anchor_price / last_raw, else: anchor_price

    raw_closes
    |> Enum.with_index()
    |> Enum.reduce({[], nil}, fn {raw_c, idx}, {acc, prev_close} ->
      close = Float.round(raw_c * factor, price_decimals(anchor_price))
      open = prev_close || Float.round(close * (1.0 - 0.004), price_decimals(anchor_price))
      wick_up = abs(:math.sin((idx + seed) * 1.73)) * scale_vol * 0.65
      wick_dn = abs(:math.cos((idx + seed) * 1.37)) * scale_vol * 0.65
      high = Float.round(max(open, close) * (1.0 + wick_up), price_decimals(anchor_price))
      low = Float.round(min(open, close) * max(1.0 - wick_dn, 0.2), price_decimals(anchor_price))
      ts = DateTime.to_unix(now) - (count - 1 - idx) * step_seconds
      {:ok, dt} = DateTime.from_unix(ts)

      candle = %{
        ts: ts,
        date: Date.to_iso8601(DateTime.to_date(dt)),
        open: open,
        high: high,
        low: low,
        close: close,
        volume: Float.round(1_000.0 * (1.0 + abs(:math.sin(idx * 0.9)) * 4.0), 2)
      }

      {[candle | acc], close}
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  defp build_regime_path(symbol, count, seed, vol) do
    up = String.upcase(symbol)

    0..(count - 1)
    |> Enum.reduce({[], 1.0}, fn idx, {acc, price} ->
      t = idx / max(count - 1, 1)
      drift = regime_drift(up, t)

      noise =
        (:math.sin((idx + seed) * 0.83) * 0.45 +
           :math.cos((idx + seed) * 1.91) * 0.35 +
           :math.sin((idx * 3 + seed) * 0.51) * 0.2) * vol * 1.15

      next = max(price * (1.0 + drift + noise), 0.25)
      {[next | acc], next}
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  defp regime_drift("GOLD", t) do
    cond do
      t < 0.30 -> 0.0014
      t < 0.65 -> 0.0009
      t < 0.85 -> -0.0008
      true -> 0.0004
    end
  end

  defp regime_drift("ETH", t) do
    cond do
      t < 0.26 -> 0.0012
      t < 0.35 -> 0.015
      t < 0.52 -> -0.003
      t < 0.78 -> 0.004
      t < 0.88 -> -0.017
      true -> 0.0025
    end
  end

  defp regime_drift("SOL", t) do
    cond do
      t < 0.22 -> -0.0015
      t < 0.36 -> 0.019
      t < 0.58 -> -0.0025
      t < 0.79 -> 0.0065
      t < 0.89 -> -0.022
      true -> 0.0035
    end
  end

  defp regime_drift(_crypto, t) do
    cond do
      t < 0.28 -> 0.0008
      t < 0.36 -> 0.018
      t < 0.54 -> -0.0015
      t < 0.79 -> 0.0032
      t < 0.88 -> -0.021
      true -> 0.0015
    end
  end

  defp sample_fills(symbol, candles) do
    if Enum.count_until(candles, 20) < 20 do
      []
    else
      do_sample_fills(symbol, candles)
    end
  end

  defp do_sample_fills(symbol, candles) do
    len = length(candles)
    indices = [round(len * 0.14), round(len * 0.31), round(len * 0.62), round(len * 0.88)]

    indices
    |> Enum.with_index()
    |> Enum.map(fn {idx, pos} ->
      clamped = idx |> max(1) |> min(len - 2)
      c = Enum.at(candles, clamped)
      side = if rem(pos, 2) == 0, do: :buy, else: :sell
      qty = if c.close > 0.0, do: Float.round(2_500.0 / c.close, 5), else: 1.0
      verb = if side == :buy, do: "Bought", else: "Sold"

      %{
        index: clamped,
        side: side,
        date: c.date,
        price: c.close,
        label: "#{verb} #{qty} #{symbol} at #{format_price(c.close)}"
      }
    end)
  end

  defp baseline_for(sym) do
    Map.get(@asset_baselines, sym, %{
      name: sym,
      hl_symbol: sym,
      price: 100.0,
      change_24h: 0.4,
      funding_rate: 0.00001,
      open_interest_usd: 42_000_000.0,
      volume_24h_usd: 18_500_000.0,
      vol: 0.03,
      accent: :btc
    })
  end

  defp normalize_asset(raw) when is_binary(raw) do
    raw
    |> String.trim()
    |> String.upcase()
    |> String.replace(~r/-USD$/, "")
    |> String.replace(~r/^\$/, "")
    |> case do
      "PAXG" -> "GOLD"
      "XAU" -> "GOLD"
      other -> other
    end
  end

  defp normalize_asset(_), do: "BTC"

  defp price_decimals(p) when p >= 500.0, do: 2
  defp price_decimals(p) when p >= 10.0, do: 2
  defp price_decimals(_), do: 4

  defp clean_title(raw, fallback) when is_binary(raw) do
    trimmed = raw |> String.trim() |> String.slice(0, 120)
    if trimmed == "", do: fallback, else: trimmed
  end

  defp clean_title(_, fallback), do: fallback

  defp parse_int_clamped(raw, fallback, min_v, max_v) when is_binary(raw) do
    case Integer.parse(String.trim(raw)) do
      {n, _} -> n |> max(min_v) |> min(max_v)
      :error -> fallback
    end
  end

  defp parse_int_clamped(raw, _fallback, min_v, max_v) when is_integer(raw),
    do: raw |> max(min_v) |> min(max_v)

  defp parse_int_clamped(_, fallback, _, _), do: fallback

  defp format_commas(int) when is_integer(int) do
    int
    |> Integer.to_string()
    |> String.graphemes()
    |> Enum.reverse()
    |> Enum.chunk_every(3)
    |> Enum.map_join(",", &Enum.join/1)
    |> String.reverse()
  end

  defp current_leg_price(symbol, assets_by_sym) do
    case Map.get(assets_by_sym, symbol) do
      %{price: px} when is_number(px) and px > 0.0 -> px * 1.0
      _ -> baseline_for(symbol).price
    end
  end

  defp bracket_prices(:long, entry, leverage, sl_pct, tp_pct) do
    lev = max(leverage * 1.0, 1.0)
    sl_px = Float.round(entry * max(1.0 - sl_pct / (100.0 * lev), 0.05), price_decimals(entry))
    tp_px = Float.round(entry * (1.0 + tp_pct / (100.0 * lev)), price_decimals(entry))
    {sl_px, tp_px}
  end

  defp bracket_prices(:short, entry, leverage, sl_pct, tp_pct) do
    lev = max(leverage * 1.0, 1.0)
    sl_px = Float.round(entry * (1.0 + sl_pct / (100.0 * lev)), price_decimals(entry))
    tp_px = Float.round(entry * max(1.0 - tp_pct / (100.0 * lev), 0.05), price_decimals(entry))
    {sl_px, tp_px}
  end

  defp mark_single_leg(%{status: status} = leg, _assets_by_sym, _shock) when status != :open,
    do: leg

  defp mark_single_leg(leg, assets_by_sym, shock) do
    raw_mark = next_mark_price(leg, assets_by_sym, shock)
    {status, effective_mark} = apply_bracket(leg, raw_mark)
    pnl = leg_pnl(leg.side, leg.entry_price, effective_mark, leg.qty)

    roe =
      if leg.margin_usd > 0 do
        Float.round(pnl / leg.margin_usd * 100.0, 1)
      else
        0.0
      end

    %{
      leg
      | mark_price: effective_mark,
        unrealized_pnl_usd: pnl,
        roe_pct: roe,
        status: status
    }
  end

  defp next_mark_price(leg, _assets_by_sym, shock) when shock in [:favor, :against] do
    beta = leg_beta(leg.symbol)
    dir = shock_direction(leg.side, shock)
    step = 1.0 + dir * 0.03 * beta
    Float.round(max(leg.mark_price * step, 0.01), price_decimals(leg.entry_price))
  end

  defp next_mark_price(leg, assets_by_sym, _nil) do
    current_leg_price(leg.symbol, assets_by_sym)
  end

  defp leg_beta("GOLD"), do: 0.65
  defp leg_beta("BTC"), do: 1.0
  defp leg_beta("ETH"), do: 1.15
  defp leg_beta("SOL"), do: 1.35
  defp leg_beta(_), do: 1.0

  defp shock_direction(:long, :favor), do: 1.0
  defp shock_direction(:short, :favor), do: -1.0
  defp shock_direction(:long, :against), do: -1.0
  defp shock_direction(:short, :against), do: 1.0

  defp apply_bracket(%{side: :long, stop_price: sl, take_profit_price: tp}, mark) do
    cond do
      mark <= sl -> {:sl_hit, sl}
      mark >= tp -> {:tp_hit, tp}
      true -> {:open, mark}
    end
  end

  defp apply_bracket(%{side: :short, stop_price: sl, take_profit_price: tp}, mark) do
    cond do
      mark >= sl -> {:sl_hit, sl}
      mark <= tp -> {:tp_hit, tp}
      true -> {:open, mark}
    end
  end

  defp leg_pnl(:long, entry, mark, qty), do: Float.round((mark - entry) * qty, 2)
  defp leg_pnl(:short, entry, mark, qty), do: Float.round((entry - mark) * qty, 2)

  defp close_open_leg(%{status: :open} = leg), do: %{leg | status: :closed}
  defp close_open_leg(leg), do: leg
end
