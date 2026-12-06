defmodule Chainagent.Autotake.Engine do
  @moduledoc """
  Deterministic, no-lookahead paper-trading simulation engine for Autotake V2.
  Supports P0 (`buy_and_hold`, `dca`, `periodic_rebalance`) and P1 (`momentum`,
  `volatility_target`, `threshold_rebalance`, `event_driven`) strategies with
  fees, slippage, optional risk overlays, and immutable decision receipts.
  """

  alias Chainagent.Autotake.DSL

  @min_trade_usd 25.0

  @type sim_receipt :: %{
          sequence: pos_integer(),
          executed_at: DateTime.t(),
          action: :buy | :sell,
          asset: String.t(),
          quantity: Decimal.t(),
          price: Decimal.t(),
          fee: Decimal.t(),
          slippage_bps: Decimal.t(),
          price_timestamp: DateTime.t(),
          data_source: String.t(),
          content_hash: String.t(),
          agent_signature: String.t()
        }

  @type sim_result :: %{
          execution_id: String.t(),
          starting_cash_usd: Decimal.t(),
          cash_usd: Decimal.t(),
          equity_usd: Decimal.t(),
          holdings: map(),
          valuations: [map()],
          total_return_pct: Decimal.t(),
          max_drawdown_pct: Decimal.t(),
          benchmark_return_pct: Decimal.t(),
          receipts: [sim_receipt()]
        }

  @doc """
  Runs a deterministic backtest/simulation over `series_by_asset` and returns
  final portfolio state, daily valuation series, and signed immutable receipts.
  """
  @spec simulate(DSL.parsed(), %{String.t() => [map()]}, keyword()) :: sim_result()
  def simulate(dsl, series_by_asset, opts \\ []) do
    starting_cash = Keyword.get(opts, :starting_cash_usd, 100_000.0) * 1.0
    strategy_id = Keyword.get(opts, :strategy_id, "preview")
    signer_identity = Keyword.get(opts, :signer_identity, "chainagent-paper")
    fee_rate = Decimal.to_float(dsl.fees)
    slippage_rate = Decimal.to_float(dsl.slippage)
    slippage_bps = Decimal.round(Decimal.mult(dsl.slippage, Decimal.new("10000")), 2)

    timeline = aligned_timeline(dsl.universe, series_by_asset)
    execution_id = compute_execution_id(strategy_id, dsl, timeline)

    initial_state = %{
      cash: starting_cash,
      holdings: %{},
      peak_equity: starting_cash,
      max_drawdown_pct: 0.0,
      stopped_out?: false,
      valuations: [],
      receipts: [],
      seq: 0
    }

    exec_cfg = %{
      fee_rate: fee_rate,
      slippage_rate: slippage_rate,
      slippage_bps: slippage_bps,
      signer: signer_identity
    }

    opening_prices = List.first(timeline)
    window_size = required_history_window(dsl)

    {final, _recent_rev, last_step} =
      timeline
      |> Enum.with_index()
      |> Enum.reduce({initial_state, [], opening_prices}, fn {step, idx},
                                                             {state, recent_rev, _} ->
        recent_rev = push_window(recent_rev, step, window_size)
        target_weights = compute_target_weights(dsl, state, step, idx, recent_rev)
        state = apply_target_weights(state, step, target_weights, dsl, exec_cfg)
        benchmark = benchmark_return(dsl.universe, opening_prices, step)

        {record_valuation(state, step, starting_cash, dsl.risk_limits, benchmark), recent_rev,
         step}
      end)

    benchmark_return_pct = benchmark_return(dsl.universe, opening_prices, last_step)
    final_equity = portfolio_equity(final.cash, final.holdings, last_step)

    total_return_pct =
      if starting_cash > 0, do: (final_equity - starting_cash) / starting_cash * 100.0, else: 0.0

    %{
      execution_id: execution_id,
      starting_cash_usd: to_dec(starting_cash, 2),
      cash_usd: to_dec(final.cash, 2),
      equity_usd: to_dec(final_equity, 2),
      holdings: format_holdings(final.holdings),
      valuations: Enum.reverse(final.valuations),
      total_return_pct: to_dec(total_return_pct, 2),
      max_drawdown_pct: to_dec(final.max_drawdown_pct, 2),
      benchmark_return_pct: to_dec(benchmark_return_pct, 2),
      receipts: Enum.reverse(final.receipts)
    }
  end

  @doc "Walk-forward evaluation splitting the price series into rolling windows."
  @spec walk_forward(DSL.parsed(), %{String.t() => [map()]}, keyword()) :: [map()]
  def walk_forward(dsl, series_by_asset, opts \\ []) do
    windows = Keyword.get(opts, :windows, 3)
    timeline = aligned_timeline(dsl.universe, series_by_asset)
    total = length(timeline)

    if total < windows * 5 do
      [single_window_summary(dsl, series_by_asset, 1, opts)]
    else
      chunk_size = div(total, windows)

      Enum.map(
        0..(windows - 1),
        &run_walk_forward_window(dsl, series_by_asset, &1, chunk_size, opts)
      )
    end
  end

  defp run_walk_forward_window(dsl, series_by_asset, idx, chunk_size, opts) do
    slice_series =
      Map.new(series_by_asset, fn {asset, bars} ->
        {asset, Enum.slice(bars, idx * chunk_size, chunk_size)}
      end)

    single_window_summary(dsl, slice_series, idx + 1, opts)
  end

  defp single_window_summary(dsl, slice_series, window_idx, opts) do
    res = simulate(dsl, slice_series, opts)

    %{
      window: window_idx,
      total_return_pct: Decimal.to_float(res.total_return_pct),
      benchmark_return_pct: Decimal.to_float(res.benchmark_return_pct),
      max_drawdown_pct: Decimal.to_float(res.max_drawdown_pct),
      trades: length(res.receipts)
    }
  end

  defp aligned_timeline([], _series_by_asset), do: []

  defp aligned_timeline(universe, series_by_asset) do
    universe
    |> Enum.map(&Map.get(series_by_asset, &1, []))
    |> Enum.zip_with(fn bars_at_step ->
      [first_bar | _] = bars_at_step

      prices =
        universe
        |> Enum.zip(bars_at_step)
        |> Map.new(fn {asset, bar} ->
          {asset, %{close: bar.close, timestamp: bar.timestamp, source: bar.source}}
        end)

      %{date: first_bar.date, timestamp: first_bar.timestamp, prices: prices}
    end)
  end

  defp required_history_window(%{strategy_type: :momentum, params: p}),
    do: max(3, trunc(num(p["lookback_days"], 14))) + 1

  defp required_history_window(%{strategy_type: :volatility_target, params: p}),
    do: max(5, trunc(num(p["lookback_days"], 14))) + 1

  defp required_history_window(%{strategy_type: :event_driven}), do: 2
  defp required_history_window(_dsl), do: 0

  defp push_window(_recent_rev, _step, 0), do: []
  defp push_window(recent_rev, step, limit), do: Enum.take([step | recent_rev], limit)

  defp compute_target_weights(_dsl, %{stopped_out?: true}, _step, _idx, _history), do: %{}

  defp compute_target_weights(
         %{strategy_type: :buy_and_hold, universe: u, params: p},
         _state,
         _step,
         0,
         _hist
       ),
       do: normalized_weights(u, p["target_weights"])

  defp compute_target_weights(%{strategy_type: :buy_and_hold}, _state, _step, _idx, _hist),
    do: :hold

  defp compute_target_weights(
         %{strategy_type: :dca, universe: u, rebalance: r, params: p},
         state,
         step,
         idx,
         _hist
       ) do
    cadence_step = cadence_days(r["cadence"] || "weekly")

    if rem(idx, cadence_step) == 0 do
      dca_weights(u, p, state, step)
    else
      :hold
    end
  end

  defp compute_target_weights(
         %{strategy_type: :periodic_rebalance, universe: u, rebalance: r, params: p},
         _state,
         _step,
         idx,
         _hist
       ) do
    if rem(idx, cadence_days(r["cadence"] || "weekly")) == 0 do
      normalized_weights(u, p["target_weights"])
    else
      :hold
    end
  end

  defp compute_target_weights(
         %{strategy_type: :threshold_rebalance, universe: u, rebalance: r, params: p},
         state,
         step,
         idx,
         _hist
       ) do
    targets = normalized_weights(u, p["target_weights"])

    if idx == 0 do
      targets
    else
      threshold = num(r["threshold"] || p["threshold"], 0.1)
      equity = portfolio_equity(state.cash, state.holdings, step)
      current = current_asset_weights(state.holdings, step, equity)

      drifted? =
        Enum.any?(u, fn asset ->
          abs(Map.get(current, asset, 0.0) - Map.get(targets, asset, 0.0)) >= threshold
        end)

      if drifted?, do: targets, else: :hold
    end
  end

  defp compute_target_weights(
         %{strategy_type: :momentum, universe: u, params: p},
         state,
         _step,
         idx,
         history
       ) do
    lookback = max(3, trunc(num(p["lookback_days"], 14)))
    entry_z = num(p["entry_z"], 0.5)
    exit_z = num(p["exit_z"], -0.25)

    if idx < lookback do
      :hold
    else
      momentum_weights(u, state, history, lookback, entry_z, exit_z)
    end
  end

  defp compute_target_weights(
         %{strategy_type: :volatility_target, universe: u, params: p, rebalance: r},
         _state,
         _step,
         idx,
         history
       ) do
    lookback = max(5, trunc(num(p["lookback_days"], 14)))
    target_vol = num(p["target_vol"], 0.35)
    cadence = cadence_days(r["cadence"] || "weekly")

    if idx < lookback or rem(idx, cadence) != 0 do
      :hold
    else
      vol_target_weights(u, p, history, lookback, target_vol)
    end
  end

  defp compute_target_weights(
         %{strategy_type: :event_driven, universe: u, params: p},
         _state,
         _step,
         idx,
         history
       ) do
    impulse_pct = num(p["impulse_pct"], 2.0)

    if idx < 2 do
      :hold
    else
      event_driven_weights(u, history, impulse_pct)
    end
  end

  defp dca_weights(universe, params, state, step) do
    equity = portfolio_equity(state.cash, state.holdings, step)
    amount = num(params["dca_amount_usd"], equity * 0.1)
    spend = min(state.cash * 0.995, max(0.0, amount))

    if spend < @min_trade_usd or equity <= 0 do
      :hold
    else
      base_weights = normalized_weights(universe, params["target_weights"])
      current_weights = current_asset_weights(state.holdings, step, equity)
      add_fraction = spend / equity

      Map.new(universe, fn asset ->
        cur = Map.get(current_weights, asset, 0.0)
        add = Map.get(base_weights, asset, 0.0) * add_fraction
        {asset, min(1.0, cur + add)}
      end)
    end
  end

  defp momentum_weights(universe, state, history, lookback, entry_z, exit_z) do
    active_assets =
      Enum.filter(universe, &momentum_active?(&1, state, history, lookback, entry_z, exit_z))

    if active_assets == [] do
      %{}
    else
      w = 1.0 / length(active_assets)
      Map.new(active_assets, &{&1, w})
    end
  end

  defp momentum_active?(asset, state, history, lookback, entry_z, exit_z) do
    closes = recent_closes(history, asset, lookback + 1)
    prior = Enum.slice(closes, 0, lookback)
    current = List.last(closes)
    z = z_score(current, prior)
    held? = Map.get(state.holdings, asset, %{qty: 0.0}).qty > 1.0e-8
    z >= entry_z or (held? and z > exit_z)
  end

  defp vol_target_weights(universe, params, history, lookback, target_vol) do
    base = normalized_weights(universe, params["target_weights"])

    Map.new(universe, fn asset ->
      realized_vol = history |> recent_closes(asset, lookback + 1) |> annualized_volatility()
      scale = if realized_vol > 1.0e-6, do: min(1.0, target_vol / realized_vol), else: 1.0
      {asset, Map.get(base, asset, 0.0) * scale}
    end)
  end

  defp event_driven_weights(universe, [curr_step, prev_step | _], impulse_pct) do
    triggered =
      Enum.filter(universe, fn asset ->
        prev = prev_step.prices[asset].close
        curr = curr_step.prices[asset].close
        prev > 0 and (curr - prev) / prev * 100.0 >= impulse_pct
      end)

    if triggered == [] do
      :hold
    else
      w = 1.0 / length(triggered)
      Map.new(triggered, &{&1, w})
    end
  end

  defp recent_closes(recent_rev, asset, count) do
    recent_rev
    |> Enum.take(count)
    |> Enum.reverse()
    |> Enum.map(& &1.prices[asset].close)
  end

  defp apply_target_weights(state, _step, :hold, _dsl, _exec_cfg), do: state

  defp apply_target_weights(state, step, target_weights, dsl, exec_cfg) do
    equity = portfolio_equity(state.cash, state.holdings, step)

    deltas =
      Enum.map(dsl.universe, fn asset ->
        price = step.prices[asset].close
        held = Map.get(state.holdings, asset, %{qty: 0.0, avg_entry: price})
        cur_val = held.qty * price
        target_val = equity * min(1.0, max(0.0, Map.get(target_weights, asset, 0.0)))
        %{asset: asset, price: price, delta_usd: target_val - cur_val, held: held}
      end)

    # Execute sells first to free cash (strict long-only invariant).
    sells = Enum.filter(deltas, &(&1.delta_usd < -@min_trade_usd))
    buys = Enum.filter(deltas, &(&1.delta_usd > @min_trade_usd))

    state = Enum.reduce(sells, state, &execute_sell(&2, step, &1, exec_cfg))
    Enum.reduce(buys, state, &execute_buy(&2, step, &1, exec_cfg))
  end

  defp execute_sell(state, step, order, exec_cfg) do
    if order.held.qty <= 1.0e-9 do
      state
    else
      exec_price = order.price * (1.0 - exec_cfg.slippage_rate)
      qty = min(order.held.qty, abs(order.delta_usd) / max(exec_price, 1.0e-9))
      notional = qty * exec_price
      fee = notional * exec_cfg.fee_rate
      remaining = order.held.qty - qty

      holdings =
        if remaining <= 1.0e-8 do
          Map.delete(state.holdings, order.asset)
        else
          Map.put(state.holdings, order.asset, %{order.held | qty: remaining})
        end

      receipt =
        build_receipt(
          %{
            seq: state.seq + 1,
            action: :sell,
            asset: order.asset,
            qty: qty,
            price: exec_price,
            fee: fee
          },
          step,
          exec_cfg
        )

      %{
        state
        | cash: state.cash + max(0.0, notional - fee),
          holdings: holdings,
          seq: state.seq + 1,
          receipts: [receipt | state.receipts]
      }
    end
  end

  defp execute_buy(state, step, order, exec_cfg) do
    exec_price = order.price * (1.0 + exec_cfg.slippage_rate)
    max_affordable = max(0.0, state.cash / (1.0 + exec_cfg.fee_rate))
    spend = min(order.delta_usd, max_affordable)

    if spend < @min_trade_usd do
      state
    else
      qty = spend / max(exec_price, 1.0e-9)
      fee = spend * exec_cfg.fee_rate
      prev = Map.get(state.holdings, order.asset, %{qty: 0.0, avg_entry: exec_price})
      new_qty = prev.qty + qty
      new_avg = (prev.qty * prev.avg_entry + qty * exec_price) / new_qty

      holdings = Map.put(state.holdings, order.asset, %{qty: new_qty, avg_entry: new_avg})

      receipt =
        build_receipt(
          %{
            seq: state.seq + 1,
            action: :buy,
            asset: order.asset,
            qty: qty,
            price: exec_price,
            fee: fee
          },
          step,
          exec_cfg
        )

      %{
        state
        | cash: max(0.0, state.cash - spend - fee),
          holdings: holdings,
          seq: state.seq + 1,
          receipts: [receipt | state.receipts]
      }
    end
  end

  defp build_receipt(fill, step, exec_cfg) do
    price_meta = step.prices[fill.asset]
    qty_d = to_dec(fill.qty, 8)
    price_d = to_dec(fill.price, 4)
    fee_d = to_dec(fill.fee, 4)

    canonical =
      Jason.encode!(%{
        sequence: fill.seq,
        date: step.date,
        action: Atom.to_string(fill.action),
        asset: fill.asset,
        quantity: Decimal.to_string(qty_d),
        price: Decimal.to_string(price_d),
        fee: Decimal.to_string(fee_d),
        source: price_meta.source
      })

    content_hash = :crypto.hash(:sha256, canonical) |> Base.encode16(case: :lower)

    signature =
      :crypto.mac(:hmac, :sha256, to_string(exec_cfg.signer), content_hash)
      |> Base.encode16(case: :lower)

    %{
      sequence: fill.seq,
      executed_at: step.timestamp,
      action: fill.action,
      asset: fill.asset,
      quantity: qty_d,
      price: price_d,
      fee: fee_d,
      slippage_bps: exec_cfg.slippage_bps,
      price_timestamp: price_meta.timestamp,
      data_source: price_meta.source,
      content_hash: content_hash,
      agent_signature: "sig:#{String.slice(signature, 0, 48)}"
    }
  end

  defp record_valuation(state, step, starting_cash, risk_limits, benchmark) do
    equity = portfolio_equity(state.cash, state.holdings, step)
    peak = max(state.peak_equity, equity)
    drawdown_pct = if peak > 0, do: (peak - equity) / peak * 100.0, else: 0.0
    max_dd = max(state.max_drawdown_pct, drawdown_pct)

    ret_pct =
      if starting_cash > 0, do: (equity - starting_cash) / starting_cash * 100.0, else: 0.0

    max_dd_limit = risk_limits["max_drawdown_pct"] || risk_limits["stop_loss_pct"]

    stopped? =
      state.stopped_out? or
        (is_number(max_dd_limit) and max_dd_limit > 0 and drawdown_pct >= max_dd_limit)

    point = %{
      "date" => step.date,
      "equity_usd" => Float.round(equity, 2),
      "cash_usd" => Float.round(state.cash, 2),
      "benchmark_return_pct" => Float.round(benchmark, 4),
      "return_pct" => Float.round(ret_pct, 2)
    }

    %{
      state
      | peak_equity: peak,
        max_drawdown_pct: max_dd,
        stopped_out?: stopped?,
        valuations: [point | state.valuations]
    }
  end

  defp compute_execution_id(strategy_id, dsl, timeline) do
    series_digest =
      timeline
      |> Enum.map(fn step ->
        prices =
          step.prices
          |> Enum.sort_by(fn {asset, _p} -> asset end)
          |> Enum.map(fn {asset, p} -> {asset, Float.round(p.close, 4)} end)

        {step.date, prices}
      end)

    payload =
      :erlang.term_to_binary({
        strategy_id,
        dsl.strategy_type,
        dsl.universe,
        dsl.params,
        dsl.rebalance,
        Decimal.to_string(dsl.fees),
        Decimal.to_string(dsl.slippage),
        dsl.risk_limits,
        series_digest
      })

    "exec_" <>
      (:crypto.hash(:sha256, payload) |> Base.encode16(case: :lower) |> String.slice(0, 24))
  end

  defp benchmark_return(_universe, nil, nil), do: 0.0

  defp benchmark_return(universe, first, last) do
    returns =
      Enum.map(universe, fn asset ->
        p0 = first.prices[asset].close
        p1 = last.prices[asset].close
        if p0 > 0, do: (p1 - p0) / p0 * 100.0, else: 0.0
      end)

    Enum.sum(returns) / max(1, length(returns))
  end

  defp portfolio_equity(cash, _holdings, nil), do: cash

  defp portfolio_equity(cash, holdings, step) do
    invested =
      Enum.reduce(holdings, 0.0, fn {asset, %{qty: qty}}, acc ->
        price = get_in(step, [:prices, asset, :close]) || 0.0
        acc + qty * price
      end)

    cash + invested
  end

  defp current_asset_weights(_holdings, _step, equity) when equity <= 0, do: %{}

  defp current_asset_weights(holdings, step, equity) do
    Map.new(holdings, fn {asset, %{qty: qty}} ->
      price = get_in(step, [:prices, asset, :close]) || 0.0
      {asset, qty * price / equity}
    end)
  end

  defp normalized_weights(universe, custom) when is_map(custom) and map_size(custom) > 0 do
    raw =
      Map.new(universe, fn asset ->
        {asset, max(0.0, num(custom[asset], 0.0))}
      end)

    total = raw |> Map.values() |> Enum.sum()

    if total <= 0 do
      equal_weights(universe)
    else
      Map.new(raw, fn {k, v} -> {k, v / total} end)
    end
  end

  defp normalized_weights(universe, _custom), do: equal_weights(universe)

  defp equal_weights(universe) do
    w = 1.0 / max(1, length(universe))
    Map.new(universe, &{&1, w})
  end

  defp format_holdings(holdings) do
    Map.new(holdings, fn {asset, %{qty: qty, avg_entry: avg}} ->
      {asset,
       %{
         "quantity" => Float.round(qty, 8),
         "avg_entry_price" => Float.round(avg, 4)
       }}
    end)
  end

  defp cadence_days("daily"), do: 1
  defp cadence_days("biweekly"), do: 14
  defp cadence_days("monthly"), do: 30
  defp cadence_days(_weekly), do: 7

  defp z_score(current, prior) do
    n = length(prior)
    mean = Enum.sum(prior) / max(1, n)

    variance =
      prior
      |> Enum.map(fn x -> (x - mean) * (x - mean) end)
      |> Enum.sum()
      |> Kernel./(max(1, n))

    std = :math.sqrt(variance)

    if std <= 1.0e-9 do
      if current > mean, do: 1.0, else: 0.0
    else
      (current - mean) / std
    end
  end

  defp annualized_volatility(closes) do
    rets =
      closes
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [a, b] -> if a > 0, do: (b - a) / a, else: 0.0 end)

    n = length(rets)
    mean = Enum.sum(rets) / max(1, n)

    var =
      rets
      |> Enum.map(fn r -> (r - mean) * (r - mean) end)
      |> Enum.sum()
      |> Kernel./(max(1, n))

    :math.sqrt(var) * :math.sqrt(365.0)
  end

  defp num(v, _default) when is_integer(v), do: v * 1.0
  defp num(v, _default) when is_float(v), do: v

  defp num(v, default) when is_binary(v) do
    case Float.parse(v) do
      {f, _rest} -> f
      :error -> default
    end
  end

  defp num(_other, default), do: default

  defp to_dec(val, scale) do
    val |> Float.round(scale) |> Decimal.from_float() |> Decimal.round(scale)
  end
end
