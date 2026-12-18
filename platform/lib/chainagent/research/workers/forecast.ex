defmodule Chainagent.Research.Workers.Forecast do
  @moduledoc """
  Reconcile public evidence once a minute, including labels that finished after
  the feed sweep. Unanswered reports remain pending for the next pass.
  """
  use Oban.Worker,
    queue: :outside_calls,
    max_attempts: 1,
    unique: [period: :infinity, states: [:available, :executing, :scheduled]]

  require Logger
  alias Chainagent.Research
  alias Chainagent.Research.{FeaturedReports, Forecaster, Forecasts}

  @impl true
  def perform(_job) do
    settings = Application.fetch_env!(:chainagent, :lookup)

    if settings[:api_key] not in [nil, ""] and System.get_env("CHAINAGENT_WALK") != "true",
      do: run(),
      else: :ok
  end

  def run do
    ids = Enum.reject(FeaturedReports.ids(), &FeaturedReports.closed?/1)

    with {:ok, chains} <-
           Research.list_public_chains_listed(ids,
             actor: nil,
             load: [nodes: [citations: :source]]
           ),
         {:ok, data} <- Forecasts.read(),
         {:ok, recent} <- FeaturedReports.recent() do
      for chain <- chains,
          is_nil(Forecasts.result(data, chain)),
          history = Forecasts.history(data, chain),
          reports = FeaturedReports.evidence(chain, recent),
          agent <- Forecaster.agents() do
        advance(chain, history, reports, agent)
      end

      :ok
    end
  end

  defp advance(chain, history, reports, agent) do
    case Forecasts.advance(chain, history, reports, agent) do
      :ok -> :ok
      {:error, _} -> Logger.warning("Forecast pending for #{chain.id} (#{agent})")
    end
  end
end
