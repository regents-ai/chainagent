defmodule Chainagent.Research.Workers.EvaluateAlerts do
  @moduledoc """
  Periodic Oban worker that evaluates active threshold alerts and dispatches
  triggered webhooks. Skipped cleanly during offline browser walks.
  """

  use Oban.Worker, queue: :outside_calls, max_attempts: 2

  alias Chainagent.Research.AlertEvaluator

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    if System.get_env("CHAINAGENT_WALK") == "true" do
      :ok
    else
      {:ok, _count} = AlertEvaluator.evaluate_all()
      :ok
    end
  end
end
