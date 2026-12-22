defmodule Chainagent.Research.MorningBrief do
  @moduledoc """
  A rolling day of changes to watched questions. A citation, a Jev label and
  an agent's keep have different clocks. A late citation never re-dates a label.
  """
  require Ash.Query
  alias Chainagent.Research
  alias Chainagent.Research.{Polymarket, Source}

  def read(chains, matches, balances, keeps, now) do
    since = DateTime.add(now, -24, :hour)
    series = Map.new(chains, &{&1.id, Polymarket.series(&1)})

    with {:ok, arrivals} <- arrivals(series, since, now) do
      questions = Enum.map(chains, &question(&1, series[&1.id], arrivals, balances[&1.id], since))

      cited = MapSet.new(for q <- questions, s <- q.sources, do: s.id)
      kept = MapSet.new(keeps, & &1.source_id)

      signals =
        for s <- matches,
            not MapSet.member?(cited, s.id),
            not MapSet.member?(kept, s.id),
            recent?(s.inserted_at, since) or recent?(s.labelled_at, since) do
          item(s, nil, since)
        end

      decisions = Enum.map(keeps, &item(&1.source, &1, since))
      all = decisions ++ questions ++ signals
      labels = all |> Enum.flat_map(& &1.labels) |> Enum.uniq_by(& &1.id)

      updates =
        all
        |> Enum.filter(& &1.changed_at)
        |> Enum.sort_by(&priority/1, :desc)

      hours =
        labels
        |> Enum.sort_by(& &1.labelled_at, {:desc, DateTime})
        |> Enum.group_by(fn s ->
          bucket = DateTime.diff(s.labelled_at, since, :hour) |> max(0) |> min(23)
          "hour-#{bucket}"
        end)

      {:ok,
       %{
         at: now,
         updates: updates,
         labels: length(labels),
         hours: hours,
         kept: length(keeps),
         opposing: Enum.count(updates, &against_view?/1),
         additions: Enum.sum(Enum.map(questions, &length(&1.nodes))),
         private_matches: Enum.sum(Enum.map(questions, &length(&1.feeds)))
       }}
    end
  end

  # Day keys match DailySweep exactly. A related market or a different strike
  # must never be treated as a later price for this question.
  defp arrivals(series, since, now) do
    urls =
      for %{slug: slug} <- Map.values(series),
          date <- Date.range(DateTime.to_date(since), DateTime.to_date(now)),
          do: Polymarket.url(slug) <> "?day=" <> Date.to_iso8601(date)

    if urls == [] do
      {:ok, %{}}
    else
      query = Ash.Query.filter(Source, url in ^urls and inserted_at >= ^since and in_lake)

      with {:ok, records} <- Ash.read(query, actor: nil) do
        {:ok,
         Enum.group_by(records, fn s ->
           {:ok, slug} = Polymarket.slug(s.url)
           slug
         end)}
      end
    end
  end

  def agent_keeps(nil, _), do: {:ok, []}

  def agent_keeps(actor, now) do
    since = DateTime.add(now, -24, :hour)

    with {:ok, page} <-
           Research.list_keeps_in_slice(since, now,
             actor: actor,
             page: [limit: 50],
             load: [:source, :chain],
             query: [filter: [state: [not_eq: :removed], kept_by_agent_id: [is_nil: false]]]
           ) do
      {:ok, Enum.filter(page.results, & &1.source)}
    end
  end

  defp question(chain, market, arrivals, balance, since) do
    extra = if market, do: Map.get(arrivals, market.slug, []), else: []
    citations = Enum.flat_map(chain.nodes, & &1.citations)
    sources = Enum.uniq_by(extra ++ Enum.map(citations, & &1.source), & &1.id)
    labels = new_labels(sources, since)
    nodes = Enum.filter(chain.nodes, &recent?(&1.inserted_at, since))
    added = for c <- citations, recent?(c.inserted_at, since), do: c.source
    feeds = if balance, do: Enum.filter(balance.latest, &recent?(&1.inserted_at, since)), else: []

    movement =
      if market do
        [market.source | extra] |> Enum.max_by(& &1.inserted_at, DateTime) |> market_change(since)
      end

    times =
      Enum.map(nodes ++ extra ++ feeds, & &1.inserted_at) ++
        Enum.map(citations, & &1.inserted_at) ++ Enum.map(labels, & &1.labelled_at)

    changed_at = times |> Enum.filter(&recent?(&1, since)) |> Enum.max(DateTime, fn -> nil end)

    %{
      id: chain.id,
      title: chain.title,
      claim: chain.claim,
      chain: chain,
      keep: nil,
      sources: sources,
      labels: labels,
      nodes: nodes,
      feeds: feeds,
      balance: balance,
      evidence: evidence(movement, labels, added ++ extra),
      movement: movement,
      changed_at: changed_at
    }
  end

  defp item(source, keep, since) do
    labels = new_labels([source], since)

    %{
      id: if(keep, do: keep.id, else: source.id),
      title: if(keep, do: "Saved by your agent", else: source.publisher || "Matching signal"),
      claim: source.title || source.url,
      chain: nil,
      keep: keep,
      sources: [source],
      labels: labels,
      nodes: [],
      feeds: [],
      balance: nil,
      evidence: [source],
      movement: nil,
      changed_at: if(keep, do: keep.inserted_at, else: max_time(source))
    }
  end

  defp evidence(movement, labels, additions) do
    market = if movement, do: [movement.source], else: []

    (market ++ labels ++ Enum.sort_by(additions, & &1.inserted_at, {:desc, DateTime}))
    |> Enum.uniq_by(& &1.id)
  end

  defp market_change(%{label: :signal, label_reason: :market_move} = source, since) do
    with true <- recent?(source.inserted_at, since),
         %{} = move <- Polymarket.movement(source.summary) do
      Map.put(move, :source, source)
    else
      _ -> nil
    end
  end

  defp market_change(_, _), do: nil

  defp new_labels(sources, since) do
    sources
    |> Enum.filter(&(&1.label && recent?(&1.labelled_at, since)))
    |> Enum.sort_by(& &1.labelled_at, {:desc, DateTime})
  end

  defp max_time(s), do: Enum.max([s.inserted_at, s.labelled_at || s.inserted_at], DateTime)
  defp recent?(nil, _since), do: false
  defp recent?(time, since), do: DateTime.compare(time, since) != :lt

  def against_view?(%{balance: %{yes: yes, no: no}, movement: %{change: change}}),
    do: (yes - no) * change < 0

  def against_view?(_), do: false

  defp priority(row) do
    {against_view?(row), row.feeds != [], row.keep != nil,
     Enum.any?(row.nodes, & &1.via_agent_id),
     if(row.movement, do: abs(row.movement.change), else: 0),
     Enum.any?(row.labels, &(&1.label == :signal)), DateTime.to_unix(row.changed_at)}
  end
end
