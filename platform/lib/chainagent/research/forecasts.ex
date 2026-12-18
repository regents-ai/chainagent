defmodule Chainagent.Research.Forecasts do
  @moduledoc "Forecast history and calibration for the public Pulse questions."

  alias Chainagent.Actors.System
  alias Chainagent.Research
  alias Chainagent.Research.{FeaturedReports, Forecaster}

  @opening 50

  def read do
    ids = FeaturedReports.ids()

    with {:ok, history} <- Research.list_forecasts(ids, actor: nil),
         {:ok, results} <- Research.list_resolutions(ids, actor: nil) do
      {:ok,
       %{
         history: Enum.group_by(history, & &1.chain_id),
         results: Map.new(results, &{&1.chain_id, &1})
       }}
    end
  end

  def history(data, chain),
    do:
      Map.get(data.history, chain.id, [])
      |> Enum.filter(&(&1.claim_revision == chain.claim_revision))

  def result(data, chain) do
    case data.results[chain.id] do
      %{claim_revision: revision} = result when revision == chain.claim_revision -> result
      _ -> nil
    end
  end

  def plot(data, chain, stream) do
    rows = if data, do: history(data, chain), else: []
    result = data && result(data, chain)

    agents =
      for agent <- Forecaster.agents() do
        readings = Enum.filter(rows, &(&1.agent == agent))
        last = List.last(readings)

        changes =
          for row <- readings, into: %{} do
            {row.source_id, Map.take(row, [:previous, :yes, :reason])}
          end

        %{key: agent, opening: @opening, yes: last && last.yes, changes: changes}
      end

    %{
      key: "#{chain.id}/#{chain.claim_revision}",
      agents: agents,
      stream: stream,
      result: result && result.outcome
    }
  end

  # A neutral starting point is never scored. Each saved decision has evidence.
  # Timestamp the reading even when catching up with reports from earlier dates.
  def advance(chain, history, reports, agent) do
    rows = Enum.filter(history, &(&1.agent == agent))
    seen = rows |> Enum.flat_map(& &1.inputs) |> MapSet.new()
    {known, pending} = Enum.split_with(reports, &(&1.id in seen or &1.event in seen))

    previous = List.last(rows) || %{step: 0, yes: @opening}
    advance_reports(chain, agent, previous, known, pending)
  end

  defp advance_reports(_chain, _agent, _previous, _known, []), do: :ok

  defp advance_reports(chain, agent, previous, known, [report | rest]) do
    with {:ok, next} <- record(chain, agent, previous, known, report) do
      advance_reports(chain, agent, next, known ++ [report], rest)
    end
  end

  defp record(chain, agent, previous, known, report) do
    with {:ok, answer} <- Forecaster.decide(agent, chain, previous, known, report) do
      attrs =
        Map.merge(answer, %{
          chain_id: chain.id,
          claim_revision: chain.claim_revision,
          agent: agent,
          previous: previous.yes,
          step: previous.step + 1,
          inputs: [report.id, report.event],
          title: report.title,
          source_id: report.id
        })

      Research.record_forecast(attrs, actor: %System{})
    end
  end

  @doc "One last pre-outcome forecast per question and agent. A void has no score."
  def calibration(data, agent) do
    samples =
      for {id, %{outcome: outcome, known_at: at, claim_revision: revision}} <- data.results,
          outcome in [:yes, :no],
          last =
            Enum.find(Enum.reverse(Map.get(data.history, id, [])), fn row ->
              row.agent == agent and row.claim_revision == revision and
                DateTime.before?(row.inserted_at, at)
            end) do
        {last.yes, if(outcome == :yes, do: 100, else: 0)}
      end

    summarize(samples)
  end

  defp summarize([]), do: %{count: 0, bins: [], brier: nil}

  defp summarize(samples) do
    bins =
      samples
      |> Enum.group_by(fn {yes, _} -> min(div(yes, 20), 4) end)
      |> Enum.sort()
      |> Enum.map(fn {bucket, values} ->
        %{
          low: bucket * 20,
          high: if(bucket == 4, do: 100, else: bucket * 20 + 19),
          count: length(values),
          expected: mean(values, &elem(&1, 0)),
          observed: mean(values, &elem(&1, 1))
        }
      end)

    %{
      count: length(samples),
      bins: bins,
      brier: mean(samples, fn {p, outcome} -> ((p - outcome) / 100) ** 2 end)
    }
  end

  defp mean(samples, fun), do: Enum.sum_by(samples, fun) / length(samples)
end
