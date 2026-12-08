defmodule Chainagent.Research.DailySweep do
  @moduledoc """
  Durable, checkpointed market-research sweep inspired by `pi-durable-news-agent`.

  Each run persists a `Chainagent.Research.SweepRun` row and checkpoints progress
  across three phases so restarts or transient provider errors never duplicate cards:

    1. **Gather**: ensures starter `DataCatalog` feeds exist in `research_streams`,
       collects active due RSS/Atom/GitHub feeds, scans live **Polymarket** catalyst
       movers, and scans live **Hyperliquid** perp movers (price & funding moves),
       recording new events idempotently into `Chainagent.Research.Source`.
    2. **Score**: counts Jev 3-axis Hype/Fact/Signal classifications (handled by
       `Source`'s AshOban `:label` queue whenever an OpenRouter key is configured).
    3. **Rank & Alert**: runs `Chainagent.Research.AlertEvaluator.evaluate_all/0` so
       threshold alerts and webhooks fire immediately against fresh sweep data.
  """

  require Ash.Query

  alias Chainagent.Actors.System
  alias Chainagent.Research

  alias Chainagent.Research.{
    AlertEvaluator,
    DataCatalog,
    Hyperliquid,
    LiveQuotes,
    MarketPrice,
    Polymarket,
    PushDispatcher,
    Source
  }

  @system %System{}
  @hl_min_move_pct 3.0
  @hl_min_funding_apr 30.0
  @pm_min_move_pts 4.0
  @pm_min_volume_usd 250_000.0

  @doc """
  Runs one durable sweep. Accepts `trigger: :cron | :manual`, `bootstrap: boolean()`,
  and `now: DateTime.t()`.
  """
  @spec run(keyword()) :: {:ok, struct()} | {:error, term()}
  def run(opts \\ []) do
    trigger = Keyword.get(opts, :trigger, :cron)
    bootstrap? = Keyword.get(opts, :bootstrap, true)
    skip_streams? = Keyword.get(opts, :skip_streams, false)
    now = Keyword.get(opts, :now, DateTime.utc_now())

    with {:ok, sweep} <-
           Research.start_sweep_run(%{trigger: trigger, checkpoint: %{}}, actor: @system) do
      try do
        do_sweep(sweep, bootstrap?, skip_streams?, now)
      rescue
        error ->
          _ =
            Research.fail_sweep_run(
              sweep,
              %{error_message: Exception.message(error) |> String.slice(0, 480)},
              actor: @system
            )

          {:error, error}
      end
    end
  end

  defp do_sweep(sweep, bootstrap?, skip_streams?, now) do
    checkpoint = sweep.checkpoint || %{}

    if bootstrap? and not skip_streams? and not Map.get(checkpoint, "bootstrapped", false) do
      bootstrap_starter_streams()
    end

    checkpoint = Map.put(checkpoint, "bootstrapped", true)

    {streams_checked, feed_items} =
      if skip_streams?, do: {0, 0}, else: gather_due_streams(checkpoint)

    checkpoint = Map.put(checkpoint, "streams_done", true)

    {:ok, sweep} =
      Research.checkpoint_sweep_run(
        sweep,
        %{
          phase: :gather,
          checkpoint: checkpoint,
          sources_checked: streams_checked,
          items_gathered: feed_items
        },
        actor: @system
      )

    pm_count = gather_polymarket_movers(now)
    hl_count = gather_hyperliquid_movers(now)
    total_gathered = feed_items + pm_count + hl_count

    checkpoint =
      checkpoint
      |> Map.put("polymarket_done", true)
      |> Map.put("hyperliquid_done", true)

    {:ok, sweep} =
      Research.checkpoint_sweep_run(
        sweep,
        %{
          phase: :score,
          checkpoint: checkpoint,
          sources_checked: streams_checked + 2,
          items_gathered: total_gathered,
          polymarket_movers: pm_count,
          hyperliquid_movers: hl_count
        },
        actor: @system
      )

    scored_today = count_scored_today(now)
    {:ok, alerts_triggered} = AlertEvaluator.evaluate_all(now: now)

    summary =
      "Checked #{streams_checked} feeds plus Polymarket and Hyperliquid: " <>
        "#{total_gathered} new events (#{pm_count} Polymarket, #{hl_count} Hyperliquid), " <>
        "#{scored_today} Jev-scored today, #{alerts_triggered} alerts fired."

    with {:ok, completed} <-
           Research.complete_sweep_run(
             sweep,
             %{
               checkpoint: Map.put(checkpoint, "done", true),
               sources_checked: streams_checked + 2,
               items_gathered: total_gathered,
               items_scored: scored_today,
               polymarket_movers: pm_count,
               hyperliquid_movers: hl_count,
               alerts_triggered: alerts_triggered,
               summary: String.slice(summary, 0, 480)
             },
             actor: @system
           ) do
      _ = PushDispatcher.fanout_sweep(completed, now)
      {:ok, completed}
    end
  end

  defp bootstrap_starter_streams do
    existing_urls =
      case Research.list_streams(actor: @system) do
        {:ok, list} -> MapSet.new(list, & &1.url)
        _ -> MapSet.new()
      end

    for entry <- DataCatalog.list(),
        entry.default_selected? or entry.key in ["the_block", "hn_frontpage"],
        not MapSet.member?(existing_urls, entry.url) do
      _ =
        Research.add_stream(
          %{name: entry.name, url: entry.url, kind: entry.kind},
          actor: @system
        )
    end

    :ok
  end

  defp gather_due_streams(_checkpoint) do
    case Research.list_streams(actor: @system) do
      {:ok, streams} ->
        active = Enum.filter(streams, &(&1.state == :active))
        before_count = count_recent_sources()

        if active != [] do
          _ =
            Ash.bulk_update(active, :collect, %{},
              actor: @system,
              strategy: :stream,
              return_errors?: false
            )
        end

        after_count = count_recent_sources()
        {length(active), max(after_count - before_count, 0)}

      _ ->
        {0, 0}
    end
  end

  defp gather_polymarket_movers(now) do
    day = DateTime.to_date(now) |> Date.to_iso8601()

    case Polymarket.top_movers(limit: 24) do
      {:ok, markets} ->
        LiveQuotes.put_cache(:pm_movers, markets)

        candidates =
          markets
          |> Enum.reject(&sports_market?/1)
          |> Enum.filter(fn m ->
            abs(m.change_24h_pts) >= @pm_min_move_pts or m.volume_24h_usd >= @pm_min_volume_usd
          end)
          |> Enum.sort_by(&{abs(&1.change_24h_pts), &1.volume_24h_usd}, :desc)
          |> Enum.take(5)

        Enum.count(candidates, fn m ->
          url = "#{m.url}?day=#{day}"
          record_daily_event(url, pm_title(m), "Polymarket", pm_summary(m), now)
        end)

      _ ->
        0
    end
  end

  defp gather_hyperliquid_movers(now) do
    day = DateTime.to_date(now) |> Date.to_iso8601()

    case Hyperliquid.all_markets() do
      {:ok, markets} ->
        LiveQuotes.put_cache(:hl_all, Map.new(markets, &{&1.symbol, &1}))

        candidates =
          markets
          |> Enum.filter(fn q ->
            q.volume_24h_usd >= 5_000_000.0 and
              (abs(q.change_24h_pct) >= @hl_min_move_pct or
                 abs(q.funding_apr) >= @hl_min_funding_apr)
          end)
          |> Enum.sort_by(&abs(&1.change_24h_pct), :desc)
          |> Enum.take(6)

        Enum.count(candidates, fn q ->
          url = "#{q.url}?day=#{day}"
          record_daily_event(url, hl_title(q), "Hyperliquid", hl_summary(q), now)
        end)

      _ ->
        0
    end
  end

  defp record_daily_event(url, title, publisher, summary, now) do
    case Research.get_source_by_url(url, actor: @system) do
      {:ok, nil} ->
        case Research.collect_source(
               %{
                 url: url,
                 title: String.slice(title, 0, 290),
                 publisher: publisher,
                 summary: String.slice(summary, 0, 950),
                 published_at: now
               },
               actor: @system
             ) do
          {:ok, _src} -> true
          _ -> false
        end

      _ ->
        false
    end
  end

  defp pm_title(m) do
    delta =
      if abs(m.change_24h_pts) >= 0.5 do
        sign = if m.change_24h_pts > 0, do: "+", else: ""
        " (#{sign}#{:erlang.float_to_binary(m.change_24h_pts * 1.0, decimals: 1)}pt 24h)"
      else
        ""
      end

    "Polymarket: #{m.name} at #{m.outcome} #{MarketPrice.figure(m.price, :percent)}#{delta}"
  end

  defp pm_summary(m) do
    vol_m = :erlang.float_to_binary(m.volume_24h_usd / 1_000_000.0, decimals: 2)

    "Live Polymarket market odds: #{m.outcome} #{MarketPrice.figure(m.price, :percent)}, " <>
      "24h volume $#{vol_m}M, 24h shift #{m.change_24h_pts} percentage points."
  end

  defp hl_title(q) do
    sign = if q.change_24h_pct > 0, do: "+", else: ""
    pct = :erlang.float_to_binary(q.change_24h_pct * 1.0, decimals: 1)
    "Hyperliquid $#{q.symbol} #{sign}#{pct}% to #{MarketPrice.figure(q.mark_px, :usd)}"
  end

  defp hl_summary(q) do
    vol_m = :erlang.float_to_binary(q.volume_24h_usd / 1_000_000.0, decimals: 1)
    fund = :erlang.float_to_binary(q.funding_apr * 1.0, decimals: 1)

    "Hyperliquid #{q.symbol}-USD perp mark #{MarketPrice.figure(q.mark_px, :usd)} " <>
      "(#{q.change_24h_pct}% 24h), annualized funding #{fund}% APR, 24h notional volume $#{vol_m}M."
  end

  defp sports_market?(%{slug: slug, name: name}) do
    s = String.downcase("#{slug} #{name}")

    Regex.match?(
      ~r/\b(nfl|nba|mlb|nhl|ncaa|ufc|fifa|vs\.|super bowl|world series|premier league)\b/,
      s
    )
  end

  defp count_recent_sources do
    since = DateTime.add(DateTime.utc_now(), -48, :hour)

    Source
    |> Ash.Query.filter(in_lake and inserted_at >= ^since)
    |> Ash.count!(actor: @system)
  end

  defp count_scored_today(now) do
    start_of_day = DateTime.new!(DateTime.to_date(now), ~T[00:00:00])

    Source
    |> Ash.Query.filter(not is_nil(labelled_at) and labelled_at >= ^start_of_day)
    |> Ash.count!(actor: @system)
  end
end
