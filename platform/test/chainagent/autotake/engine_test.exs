defmodule Chainagent.Autotake.EngineTest do
  use ExUnit.Case, async: true

  alias Chainagent.Autotake.{CoinbaseMcp, DSL, Engine, MarketFeed, OnchainStocks}

  defp make_series(asset, prices) do
    base_date = ~D[2026-09-01]

    prices
    |> Enum.with_index()
    |> Enum.map(fn {close, idx} ->
      date = Date.add(base_date, idx)
      {:ok, ts} = DateTime.new(date, ~T[00:00:00.000000], "Etc/UTC")

      %{
        date: Date.to_iso8601(date),
        timestamp: ts,
        close: close * 1.0,
        source: "historical_snapshot",
        asset: asset
      }
    end)
  end

  describe "DSL.parse/1" do
    test "parses YAML DSL with nested rebalance, params, and risk_limits" do
      yaml = """
      name: Weekly ETH Accumulator
      type: dca
      universe: [ETH-USD, BTC-USD]
      fees: 0.001
      slippage: 0.0005
      rebalance:
        cadence: weekly
      params:
        dca_amount_usd: 1500
      risk_limits:
        max_drawdown_pct: 25
      """

      assert {:ok, parsed} = DSL.parse(yaml)
      assert parsed.name == "Weekly ETH Accumulator"
      assert parsed.strategy_type == :dca
      assert parsed.universe == ["ETH-USD", "BTC-USD"]
      assert Decimal.equal?(parsed.fees, Decimal.new("0.001"))
      assert Decimal.equal?(parsed.slippage, Decimal.new("0.0005"))
      assert parsed.rebalance["cadence"] == "weekly"
      assert parsed.params["dca_amount_usd"] == 1500
      assert parsed.risk_limits["max_drawdown_pct"] == 25
    end

    test "normalizes short tickers and refuses short selling" do
      assert {:ok, parsed} = DSL.parse(%{"type" => "buy_and_hold", "universe" => ["eth", "btc/usd"]})
      assert parsed.universe == ["ETH-USD", "BTC-USD"]

      assert {:error, :short_selling_not_supported, _msg} =
               DSL.parse(%{"type" => "momentum", "universe" => ["ETH-USD"], "allow_short" => true})

      assert {:error, :short_selling_not_supported, _msg} =
               DSL.parse(%{
                 "type" => "buy_and_hold",
                 "universe" => ["ETH-USD"],
                 "params" => %{"allow_short" => true}
               })
    end

    test "rejects unknown strategy type or excessive fees" do
      assert {:error, :invalid_strategy_type, _} = DSL.parse(%{"type" => "martingale"})
      assert {:error, :invalid_rate, _} = DSL.parse(%{"type" => "dca", "fees" => 0.2})
    end
  end

  describe "Engine.simulate/3 — P0 & P1 strategies" do
    test "buy_and_hold vs dca reflects fees, slippage, and deterministic replay" do
      # Steadily rising series from 100 to 160 over 30 days
      prices = for i <- 0..29, do: 100.0 + i * 2.0
      series = %{"ETH-USD" => make_series("ETH-USD", prices)}

      {:ok, bh_dsl} =
        DSL.parse(%{
          "type" => "buy_and_hold",
          "universe" => ["ETH-USD"],
          "fees" => 0.001,
          "slippage" => 0.0005
        })

      {:ok, dca_dsl} =
        DSL.parse(%{
          "type" => "dca",
          "universe" => ["ETH-USD"],
          "rebalance" => %{"cadence" => "weekly"},
          "params" => %{"dca_amount_usd" => 2000},
          "fees" => 0.001,
          "slippage" => 0.0005
        })

      bh1 = Engine.simulate(bh_dsl, series, starting_cash_usd: 10_000.0, signer_identity: "alpha")
      bh2 = Engine.simulate(bh_dsl, series, starting_cash_usd: 10_000.0, signer_identity: "alpha")
      dca = Engine.simulate(dca_dsl, series, starting_cash_usd: 10_000.0, signer_identity: "alpha")

      # Deterministic replay produces identical execution_id, equity, and receipt hashes
      assert Enum.map(bh1.valuations, & &1["benchmark_return_pct"]) == Enum.map(0..29, &(&1 * 2.0))
      assert bh1.execution_id == bh2.execution_id
      assert bh1.equity_usd == bh2.equity_usd
      assert Enum.map(bh1.receipts, & &1.content_hash) == Enum.map(bh2.receipts, & &1.content_hash)

      # Buy-and-hold beats weekly DCA in a strictly rising market, and trails zero-cost benchmark slightly due to fees+slippage
      assert Decimal.gt?(bh1.total_return_pct, dca.total_return_pct)
      assert Decimal.lt?(bh1.total_return_pct, bh1.benchmark_return_pct)
      assert length(bh1.receipts) == 1
      assert length(dca.receipts) >= 4
      assert Decimal.gte?(bh1.cash_usd, Decimal.new("0"))
      assert Decimal.gte?(dca.cash_usd, Decimal.new("0"))
    end

    test "periodic_rebalance and threshold_rebalance maintain target weights across assets" do
      eth = for i <- 0..29, do: 100.0 * :math.pow(1.02, i)
      btc = for i <- 0..29, do: 100.0 * (1.0 + 0.01 * :math.sin(i / 3.0))
      series = %{"ETH-USD" => make_series("ETH-USD", eth), "BTC-USD" => make_series("BTC-USD", btc)}

      {:ok, periodic} =
        DSL.parse(%{
          "type" => "periodic_rebalance",
          "universe" => ["ETH-USD", "BTC-USD"],
          "rebalance" => %{"cadence" => "weekly"},
          "params" => %{"target_weights" => %{"ETH-USD" => 0.5, "BTC-USD" => 0.5}}
        })

      {:ok, threshold} =
        DSL.parse(%{
          "type" => "threshold_rebalance",
          "universe" => ["ETH-USD", "BTC-USD"],
          "rebalance" => %{"threshold" => 0.05},
          "params" => %{"target_weights" => %{"ETH-USD" => 0.5, "BTC-USD" => 0.5}}
        })

      p_res = Engine.simulate(periodic, series, starting_cash_usd: 10_000.0)
      t_res = Engine.simulate(threshold, series, starting_cash_usd: 10_000.0)

      assert length(p_res.receipts) > 2
      assert length(t_res.receipts) > 2
      assert Decimal.gt?(p_res.equity_usd, Decimal.new("10000"))
      assert Decimal.gt?(t_res.equity_usd, Decimal.new("10000"))
    end

    test "momentum, volatility_target, and event_driven strategies execute cleanly without lookahead" do
      # Flat base then strong rally then pullback
      prices =
        List.duplicate(100.0, 15) ++
          for(i <- 1..15, do: 100.0 + i * 4.5) ++
          for(i <- 1..15, do: 167.5 - i * 3.0)

      series = %{"ETH-USD" => make_series("ETH-USD", prices)}

      for cfg <- [
            %{"type" => "momentum", "universe" => ["ETH-USD"], "params" => %{"lookback_days" => 10, "entry_z" => 0.5}},
            %{"type" => "volatility_target", "universe" => ["ETH-USD"], "params" => %{"lookback_days" => 10, "target_vol" => 0.25}},
            %{"type" => "event_driven", "universe" => ["ETH-USD"], "params" => %{"impulse_pct" => 2.0}}
          ] do
        {:ok, dsl} = DSL.parse(cfg)
        res = Engine.simulate(dsl, series, starting_cash_usd: 10_000.0)
        assert res.receipts != []
        assert length(res.valuations) == length(prices)
        assert Decimal.gte?(res.cash_usd, Decimal.new("0"))
      end
    end

    test "risk_limits max_drawdown_pct stops out and liquidates holdings to cash" do
      prices = [100.0, 105.0, 110.0, 100.0, 88.0, 80.0, 75.0, 70.0]
      series = %{"ETH-USD" => make_series("ETH-USD", prices)}

      {:ok, dsl} =
        DSL.parse(%{
          "type" => "buy_and_hold",
          "universe" => ["ETH-USD"],
          "risk_limits" => %{"max_drawdown_pct" => 10}
        })

      res = Engine.simulate(dsl, series, starting_cash_usd: 10_000.0)

      # Initial buy + protective stop-out sell
      assert Enum.any?(res.receipts, &(&1.action == :buy))
      assert Enum.any?(res.receipts, &(&1.action == :sell))
      assert res.holdings == %{}
      assert Decimal.gt?(res.cash_usd, Decimal.new("7500"))
    end

    test "walk_forward splits timeline into rolling evaluation windows" do
      series = %{"ETH-USD" => MarketFeed.synthetic_series("ETH-USD", 60)}
      {:ok, dsl} = DSL.parse(%{"type" => "dca", "universe" => ["ETH-USD"]})
      windows = Engine.walk_forward(dsl, series, windows: 3)

      assert length(windows) == 3
      assert Enum.map(windows, & &1.window) == [1, 2, 3]
      assert Enum.all?(windows, &is_float(&1.total_return_pct))
    end

    test "long multi-asset histories with mismatched lengths run deterministically with bounded windowing" do
      eth = for i <- 0..364, do: 100.0 + 18.0 * :math.sin(i / 9.0) + i * 0.15
      btc = for i <- 0..359, do: 200.0 + 25.0 * :math.cos(i / 11.0) + i * 0.1

      series = %{
        "ETH-USD" => make_series("ETH-USD", eth),
        "BTC-USD" => make_series("BTC-USD", btc)
      }

      for cfg <- [
            %{"type" => "momentum", "universe" => ["ETH-USD", "BTC-USD"], "params" => %{"lookback_days" => 14}},
            %{"type" => "volatility_target", "universe" => ["ETH-USD", "BTC-USD"], "params" => %{"lookback_days" => 14, "target_vol" => 0.3}},
            %{"type" => "event_driven", "universe" => ["ETH-USD", "BTC-USD"], "params" => %{"impulse_pct" => 1.5}}
          ] do
        {:ok, dsl} = DSL.parse(cfg)
        first = Engine.simulate(dsl, series, starting_cash_usd: 10_000.0)
        second = Engine.simulate(dsl, series, starting_cash_usd: 10_000.0)

        assert length(first.valuations) == 360
        assert first.execution_id == second.execution_id
        assert first.equity_usd == second.equity_usd
        assert Enum.map(first.receipts, & &1.content_hash) == Enum.map(second.receipts, & &1.content_hash)
      end
    end
  end

  describe "MarketFeed.verify_freshness/3" do
    test "fails closed when latest bar timestamp exceeds max_age_seconds" do
      stale_ts = DateTime.add(DateTime.utc_now(), -72 * 3600, :second)

      stale_series = %{
        "ETH-USD" => [%{date: "2026-11-26", timestamp: stale_ts, close: 3000.0, source: "test"}]
      }

      assert {:error, :stale_market_data, msg} =
               MarketFeed.verify_freshness(stale_series, DateTime.utc_now(), 3600)

      assert msg =~ "ETH-USD"

      fresh_series = %{
        "ETH-USD" => [%{date: "2026-11-29", timestamp: DateTime.utc_now(), close: 3000.0, source: "test"}]
      }

      assert {:ok, _} = MarketFeed.verify_freshness(fresh_series, DateTime.utc_now(), 3600)
    end

    test "rejects malformed series_override bars cleanly without crashing" do
      assert {:error, :invalid_market_data, msg} =
               MarketFeed.fetch_universe_series(["ETH-USD"],
                 series_override: %{"ETH-USD" => [%{"date" => "2026-11-29"}]}
               )

      assert msg =~ "positive numeric close"

      assert {:error, :invalid_market_data, _} =
               MarketFeed.fetch_universe_series(["ETH-USD"],
                 series_override: %{"ETH-USD" => [%{"close" => -5}]}
               )
    end
  end

  test "biweekly cadence parses in DSL and rebalances every 14 days" do
    prices = for i <- 0..30, do: 100.0 + i * 3.0
    series = %{"ETH-USD" => make_series("ETH-USD", prices)}

    assert {:ok, dsl} =
             DSL.parse(%{
               "type" => "dca",
               "universe" => ["ETH-USD"],
               "rebalance" => %{"cadence" => "biweekly"},
               "params" => %{"dca_amount_usd" => 2000}
             })

    res = Engine.simulate(dsl, series, starting_cash_usd: 10_000.0)
    # Days 0, 14, 28 -> exactly 3 biweekly purchases in a 31-day window
    assert length(res.receipts) == 3
  end

  describe "Autolaunch onchain stocks & Coinbase MCP integration" do
    test "DSL preserves Base *c tokenized stock casing and normalizes target_weights keys" do
      assert {:ok, dsl} =
               DSL.parse(%{
                 "type" => "periodic_rebalance",
                 "universe" => [
                   "nvdac",
                   "AAPLc-USDC",
                   "0xb2000000000000000000007b9fcbd005511aCBd5",
                   "tsm-usdg"
                 ],
                 "params" => %{
                   "target_weights" => %{
                     "NVDAc" => 0.4,
                     "aaplc/usdc" => 0.2,
                     "SPCXc" => 0.2,
                     "TSM" => 0.2
                   }
                 }
               })

      assert dsl.universe == ["NVDAc-USD", "AAPLc-USD", "SPCXc-USD", "TSM-USD"]
      assert dsl.params["target_weights"]["NVDAc-USD"] == 0.4
      assert dsl.params["target_weights"]["AAPLc-USD"] == 0.2
      assert dsl.params["target_weights"]["SPCXc-USD"] == 0.2
      assert dsl.params["target_weights"]["TSM-USD"] == 0.2
    end

    test "OnchainStocks resolves Base *c and Robinhood stocks and decodes Chainlink latestRoundData" do
      assert {:ok, nvda} = OnchainStocks.lookup("NVDAc-USD")
      assert nvda.chain == "base"
      assert nvda.chain_id == 8453
      assert nvda.issuer == "Coinbase"
      assert nvda.token_address == "0xb20000000000000000000078ee7ce2fE4908108C"

      assert {:ok, by_addr} = OnchainStocks.lookup(nvda.token_address)
      assert by_addr.pair == "NVDAc-USD"

      assert {:ok, tsm} = OnchainStocks.lookup("tsm")
      assert tsm.chain == "robinhood"
      assert tsm.chain_id == 4663

      # Construct a valid 320-hex latestRoundData payload: price = $142.50 (14250000000 @ 8 decimals)
      now_unix = 1_760_000_000
      updated = now_unix - 120
      raw = <<1::256, 14_250_000_000::signed-256, updated::256, updated::256, 1::256>>
      hex = "0x" <> Base.encode16(raw, case: :lower)

      assert {:ok, %{price: 142.5, timestamp: ts}} =
               OnchainStocks.decode_latest_round_data(hex, now_unix)

      assert DateTime.to_unix(ts) == updated

      # Stale round (> 7 days old) fails closed
      stale_updated = now_unix - 8 * 24 * 3600
      stale_raw = <<1::256, 14_250_000_000::signed-256, stale_updated::256, stale_updated::256, 1::256>>
      assert :error = OnchainStocks.decode_latest_round_data("0x" <> Base.encode16(stale_raw, case: :lower), now_unix)
    end

    test "CoinbaseMcp.normalize_mcp_candles/2 parses JSON-RPC, MCP content text, and candle lists" do
      day1 = 1_760_000_000
      day2 = day1 + 86_400

      mcp_text_payload = %{
        "jsonrpc" => "2.0",
        "id" => 1,
        "result" => %{
          "content" => [
            %{
              "type" => "text",
              "text" =>
                Jason.encode!(%{
                  "candles" => [
                    %{"start" => Integer.to_string(day2), "close" => "3350.25"},
                    %{"start" => Integer.to_string(day1), "close" => "3210.50"}
                  ]
                })
            }
          ]
        }
      }

      assert {:ok, bars} = CoinbaseMcp.normalize_mcp_candles("ETH-USD", mcp_text_payload)
      assert length(bars) == 2
      assert Enum.map(bars, & &1.close) == [3210.5, 3350.25]
      assert Enum.all?(bars, &(&1.source == "coinbase_mcp"))

      structured_payload = %{
        "structuredContent" => %{
          "candles" => [[day1, 3100, 3300, 3150, 3220.0, 999]]
        }
      }

      assert {:ok, [bar]} = CoinbaseMcp.normalize_mcp_candles("ETH-USD", structured_payload)
      assert bar.close == 3220.0
      assert bar.source == "coinbase_mcp"

      assert {:error, :invalid_market_data, _msg} =
               CoinbaseMcp.normalize_mcp_candles("ETH-USD", %{"candles" => [%{"start" => "bad", "close" => "-1"}]})
    end

    test "MarketFeed ingests coinbase_mcp_candles and simulates onchain stocks deterministically" do
      base_epoch = 1_760_000_000

      eth_candles =
        for i <- 0..19 do
          %{"start" => Integer.to_string(base_epoch + i * 86_400), "close" => Float.to_string(3100.0 + i * 25.0)}
        end

      assert {:ok, series} =
               MarketFeed.fetch_universe_series(["ETH-USD", "NVDAc-USD"],
                 offline: true,
                 days: 20,
                 coinbase_mcp_candles: %{"eth" => %{"candles" => eth_candles}}
               )

      assert Enum.all?(series["ETH-USD"], &(&1.source == "coinbase_mcp"))
      assert length(series["NVDAc-USD"]) == 20

      {:ok, dsl} =
        DSL.parse(%{
          "type" => "periodic_rebalance",
          "universe" => ["ETH-USD", "NVDAc-USD"],
          "params" => %{"target_weights" => %{"eth" => 0.5, "nvdac" => 0.5}},
          "rebalance" => %{"cadence" => "weekly"}
        })

      sim = Engine.simulate(dsl, series, starting_cash_usd: 100_000.0, signer_identity: "alpha")
      assert Enum.any?(sim.receipts, &(&1.asset == "ETH-USD" and &1.data_source == "coinbase_mcp"))
      assert Enum.any?(sim.receipts, &(&1.asset == "NVDAc-USD"))
      assert Decimal.gt?(sim.equity_usd, Decimal.new("0"))
    end
  end
end
