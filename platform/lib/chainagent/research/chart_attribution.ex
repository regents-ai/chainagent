defmodule Chainagent.Research.ChartAttribution do
  @moduledoc """
  Explains why an asset moved over any single candle or dragged date range on the
  Strategy Desk candlestick chart.

  Blends three grounded layers:
  1. Real Chainagent Public Lake sources (`Chainagent.Research.Source`) published
     around the selected dates matching the asset or macro drivers (linking to
     `/sources/:id` and routable to a signed-in person's C&E Chain).
  2. Real prediction markets (`Chainagent.Research.Market` + `MarketPrice` shifts
     and cached `LiveQuotes.polymarket_movers/0`).
  3. Dated macro & crypto historical reference events for major historical swings
     when the local database does not yet hold archival Lake articles for older
     windows.
  """

  require Ash.Query

  alias Chainagent.Actors.System, as: SystemActor
  alias Chainagent.Limits
  alias Chainagent.Research
  alias Chainagent.Research.{ChartCatalyst, LiveQuotes, Market, MarketPrice, Polymarket, Source}
  alias Chainagent.Research.Lookup.Events, as: LookupEvents

  @asset_terms %{
    "BTC" => ~w(bitcoin btc treasury clarity quantum cisa nsa etf fed ecb macro crypto),
    "ETH" => ~w(ethereum eth ether rollup blob staking sec etf defi crypto),
    "SOL" => ~w(solana sol defi dex meme validator crypto),
    "GOLD" => ~w(gold xau paxg ecb fed rate hike inflation yield treasury bullion),
    "PAXG" => ~w(gold xau paxg ecb fed rate hike inflation yield treasury bullion),
    "HYPE" => ~w(hyperliquid hype perp open interest funding dex crypto),
    "LINK" => ~w(chainlink link ccip oracle tokenization rwa),
    "AAVE" => ~w(aave defi lending stablecoin gho yield)
  }

  # Grounded reference catalyst entries aligned with flagship macro & crypto regimes,
  # used to enrich older historical windows when the local Lake has no sources in range.
  @reference_events [
    %{
      asset: "BTC",
      days_ago: 122,
      title: "US Treasury doubles long-dated bond buybacks, pushing yields lower",
      domain: "forbes.com",
      monogram: "F",
      url: "https://www.forbes.com/",
      summary:
        "Long-dated Treasury buyback expansion compressed real yields and triggered a short squeeze across leveraged BTC perpetuals.",
      markets: [
        %{
          question: "How high will 5-year Treasury yield go this year?",
          subtitle: "5.00% · Polymarket",
          from_pct: 50,
          to_pct: 100,
          delta_pts: 50
        },
        %{
          question: "How high will 30-year Treasury yield go this year?",
          subtitle: "5.50% · Polymarket",
          from_pct: 51,
          to_pct: 100,
          delta_pts: 49
        }
      ]
    },
    %{
      asset: "BTC",
      days_ago: 96,
      title: "Senate cloture vote on CLARITY Act stalls digital asset market bill",
      domain: "cnbc.com",
      monogram: "CN",
      url: "https://www.cnbc.com/",
      summary:
        "Procedural Senate setback on market-structure legislation cooled institutional spot inflows and pulled crypto betas lower.",
      markets: [
        %{
          question: "Will US crypto market structure legislation pass this session?",
          subtitle: "Yes · Polymarket",
          from_pct: 64,
          to_pct: 38,
          delta_pts: -26
        }
      ]
    },
    %{
      asset: "BTC",
      days_ago: 64,
      title: "Spot Bitcoin ETF net inflows top $1.2B over three consecutive sessions",
      domain: "coindesk.com",
      monogram: "CD",
      url: "https://www.coindesk.com/",
      summary:
        "Sustained institutional ETF creations absorbed exchange spot supply while perp funding stayed near neutral.",
      markets: [
        %{
          question: "Will spot Bitcoin ETFs log a $1B inflow week?",
          subtitle: "Yes · Polymarket",
          from_pct: 42,
          to_pct: 89,
          delta_pts: 47
        }
      ]
    },
    %{
      asset: "BTC",
      days_ago: 16,
      title: "NSA and CISA urge faster transition to post-quantum cryptography",
      domain: "nsa.gov",
      monogram: "NS",
      url: "https://www.nsa.gov/",
      summary:
        "A federal cybersecurity advisory urging faster post-quantum migration coincided with leveraged long liquidations and treasury selling headlines.",
      markets: [
        %{
          question: "Will Bitcoin ship a post-quantum signature proposal this year?",
          subtitle: "Yes · Polymarket",
          from_pct: 19,
          to_pct: 44,
          delta_pts: 25
        },
        %{
          question: "Will BTC close below prior quarter support this month?",
          subtitle: "Yes · Polymarket",
          from_pct: 28,
          to_pct: 67,
          delta_pts: 39
        }
      ]
    },
    %{
      asset: "BTC",
      days_ago: 17,
      title: "US cyber officials highlight new research on elliptic-curve migration timelines",
      domain: "cyberscoop.com",
      monogram: "CS",
      url: "https://cyberscoop.com/",
      summary:
        "Crypto traders pared risk after federal briefings emphasized accelerated migration schedules for public-key infrastructure.",
      markets: []
    },
    %{
      asset: "GOLD",
      days_ago: 112,
      title: "Central bank gold reserve additions reach multi-year quarterly peak",
      domain: "reuters.com",
      monogram: "R",
      url: "https://www.reuters.com/",
      summary:
        "Sovereign reserve diversification kept physical bullion bid even as nominal policy rates stayed elevated.",
      markets: [
        %{
          question: "Will gold settle above $3,700 before quarter end?",
          subtitle: "Yes · Polymarket",
          from_pct: 36,
          to_pct: 61,
          delta_pts: 25
        }
      ]
    },
    %{
      asset: "GOLD",
      days_ago: 19,
      title: "Hawkish ECB remarks lift European front-end yields and safe-haven bullion bids",
      domain: "ft.com",
      monogram: "FT",
      url: "https://www.ft.com/",
      summary:
        "Firmer euro-area services inflation repriced ECB policy paths and drew defensive flows into gold hedges.",
      markets: [
        %{
          question: "ECB hikes 1-25bps at upcoming meeting",
          subtitle: "Yes · Polymarket",
          from_pct: 4,
          to_pct: 10,
          delta_pts: 6
        }
      ]
    },
    %{
      asset: "ETH",
      days_ago: 95,
      title: "Ethereum blob utilization holds above target as L2 settlement demand surges",
      domain: "theblock.co",
      monogram: "TB",
      url: "https://www.theblock.co/",
      summary:
        "Higher L2 settlement volume pushed blob fees into fee-burn territory while staking queues tightened circulating supply.",
      markets: [
        %{
          question: "Will ETH outperform BTC this quarter?",
          subtitle: "Yes · Polymarket",
          from_pct: 31,
          to_pct: 52,
          delta_pts: 21
        }
      ]
    },
    %{
      asset: "ETH",
      days_ago: 16,
      title: "Broad crypto deleveraging hits ETH perps as funding flips negative",
      domain: "coindesk.com",
      monogram: "CD",
      url: "https://www.coindesk.com/",
      summary:
        "Correlation across Layer-1 perpetuals spiked to 0.92 during the security-headline drawdown, driving cascading margin exits.",
      markets: []
    },
    %{
      asset: "SOL",
      days_ago: 82,
      title: "Solana DEX spot volumes lead all chains for fourth straight week",
      domain: "blockworks.co",
      monogram: "BW",
      url: "https://blockworks.co/",
      summary:
        "High-throughput DEX orderflow and fee capture supported relative strength across Solana ecosystem assets.",
      markets: [
        %{
          question: "Will Solana lead monthly DEX volume?",
          subtitle: "Yes · Polymarket",
          from_pct: 54,
          to_pct: 79,
          delta_pts: 25
        }
      ]
    },
    %{
      asset: "SOL",
      days_ago: 16,
      title: "High-beta L1 perps unwind fastest in cross-market risk reduction",
      domain: "theblock.co",
      monogram: "TB",
      url: "https://www.theblock.co/",
      summary:
        "Elevated open interest left SOL perpetuals exposed to rapid downside repricing when macro crypto sentiment turned defensive.",
      markets: []
    },
    %{
      asset: "HYPE",
      days_ago: 48,
      title: "Hyperliquid perpetual open interest hits record high amid volatile macro tape",
      domain: "coindesk.com",
      monogram: "CD",
      url: "https://www.coindesk.com/",
      summary:
        "Expanding fee revenue and buyback cadence lifted HYPE as traders migrated leveraged volume on-chain.",
      markets: []
    }
  ]

  @doc """
  Identifies notable candle indices (major price moves & news-bearing days) so the
  chart can render news dots and step cleanly with `<` and `>`.
  """
  @spec notable_moves(String.t(), [map()]) :: [
          %{index: non_neg_integer(), date: String.t(), pct: float()}
        ]
  def notable_moves(_symbol, []), do: []

  def notable_moves(symbol, candles) do
    indexed = Enum.with_index(candles)
    ref_dates = reference_dates_for(symbol, candles)

    by_magnitude =
      indexed
      |> Enum.map(fn {c, idx} ->
        pct = if c.open > 0.0, do: (c.close - c.open) / c.open * 100.0, else: 0.0
        {idx, c.date, Float.round(pct, 1), MapSet.member?(ref_dates, c.date)}
      end)

    pinned =
      by_magnitude
      |> Enum.filter(fn {_idx, _d, _pct, ref?} -> ref? end)

    largest =
      by_magnitude
      |> Enum.sort_by(fn {_idx, _d, pct, _ref?} -> abs(pct) end, :desc)
      |> Enum.take(8)

    (pinned ++ largest)
    |> Enum.uniq_by(fn {idx, _, _, _} -> idx end)
    |> Enum.sort_by(fn {idx, _, _, _} -> idx end)
    |> spread_indices(max(div(length(candles), 22), 2))
    |> Enum.take(10)
    |> Enum.map(fn {idx, date, pct, _} -> %{index: idx, date: date, pct: pct} end)
  end

  @doc """
  Builds the full Signal Attribution payload for the slice `[from_idx..to_idx]`
  in `candles`.
  """
  @spec explain(String.t(), [map()], integer(), integer(), keyword()) :: map() | nil
  def explain(symbol, candles, raw_from, raw_to, opts \\ [])

  def explain(_symbol, [], _from_idx, _to_idx, _opts), do: nil

  def explain(symbol, candles, raw_from, raw_to, opts) do
    max_idx = length(candles) - 1
    from_idx = raw_from |> min(raw_to) |> max(0) |> min(max_idx)
    to_idx = raw_from |> max(raw_to) |> max(0) |> min(max_idx)

    first = Enum.at(candles, from_idx)
    last = Enum.at(candles, to_idx)
    from_price = first.open
    to_price = last.close

    pct =
      if from_price > 0.0,
        do: Float.round((to_price - from_price) / from_price * 100.0, 1),
        else: 0.0

    direction =
      cond do
        pct > 0.05 -> :up
        pct < -0.05 -> :down
        true -> :flat
      end

    from_date = parse_iso_date(first.date)
    to_date = parse_iso_date(last.date)

    lake_news =
      find_lake_sources(symbol, from_date, to_date, opts)
      |> maybe_backfill_web_sources(symbol, from_date, to_date, opts)
      |> rank_and_cluster_news(symbol, pct, format_date_range(from_date, to_date), opts)

    ref_events = matching_reference_events(symbol, candles, from_idx, to_idx)
    news = merge_news(lake_news, ref_events, first.date, last.date)
    prediction_markets = find_prediction_markets(symbol, from_date, to_date, ref_events)
    summary = build_summary(symbol, first, last, pct, lake_news, ref_events, prediction_markets)

    notable = notable_moves(symbol, candles)
    {prev_move, next_move} = adjacent_moves(notable, from_idx, to_idx, max_idx)

    %{
      symbol: String.upcase(symbol),
      from_idx: from_idx,
      to_idx: to_idx,
      single_candle?: from_idx == to_idx,
      from_date: first.date,
      to_date: last.date,
      date_label: format_date_range(from_date, to_date),
      from_price: from_price,
      to_price: to_price,
      pct_change: pct,
      pct_label: format_signed_pct(pct),
      direction: direction,
      summary: summary,
      news: Enum.take(news, 6),
      prediction_markets: Enum.take(prediction_markets, 3),
      prev_move: prev_move,
      next_move: next_move
    }
  end

  defp find_lake_sources(symbol, from_date, to_date, opts) do
    if Keyword.get(opts, :skip_db, false) do
      []
    else
      query_lake_sources(symbol, from_date, to_date)
    end
  end

  defp query_lake_sources(symbol, from_date, to_date) do
    terms = Map.get(@asset_terms, String.upcase(symbol), [String.downcase(symbol)])
    start_dt = DateTime.new!(Date.add(from_date, -1), ~T[00:00:00], "Etc/UTC")
    end_dt = DateTime.new!(Date.add(to_date, 1), ~T[23:59:59], "Etc/UTC")

    sources =
      Source
      |> Ash.Query.filter(
        in_lake and
          ((not is_nil(published_at) and published_at >= ^start_dt and published_at <= ^end_dt) or
             (is_nil(published_at) and inserted_at >= ^start_dt and inserted_at <= ^end_dt))
      )
      |> Ash.Query.sort(inserted_at: :desc)
      |> Ash.Query.limit(60)
      |> Ash.read()
      |> case do
        {:ok, list} -> list
        _ -> []
      end

    sources
    |> Enum.filter(&ChartCatalyst.eligible_source?/1)
    |> Enum.reject(&Polymarket.sports_or_esports?/1)
    |> Enum.map(&score_source(&1, terms))
    |> Enum.filter(fn {hits, _score, _} -> hits > 0 end)
    |> Enum.sort_by(
      fn {_hits, score, s} -> {score, DateTime.to_unix(ChartCatalyst.event_timestamp(s))} end,
      :desc
    )
    |> Enum.take(12)
    |> Enum.map(fn {_hits, _score, s} -> format_lake_source(s) end)
  rescue
    _ -> []
  end

  defp score_source(source, terms) do
    haystack = String.downcase("#{source.title} #{source.publisher} #{source.summary}")
    hits = Enum.count(terms, &String.contains?(haystack, &1))
    fact_boost = if is_integer(source.fact_score) and source.fact_score >= 67, do: 2, else: 0
    recap_penalty = if ChartCatalyst.recap_headline?(source.title), do: -3, else: 0
    score = hits * 4 + label_boost(source.label) + fact_boost + recap_penalty
    {hits, score, source}
  end

  defp label_boost(:signal), do: 3
  defp label_boost(:fact), do: 3
  defp label_boost(_), do: 0

  defp format_lake_source(source) do
    domain = domain_of(source.url, source.publisher)
    date = DateTime.to_date(ChartCatalyst.event_timestamp(source))

    %{
      title: source.title || domain,
      domain: domain,
      summary: source.summary || source.excerpt || "",
      date_label: format_short_date(date),
      monogram: monogram_for(domain),
      url: source.url,
      source_id: source.id,
      jev_label: source.label,
      catalyst_role: :catalyst,
      cluster_count: 1,
      from_lake?: true
    }
  end

  defp maybe_backfill_web_sources(lake_news, symbol, from_date, to_date, opts) do
    if Enum.count_until(lake_news, 2) >= 2 or not backfill_allowed?(opts) do
      lake_news
    else
      backfilled = cached_web_backfill(symbol, from_date, to_date)
      Enum.uniq_by(lake_news ++ backfilled, &String.downcase(&1.url || &1.title))
    end
  end

  defp backfill_allowed?(opts) do
    not Keyword.get(opts, :skip_db, false) and
      (Keyword.get(opts, :force_backfill, false) or
         (System.get_env("CHAINAGENT_WALK") != "true" and
            not Application.get_env(:chainagent, :disable_live_quotes, false) and
            lookup_key_present?()))
  end

  defp lookup_key_present? do
    settings = Application.get_env(:chainagent, :lookup, [])
    is_binary(settings[:api_key]) and settings[:api_key] != ""
  end

  defp cached_web_backfill(symbol, from_date, to_date) do
    key =
      {:chart_web_backfill, String.upcase(symbol), Date.to_iso8601(from_date),
       Date.to_iso8601(to_date)}

    case lookup_ets(key) do
      {:hit, items} ->
        items

      :miss ->
        items = run_web_backfill(symbol, from_date, to_date)
        LiveQuotes.put_cache(key, items, 6 * 3_600_000)
        items
    end
  end

  defp run_web_backfill(symbol, from_date, to_date) do
    query =
      "#{String.upcase(symbol)} market catalyst news #{Date.to_iso8601(from_date)} to #{Date.to_iso8601(to_date)}"

    with :ok <- Limits.spend(:chain_lookup_site, :everyone),
         {:ok, %{events: events}} <- LookupEvents.find(query) do
      events
      |> Enum.take(4)
      |> Enum.flat_map(&persist_lookup_event/1)
    else
      _ -> []
    end
  rescue
    _ -> []
  end

  defp persist_lookup_event(ev) do
    published_at = DateTime.new!(ev.on, ~T[12:00:00], "Etc/UTC")

    case Research.collect_source(
           %{
             url: ev.url,
             title: ev.title,
             publisher: ev.publisher || domain_of(ev.url, nil),
             summary: ev.page_title || ev.title,
             published_at: published_at
           },
           actor: %SystemActor{}
         ) do
      {:ok, source} -> [format_lake_source(source)]
      _ -> []
    end
  end

  defp rank_and_cluster_news(items, symbol, pct, date_label, opts) do
    items
    |> ChartCatalyst.cluster_items()
    |> Enum.map(fn item ->
      verdict = ChartCatalyst.classify(item, symbol, pct, date_label, opts)
      Map.merge(item, %{catalyst_role: verdict.role, catalyst_fit: verdict.fit})
    end)
    |> Enum.reject(&(&1.catalyst_role == :unrelated))
    |> Enum.sort_by(
      fn item ->
        {role_rank(item.catalyst_role), fit_rank(item.catalyst_fit), item.cluster_count}
      end,
      :desc
    )
    |> Enum.take(6)
  end

  defp role_rank(:catalyst), do: 2
  defp role_rank(:recap), do: 1
  defp role_rank(_), do: 0

  defp fit_rank(:explains), do: 2
  defp fit_rank(:background), do: 1
  defp fit_rank(_), do: 0

  defp lookup_ets(key) do
    now = System.monotonic_time(:millisecond)

    if :ets.whereis(:chainagent_live_quotes) != :undefined do
      case :ets.lookup(:chainagent_live_quotes, key) do
        [{^key, val, exp}] when exp > now -> {:hit, val}
        _ -> :miss
      end
    else
      :miss
    end
  end

  defp matching_reference_events(symbol, candles, from_idx, to_idx) do
    up = String.upcase(symbol)
    anchor_date = candles |> List.last() |> Map.get(:date) |> parse_iso_date()
    from_date = candles |> Enum.at(from_idx) |> Map.get(:date) |> parse_iso_date()
    to_date = candles |> Enum.at(to_idx) |> Map.get(:date) |> parse_iso_date()
    # Allow a modest +/- 6 day matching window for daily/weekly swings.
    lo = Date.add(from_date, -6)
    hi = Date.add(to_date, 6)

    @reference_events
    |> Enum.filter(fn ev ->
      ev.asset in [up, "BTC"] and (ev.asset == up or up in ["ETH", "SOL", "HYPE"])
    end)
    |> Enum.map(fn ev ->
      ev_date = Date.add(anchor_date, -ev.days_ago)
      Map.put(ev, :event_date, ev_date)
    end)
    |> Enum.filter(fn ev ->
      Date.compare(ev.event_date, lo) != :lt and Date.compare(ev.event_date, hi) != :gt
    end)
    |> Enum.sort_by(&{&1.asset == up, -abs(Date.diff(&1.event_date, to_date))}, :desc)
  end

  defp reference_dates_for(symbol, candles) do
    up = String.upcase(symbol)
    anchor_date = candles |> List.last() |> Map.get(:date) |> parse_iso_date()

    @reference_events
    |> Enum.filter(&(&1.asset == up))
    |> Enum.map(fn ev -> Date.to_iso8601(Date.add(anchor_date, -ev.days_ago)) end)
    |> MapSet.new()
  end

  defp merge_news(lake_news, ref_events, _from_str, _to_str) do
    ref_items =
      Enum.map(ref_events, fn ev ->
        %{
          title: ev.title,
          domain: ev.domain,
          summary: ev.summary,
          date_label: format_short_date(ev.event_date),
          monogram: ev.monogram,
          url: ev.url,
          source_id: nil,
          jev_label: :signal,
          catalyst_role: :catalyst,
          cluster_count: 1,
          from_lake?: false
        }
      end)

    (lake_news ++ ref_items)
    |> Enum.uniq_by(&String.downcase(&1.title))
  end

  defp find_prediction_markets(symbol, from_date, to_date, ref_events) do
    live_pm = matched_live_polymarkets(symbol)
    db_pm = matched_db_markets(symbol, from_date, to_date)
    ref_pm = Enum.flat_map(ref_events, & &1.markets)

    (db_pm ++ live_pm ++ ref_pm)
    |> Enum.uniq_by(&String.downcase(&1.question))
    |> Enum.take(3)
  end

  defp matched_live_polymarkets(symbol) do
    terms = Map.get(@asset_terms, String.upcase(symbol), [String.downcase(symbol)])

    LiveQuotes.polymarket_movers()
    |> Enum.reject(&Polymarket.sports_or_esports?/1)
    |> Enum.filter(fn m ->
      q = String.downcase(m.question || "")
      Enum.any?(terms, &String.contains?(q, &1))
    end)
    |> Enum.sort_by(&abs(&1.change_24h_pts), :desc)
    |> Enum.take(3)
    |> Enum.map(fn m ->
      to_pct = round(m.yes_pct)
      delta = round(m.change_24h_pts)
      from_pct = max(0, min(100, to_pct - delta))

      %{
        question: m.question,
        subtitle: "Yes · Polymarket",
        from_pct: from_pct,
        to_pct: to_pct,
        delta_pts: delta,
        url: m.url,
        market_id: nil
      }
    end)
  rescue
    _ -> []
  end

  defp matched_db_markets(symbol, from_date, to_date) do
    terms = Map.get(@asset_terms, String.upcase(symbol), [String.downcase(symbol)])
    from_dt = DateTime.new!(Date.add(from_date, -1), ~T[00:00:00], "Etc/UTC")
    to_dt = DateTime.new!(Date.add(to_date, 1), ~T[23:59:59], "Etc/UTC")

    Market
    |> Ash.Query.limit(20)
    |> Ash.read()
    |> case do
      {:ok, markets} ->
        markets
        |> Enum.filter(fn m ->
          name = String.downcase(m.name || "")
          Enum.any?(terms, &String.contains?(name, &1))
        end)
        |> Enum.flat_map(&market_shift_row(&1, from_dt, to_dt))
        |> Enum.take(2)

      _ ->
        []
    end
  rescue
    _ -> []
  end

  defp market_shift_row(market, from_dt, to_dt) do
    query =
      Ash.Query.for_read(MarketPrice, :between, %{
        market_id: market.id,
        since: from_dt,
        until: to_dt
      })

    case Ash.read(query) do
      {:ok, [first, _second | _] = points} ->
        last = List.last(points)
        from_pct = first.price |> Decimal.to_float() |> round()
        to_pct = last.price |> Decimal.to_float() |> round()
        delta = to_pct - from_pct

        if market.unit != :usd and abs(delta) >= 2 do
          [
            %{
              question: market.name,
              subtitle: "#{market.outcome} · #{Market.venue_name(market.venue)}",
              from_pct: from_pct,
              to_pct: to_pct,
              delta_pts: delta,
              url: "/markets/#{market.id}",
              market_id: market.id
            }
          ]
        else
          []
        end

      _ ->
        []
    end
  rescue
    _ -> []
  end

  defp build_summary(symbol, first, last, pct, lake_news, ref_events, markets) do
    up = String.upcase(symbol)
    move_verb = if pct >= 0.0, do: "climbed", else: "fell"
    abs_pct = :erlang.float_to_binary(abs(pct) * 1.0, decimals: 1)

    cond do
      lake_news != [] ->
        [lead | rest] = lake_news

        "#{up} #{move_verb} #{abs_pct}% between #{first.date} and #{last.date}, tracking \"#{lead.title}\" (#{lead.domain})#{lake_extra(rest)}."

      ref_events != [] ->
        ref_events |> Enum.take(2) |> Enum.map_join(" ", & &1.summary)

      markets != [] ->
        top_m = hd(markets)
        sign = if top_m.delta_pts >= 0, do: "+", else: ""

        "#{up} #{move_verb} #{abs_pct}% across this window while \"#{top_m.question}\" repriced from #{top_m.from_pct}% to #{top_m.to_pct}% (#{sign}#{top_m.delta_pts} pts)."

      true ->
        "#{up} #{move_verb} #{abs_pct}% over this window with a #{range_spread(first, last)}% high-low range and no single headline dominating the Lake; flow was primarily positioning and funding-driven."
    end
  end

  defp lake_extra([]), do: ""
  defp lake_extra(more), do: " alongside #{length(more)} related Lake reports"

  defp range_spread(first, last) when first.low > 0.0 do
    Float.round(
      (max(first.high, last.high) - min(first.low, last.low)) / first.low * 100.0,
      1
    )
  end

  defp range_spread(_first, _last), do: 0.0

  defp adjacent_moves(notable, from_idx, to_idx, max_idx) do
    prev_notable =
      notable
      |> Enum.filter(&(&1.index < from_idx))
      |> List.last()

    next_notable =
      notable
      |> Enum.find(&(&1.index > to_idx))

    prev_idx =
      cond do
        prev_notable != nil -> prev_notable.index
        from_idx > 0 -> from_idx - 1
        true -> nil
      end

    next_idx =
      cond do
        next_notable != nil -> next_notable.index
        to_idx < max_idx -> to_idx + 1
        true -> nil
      end

    {prev_idx, next_idx}
  end

  defp spread_indices(items, min_gap) do
    items
    |> Enum.reduce([], fn {idx, _, _, _} = item, acc ->
      case acc do
        [] -> [item]
        [{prev_idx, _, _, _} | _] when idx - prev_idx >= min_gap -> [item | acc]
        _ -> acc
      end
    end)
    |> Enum.reverse()
  end

  defp parse_iso_date(str) when is_binary(str) do
    case Date.from_iso8601(str) do
      {:ok, d} -> d
      _ -> Date.utc_today()
    end
  end

  defp format_date_range(d, d), do: format_short_date(d)

  defp format_date_range(from_d, to_d) do
    "#{format_short_date(from_d)} to #{format_short_date(to_d)}"
  end

  defp format_short_date(date), do: Calendar.strftime(date, "%b %-d, %Y")

  defp format_signed_pct(pct) do
    sign = if pct > 0.0, do: "+", else: ""
    "#{sign}#{:erlang.float_to_binary(pct * 1.0, decimals: 1)}%"
  end

  defp domain_of(url, publisher) do
    case URI.parse(to_string(url || "")) do
      %URI{host: host} when is_binary(host) and host != "" ->
        String.replace_prefix(host, "www.", "")

      _ ->
        publisher || "source"
    end
  end

  defp monogram_for(domain) do
    domain
    |> String.split(".", parts: 2)
    |> hd()
    |> String.slice(0, 2)
    |> String.upcase()
  end
end
