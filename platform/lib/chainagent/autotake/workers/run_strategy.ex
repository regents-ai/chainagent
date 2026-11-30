defmodule Chainagent.Autotake.Workers.RunStrategy do
  @moduledoc """
  Deterministic Oban worker that executes scheduled Autotake strategies on
  their paper portfolios in the `:autotake_runs` queue.
  """

  use Oban.Worker, queue: :autotake_runs, max_attempts: 3

  alias Chainagent.Actors.System
  alias Chainagent.Autotake
  alias Chainagent.Autotake.{Portfolio, Runner, Strategy}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"strategy_id" => strategy_id, "portfolio_id" => portfolio_id}}) do
    actor = %System{}

    with {:ok, %Strategy{} = strategy} <- Autotake.get_strategy(strategy_id, actor: actor),
         {:ok, %Portfolio{} = portfolio} <- Autotake.get_portfolio(portfolio_id, actor: actor),
         {:ok, _result} <-
           Runner.execute_strategy(strategy, portfolio, actor, enforce_freshness: false) do
      :ok
    else
      {:ok, nil} -> :ok
      {:error, :stale_market_data, reason} -> {:snooze, 60} |> tap(fn _ -> reason end)
      {:error, _code, reason} -> {:error, reason}
      {:error, reason} -> {:error, reason}
    end
  end
end
