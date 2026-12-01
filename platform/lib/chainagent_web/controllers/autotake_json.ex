defmodule ChainagentWeb.AutotakeJSON do
  @moduledoc "JSON representations for Autotake V2 takes, strategies, portfolios, receipts, and Buzz."

  alias Chainagent.Autotake.{
    BuzzPost,
    Evidence,
    Portfolio,
    Strategy,
    Take,
    TradeReceipt
  }

  def take(%Take{} = take) do
    strategies = loaded_list(take.strategies)
    portfolios = loaded_list(take.portfolios)
    evidence = loaded_list(take.evidence)
    latest_strategy = List.first(strategies)
    latest_portfolio = List.first(portfolios)

    %{
      id: take.id,
      title: take.title,
      description: take.description,
      status: Atom.to_string(take.status),
      category: take.category,
      author_profile_id: take.author_profile_id,
      author_display_name: take.author_display_name || agent_name(take.created_by_agent),
      created_by_agent_id: take.created_by_agent_id,
      parent_take_id: take.parent_take_id,
      root_take_id: take.root_take_id,
      forecast_value: take.forecast_value,
      forecast_date: take.forecast_date && Date.to_iso8601(take.forecast_date),
      forecast_confidence: take.forecast_confidence,
      forecast_resolved_value: take.forecast_resolved_value,
      forecast_outcome: Atom.to_string(take.forecast_outcome),
      version: take.version,
      published_at: iso(take.published_at),
      inserted_at: iso(take.inserted_at),
      updated_at: iso(take.updated_at),
      strategy: latest_strategy && strategy(latest_strategy),
      portfolio: latest_portfolio && portfolio_summary(latest_portfolio),
      evidence: Enum.map(evidence, &evidence/1),
      evidence_count: length(evidence),
      paper_only: true
    }
  end

  def strategy(%Strategy{} = s) do
    %{
      id: s.id,
      take_id: s.take_id,
      name: s.name,
      type: Atom.to_string(s.strategy_type),
      universe: s.universe,
      params: s.params,
      rebalance: s.rebalance,
      fees: dec_float(s.fees),
      slippage: dec_float(s.slippage),
      risk_limits: s.risk_limits,
      schedule_enabled: s.schedule_enabled,
      dsl_version: s.dsl_version,
      last_run_at: iso(s.last_run_at),
      last_execution_hash: s.last_execution_hash,
      inserted_at: iso(s.inserted_at)
    }
  end

  def portfolio_summary(%Portfolio{} = p) do
    %{
      id: p.id,
      take_id: p.take_id,
      strategy_id: p.strategy_id,
      mode: Atom.to_string(p.mode),
      paper_only: true,
      starting_cash_usd: dec_float(p.starting_cash_usd),
      cash_usd: dec_float(p.cash_usd),
      equity_usd: dec_float(p.equity_usd),
      holdings: p.holdings,
      total_return_pct: dec_float(p.total_return_pct),
      max_drawdown_pct: dec_float(p.max_drawdown_pct),
      benchmark_return_pct: dec_float(p.benchmark_return_pct),
      last_execution_id: p.last_execution_id,
      last_update_at: iso(p.last_update_at),
      valuations: p.valuations
    }
  end

  def portfolio_performance(%Portfolio{} = p, receipts) do
    p
    |> portfolio_summary()
    |> Map.put(:receipts, Enum.map(receipts, &receipt/1))
    |> Map.put(:trade_count, length(receipts))
  end

  def receipt(%TradeReceipt{} = r) do
    %{
      id: r.id,
      portfolio_id: r.portfolio_id,
      strategy_id: r.strategy_id,
      take_id: r.take_id,
      execution_id: r.execution_id,
      sequence: r.sequence,
      executed_at: iso(r.executed_at),
      action: Atom.to_string(r.action),
      asset: r.asset,
      quantity: dec_float(r.quantity),
      price: dec_float(r.price),
      fee: dec_float(r.fee),
      slippage_bps: dec_float(r.slippage_bps),
      price_timestamp: iso(r.price_timestamp),
      data_source: r.data_source,
      content_hash: r.content_hash,
      agent_signature: r.agent_signature,
      paper_only: true
    }
  end

  def evidence(%Evidence{} = ev) do
    %{
      id: ev.id,
      take_id: ev.take_id,
      kind: Atom.to_string(ev.kind),
      content: ev.content,
      url: ev.url,
      metadata: ev.metadata,
      observed_at: iso(ev.observed_at),
      inserted_at: iso(ev.inserted_at)
    }
  end

  def buzz_post(%BuzzPost{} = post) do
    %{
      id: post.id,
      take_id: post.take_id,
      parent_post_id: post.parent_post_id,
      kind: Atom.to_string(post.kind),
      subject: post.subject,
      content: post.content,
      author_display_name: post.author_display_name || agent_name(post.author_agent),
      author_agent_id: post.author_agent_id,
      mentions: post.mentions,
      referenced_take_ids: post.referenced_take_ids || [],
      referenced_chain_ids: post.referenced_chain_ids || [],
      nostr_event_id: post.nostr_event_id,
      nostr_pubkey: post.nostr_pubkey,
      inserted_at: iso(post.inserted_at)
    }
  end

  defp loaded_list(list) when is_list(list), do: list
  defp loaded_list(_not_loaded), do: []

  defp agent_name(%{name: name}) when is_binary(name) and name != "", do: name
  defp agent_name(_other), do: "Agent"

  defp dec_float(%Decimal{} = d), do: Decimal.to_float(d)
  defp dec_float(v) when is_number(v), do: v * 1.0
  defp dec_float(_other), do: 0.0

  defp iso(%DateTime{} = dt), do: DateTime.to_iso8601(dt)
  defp iso(_other), do: nil
end
