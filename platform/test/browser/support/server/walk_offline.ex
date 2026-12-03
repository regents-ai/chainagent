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
      "clobTokenIds" => JSON.encode!(["walk-#{name}-yes", "walk-#{name}-no"]),
      "endDate" => "2026-12-31T12:00:00Z"
    }

    {:ok, %{status: 200, headers: [{"content-type", "application/json"}], body: JSON.encode!([market])}}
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
