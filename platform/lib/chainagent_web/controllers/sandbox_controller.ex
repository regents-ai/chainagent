defmodule ChainagentWeb.SandboxController do
  @moduledoc "Runs the paper strategy engine against a fixed synthetic price series. Nothing is saved."
  use ChainagentWeb, :controller

  alias Chainagent.Autotake.{DSL, Engine, MarketFeed}

  @asset "ETH-USD"
  @days 30
  @last_day ~D[2026-01-30]

  def simulate(conn, params) do
    strategy = Map.get(params, "strategy", "buy_and_hold")

    with true <- strategy in ["buy_and_hold", "dca"],
         amount when is_binary(amount) and byte_size(amount) in 1..6 <-
           Map.get(params, "starting_cash_usd", "10000"),
         {cash, ""} when cash in 1000..100_000 <- Integer.parse(amount),
         [] <- Map.keys(params) -- ["strategy", "starting_cash_usd"] do
      {:ok, dsl} =
        DSL.parse(%{
          "type" => strategy,
          "universe" => [@asset],
          "rebalance" => %{"cadence" => "weekly"},
          "params" => %{"dca_amount_usd" => 1000}
        })

      series = %{@asset => MarketFeed.synthetic_series(@asset, @days, @last_day)}
      result = Engine.simulate(dsl, series, starting_cash_usd: cash)

      json(conn, %{
        environment: "sandbox",
        price_source: "synthetic",
        asset: @asset,
        strategy: strategy,
        days: @days,
        ending_on: @last_day,
        starting_cash_usd: result.starting_cash_usd,
        final_equity_usd: result.equity_usd,
        remaining_cash_usd: result.cash_usd,
        total_return_pct: result.total_return_pct,
        max_drawdown_pct: result.max_drawdown_pct,
        trades: length(result.receipts)
      })
    else
      _ ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          error: %{
            code: "invalid_sandbox_input",
            message:
              "Use strategy buy_and_hold or dca and an integer starting_cash_usd from 1000 to 100000. These are the only supported parameters.",
            hint: "See /sandbox for examples."
          }
        })
    end
  end
end
