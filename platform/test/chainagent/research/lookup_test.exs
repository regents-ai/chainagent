defmodule Chainagent.Research.LookupTest do
  # Invariant: a chain's owner, in person or through an agent they paired, looks
  # up possible items for that chain from some words, and nobody else does:
  # - an event is kept only when its page is one the web search returned, its
  #   link is secure, its day is a real day not after today and its title is
  #   shown text; one event a page, the first;
  # - the markets the topic's words find are the open ones, each saying whether
  #   the site lists it already;
  # - each lookup spends one of the person's day's allowance and one of the
  #   site's, and past either the model is not asked;
  # - a model that cannot be reached, or answers what cannot be read, refuses
  #   the lookup in plain words; a market search that fails leaves the events.
  # OpenRouter is `OpenRouter` below, a local server, and Polymarket is `Site`;
  # no test calls the real ones.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures

  alias Ash.Error.Changes.InvalidArgument
  alias Chainagent.{Limits, Repo, Research}

  defmodule OpenRouter do
    # Answers the words it is sent as the cases below need, telling the test
    # what it was sent.
    @moduledoc false
    @behaviour Plug

    @impl true
    def init(test), do: test

    @impl true
    def call(conn, test) do
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      asked = JSON.decode!(body)
      send(test, {:openrouter, asked, Plug.Conn.get_req_header(conn, "authorization")})

      case answer(asked) do
        {:ok, answer} ->
          conn
          |> Plug.Conn.put_resp_content_type("application/json")
          |> Plug.Conn.send_resp(200, JSON.encode!(answer))

        :outage ->
          Plug.Conn.send_resp(conn, 503, "")
      end
    end

    defp answer(%{"messages" => [_system, %{"role" => "user", "content" => words}]}) do
      case words do
        "harbour strike" -> {:ok, completion(JSON.encode!(harbour()), harbour_pages())}
        "ferry strike" -> {:ok, completion(JSON.encode!(ferry()), ferry_pages())}
        "garbled" -> {:ok, completion("Here are some events I found.", [])}
        "outage" -> :outage
      end
    end

    defp completion(content, pages) do
      %{
        "choices" => [%{"message" => %{"content" => content, "annotations" => pages}}],
        "usage" => %{"cost" => 0.0125}
      }
    end

    defp harbour do
      %{
        "topic" => "Harbour strike",
        "events" => [
          event("Dock workers walked out", "2026-11-02", "https://News.Example.com/strike?utm_source=feed"),
          event("The same page told again", "2026-11-03", "https://news.example.com/strike"),
          event("A page the search never returned", "2026-11-02", "https://made.example.com/up"),
          event("An insecure page", "2026-11-02", "http://plain.example.com/strike"),
          event("Talks resume", Date.to_iso8601(Date.add(Date.utc_today(), 1)), "https://later.example.com/talks"),
          event("Undated report", "early November", "https://undated.example.com/report"),
          event("Untitled page", "2026-11-04", "https://untitled.example.com/page"),
          event("Ships wait\noutside the harbour", "2026-11-05", "https://ships.example.com/wait")
        ]
      }
    end

    defp harbour_pages do
      [
        page("https://news.example.com/strike", "Strike begins at the port"),
        page("http://plain.example.com/strike", "Plain report"),
        page("https://later.example.com/talks", "Talks"),
        page("https://undated.example.com/report", "Undated"),
        %{"type" => "url_citation", "url_citation" => %{"url" => "https://untitled.example.com/page"}},
        page("https://ships.example.com/wait", "Ships wait")
      ]
    end

    defp ferry do
      %{
        "topic" => "Ferry strike",
        "events" => [event("Ferries stopped running", "2026-11-10", "https://ferry.example.com/stop")]
      }
    end

    defp ferry_pages, do: [page("https://ferry.example.com/stop", "Ferries stop")]

    defp event(title, on, url),
      do: %{"title" => title, "on" => on, "url" => url, "publisher" => "Harbour Post"}

    defp page(url, title),
      do: %{"type" => "url_citation", "url_citation" => %{"url" => url, "title" => title}}
  end

  defmodule Site do
    # Gamma's search for "Harbour strike": two events holding one market the
    # site lists, one it does not (twice), one closed and one inactive; its
    # search for "Ferry strike" fails. And Gamma's markets by slug, for the
    # market an admin lists.
    @moduledoc false

    def request(:get, url, opts) do
      send(self(), {:asked, url, opts})
      answer(URI.parse(url))
    end

    defp answer(%URI{host: "gamma-api.polymarket.com", path: "/public-search", query: query}) do
      case URI.decode_query(query) do
        %{"q" => "Harbour strike", "limit_per_type" => "5", "events_status" => "active"} ->
          json(%{
            "events" => [
              %{
                "markets" => [
                  market("harbour-strike-ends", "Will the harbour strike end by December?"),
                  market("harbour-strike-closed", "Will it end by October?", closed: true),
                  market("harbour-strike-idle", "Will talks start?", active: false)
                ]
              },
              %{
                "markets" => [
                  market("harbour-reopens", "Will the harbour reopen by December?"),
                  market("harbour-strike-ends", "Will the harbour strike end by December?")
                ]
              }
            ]
          })

        %{"q" => "Ferry strike"} ->
          {:ok, %{status: 500, headers: [], body: ""}}
      end
    end

    defp answer(%URI{host: "gamma-api.polymarket.com", path: "/markets", query: query}) do
      %{"slug" => slug} = URI.decode_query(query)

      json([
        Map.merge(market(slug, "Will the harbour reopen by December?"), %{
          "clobTokenIds" => JSON.encode!(["111", "222"]),
          "endDate" => "2026-12-31T12:00:00Z"
        })
      ])
    end

    defp market(slug, question, opts \\ []) do
      %{
        "slug" => slug,
        "question" => question,
        "active" => Keyword.get(opts, :active, true),
        "closed" => Keyword.get(opts, :closed, false),
        "outcomes" => JSON.encode!(["Yes", "No"])
      }
    end

    defp json(body),
      do:
        {:ok,
         %{status: 200, headers: [{"content-type", "application/json"}], body: JSON.encode!(body)}}
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    openrouter =
      start_supervised!(
        {Bandit, plug: {OpenRouter, self()}, ip: :loopback, port: 0, startup_log: false}
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(openrouter)

    restore(
      :chainagent,
      :lookup,
      Keyword.merge(Application.fetch_env!(:chainagent, :lookup),
        endpoint: "http://127.0.0.1:#{port}/",
        api_key: "test-key"
      )
    )

    restore(:regent_http, :public_client, Site)

    test = self()
    handler = "lookup-test-#{inspect(test)}"
    :telemetry.attach(handler, [:chainagent, :research, :lookup], &__MODULE__.heard/4, test)
    on_exit(fn -> :telemetry.detach(handler) end)

    {person, account} = person()
    %{person: person, account: account, chain: chain!(person)}
  end

  @doc false
  def heard(_event, measurements, metadata, test),
    do: send(test, {:lookup, measurements, metadata})

  test "keeps only the pages the search returned, secure and dated, one event a page", ctx do
    listed = list_market!("harbour-reopens")

    assert {:ok, %{events: events, streams: streams}} =
             Research.look_up(ctx.chain.id, "  harbour strike  ", actor: ctx.person)

    assert events == [
             %{
               title: "Dock workers walked out",
               on: ~D[2026-11-02],
               url: "https://news.example.com/strike",
               page_title: "Strike begins at the port",
               publisher: "Harbour Post"
             },
             %{
               title: "Ships wait outside the harbour",
               on: ~D[2026-11-05],
               url: "https://ships.example.com/wait",
               page_title: "Ships wait",
               publisher: "Harbour Post"
             }
           ]

    assert streams == [
             %{
               name: "Will the harbour strike end by December?",
               slug: "harbour-strike-ends",
               outcome: "Yes",
               url: "https://polymarket.com/market/harbour-strike-ends",
               listed?: false
             },
             %{
               name: listed.name,
               slug: "harbour-reopens",
               outcome: "Yes",
               url: listed.url,
               listed?: true
             }
           ]

    # The model was asked once, with the person's words, to search the web and
    # answer in the fixed shape; the market search used the topic's words and
    # named nobody.
    assert_received {:openrouter, asked, ["Bearer test-key"]}

    assert %{
             "model" => "openai/gpt-6-luna",
             "messages" => [%{"role" => "system"}, %{"role" => "user", "content" => "harbour strike"}],
             "tools" => [
               %{"type" => "openrouter:web_search", "parameters" => %{"engine" => "exa", "max_results" => 8}}
             ],
             "response_format" => %{"type" => "json_schema", "json_schema" => %{"strict" => true}}
           } = asked

    refute_received {:openrouter, _asked, _auth}

    assert_received {:asked,
                     "https://gamma-api.polymarket.com/public-search?q=Harbour+strike&limit_per_type=5&events_status=active",
                     opts}

    refute Enum.any?(Keyword.get(opts, :headers, []), fn {name, _value} ->
             String.downcase(name) == "user-agent"
           end)

    assert_received {:lookup, %{events: 2, streams: 2, cost_usd: 0.0125, duration: duration},
                     %{outcome: :ok, markets: :ok, model: "openai/gpt-6-luna"}}

    assert duration > 0
  end

  test "is the chain owner's and their paired agent's alone", ctx do
    agent = paired_agent(ctx.account)

    assert {:ok, %{events: [%{url: "https://ferry.example.com/stop"}]}} =
             Research.look_up(ctx.chain.id, "ferry strike", actor: agent)

    assert_received {:openrouter, _asked, _auth}

    {stranger, stranger_account} = person()
    public = chain!(ctx.person)
    {:ok, _public} = publish(public.id, ctx.person)

    for actor <- [stranger, paired_agent(stranger_account)], chain <- [ctx.chain, public] do
      assert {:error, %Ash.Error.Forbidden{}} =
               Research.look_up(chain.id, "ferry strike", actor: actor)
    end

    refute_received {:openrouter, _asked, _auth}
  end

  test "past the day's allowance the model is not asked", ctx do
    for _spent <- 1..40, do: :ok = Limits.spend(:chain_lookup, Limits.writer(ctx.person))

    assert {:error,
            %Ash.Error.Invalid{
              errors: [%InvalidArgument{field: :words, vars: [retry_after: seconds]}]
            }} = Research.look_up(ctx.chain.id, "ferry strike", actor: ctx.person)

    assert seconds in 1..86_400
    refute_received {:openrouter, _asked, _auth}
  end

  test "past the site's day the model is not asked, whoever asks", ctx do
    limits = Application.fetch_env!(:chainagent, :limits)

    restore(
      :chainagent,
      :limits,
      Keyword.put(limits, :chain_lookup_site, limit: 1, window_seconds: 86_400)
    )

    Limits.spend(:chain_lookup_site, :everyone)

    assert {:error,
            %Ash.Error.Invalid{
              errors: [%InvalidArgument{field: :words, vars: [retry_after: seconds]}]
            }} = Research.look_up(ctx.chain.id, "ferry strike", actor: ctx.person)

    assert seconds in 1..86_400
    refute_received {:openrouter, _asked, _auth}
  end

  test "a model that fails or answers what cannot be read refuses the lookup", ctx do
    for words <- ["outage", "garbled"] do
      assert {:error, %Ash.Error.Invalid{errors: [%InvalidArgument{field: :words}]}} =
               Research.look_up(ctx.chain.id, words, actor: ctx.person)

      assert_received {:openrouter, _asked, _auth}
    end

    assert_received {:lookup, %{events: 0, cost_usd: +0.0}, %{outcome: :refused}}
    assert_received {:lookup, %{events: 0, cost_usd: 0.0125}, %{outcome: :unreadable}}

    # With no key nothing is asked.
    restore(:chainagent, :lookup, Keyword.delete(Application.fetch_env!(:chainagent, :lookup), :api_key))

    assert {:error, %Ash.Error.Invalid{errors: [%InvalidArgument{field: :words}]}} =
             Research.look_up(ctx.chain.id, "ferry strike", actor: ctx.person)

    refute_received {:openrouter, _asked, _auth}
    assert_received {:lookup, %{events: 0}, %{outcome: :no_key}}
  end

  test "a market search that fails leaves the events", ctx do
    assert {:ok, %{events: [%{url: "https://ferry.example.com/stop"}], streams: []}} =
             Research.look_up(ctx.chain.id, "ferry strike", actor: ctx.person)

    assert_received {:lookup, %{events: 1, streams: 0}, %{outcome: :ok, markets: :site_error}}
  end

  test "words are one line of shown text", ctx do
    for words <- ["", "   ", "harbour\nstrike", String.duplicate("a", 301)] do
      assert {:error, %Ash.Error.Invalid{}} =
               Research.look_up(ctx.chain.id, words, actor: ctx.person)
    end

    refute_received {:openrouter, _asked, _auth}
  end

  defp list_market!(slug) do
    did = "did:privy:lookup-admin-" <> Ecto.UUID.generate()
    restore(:regent_agents, :admins, [did])

    Research.add_market!(%{link: slug, outcome: "Yes"},
      actor: %RegentAgents.Person{privy_user_id: did, role: :admin}
    )
  end

  defp restore(app, key, value) do
    old = Application.fetch_env(app, key)
    Application.put_env(app, key, value)

    on_exit(fn ->
      case old do
        {:ok, value} -> Application.put_env(app, key, value)
        :error -> Application.delete_env(app, key)
      end
    end)
  end
end
