defmodule Chainagent.Research.ChartSignalsTest do
  use ExUnit.Case, async: true

  alias Chainagent.Research.{ChartAttribution, ChartIndicators, StrategyDesk}

  describe "ChartIndicators" do
    test "computes bounded RSI(14), moving averages, MACD state, trend, and returns" do
      bundle = StrategyDesk.asset_bundle("BTC", "1D")
      ind = bundle.indicators

      assert ind.rsi.value in 1..99
      assert ind.rsi.zone in ["Oversold", "Neutral", "Overbought"]
      assert ind.trend in ["Uptrend", "Downtrend", "Range"]
      assert is_binary(ind.macd.state)
      assert length(ind.moving_averages) == 3
      assert Enum.map(ind.moving_averages, & &1.label) == ["Weekly MA 20", "MA 50", "MA 20"]
      assert String.ends_with?(ind.funding_label, "%/h")
      assert length(ind.funding_sparkline) >= 24
    end

    test "handles short candle slices safely without raising" do
      rsi = ChartIndicators.rsi_14([100.0, 102.0, 101.0])
      assert rsi.value == 50
      assert rsi.zone == "Neutral"
      assert ChartIndicators.sma([100.0, 102.0], 20) == nil
      assert ChartIndicators.macd([100.0, 102.0]).state == "Neutral"
    end
  end

  describe "ChartAttribution" do
    test "explains a dragged multi-day range and provides move stepper indices" do
      bundle = StrategyDesk.asset_bundle("BTC", "1D")
      len = length(bundle.candles)
      from_idx = div(len, 4)
      to_idx = div(len, 2)

      attr = ChartAttribution.explain("BTC", bundle.candles, from_idx, to_idx, skip_db: true)

      assert attr.symbol == "BTC"
      assert attr.from_idx == from_idx
      assert attr.to_idx == to_idx
      assert attr.single_candle? == false
      assert is_binary(attr.summary) and byte_size(attr.summary) > 20
      assert attr.date_label =~ " to "
      assert attr.prev_move != nil
      assert attr.next_move != nil
    end

    test "explains a single candle click and normalizes reversed drag indices" do
      bundle = StrategyDesk.asset_bundle("BTC", "1D")
      idx = length(bundle.candles) - 16

      single = ChartAttribution.explain("BTC", bundle.candles, idx, idx, skip_db: true)
      assert single.single_candle? == true
      assert single.from_idx == idx
      assert single.to_idx == idx
      refute single.date_label =~ " to "
      assert single.news != []

      reversed = ChartAttribution.explain("BTC", bundle.candles, idx + 4, idx, skip_db: true)
      assert reversed.from_idx == idx
      assert reversed.to_idx == idx + 4
    end
  end

  describe "StrategyDesk" do
    test "recomputes allocations and max win/loss cleanly on thesis edit" do
      thesis = StrategyDesk.fetch_thesis("ecb-hike-gold-short-crypto")
      assert thesis.budget_usd == 10_000
      assert thesis.allocated_usd == 8_500
      assert thesis.spare_usd == 1_500
      assert thesis.max_win_usd > 0
      assert thesis.max_loss_usd < 0

      edited =
        StrategyDesk.apply_edit(thesis, %{
          "title" => "Updated ECB hawkish hedge",
          "budget_usd" => "20000",
          "threshold_pct" => "55"
        })

      assert edited.title == "Updated ECB hawkish hedge"
      assert edited.budget_usd == 20_000
      assert edited.trigger.threshold_pct == 55
      assert edited.trigger.summary =~ "Odds over 55%"
      assert edited.allocated_usd == 17_000
    end

    test "opens, marks, enforces brackets, and closes a paper-triggered position" do
      thesis = StrategyDesk.fetch_thesis("ecb-hike-gold-short-crypto")
      cards = StrategyDesk.overview_cards(thesis)
      by_sym = Map.new(cards, &{&1.symbol, &1})

      refute StrategyDesk.trigger_met?(thesis, 9.5)
      assert StrategyDesk.trigger_met?(thesis, 40.0)

      pos = StrategyDesk.open_paper_position(thesis, by_sym, trigger_odds_pct: 40.0)
      assert pos.status == :open
      assert length(pos.legs) == 4
      assert pos.margin_used_usd == 8_500
      assert pos.unrealized_pnl_usd == 0.0

      favored = StrategyDesk.mark_paper_position(pos, by_sym, shock: :favor)
      assert favored.unrealized_pnl_usd > 0.0
      assert favored.roe_pct > 0.0

      against = StrategyDesk.mark_paper_position(pos, by_sym, shock: :against)
      assert against.unrealized_pnl_usd < 0.0

      {closed, realized} = StrategyDesk.close_paper_position(favored)
      assert closed.status == :closed
      assert realized == favored.unrealized_pnl_usd

      btc = Map.fetch!(by_sym, "BTC")
      fill = StrategyDesk.paper_fill_for_asset(favored, "BTC", btc.candles)
      assert fill.side == :sell
      assert fill.label =~ "Paper short"
    end
  end
end
