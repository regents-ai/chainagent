defmodule Chainagent.Research.Workers.DailySweep do
  @moduledoc """
  Periodic Oban worker that runs `Chainagent.Research.DailySweep.run/1` every 15
  minutes to keep Chainagent's Daily Signals feed, Polymarket/Hyperliquid movers,
  and threshold alerts fresh around the clock.
  """

  use Oban.Worker, queue: :stream_reads, max_attempts: 2, unique: [period: {10, :minutes}]

  alias Chainagent.Research.DailySweep

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    if System.get_env("CHAINAGENT_WALK") == "true" do
      :ok
    else
      trigger = if args["trigger"] == "manual", do: :manual, else: :cron
      {:ok, _run} = DailySweep.run(trigger: trigger)
      :ok
    end
  end
end
