defmodule Chainagent.Research.FeaturedReports do
  @moduledoc """
  Public reporting for Pulse's five editorial questions. The sweep brings
  candidate stories into the Lake. Only dated reports classified from the
  article or the publisher's feed join the graph, never as owner revisions.
  """
  require Ash.Query
  require Logger

  alias Chainagent.Actors.System
  alias Chainagent.Research
  alias Chainagent.Research.{Source, StreamFeed}

  @questions [
    {"8823e278-ede7-44b6-aabe-ec5811bed75d", :film, ~D[2026-12-22]},
    {"8b611c48-c5f8-46ff-bef5-6107cd166610", :compute, ~D[2027-04-01]},
    {"a582234c-ea36-45d9-a45e-889e86114ed9", :fed, ~D[2027-01-27]},
    {"d5ac2e7f-cfb7-472a-ae21-dbeefbf5ebc3", :models, ~D[2026-12-31]},
    {"9e526f8e-cb3f-4845-b17a-1773ccd5e3fe", :bitcoin, ~D[2027-01-01]}
  ]

  @feeds [
    {:film, "Deadline", "https://deadline.com/v/box-office/feed/"},
    {:film, "Variety", "https://variety.com/v/film/box-office/feed/"},
    {:compute, "Data Center Dynamics", "https://www.datacenterdynamics.com/en/rss/"},
    {:compute, "The Next Platform", "https://www.nextplatform.com/feed/"},
    {:compute, "AWS", "https://aws.amazon.com/about-aws/whats-new/recent/feed/"},
    {:fed, "Federal Reserve", "https://www.federalreserve.gov/feeds/press_monetary.xml"},
    {:fed, "BEA", "https://apps.bea.gov/rss/rss.xml"},
    {:fed, "BLS", "https://www.bls.gov/feed/cpi.rss"},
    {:fed, "BLS", "https://www.bls.gov/feed/ppi.rss"},
    {:fed, "BLS", "https://www.bls.gov/feed/empsit.rss"},
    {:fed, "BLS", "https://www.bls.gov/feed/jolts.rss"},
    {:models, "Google", "https://blog.google/products/gemini/rss/"},
    {:models, "OpenAI", "https://openai.com/news/rss.xml"},
    {:models, "TechCrunch", "https://techcrunch.com/category/artificial-intelligence/feed/"},
    {:bitcoin, "The Block", "https://www.theblock.co/rss.xml"},
    {:bitcoin, "CoinDesk", "https://www.coindesk.com/arc/outboundfeeds/rss/"}
  ]

  def closes_on(id), do: Enum.find_value(@questions, fn {key, _, day} -> key == id && day end)
  def closed?(id), do: Date.after?(Date.utc_today(), closes_on(id))

  def ids, do: Enum.map(@questions, &elem(&1, 0))
  def topic(id), do: Enum.find_value(@questions, fn {key, topic, _} -> key == id && topic end)

  # Match the publisher's own article URL as well as the subject. A mention
  # in a summary, a hypothetical result or another market's odds don't qualify.
  @domains Map.new(@feeds, fn {topic, _, url} ->
             host = URI.parse(url).host
             {if(host == "apps.bea.gov", do: "www.bea.gov", else: host), topic}
           end)

  defp candidate(%{title: title, url: url}) do
    topic = @domains[URI.parse(url).host]

    if topic && relevant?(topic, title) &&
         not Regex.match?(
           ~r/\?|prediction market|polymarket|\bodds\b|forecast|\bcould\b|\bmay\b|on track|bound for|poised to|what to expect|preview:|box office preview|points? to|opinion|here.s why|reportedly/iu,
           title
         ),
       do: topic
  end

  defp relevant?(:film, t),
    do:
      Regex.match?(~r/\bdoomsday\b/i, t) and
        Regex.match?(
          ~r/\$\d|ticket sales|presales|domestic|previews|opening day|theater count/i,
          t
        )

  defp relevant?(:fed, t),
    do:
      Regex.match?(
        ~r/FOMC statement|minutes of the Federal Open Market Committee|personal income and outlays|CPI for all items|PPI for final demand|payroll employment|job openings/i,
        t
      )

  defp relevant?(:compute, t),
    do:
      Regex.match?(
        ~r/\b(H100|H200|B200|B300|CoreWeave|Rubin|GPUs?|AI data cent(?:er|re))\b/i,
        t
      ) and
        Regex.match?(
          ~r/capacity|power|price|rental|contract|opens? |launch|available|approv|shortage|expand|deliver|now supports/i,
          t
        )

  defp relevant?(:models, t),
    do:
      Regex.match?(
        ~r/\b(GPT[-‑ ]?\d+|Gemini [0-9]+|Claude (Opus|Sonnet|Fable)|Mistral \d|DeepSeek|Text Arena|language model|AI model)\b/i,
        t
      ) and
        Regex.match?(
          ~r/introduc|releas|launch|rolls out|available|leaderboard|debuts|unveils/i,
          t
        ) and
        not Regex.match?(~r/image|audio|video|vision|voice|speech|robot/i, t)

  defp relevant?(:bitcoin, t),
    do:
      Regex.match?(~r/\b(bitcoin|BTC)\b/i, t) and
        Regex.match?(
          ~r/flows?|redemption|holdings|purchases?|buys|sells|acquires|liquidat|outage|hack|approved|upgrade proposal|hashrate|difficulty/i,
          t
        )

  @doc "Collect only new matching public articles, using the Lake's normal label budget."
  def collect(now, streams) do
    today = DateTime.to_date(now)

    case Research.list_public_chains_listed(ids(), actor: nil) do
      {:ok, chains} -> collect_public(now, today, streams, chains)
      {:error, _} -> 0
    end
  end

  defp collect_public(now, today, streams, chains) do
    public = MapSet.new(chains, & &1.id)

    topics =
      for {id, topic, until} <- @questions,
          MapSet.member?(public, id),
          not Date.after?(today, until),
          do: topic

    # Leave paused streams alone and reuse successful reads from this interval.
    registered =
      for stream <- streams,
          stream.state == :paused ||
            (stream.collected_at && DateTime.diff(now, stream.collected_at) < 900),
          into: MapSet.new(),
          do: stream.url

    feeds =
      for {topic, _, url} = feed <- @feeds,
          topic in topics,
          not MapSet.member?(registered, String.trim_trailing(url, "/")),
          do: feed

    entries =
      feeds
      |> Task.async_stream(&read_feed(&1, now),
        max_concurrency: 3,
        timeout: 15_000,
        on_timeout: :kill_task
      )
      |> Enum.flat_map(fn
        {:ok, items} -> items
        {:exit, _} -> []
      end)
      |> Enum.uniq_by(& &1.url)

    save_new(entries)
    length(feeds)
  end

  defp save_new([]), do: :ok

  defp save_new(entries) do
    urls = Enum.map(entries, & &1.url)

    known =
      Source
      |> Ash.Query.for_read(:read, %{}, actor: %System{})
      |> Ash.Query.filter(url in ^urls)
      |> Ash.Query.select([:url])
      |> Ash.read!(actor: %System{})
      |> MapSet.new(& &1.url)

    for entry <- entries, not MapSet.member?(known, entry.url) do
      case Research.collect_source(entry, actor: %System{}) do
        {:ok, _} -> :ok
        {:error, _} -> Logger.warning("Could not collect reporting from #{entry.publisher}")
      end
    end
  end

  defp read_feed({topic, publisher, url}, now) do
    case StreamFeed.read(url, 50) do
      {:ok, feed} ->
        for %{published_at: %DateTime{} = at, summary: summary} = entry <- feed.entries,
            is_binary(summary),
            DateTime.diff(now, at) in 0..604_800,
            candidate(entry) == topic,
            do: Map.put(entry, :publisher, publisher)

      {_, reason} ->
        Logger.warning("Reporting feed #{publisher} unavailable (#{reason})")
        []
    end
  end

  @doc "Read all five questions in one public query, alongside the authored entries."
  def recent do
    today = Date.utc_today()
    publishers = Enum.map(@feeds, &elem(&1, 1))
    feed_urls = Enum.map(@feeds, fn {_, _, url} -> String.trim_trailing(url, "/") end)

    query =
      Ash.Query.filter(
        Source,
        (publisher in ^publishers or stream.url in ^feed_urls) and date_source == :feed and
          not is_nil(published_at) and
          label == :fact and label_basis in [:feed, :page] and is_nil(market_id) and
          not is_nil(summary)
      )

    with {:ok, page} <-
           Research.list_lake_days(Date.add(today, -30), today,
             actor: nil,
             query: query,
             page: [limit: 300]
           ) do
      reports =
        for report <- page.results,
            topic = candidate(report),
            {_, ^topic, until} <- @questions,
            not Date.after?(report.published_on, until),
            do: {topic, report}

      {:ok, Enum.group_by(reports, &elem(&1, 0), &elem(&1, 1))}
    end
  end

  def recent_for(chain) do
    with {:ok, by_topic} <- recent(), do: {:ok, for_chain(chain, by_topic)}
  end

  @doc "Exclude cited links and repeat coverage of the same observation."
  def for_chain(%{visibility: :public} = chain, by_topic) do
    topic = topic(chain.id)
    select_reports(chain, topic, Map.get(by_topic, topic, [])) |> Enum.take(-12)
  end

  def for_chain(_, _), do: []

  defp select_reports(_, _, []), do: []

  defp select_reports(chain, topic, reports) do
    cited = for n <- chain.nodes, c <- n.citations, into: MapSet.new(), do: c.source_id

    events =
      for n <- chain.nodes,
          n.title,
          into: MapSet.new(),
          do: observation(topic, n.title, n.event_on)

    reports
    |> Enum.reject(&MapSet.member?(cited, &1.id))
    |> Enum.sort_by(& &1.published_at, {:desc, DateTime})
    |> Enum.uniq_by(&observation(topic, &1.title, &1.published_on))
    |> Enum.reject(&MapSet.member?(events, observation(topic, &1.title, &1.published_on)))
    |> Enum.reverse()
  end

  # These citations have a specific role in the published questions. A page
  # for checking the result later and a local forecast are not observations.
  # The vendor announcement documents a release, not its eventual ranking.
  @fund_flow "2079428a-302c-4256-a347-ae9bb35214a1"
  @editorial %{
    {"c9050f06-b299-4b03-bb29-b5deee639413", ~D[2026-12-17]} => :context,
    {"d471a03b-0cc5-46ac-98f4-d8f252dd2a56", ~D[2026-12-17]} => :context,
    {"6326b89b-f945-4172-91e3-49a953153e92", ~D[2026-12-11]} => :report,
    # Checked against the publishers, including two that declined a page preview.
    {"7051fcd9-640c-476c-903f-4a2eadba4f60", ~D[2026-12-15]} => :report,
    {"aafcb664-e8ea-41af-a9dd-cabd891022ba", ~D[2026-12-17]} => :report,
    {"cd09d234-c44d-4492-bc55-7aa26272b798", ~D[2026-11-12]} => :report,
    {"c3dde0cd-43f9-42c4-9851-0416143e754c", ~D[2026-12-17]} => :report,
    # Spot ETF redemptions are fund flows, distinct from the price in the headline.
    {@fund_flow, ~D[2026-12-16]} => :report
  }

  def group(%{kind: :series}), do: :market

  def group(node) do
    roles = for citation <- node.citations, s = citation.source, do: role(s, node.event_on)

    cond do
      :market in roles -> :market
      :report in roles -> :report
      true -> :context
    end
  end

  defp role(source, day) do
    cond do
      market_source?(source) -> :market
      is_nil(day) or Date.after?(day, Date.utc_today()) -> :context
      role = @editorial[{source.id, day}] -> role
      source.label == :fact and source.label_basis in [:page, :feed] -> :report
      true -> :context
    end
  end

  @doc "Identifies market data on Pulse and in the graph, including links awaiting a label."
  def market_source?(source) do
    host = String.downcase(URI.parse(source.url).host || "")

    source.market_id != nil or (source.label_reason == :market_move and source.id != @fund_flow) or
      String.downcase(source.publisher || "") in ~w(polymarket kalshi hyperliquid) or
      Enum.any?(~w(polymarket.com kalshi.com hyperliquid.xyz), fn domain ->
        host == domain or String.ends_with?(host, "." <> domain)
      end)
  end

  # Use the same public evidence as the graph, before its display limits.
  # Process by arrival, so a late publication never revises an earlier estimate.
  def evidence(chain, by_topic) do
    topic = topic(chain.id)

    authored =
      for n <- chain.nodes, group(n) == :report do
        source = Enum.find(n.citations, &(role(&1.source, n.event_on) == :report)).source
        report(topic, source, n.title || source.title, n.event_on, n.comment, n.inserted_at)
      end

    feeds =
      for s <- select_reports(chain, topic, Map.get(by_topic, topic, [])) do
        report(topic, s, s.title, s.published_on, s.summary, s.inserted_at)
      end

    (authored ++ feeds)
    |> Enum.sort_by(&{DateTime.to_unix(&1.arrived, :microsecond), &1.id})
    |> Enum.uniq_by(& &1.id)
    |> Enum.uniq_by(& &1.event)
  end

  defp report(topic, source, title, day, detail, added) do
    %{
      id: source.id,
      event: inspect(observation(topic, title, day)),
      arrived: Enum.max([added, source.labelled_at || added], DateTime),
      title: title,
      date: day,
      publisher: source.publisher || URI.parse(source.url).host,
      text: String.slice(detail || source.excerpt || source.summary || "", 0, 750)
    }
  end

  # Separate updates to the same indicator from coverage by another outlet.
  defp observation(:film, title, day) do
    cond do
      title =~ ~r/AMC/i and title =~ ~r/presale|advance/i ->
        :amc_presales

      title =~ ~r/overseas|international/i and day != nil and not Date.after?(day, ~D[2026-12-17]) ->
        :international_open

      title =~ ~r/preview/i ->
        :previews

      true ->
        {day, title}
    end
  end

  defp observation(:bitcoin, title, day) do
    cond do
      title =~ ~r/waystone/i -> {:waystone, day}
      title =~ ~r/cleanspark/i -> {:cleanspark, day}
      title =~ ~r/\bstrategy\b/i -> {:strategy, day}
      title =~ ~r/ETF|funds?/i -> {:flows, day}
      true -> {day, title}
    end
  end

  defp observation(_, title, day), do: {day, title}

  @drivers %{
    film: [
      {"Presales", ~r/presale|advance|ticket sales/i},
      {"Overseas", ~r/overseas|international|worldwide|global/i},
      {"Theaters", ~r/screening|theater|cinema/i},
      {"Household income", ~r/purchasing power/i},
      {"Domestic gross", ~r/./}
    ],
    compute: [
      {"Rental rates", ~r/Ornn|rental|rents?|hour|pricing/i},
      {"Financing", ~r/financing|loan/i},
      {"Demand", ~r/sales|revenue|orders|contracts/i},
      {"Capacity", ~r/./}
    ],
    fed: [
      {"Policy", ~r/Fed|FOMC|monetary/i},
      {"Employment", ~r/jobs?|payroll|hiring|unemployment/i},
      {"Inflation", ~r/./}
    ],
    models: [
      {"Text ranking", ~r/rating points|leaderboard|ranks? #?\d/i},
      {"Eligibility", ~r/joins Text Arena/i},
      {"OpenAI releases", ~r/\bOpenAI\b|\bGPT[- ]?\d|\bAstra\b/i},
      {"Rival releases", ~r/./}
    ],
    bitcoin: [
      {"Fund flows", ~r/funds?|ETFs?/i},
      {"Mining", ~r/miner|CleanSpark|hashrate|difficulty/i},
      {"Network", ~r/upgrade|network|outage|hack/i},
      {"Liquidations", ~r/liquidat/i},
      {"Holdings", ~r/./}
    ]
  }
  @direct %{
    film: "Domestic gross",
    compute: "Rental rates",
    fed: "Policy",
    models: "Text ranking",
    bitcoin: "Fund flows"
  }

  def factor(topic, title) do
    Enum.find_value(@drivers[topic], fn {name, pattern} -> title =~ pattern && name end)
  end

  @doc """
  Maximize the Shannon entropy of the **factor mix** in five slots.
  For fixed sample size, the next slot has greatest marginal value in the
  least represented available factor. Take the newest item from each, then
  the second newest, etc. Prefer direct measurements and recency on ties.
  This measures coverage, not information about an unresolved outcome.
  """
  def spotlight(points, topic) do
    picks =
      points
      |> Enum.reverse()
      |> Enum.filter(&(&1.group == :report))
      |> Enum.with_index()
      |> Enum.group_by(fn {p, _} -> p.factor end)
      |> Enum.flat_map(fn {factor, group} ->
        Enum.with_index(group, fn {p, age}, round ->
          {{round, factor != @direct[topic], age}, p.id}
        end)
      end)
      |> Enum.sort()
      |> Enum.take(5)
      |> Enum.map(&elem(&1, 1))

    Enum.map(points, fn
      %{group: :report} = p ->
        Map.merge(p, %{featured: p.id in picks, lead: p.id == List.first(picks)})

      p ->
        p
    end)
  end
end
