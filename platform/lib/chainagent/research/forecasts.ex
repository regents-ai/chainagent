defmodule Chainagent.Research.Forecasts do
  @moduledoc "Forecast history and calibration for the public Pulse questions."

  alias Chainagent.Actors.System
  alias Chainagent.Research
  alias Chainagent.Research.{FeaturedReports, Forecaster}

  @opening 50

  def read(ids \\ FeaturedReports.ids()) do
    ids = Enum.uniq(ids)

    if ids == [] do
      {:ok, %{history: %{}, results: %{}}}
    else
      with {:ok, history} <- Research.list_forecasts(ids, actor: nil),
           {:ok, results} <- Research.list_resolutions(ids, actor: nil) do
        {:ok,
         %{
           history: Enum.group_by(history, & &1.chain_id),
           results: Map.new(results, &{&1.chain_id, &1})
         }}
      end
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
    closes_on = FeaturedReports.closes_on(chain)
    closed? = FeaturedReports.closed?(chain) || not is_nil(result)

    %{
      key: "#{chain.id}/#{chain.claim_revision}",
      agents: Enum.map(Forecaster.agents(), &agent_plot(&1, rows, result)),
      stream: stream,
      closed: closed?,
      closes_on: closes_on && Date.to_iso8601(closes_on),
      status: Atom.to_string(FeaturedReports.status(chain, result)),
      result: result && result.outcome,
      result_url: result && result.url,
      result_at: result && Calendar.strftime(result.known_at, "%d %b · %H:%M UTC")
    }
  end

  defp agent_plot(agent, rows, result) do
    readings = Enum.filter(rows, &(&1.agent == agent))
    last = readings |> pre_outcome_readings(result) |> List.last()

    changes =
      Map.new(readings, fn row ->
        verdict = reading_verdict(row, result)

        {row.source_id,
         row
         |> Map.take([:previous, :yes, :reason])
         |> Map.put(:verdict, verdict && Atom.to_string(verdict))
         |> Map.put(:after_result, after_result?(row, result))}
      end)

    %{
      key: agent,
      opening: @opening,
      yes: last && last.yes,
      brier: single_brier(last, result),
      right_call: right_call?(last, result),
      changes: changes
    }
  end

  @doc """
  Scores every forecast-moving source on a resolved question against the actual
  outcome (`:yes` or `:no`), grouping reports into accurate, inaccurate, neutral,
  and post-result buckets plus a per-publisher accuracy breakdown.
  """
  def source_scorecard(data, chain, reports \\ []) do
    result = data && result(data, chain)
    rows = if data, do: history(data, chain), else: []

    case result do
      %{outcome: outcome} when outcome in [:yes, :no] ->
        source_meta = source_metadata_index(chain, reports)
        # Prefer the Direct policy when both agents read a source, falling back to Context.
        entries = build_scorecard_entries(rows, result, source_meta)

        %{
          outcome: outcome,
          accurate:
            entries
            |> Enum.filter(&(&1.verdict == :accurate))
            |> Enum.sort_by(&{abs(&1.delta), -DateTime.to_unix(&1.inserted_at)}, :desc),
          inaccurate:
            entries
            |> Enum.filter(&(&1.verdict == :inaccurate))
            |> Enum.sort_by(&{abs(&1.delta), -DateTime.to_unix(&1.inserted_at)}, :desc),
          neutral: Enum.filter(entries, &(&1.verdict == :neutral)),
          after_result: Enum.filter(entries, &(&1.verdict == :after_result)),
          publishers: publisher_rollup(entries),
          by_source_id: Map.new(entries, &{&1.source_id, &1})
        }

      _ ->
        nil
    end
  end

  defp pre_outcome_readings(readings, %{outcome: outcome, known_at: %DateTime{} = at})
       when outcome in [:yes, :no] do
    Enum.filter(readings, &DateTime.before?(&1.inserted_at, at))
  end

  defp pre_outcome_readings(readings, _), do: readings

  defp after_result?(row, %{known_at: %DateTime{} = at}),
    do: not DateTime.before?(row.inserted_at, at)

  defp after_result?(_row, _), do: false

  defp reading_verdict(_row, nil), do: nil
  defp reading_verdict(_row, %{outcome: :void}), do: nil

  defp reading_verdict(row, %{outcome: outcome} = result) when outcome in [:yes, :no] do
    if after_result?(row, result) do
      :after_result
    else
      delta = row.yes - row.previous
      target = if outcome == :yes, do: 1, else: -1

      cond do
        delta == 0 -> :neutral
        delta * target > 0 -> :accurate
        true -> :inaccurate
      end
    end
  end

  defp single_brier(%{yes: yes}, %{outcome: outcome}) when outcome in [:yes, :no] do
    actual = if outcome == :yes, do: 100, else: 0
    Float.round(((yes - actual) / 100) ** 2, 4)
  end

  defp single_brier(_, _), do: nil

  defp right_call?(%{yes: yes}, %{outcome: :yes}), do: yes > 50
  defp right_call?(%{yes: yes}, %{outcome: :no}), do: yes < 50
  defp right_call?(_, _), do: nil

  defp source_metadata_index(chain, reports) do
    cited =
      for node <- Map.get(chain, :nodes, []),
          citation <- Map.get(node, :citations, []),
          s = citation.source,
          not is_nil(s),
          do: {s.id, meta_for_source(s, node.event_on)}

    feed =
      for s <- reports,
          not is_nil(s),
          do: {s.id, meta_for_source(s, s.published_on)}

    Map.new(feed ++ cited)
  end

  defp meta_for_source(source, day) do
    host = URI.parse(source.url || "").host
    publisher = source.publisher || host || "Source"
    %{publisher: publisher, url: source.url, day: day || source.published_on}
  end

  defp build_scorecard_entries(rows, result, source_meta) do
    target = if result.outcome == :yes, do: 1, else: -1

    rows
    |> Enum.group_by(& &1.source_id)
    |> Enum.map(fn {source_id, group} ->
      lead = Enum.find(group, &(&1.agent == :direct)) || hd(group)
      delta = lead.yes - lead.previous
      verdict = reading_verdict(lead, result)
      meta = Map.get(source_meta, source_id, %{publisher: "Source", url: nil, day: nil})

      %{
        source_id: source_id,
        title: lead.title,
        publisher: meta.publisher,
        url: meta.url,
        day: meta.day,
        agent: lead.agent,
        previous: lead.previous,
        yes: lead.yes,
        delta: delta,
        toward_truth: if(verdict == :after_result, do: 0, else: delta * target),
        reason: lead.reason,
        verdict: verdict,
        inserted_at: lead.inserted_at
      }
    end)
  end

  defp publisher_rollup(entries) do
    entries
    |> Enum.reject(&(&1.verdict == :after_result))
    |> Enum.group_by(& &1.publisher)
    |> Enum.map(fn {publisher, items} ->
      %{
        publisher: publisher,
        accurate: Enum.count(items, &(&1.verdict == :accurate)),
        inaccurate: Enum.count(items, &(&1.verdict == :inaccurate)),
        neutral: Enum.count(items, &(&1.verdict == :neutral)),
        total: length(items),
        net_toward_truth: Enum.sum_by(items, & &1.toward_truth)
      }
    end)
    |> Enum.sort_by(&{&1.net_toward_truth, &1.accurate, -&1.inaccurate}, :desc)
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
