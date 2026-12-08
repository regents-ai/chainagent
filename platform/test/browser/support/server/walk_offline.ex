defmodule Chainagent.WalkOffline do
  @moduledoc """
  The browser walk's server never leaves the machine. With `CHAINAGENT_WALK` set
  (playwright.config.ts), every request the server makes through Req comes here
  first: one to this machine goes ahead, each Regent site's published tool list,
  IndexNow's receipt of the site's pages and a chain owner's lookup (two events
  on news.example.com, as OpenRouter answers) are answered here, and any other is
  written to the walk's list of outside requests and refused by raising, so a
  quick call fails the walk as surely as one that holds a connection open.

  Every request through the safe client for addresses someone supplied
  (`RegentHttp.Public`) comes here too (`request/3`): the walk's sources on
  news.example.com are answered as the site reads a source's page, a link ending
  in `-gone` as a page that site no longer has, and one ending in `.xml` as a news
  feed listing the Lake's four walk items (`lake_items/0`); Polymarket's two public
  APIs are answered for the walk's markets, each slug starting `walk-` an open
  market whose Yes price stood at 37% (markets.spec.ts), and its market search
  finds `walk-lookup-<last word>` for any words (lookup.spec.ts); any other is
  refused the same way.
  """

  @this_machine ["127.0.0.1", "localhost", "::1"]

  # The addresses `Chainagent.SiteTools` reads each site's tools from.
  @tool_lists [
    "https://regents.sh/capabilities.json",
    "https://patchbay.help/forum/capabilities",
    "https://techtree.sh/capabilities.json",
    "https://autolaunch.sh/capabilities.json",
    "https://keyfleet.ai/capabilities.json"
  ]

  def run(%Req.Request{url: %URI{host: host}} = request) when host in @this_machine,
    do: Req.Finch.run(request)

  def run(%Req.Request{method: :get, url: url} = request) do
    if URI.to_string(url) in @tool_lists,
      do: {request, Req.Response.json(%{"tools" => tools(url.host)})},
      else: refuse(:get, url)
  end

  def run(%Req.Request{method: :post, url: %URI{host: "api.indexnow.org"}} = request),
    do: {request, Req.Response.new(status: 202)}

  def run(%Req.Request{method: :post, url: %URI{host: "openrouter.ai", path: "/api/v1/chat/completions"}} = request) do
    %{"messages" => messages} = request.body |> IO.iodata_to_binary() |> JSON.decode!()
    %{"role" => "user", "content" => words} = List.last(messages)
    {request, Req.Response.json(found(words))}
  end

  def run(%Req.Request{method: method, url: url}), do: refuse(method, url)

  # The events every lookup finds, `{slug, title, days_ago}`, each reported on
  # news.example.com at `walk-lookup-<slug>` (lookup.spec.ts).
  @found [
    {"pilots", "Canal pilots walk out over night shifts", 30},
    {"berths", "Port stops loading at four berths", 27}
  ]

  # A chain owner's lookup, answered as OpenRouter answers one: the events as the
  # model's JSON, each page it cites, and the words looked up as the topic the
  # market search uses, so each check finds a market of its own.
  defp found(words) do
    today = Date.utc_today()

    events =
      for {slug, title, days_ago} <- @found do
        %{
          "title" => title,
          "on" => today |> Date.add(-days_ago) |> Date.to_iso8601(),
          "url" => "https://news.example.com/walk-lookup-#{slug}",
          "publisher" => "Walk News"
        }
      end

    cited =
      for %{"url" => url, "title" => title} <- events,
          do: %{"type" => "url_citation", "url_citation" => %{"url" => url, "title" => title}}

    content = JSON.encode!(%{"topic" => words, "events" => events})

    %{
      "choices" => [%{"message" => %{"role" => "assistant", "content" => content, "annotations" => cited}}],
      "usage" => %{"cost" => 0}
    }
  end

  @page """
  <!doctype html>
  <html>
    <head>
      <meta property="og:site_name" content="Walk News">
      <meta name="description" content="A report the walk's own server answers with, read once by the site.">
    </head>
    <body><article><p>The walk's report.</p></article></body>
  </html>
  """

  @lake_items [
    {"strike", "Dock workers strike at the north harbour",
     "Crews walked off at dawn; the port authority says loading has stopped at four berths.",
     {:fact, :event}},
    {"ships", "Ships queue outside the harbour",
     "Twelve vessels are waiting at anchor, the most since spring.", {:signal, :early_sign}},
    {"rumour", "Harbour to close for a month, posts claim",
     "Posts shared widely say the harbour will close; the port authority has not said so.",
     {:hype, :repetition}},
    {"tide", "Tide tables for the week", "The harbour master's tide tables for the week.", nil}
  ]

  @doc """
  The Lake's walk items, `{slug, title, summary, {label, reason}}` (nil for one not
  labelled yet), as sign_in.exs seeds them.
  """
  def lake_items, do: @lake_items

  def request(:get, "https://news.example.com/" <> path, _opts) do
    cond do
      String.ends_with?(path, "-gone") ->
        {:ok, %{status: 404, headers: [], body: ""}}

      String.ends_with?(path, ".xml") ->
        {:ok, %{status: 200, headers: [{"content-type", "application/rss+xml"}], body: feed()}}

      true ->
        {:ok, %{status: 200, headers: [{"content-type", "text/html"}], body: @page}}
    end
  end

  def request(:get, "https://gamma-api.polymarket.com/markets?slug=walk-" <> name, _opts) do
    market = %{
      "slug" => "walk-" <> name,
      "question" => "Will the canal reopen by December, #{name}?",
      "closed" => false,
      "outcomes" => JSON.encode!(["Yes", "No"]),
      "outcomePrices" => JSON.encode!(["0.585", "0.415"]),
      "oneDayPriceChange" => 0.15,
      "volume24hr" => 420_000,
      "clobTokenIds" => JSON.encode!(["walk-#{name}-yes", "walk-#{name}-no"]),
      "endDate" => "2026-12-31T12:00:00Z"
    }

    {:ok, %{status: 200, headers: [{"content-type", "application/json"}], body: JSON.encode!([market])}}
  end

  def request(:get, "https://gamma-api.polymarket.com/markets?" <> query, _opts) do
    params = URI.decode_query(query)

    body =
      case params["slug"] do
        slug when is_binary(slug) and slug != "" ->
          [
            %{
              "slug" => slug,
              "question" => "Will #{slug} resolve Yes by year end?",
              "active" => true,
              "closed" => false,
              "outcomes" => JSON.encode!(["Yes", "No"]),
              "outcomePrices" => JSON.encode!(["0.62", "0.38"]),
              "oneDayPriceChange" => 0.08,
              "volume24hr" => 250_000
            }
          ]

        _ ->
          [
            %{
              "slug" => "walk-harbour",
              "question" => "Will the north harbour reopen by December 31?",
              "active" => true,
              "closed" => false,
              "outcomes" => JSON.encode!(["Yes", "No"]),
              "outcomePrices" => JSON.encode!(["0.585", "0.415"]),
              "oneDayPriceChange" => 0.15,
              "volume24hr" => 850_000
            },
            %{
              "slug" => "fed-rate-cut-december",
              "question" => "Will the Fed cut rates by 25 bps in December?",
              "active" => true,
              "closed" => false,
              "outcomes" => JSON.encode!(["Yes", "No"]),
              "outcomePrices" => JSON.encode!(["0.71", "0.29"]),
              "oneDayPriceChange" => 0.09,
              "volume24hr" => 1_450_000
            }
          ]
      end

    {:ok, %{status: 200, headers: [{"content-type", "application/json"}], body: JSON.encode!(body)}}
  end

  def request(:get, "https://data-api.polymarket.com/positions?" <> _query, _opts) do
    positions = [
      %{
        "slug" => "fed-rate-cut-december",
        "title" => "Will the Fed cut rates by 25 bps in December?",
        "outcome" => "Yes",
        "size" => 120.0
      }
    ]

    {:ok, %{status: 200, headers: [{"content-type", "application/json"}], body: JSON.encode!(positions)}}
  end

  def request(:post, "https://api.hyperliquid.xyz/info", opts) do
    payload = opts |> Keyword.get(:body, "{}") |> IO.iodata_to_binary() |> JSON.decode!()
    {:ok, %{status: 200, headers: [{"content-type", "application/json"}], body: JSON.encode!(hl_reply(payload))}}
  end

  def request(:post, "https://hooks.example.com/" <> _path, _opts) do
    {:ok, %{status: 200, headers: [{"content-type", "application/json"}], body: ~s({"ok":true})}}
  end

  def request(:get, "https://app.hyperliquid.xyz/trade/" <> _symbol, _opts) do
    {:ok, %{status: 200, headers: [{"content-type", "text/html"}], body: @page}}
  end

  def request(:get, "https://polymarket.com/" <> _path, _opts) do
    {:ok, %{status: 200, headers: [{"content-type", "text/html"}], body: @page}}
  end

  def request(:get, "https://gamma-api.polymarket.com/public-search?" <> query, _opts) do
    %{"q" => words} = URI.decode_query(query)
    name = "lookup-" <> (words |> String.split() |> List.last())

    market = %{
      "slug" => "walk-" <> name,
      "question" => "Will the canal reopen by December, #{name}?",
      "active" => true,
      "closed" => false,
      "outcomes" => JSON.encode!(["Yes", "No"])
    }

    {:ok,
     %{
       status: 200,
       headers: [{"content-type", "application/json"}],
       body: JSON.encode!(%{"events" => [%{"markets" => [market]}]})
     }}
  end

  def request(:get, "https://clob.polymarket.com/prices-history?" <> query, _opts) do
    %{"market" => "walk-" <> _token, "startTs" => start} = URI.decode_query(query)
    history = [%{"t" => String.to_integer(start), "p" => 0.37}]

    {:ok,
     %{status: 200, headers: [{"content-type", "application/json"}], body: JSON.encode!(%{"history" => history})}}
  end

  def request(method, url, _opts), do: refuse(method, URI.parse(url))

  defp hl_reply(%{"type" => "metaAndAssetCtxs"}) do
    universe = [
      %{"name" => "BTC", "szDecimals" => 5, "maxLeverage" => 40},
      %{"name" => "ETH", "szDecimals" => 4, "maxLeverage" => 25},
      %{"name" => "SOL", "szDecimals" => 2, "maxLeverage" => 20},
      %{"name" => "HYPE", "szDecimals" => 2, "maxLeverage" => 10},
      %{"name" => "LINK", "szDecimals" => 1, "maxLeverage" => 10},
      %{"name" => "AAVE", "szDecimals" => 2, "maxLeverage" => 10}
    ]

    ctxs = [
      %{"markPx" => "96420.5", "prevDayPx" => "94200.0", "funding" => "0.000012", "dayNtlVlm" => "1450000000", "openInterest" => "82000"},
      %{"markPx" => "3412.25", "prevDayPx" => "3510.0", "funding" => "0.000010", "dayNtlVlm" => "920000000", "openInterest" => "310000"},
      %{"markPx" => "218.40", "prevDayPx" => "204.10", "funding" => "0.000018", "dayNtlVlm" => "510000000", "openInterest" => "1800000"},
      %{"markPx" => "34.80", "prevDayPx" => "31.20", "funding" => "0.000025", "dayNtlVlm" => "310000000", "openInterest" => "4200000"},
      %{"markPx" => "24.15", "prevDayPx" => "23.40", "funding" => "0.000009", "dayNtlVlm" => "120000000", "openInterest" => "2500000"},
      %{"markPx" => "265.10", "prevDayPx" => "258.00", "funding" => "0.000011", "dayNtlVlm" => "95000000", "openInterest" => "420000"}
    ]

    [%{"universe" => universe}, ctxs]
  end

  defp hl_reply(%{"type" => "clearinghouseState"}) do
    %{
      "assetPositions" => [
        %{"position" => %{"coin" => "ETH", "szi" => "2.5"}},
        %{"position" => %{"coin" => "HYPE", "szi" => "-120.0"}}
      ]
    }
  end

  defp hl_reply(%{"type" => "spotClearinghouseState"}) do
    %{"balances" => [%{"coin" => "USDC", "total" => "1200.0"}, %{"coin" => "SOL", "total" => "15.0"}]}
  end

  defp hl_reply(%{"type" => "candleSnapshot"}) do
    now_ms = :os.system_time(:millisecond)
    [%{"t" => now_ms - 3_600_000, "c" => "3412.25"}]
  end

  defp hl_reply(_), do: %{}

  defp feed do
    items =
      Enum.map_join(@lake_items, fn {slug, title, summary, _label} ->
        "<item><title>#{title}</title><link>https://news.example.com/walk-lake-#{slug}</link>" <>
          "<description>#{summary}</description></item>"
      end)

    ~s(<?xml version="1.0"?><rss version="2.0"><channel><title>Walk News</title>#{items}</channel></rss>)
  end

  # Three tools for each site: one for every page, one for its home page and one
  # for another page.
  defp tools(host) do
    for {verb, scope} <- [{"browse", "site"}, {"search", "/"}, {"post", "/forum"}] do
      %{
        "name" => "#{verb}_#{String.replace(host, ".", "_")}",
        "title" => "#{String.capitalize(verb)} #{host}",
        "description" => "The #{verb} tool #{host} offers agents.",
        "scope" => scope
      }
    end
  end

  defp refuse(method, url) do
    outside = "#{method |> to_string() |> String.upcase()} #{url.scheme}://#{url.host}#{url.path}"

    File.write!(
      Application.fetch_env!(:chainagent, :walk_outside_file),
      outside <> "\n",
      [:append]
    )

    raise "the browser walk refused a request outside this machine: #{outside}"
  end
end
