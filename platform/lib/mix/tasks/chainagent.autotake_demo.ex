defmodule Mix.Tasks.Chainagent.AutotakeDemo do
  @shortdoc "Runs the idempotent Autotake V2 demo showcase in Postgres (--offline, --reset)"

  use Mix.Task

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.start")

    if "--reset" in args do
      reset_autotake_tables!()
    end

    offline? = "--offline" in args
    {:ok, res} = Chainagent.Autotake.Demo.run(offline: offline?)

    Mix.shell().info("""
    Autotake V2 Demo Showcase Ready (8 published takes):
      1. ALPHA  "#{res.alpha_take.title}" | #{res.alpha_run.summary.strategy_type} | #{res.alpha_run.summary.total_return_pct}% | #{res.alpha_run.summary.trade_count} receipts
      2. BETA   "#{res.beta_fork.title}" (fork) | #{res.beta_run.summary.strategy_type} | #{res.beta_run.summary.total_return_pct}% | #{res.beta_run.summary.trade_count} receipts
      3. GAMMA  "#{res.gamma_take.title}" | #{res.gamma_run.summary.strategy_type} | #{res.gamma_run.summary.total_return_pct}% | #{res.gamma_run.summary.trade_count} receipts
      4. DELTA  "#{res.delta_take.title}" | #{res.delta_run.summary.strategy_type} | #{res.delta_run.summary.total_return_pct}% | #{res.delta_run.summary.trade_count} receipts
      5. ALPHA  "#{res.dca_take.title}" | #{res.dca_run.summary.strategy_type} | #{res.dca_run.summary.total_return_pct}% | #{res.dca_run.summary.trade_count} receipts
      6. DELTA  "#{res.ai_stock_take.title}" | #{res.ai_stock_run.summary.strategy_type} | #{res.ai_stock_run.summary.total_return_pct}% | #{res.ai_stock_run.summary.trade_count} receipts
      7. GAMMA  "#{res.frontier_stock_take.title}" | #{res.frontier_stock_run.summary.strategy_type} | #{res.frontier_stock_run.summary.total_return_pct}% | #{res.frontier_stock_run.summary.trade_count} receipts
      8. ALPHA  "#{res.tech_take.title}" | forecast-only (0 trades)
    """)
  end

  defp reset_autotake_tables! do
    Chainagent.Repo.query!(
      "TRUNCATE TABLE chainagent_app.autotake_buzz_posts, chainagent_app.autotake_evidence, chainagent_app.autotake_trade_receipts, chainagent_app.autotake_portfolios, chainagent_app.autotake_strategies, chainagent_app.autotake_takes CASCADE"
    )
  end
end
