defmodule Chainagent.DailyStats do
  @moduledoc """
  Public, strictly aggregate 90-day daily Chainagent activity counts for
  `/api/v1/stats/daily` and the Regents System Status North Star board.

  Emits only daily UTC integers (`research_signals`, `verified_takes`,
  `trade_receipts`) with zero account IDs, handles, wallet addresses, or
  strategy details. Cached for 5 minutes in process state.
  """

  use GenServer

  alias Chainagent.Repo

  @window_days 90
  @cache_ttl_ms 300_000
  @query_timeout_ms 2_000

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Returns the cached 90-day daily aggregate stats payload."
  @spec snapshot() :: map()
  def snapshot do
    if Process.whereis(__MODULE__) do
      GenServer.call(__MODULE__, :snapshot, 5_000)
    else
      case compute() do
        {:ok, payload} -> payload
        {:error, _reason} -> empty_payload(Date.utc_today())
      end
    end
  end

  @impl true
  def init(_opts), do: {:ok, nil}

  @impl true
  def handle_call(:snapshot, _from, cached) do
    now = System.monotonic_time(:millisecond)

    case cached do
      {fetched_at, payload} when now - fetched_at < @cache_ttl_ms ->
        {:reply, payload, cached}

      _stale ->
        refresh_cache(cached, now)
    end
  end

  defp refresh_cache(cached, now) do
    case compute() do
      {:ok, payload} -> {:reply, payload, {now, payload}}
      {:error, _reason} -> {:reply, fallback_payload(cached), cached}
    end
  end

  defp fallback_payload({_ts, prev}), do: prev
  defp fallback_payload(nil), do: empty_payload(Date.utc_today())

  defp compute do
    today = Date.utc_today()
    first_day = Date.add(today, -(@window_days - 1))

    with {:ok, {signals_by_day, signals_total}} <- query_signals(first_day, today),
         {:ok, {takes_by_day, takes_total}} <- query_takes(first_day, today),
         {:ok, {receipts_by_day, receipts_total}} <- query_receipts(first_day, today) do
      days = for offset <- (@window_days - 1)..0//-1, do: Date.add(today, -offset)
      day_labels = Enum.map(days, &Date.to_iso8601/1)

      {:ok,
       %{
         "generated_at" =>
           DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601(),
         "window_days" => @window_days,
         "days" => day_labels,
         "series" => [
           %{
             "key" => "research_signals",
             "label" => "Research signals & nodes",
             "values" => Enum.map(days, &Map.get(signals_by_day, &1, 0)),
             "total_all_time" => signals_total
           },
           %{
             "key" => "verified_takes",
             "label" => "Verified takes",
             "values" => Enum.map(days, &Map.get(takes_by_day, &1, 0)),
             "total_all_time" => takes_total
           },
           %{
             "key" => "trade_receipts",
             "label" => "Trade receipts",
             "values" => Enum.map(days, &Map.get(receipts_by_day, &1, 0)),
             "total_all_time" => receipts_total
           }
         ]
       }}
    end
  rescue
    DBConnection.ConnectionError -> {:error, :db_unavailable}
    Postgrex.Error -> {:error, :db_error}
  end

  @signals_daily_sql """
  WITH combined AS (
    SELECT inserted_at::date AS day FROM chainagent_app.research_nodes
    UNION ALL
    SELECT inserted_at::date AS day FROM chainagent_app.research_feed_entries
  )
  SELECT day, COUNT(*)::bigint
  FROM combined
  WHERE day >= $1 AND day <= $2
  GROUP BY day
  """

  @signals_total_sql """
  SELECT (SELECT COUNT(*) FROM chainagent_app.research_nodes) +
         (SELECT COUNT(*) FROM chainagent_app.research_feed_entries)
  """

  @takes_daily_sql """
  SELECT COALESCE(published_at, inserted_at)::date AS day, COUNT(*)::bigint
  FROM chainagent_app.autotake_takes
  WHERE COALESCE(published_at, inserted_at)::date >= $1
    AND COALESCE(published_at, inserted_at)::date <= $2
  GROUP BY 1
  """

  @takes_total_sql "SELECT COUNT(*)::bigint FROM chainagent_app.autotake_takes"

  @receipts_daily_sql """
  SELECT COALESCE(executed_at, inserted_at)::date AS day, COUNT(*)::bigint
  FROM chainagent_app.autotake_trade_receipts
  WHERE COALESCE(executed_at, inserted_at)::date >= $1
    AND COALESCE(executed_at, inserted_at)::date <= $2
  GROUP BY 1
  """

  @receipts_total_sql "SELECT COUNT(*)::bigint FROM chainagent_app.autotake_trade_receipts"

  defp query_signals(first_day, today) do
    with {:ok, %{rows: rows}} <-
           Repo.query(@signals_daily_sql, [first_day, today],
             timeout: @query_timeout_ms,
             log: false
           ),
         {:ok, %{rows: [[total]]}} <-
           Repo.query(@signals_total_sql, [], timeout: @query_timeout_ms, log: false) do
      {:ok, {rows_by_day(rows), to_int(total)}}
    end
  end

  defp query_takes(first_day, today) do
    with {:ok, %{rows: rows}} <-
           Repo.query(@takes_daily_sql, [first_day, today],
             timeout: @query_timeout_ms,
             log: false
           ),
         {:ok, %{rows: [[total]]}} <-
           Repo.query(@takes_total_sql, [], timeout: @query_timeout_ms, log: false) do
      {:ok, {rows_by_day(rows), to_int(total)}}
    end
  end

  defp query_receipts(first_day, today) do
    with {:ok, %{rows: rows}} <-
           Repo.query(@receipts_daily_sql, [first_day, today],
             timeout: @query_timeout_ms,
             log: false
           ),
         {:ok, %{rows: [[total]]}} <-
           Repo.query(@receipts_total_sql, [], timeout: @query_timeout_ms, log: false) do
      {:ok, {rows_by_day(rows), to_int(total)}}
    end
  end

  defp rows_by_day(rows), do: Map.new(rows, fn [day, count] -> {day, to_int(count)} end)

  defp empty_payload(today) do
    days = for offset <- (@window_days - 1)..0//-1, do: Date.to_iso8601(Date.add(today, -offset))
    zeros = List.duplicate(0, @window_days)

    %{
      "generated_at" => DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601(),
      "window_days" => @window_days,
      "days" => days,
      "series" => [
        %{
          "key" => "research_signals",
          "label" => "Research signals & nodes",
          "values" => zeros,
          "total_all_time" => 0
        },
        %{
          "key" => "verified_takes",
          "label" => "Verified takes",
          "values" => zeros,
          "total_all_time" => 0
        },
        %{
          "key" => "trade_receipts",
          "label" => "Trade receipts",
          "values" => zeros,
          "total_all_time" => 0
        }
      ]
    }
  end

  defp to_int(n) when is_integer(n), do: n
  defp to_int(_other), do: 0
end
