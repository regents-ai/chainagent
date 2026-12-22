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
    FeaturedReports,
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
      if skip_streams?, do: {0, 0}, else: gather_due_streams(now)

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

    {pm_count, movers_by_slug} = gather_polymarket_movers(now)
    pm_refreshed = refresh_open_polymarket_sources(now, movers_by_slug)
    hl_count = gather_hyperliquid_movers(now)
    total_gathered = feed_items + pm_count + pm_refreshed + hl_count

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

  defp gather_due_streams(now) do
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

        feeds = FeaturedReports.collect(now, streams)
        after_count = count_recent_sources()
        {length(active) + feeds, max(after_count - before_count, 0)}

      _ ->
        {0, 0}
    end
  end

  defp gather_polymarket_movers(now) do
    day = DateTime.to_date(now) |> Date.to_iso8601()

    case Polymarket.top_movers(limit: 80) do
      {:ok, markets} ->
        LiveQuotes.put_cache(:pm_movers, markets)
        movers_by_slug = Map.new(markets, &{&1.slug, &1})

        candidates =
          markets
          |> Enum.reject(&(Polymarket.sports_or_esports?(&1) or Polymarket.ended?(&1, now)))
          |> Enum.filter(fn m ->
            abs(m.change_24h_pts) >= @pm_min_move_pts or m.volume_24h_usd >= @pm_min_volume_usd
          end)
          |> Enum.sort_by(&{abs(&1.change_24h_pts), &1.volume_24h_usd}, :desc)
          |> Enum.take(5)

        markets_by_slug = listed_polymarket_ids()

        count =
          Enum.count(candidates, fn m ->
            url = "#{m.url}?day=#{day}"
            upsert_polymarket_source(url, m, now, Map.get(markets_by_slug, m.slug))
          end)

        {count, movers_by_slug}

      _ ->
        {0, %{}}
    end
  end

  @doc """
  Refreshes existing Polymarket sources on every sweep until Polymarket closes each
  contract. Open contracts keep updating today's daily snapshot and any non-dated
  contract link; once closed, the final settled odds are written once and further
  polling stops.
  """
  @spec refresh_open_polymarket_sources(DateTime.t(), %{optional(String.t()) => map()}) ::
          non_neg_integer()
  def refresh_open_polymarket_sources(now \\ DateTime.utc_now(), movers_by_slug \\ %{}) do
    since = DateTime.add(now, -90, :day)

    sources =
      Source
      |> Ash.Query.filter(inserted_at >= ^since and contains(url, "polymarket.com/market/"))
      |> Ash.Query.sort(inserted_at: :desc)
      |> Ash.Query.limit(120)
      |> Ash.read!(actor: @system)

    markets_by_slug = listed_polymarket_ids()

    sources
    |> Enum.group_by(fn s ->
      case Polymarket.slug(s.url) do
        {:ok, slug} -> slug
        :error -> nil
      end
    end)
    |> Map.delete(nil)
    |> Enum.reject(fn {_slug, rows} -> Enum.any?(rows, &finalized_pm_source?/1) end)
    |> Enum.take(25)
    |> Enum.reduce(0, fn {slug, rows}, acc ->
      quote = Map.get(movers_by_slug, slug) || LiveQuotes.polymarket_quote(slug)
      acc + sync_polymarket_slug_rows(slug, rows, quote, now, Map.get(markets_by_slug, slug))
    end)
  rescue
    _ -> 0
  end

  defp finalized_pm_source?(%{summary: summary}) when is_binary(summary),
    do: String.contains?(summary, "Closed Polymarket final")

  defp finalized_pm_source?(_), do: false

  defp sync_polymarket_slug_rows(_slug, _rows, nil, _now, _market_id), do: 0

  defp sync_polymarket_slug_rows(slug, rows, quote, now, market_id) do
    {dated, plain} = Enum.split_with(rows, &(Polymarket.snapshot_day(&1.url) != nil))

    if Polymarket.ended?(quote, now) do
      finalize_closed_pm_rows(dated, plain, quote, now, market_id)
    else
      refresh_open_pm_rows(slug, dated, plain, quote, now, market_id)
    end
  end

  defp finalize_closed_pm_rows(dated, plain, quote, now, market_id) do
    latest_dated = Enum.max_by(dated, &Polymarket.snapshot_day(&1.url), Date, fn -> nil end)
    to_finalize = Enum.uniq_by(plain ++ List.wrap(latest_dated), & &1.id)
    Enum.count(to_finalize, &refresh_existing_pm_source(&1, quote, now, market_id))
  end

  defp refresh_open_pm_rows(slug, dated, plain, quote, now, market_id) do
    plain_count = Enum.count(plain, &refresh_existing_pm_source(&1, quote, now, market_id))
    dated_count = maybe_upsert_today_pm_row(slug, dated, quote, now, market_id)
    plain_count + dated_count
  end

  defp maybe_upsert_today_pm_row(_slug, [], _quote, _now, _market_id), do: 0

  defp maybe_upsert_today_pm_row(slug, _dated, quote, now, market_id) do
    today_url = "#{Polymarket.url(slug)}?day=#{Date.to_iso8601(DateTime.to_date(now))}"
    if upsert_polymarket_source(today_url, quote, now, market_id), do: 1, else: 0
  end

  defp upsert_polymarket_source(url, quote, now, market_id) do
    title = Polymarket.snapshot_title(quote, now)
    summary = Polymarket.snapshot_summary(quote, now)

    case Research.get_source_by_url(url, actor: @system) do
      {:ok, nil} ->
        create_and_refresh_pm_source(url, title, summary, quote, now, market_id)

      {:ok, existing} ->
        refresh_existing_pm_source(existing, quote, now, market_id)

      _ ->
        false
    end
  end

  defp create_and_refresh_pm_source(url, title, summary, quote, now, market_id) do
    attrs = %{
      url: url,
      title: title,
      publisher: "Polymarket",
      summary: summary,
      published_at: now
    }

    case Research.collect_source(attrs, actor: @system) do
      {:ok, src} ->
        _ = refresh_existing_pm_source(src, quote, now, market_id)
        true

      _ ->
        false
    end
  end

  defp refresh_existing_pm_source(source, quote, now, market_id) do
    attrs = %{
      title: Polymarket.snapshot_title(quote, now),
      summary: Polymarket.snapshot_summary(quote, now),
      excerpt: Polymarket.snapshot_excerpt(quote, now),
      read_at: now,
      market_id: source.market_id || market_id
    }

    match?({:ok, _}, Research.refresh_market_source(source, attrs, actor: @system))
  end

  defp listed_polymarket_ids do
    case Research.list_markets(actor: @system) do
      {:ok, markets} ->
        for m <- markets, m.venue == :polymarket, into: %{}, do: {m.slug, m.id}

      _ ->
        %{}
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
