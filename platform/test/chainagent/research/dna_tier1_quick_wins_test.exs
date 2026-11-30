defmodule Chainagent.Research.DnaTier1QuickWinsTest do
  # End-to-end and edge-case coverage for all 5 Phase 1 Tier-1 quick wins from
  # `disler/pi-durable-news-agent`:
  # 1. Conditional GET (ETag / Last-Modified / 304), content_hash skip,
  #    cross-host redirect header stripping, and non-punitive 429/403 skips;
  # 2. 4-tier publish-date extraction (meta / jsonld / time / url), date_source
  #    provenance, plausibility bounds, and preserving supplied/feed dates;
  # 3. 3-axis Hype / Fact / Signal scores (0..100) + suspect_combo flag +
  #    legacy v1 compatibility + SourceLive rendering;
  # 4. Feed auto-discovery (GitHub releases Atom, alternate links, common paths,
  #    same-host HTML listing fallback), :web_page collection, StreamLead privacy
  #    and atomic sighting bumps, plus AdminStreamsLive discover/promote/skip;
  # 5. GitHub package release-head parsing and semver head collapsing.
  use ExUnit.Case, async: false
  use Oban.Testing, repo: Chainagent.Repo, prefix: "chainagent_app"

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]
  import Chainagent.ResearchFixtures

  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.Actors.System
  alias Chainagent.{Accounts, Repo, Research}
  alias Chainagent.Research.{LakeLabels, OutsideRead, Release, Source, SourcePage, Stream, StreamFeed, StreamLead}
  alias Chainagent.Research.Stream.Discover

  @endpoint ChainagentWeb.Endpoint

  defmodule FakeNet do
    @moduledoc false

    def request(:get, url, opts) do
      send(self(), {:http_get, url, opts})
      uri = URI.parse(url)
      headers = Keyword.get(opts, :headers, [])
      route(uri.host, uri.path || "/", headers)
    end

    defp route("cond.example.com", "/feed.xml", headers) do
      inm = header(headers, "if-none-match")
      mode = Process.get(:cond_mode, :v1)

      cond do
        mode == :not_modified and inm == ~s("etag-v1") ->
          {:ok, %{status: 304, headers: [{"etag", ~s("etag-v1")}], body: ""}}

        mode == :rate_limited ->
          {:ok, %{status: 429, headers: [], body: ""}}

        mode == :blocked ->
          {:ok, %{status: 403, headers: [], body: ""}}

        mode == :server_error ->
          {:ok, %{status: 503, headers: [], body: ""}}

        mode == :empty ->
          ok(
            "application/rss+xml",
            "<rss version=\"2.0\"><channel><title>Cond</title></channel></rss>",
            [{"etag", ~s("etag-empty")}]
          )

        mode == :v2 ->
          ok(
            "application/rss+xml",
            rss("Cond", [{"https://cond.example.com/p2", "Second post", "2026-05-03T10:00:00Z"}]),
            [{"etag", ~s("etag-v2")}, {"last-modified", "Sun, 03 May 2026 10:00:00 GMT"}]
          )

        true ->
          ok(
            "application/rss+xml",
            rss("Cond", [{"https://cond.example.com/p1", "First post", "2026-05-02T10:00:00Z"}]),
            [{"etag", ~s("etag-v1")}, {"last-modified", "Sat, 02 May 2026 10:00:00 GMT"}]
          )
      end
    end

    defp route("redir-a.example.com", "/feed", _headers) do
      {:ok, %{status: 302, headers: [{"location", "https://redir-b.example.com/feed"}], body: ""}}
    end

    defp route("redir-b.example.com", "/feed", _headers) do
      ok(
        "application/rss+xml",
        rss("Redir B", [{"https://redir-b.example.com/1", "Moved item", "2026-05-02T00:00:00Z"}]),
        [{"etag", "bad\r\nheader"}, {"last-modified", String.duplicate("x", 250)}]
      )
    end

    # Publish-date extraction fixtures.
    defp route("dates.example.com", "/meta-parsely", _headers) do
      ok(
        "text/html",
        """
        <html><head>
          <title>Parsely story</title>
          <meta name="parsely-pub-date" content="2026-04-15T14:22:00Z">
        </head><body><p>Body text.</p></body></html>
        """
      )
    end

    defp route("dates.example.com", "/meta-citation-slash", _headers) do
      ok(
        "text/html",
        """
        <html><head>
          <title>Academic paper</title>
          <meta name="citation_publication_date" content="2026/03/09">
        </head><body><p>Abstract.</p></body></html>
        """
      )
    end

    defp route("dates.example.com", "/jsonld-nested", _headers) do
      ok(
        "text/html",
        """
        <html><head>
          <title>JSON-LD nested</title>
          <script type="application/ld+json">{ broken json </script>
          <script type="application/ld+json">
            {"@graph": [{"@type": "NewsArticle", "mainEntity": {"datePublished": "2026-02-18T08:00:00Z"}}]}
          </script>
        </head><body><p>Nested graph.</p></body></html>
        """
      )
    end

    defp route("dates.example.com", "/time-tag", _headers) do
      ok(
        "text/html",
        """
        <html><head><title>Time tag story</title></head>
        <body><article><time datetime="2026-01-27T12:00:00Z">Jan 27</time><p>Story.</p></article></body></html>
        """
      )
    end

    defp route("dates.example.com", "/2026/05/11/url-dated-story", _headers) do
      ok("text/html", "<html><head><title>URL dated</title></head><body><p>No markup date.</p></body></html>")
    end

    defp route("dates.example.com", "/short-link", _headers) do
      {:ok,
       %{
         status: 301,
         headers: [{"location", "https://dates.example.com/2026-04-20-canonical-post"}],
         body: ""
       }}
    end

    defp route("dates.example.com", "/2026-04-20-canonical-post", _headers) do
      ok("text/plain", "Plain text post with date only in redirected URL.")
    end

    defp route("dates.example.com", "/implausible-meta-good-time", _headers) do
      ok(
        "text/html",
        """
        <html><head>
          <title>Implausible fallback</title>
          <meta property="article:published_time" content="2099-01-01T00:00:00Z">
          <meta name="date" content="1970-01-01">
          <meta name="pubdate" content="2026-02-30">
        </head>
        <body><article><time datetime="2026-05-05T09:00:00Z">May 5</time><p>Valid.</p></article></body></html>
        """
      )
    end

    defp route("dates.example.com", "/no-date", _headers) do
      ok("text/html", "<html><head><title>Undated</title></head><body><p>Evergreen page.</p></body></html>")
    end

    # Feed discovery & GitHub releases fixtures.
    defp route("github.com", "/ash-project/ash/releases.atom", _headers) do
      ok(
        "application/atom+xml",
        """
        <?xml version="1.0" encoding="utf-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Release notes from ash</title>
          <entry>
            <title>v3.37.7</title>
            <link rel="alternate" href="https://github.com/ash-project/ash/releases/tag/v3.37.7"/>
            <updated>2026-05-10T10:00:00Z</updated>
          </entry>
          <entry>
            <title>ash v3.37.6 bugfix</title>
            <link rel="alternate" href="https://github.com/ash-project/ash/releases/tag/v3.37.6"/>
            <updated>2026-05-09T10:00:00Z</updated>
          </entry>
        </feed>
        """
      )
    end

    defp route("blog.example.com", "/", _headers) do
      ok(
        "text/html",
        """
        <html><head>
          <title>Signal Blog</title>
          <link rel="alternate" type="application/rss+xml" href="/comments/feed">
          <link rel="alternate" type="application/atom+xml" href="http://insecure.example.com/atom.xml">
          <link rel="alternate" type="application/atom+xml" href="/posts.atom">
        </head><body><h1>Welcome</h1></body></html>
        """
      )
    end

    defp route("blog.example.com", "/posts.atom", _headers) do
      ok(
        "application/atom+xml",
        """
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Signal Blog Atom</title>
          <entry>
            <title>Deep dive on chains</title>
            <link href="https://blog.example.com/p/chains"/>
            <published>2026-05-10T00:00:00Z</published>
          </entry>
        </feed>
        """
      )
    end

    defp route("common.example.com", "/", _headers) do
      ok("text/html", "<html><head><title>Common Site</title></head><body><p>Hello</p></body></html>")
    end

    defp route("common.example.com", "/rss.xml", _headers) do
      ok(
        "application/rss+xml",
        rss("Common RSS", [{"https://common.example.com/a1", "Common story", "2026-05-10T00:00:00Z"}])
      )
    end

    defp route("lab.example.com", "/news", _headers) do
      ok(
        "text/html",
        """
        <html><head><title>Lab Newsroom</title></head><body>
          <a href="/news">News</a>
          <a href="/news/logo.png">Download the brand logo image</a>
          <a href="https://other.example.com/news/external-story">External link ignored</a>
          <a href="#top">Back to top of page</a>
          <a href="javascript:void(0)">Interactive menu toggle button</a>
          <a href="/news/model-a-launch">Model A launches with verified benchmarks</a>
          <a href="/news/model-a-launch#comments">Duplicate link with fragment</a>
          <a href="/news/safety-eval-report">Publishing our Q2 safety evaluation report</a>
          <a href="/news/api-pricing-update">API pricing update for high-throughput tiers</a>
        </body></html>
        """
      )
    end

    defp route("leadsite.example.com", "/article", _headers) do
      ok(
        "text/html",
        """
        <html><head>
          <title>Lead Site</title>
          <link rel="alternate" type="application/rss+xml" href="/feed.xml">
        </head><body><p>Lead article</p></body></html>
        """
      )
    end

    defp route("leadsite.example.com", "/feed.xml", _headers) do
      ok(
        "application/rss+xml",
        rss("Lead Site Feed", [
          {"https://leadsite.example.com/article", "Lead article", "2026-05-10T00:00:00Z"}
        ])
      )
    end

    defp route(_host, _path, _headers), do: {:ok, %{status: 404, headers: [], body: ""}}

    defp header(headers, name) do
      case List.keyfind(headers, name, 0) do
        {_, val} -> val
        nil -> nil
      end
    end

    defp ok(type, body, extra \\ []) do
      {:ok, %{status: 200, headers: [{"content-type", type} | extra], body: body}}
    end

    defp rss(title, items) do
      body =
        Enum.map_join(items, "", fn {url, item_title, date} ->
          "<item><title>#{item_title}</title><link>#{url}</link><dc:date>#{date}</dc:date></item>"
        end)

      """
      <?xml version="1.0" encoding="UTF-8"?>
      <rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/">
        <channel><title>#{title}</title>#{body}</channel>
      </rss>
      """
    end
  end

  defmodule SuspectJev do
    @moduledoc false
    @behaviour Plug

    @impl true
    def init(opts), do: opts

    @impl true
    def call(conn, _opts) do
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      asked = JSON.decode!(body)
      title = asked["state"]["title"]

      answers =
        if String.contains?(title, "Rumor") do
          %{
            "label" => %{"choice" => "signal_early_sign"},
            "hype" => %{"choice" => "3"},
            "fact" => %{"choice" => "1"},
            "signal" => %{"choice" => "2"}
          }
        else
          %{
            "label" => %{"choice" => "fact_official_record"},
            "hype" => %{"choice" => "0"},
            "fact" => %{"choice" => "3"},
            "signal" => %{"choice" => "2"}
          }
        end

      answer = %{
        "model" => "jev-test",
        "answers" => answers,
        "usage" => %{"input_tokens" => 10, "output_tokens" => 4, "cost" => 0.00004}
      }

      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(200, JSON.encode!(answer))
    end
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    restore(:regent_http, :public_client, FakeNet)
    key = Application.get_env(:regent_jev, :api_key)
    Application.delete_env(:regent_jev, :api_key)
    on_exit(fn -> restore_value(:regent_jev, :api_key, key) end)

    Process.delete(:cond_mode)
    %{admin: admin()}
  end

  describe "1. Conditional GET, content_hash skip, redirect safety, and 429/403 skips" do
    test "stores ETag/Last-Modified/content_hash, honors 304 and unchanged skips, and handles 429/403 non-punitively",
         %{admin: admin} do
      stream =
        Research.add_stream!(
          %{name: "Cond", url: "https://cond.example.com/feed.xml"},
          actor: admin
        )

      # First collect: 200 OK, stores validators and content_hash.
      collect_streams()
      stream = Ash.get!(Stream, stream.id, actor: admin)
      assert stream.last_status == :ok
      assert stream.etag == ~s("etag-v1")
      assert stream.last_modified == "Sat, 02 May 2026 10:00:00 GMT"
      assert is_binary(stream.content_hash) and byte_size(stream.content_hash) == 64
      assert stream.consecutive_failures == 0
      assert Research.get_source_by_url!("https://cond.example.com/p1")

      # Second collect with 304 Not Modified: sends If-None-Match & If-Modified-Since.
      Process.put(:cond_mode, :not_modified)
      past_interval(stream)
      flush_http()
      collect_streams()

      assert_received {:http_get, "https://cond.example.com/feed.xml", opts}
      assert {"if-none-match", ~s("etag-v1")} in opts[:headers]
      assert {"if-modified-since", "Sat, 02 May 2026 10:00:00 GMT"} in opts[:headers]

      stream = Ash.get!(Stream, stream.id, actor: admin)
      assert stream.last_status == :not_modified
      assert stream.failure == nil
      assert stream.consecutive_failures == 0

      # Third collect with identical 200 payload: skipped via content_hash as :unchanged.
      Process.put(:cond_mode, :v1)
      past_interval(stream)
      collect_streams()
      stream = Ash.get!(Stream, stream.id, actor: admin)
      assert stream.last_status == :unchanged
      assert stream.failure == nil

      # Empty feed does not falsely match content_hash and preserves last non-empty hash.
      prev_hash = stream.content_hash
      Process.put(:cond_mode, :empty)
      past_interval(stream)
      collect_streams()
      stream = Ash.get!(Stream, stream.id, actor: admin)
      assert stream.last_status == :ok
      assert stream.content_hash == prev_hash

      # HTTP 429 and 403 are non-punitive skips: consecutive_failures stays 0 and validators survive.
      for mode <- [:rate_limited, :blocked] do
        Process.put(:cond_mode, mode)
        past_interval(stream)
        collect_streams()
        stream = Ash.get!(Stream, stream.id, actor: admin)
        assert stream.last_status == :skipped_rate_limit
        assert stream.failure == :refused
        assert stream.consecutive_failures == 0
        assert stream.etag == ~s("etag-empty")
      end

      # HTTP 503 is a real failure: increments consecutive_failures while keeping validators.
      Process.put(:cond_mode, :server_error)
      past_interval(stream)
      collect_streams()
      stream = Ash.get!(Stream, stream.id, actor: admin)
      assert stream.last_status == :error
      assert stream.failure == :site_error
      assert stream.consecutive_failures == 1
      assert stream.etag == ~s("etag-empty")

      # Recovery on new content resets consecutive_failures to 0 and imports the new item.
      Process.put(:cond_mode, :v2)
      past_interval(stream)
      collect_streams()
      stream = Ash.get!(Stream, stream.id, actor: admin)
      assert stream.last_status == :ok
      assert stream.consecutive_failures == 0
      assert stream.etag == ~s("etag-v2")
      assert Research.get_source_by_url!("https://cond.example.com/p2")
    end

    test "drops conditional headers across cross-host redirects and sanitizes untrusted validators" do
      flush_http()

      assert {:ok, %{final_url: "https://redir-b.example.com/feed", etag: etag, last_modified: lm}} =
               OutsideRead.get(
                 "https://redir-a.example.com/feed",
                 "application/rss+xml",
                 :site,
                 if_none_match: ~s("secret-etag"),
                 if_modified_since: "Sat, 02 May 2026 10:00:00 GMT"
               )

      assert_received {:http_get, "https://redir-a.example.com/feed", first_opts}
      assert {"if-none-match", ~s("secret-etag")} in first_opts[:headers]

      assert_received {:http_get, "https://redir-b.example.com/feed", second_opts}
      refute List.keyfind(second_opts[:headers], "if-none-match", 0)
      refute List.keyfind(second_opts[:headers], "if-modified-since", 0)

      # Control chars stripped from ETag, oversized Last-Modified (> 200 chars) dropped.
      assert etag == "bad header"
      assert lm == nil
    end

    test "GitHub releases Atom enriches bare tag titles with owner/repo" do
      assert {:ok, %{entries: [first, second]}} =
               StreamFeed.fetch("https://github.com/ash-project/ash/releases.atom", 10)

      assert first.title == "ash-project/ash v3.37.7"
      # Already mentions repo name -> left untouched.
      assert second.title == "ash v3.37.6 bugfix"
    end
  end

  describe "2. Multi-tier publish-date extraction, date_source, and plausibility bounds" do
    test "extracts dates across meta, nested JSON-LD, time tags, and URL paths with plausibility checks" do
      today = ~D[2026-05-20]

      assert {:ok, %{published_on: ~D[2026-04-15], date_source: :meta}} =
               SourcePage.read("https://dates.example.com/meta-parsely", today: today)

      assert {:ok, %{published_on: ~D[2026-03-09], date_source: :meta}} =
               SourcePage.read("https://dates.example.com/meta-citation-slash", today: today)

      assert {:ok, %{published_on: ~D[2026-02-18], date_source: :jsonld}} =
               SourcePage.read("https://dates.example.com/jsonld-nested", today: today)

      assert {:ok, %{published_on: ~D[2026-01-27], date_source: :time}} =
               SourcePage.read("https://dates.example.com/time-tag", today: today)

      assert {:ok, %{published_on: ~D[2026-05-11], date_source: :url}} =
               SourcePage.read("https://dates.example.com/2026/05/11/url-dated-story", today: today)

      # Plain text after redirect falls back to canonical redirected URL date.
      assert {:ok, %{published_on: ~D[2026-04-20], date_source: :url}} =
               SourcePage.read("https://dates.example.com/short-link", today: today)

      # Implausible/invalid meta dates (2099, 1970, Feb 30) are rejected and fall through to <time>.
      assert {:ok, %{published_on: ~D[2026-05-05], date_source: :time}} =
               SourcePage.read("https://dates.example.com/implausible-meta-good-time", today: today)

      assert {:ok, %{published_on: nil, date_source: :unknown}} =
               SourcePage.read("https://dates.example.com/no-date", today: today)
    end

    test "Source.Retrieve records date_source and never overwrites an existing supplied date" do
      {someone, _account} = person()
      chain = chain!(someone)

      evidence!(chain.id, someone, %{
        sources: [
          source(%{url: "https://dates.example.com/jsonld-nested", title: "Undated cite"}),
          source(%{
            url: "https://dates.example.com/time-tag",
            title: "Supplied date cite",
            published_on: ~D[2026-01-01]
          })
        ]
      })

      assert %{success: 2} = Oban.drain_queue(queue: :source_reads)

      nested = Research.get_source_by_url!("https://dates.example.com/jsonld-nested", actor: someone)
      assert {nested.published_on, nested.date_source} == {~D[2026-02-18], :jsonld}

      supplied = Research.get_source_by_url!("https://dates.example.com/time-tag", actor: someone)
      assert {supplied.published_on, supplied.date_source} == {~D[2026-01-01], :supplied}
    end
  end

  describe "3. 3-axis Hype / Fact / Signal scores and suspect_combo" do
    test "labels with 3-axis scores, flags suspect_combo, and renders scores on SourceLive" do
      jev =
        start_supervised!(
          {Bandit, plug: SuspectJev, ip: :loopback, port: 0, startup_log: false}
        )

      {:ok, {_ip, port}} = ThousandIsland.listener_info(jev)
      restore(:regent_jev, :endpoint, "http://127.0.0.1:#{port}/")
      restore(:regent_jev, :api_key, "test-key")

      rumor =
        Research.collect_source!(
          %{
            url: "https://leadsite.example.com/rumor",
            title: "Rumor: massive secret breakthrough",
            summary: "Unverified viral post claims instant 10x leap."
          },
          actor: %System{}
        )

      filing =
        Research.collect_source!(
          %{
            url: "https://leadsite.example.com/filing",
            title: "Quarterly SEC 10-Q filing released",
            summary: "Official filing reports 14.2% revenue growth."
          },
          actor: %System{}
        )

      AshOban.Test.schedule_and_run_triggers({Source, :label})

      rumor = Ash.get!(Source, rumor.id, actor: %System{})
      assert rumor.label_version == LakeLabels.version()
      assert {rumor.hype_score, rumor.fact_score, rumor.signal_score} == {100, 33, 67}
      assert rumor.suspect_combo == true

      filing = Ash.get!(Source, filing.id, actor: %System{})
      assert {filing.hype_score, filing.fact_score, filing.signal_score} == {0, 100, 67}
      assert filing.suspect_combo == false

      # Verify SourceLive shows HFS scores and suspect-combo verification notice.
      {:ok, view, _html} = live(visitor(), "/sources/#{rumor.id}")
      assert has_element?(view, "#source-label-suspect")
      assert has_element?(view, "#source-suspect-notice")
      assert view |> element("#source-hfs-scores") |> render() =~ "Hype 100"
      assert view |> element("#source-hfs-scores") |> render() =~ "Fact 33"
      assert view |> element("#source-hfs-scores") |> render() =~ "Signal 67"
    end
  end

  describe "4. Feed auto-discovery, listing streams, and StreamLead lifecycle" do
    test "discovers GitHub releases, alternate links, common paths, and same-host listing pages safely" do
      assert {:ok,
              %{
                kind: :github_releases,
                url: "https://github.com/ash-project/ash/releases.atom",
                name: "ash releases",
                entries: 2
              }} = Discover.discover("https://github.com/ash-project/ash/releases/tag/v3.37.7")

      # Skips /comments/feed and http:// alternate, picks https /posts.atom.
      assert {:ok,
              %{
                kind: :feed,
                url: "https://blog.example.com/posts.atom",
                name: "Signal Blog Atom",
                entries: 1
              }} = Discover.discover("https://blog.example.com/")

      # Falls back to common feed path /rss.xml.
      assert {:ok,
              %{
                kind: :feed,
                url: "https://common.example.com/rss.xml",
                name: "Common RSS",
                entries: 1
              }} = Discover.discover("https://common.example.com/")

      # Falls back to same-host listing page when >= 3 article links exist.
      assert {:ok,
              %{
                kind: :web_page,
                url: "https://lab.example.com/news",
                name: "Lab Newsroom",
                entries: 3
              }} = Discover.discover("https://lab.example.com/news")

      # Rejects insecure http and private addresses.
      assert {:error, :not_secure} = Discover.discover("http://blog.example.com/")
      assert {:error, :private_address} = Discover.discover("https://127.0.0.1/feed.xml")
    end

    test "collects :web_page listing streams into the Lake", %{admin: admin} do
      stream =
        Research.add_stream!(
          %{name: "Lab News", url: "https://lab.example.com/news", kind: :web_page},
          actor: admin
        )

      collect_streams()

      assert Research.get_source_by_url!("https://lab.example.com/news/model-a-launch").stream_id ==
               stream.id

      assert Research.get_source_by_url!("https://lab.example.com/news/safety-eval-report").stream_id ==
               stream.id

      assert Research.get_source_by_url!("https://lab.example.com/news/api-pricing-update").stream_id ==
               stream.id

      # Non-article assets and external links are ignored.
      assert {:ok, nil} = Research.get_source_by_url("https://lab.example.com/news/logo.png")
      assert {:ok, nil} = Research.get_source_by_url("https://other.example.com/news/external-story")
    end

    test "StreamLead tracks unwatched Lake domains, ignores aggregators & private sources, and promotes on AdminStreamsLive",
         %{admin: admin} do
      {someone, _account} = person()

      # Private citation alone must NOT create a StreamLead.
      private_chain = chain!(someone)

      evidence!(private_chain.id, someone, %{
        sources: [source(%{url: "https://secret-private.example.com/memo", title: "Private memo"})]
      })

      assert [] == Research.list_open_stream_leads!(actor: admin)

      # Aggregator brought to Lake must NOT create a StreamLead.
      {:ok, _hn} =
        Research.bring_link(
          %{url: "https://news.ycombinator.com/item?id=12345", title: "HN thread"},
          actor: someone
        )

      assert [] == Research.list_open_stream_leads!(actor: admin)

      # Public non-aggregator link brought creates a lead; second distinct URL bumps sightings.
      {:ok, _first} =
        Research.bring_link(
          %{url: "https://leadsite.example.com/article", title: "Lead article"},
          actor: someone
        )

      {:ok, _second} =
        Research.bring_link(
          %{url: "https://leadsite.example.com/other", title: "Second article"},
          actor: someone
        )

      assert [%StreamLead{site: "leadsite.example.com", sightings: 2, status: :open} = lead] =
               Research.list_open_stream_leads!(actor: admin)

      # Non-admin cannot read or mutate leads.
      assert {:error, %Ash.Error.Forbidden{}} = Research.list_open_stream_leads(actor: someone)
      assert {:error, %Ash.Error.Forbidden{}} = Research.skip_stream_lead(lead, %{}, actor: someone)

      # AdminStreamsLive: discover button fills form, promote_lead discovers & creates Stream.
      {:ok, view, _html} = live(admin_conn(admin), "/admin/streams")
      assert has_element?(view, "#lead-#{lead.id}")

      view
      |> element("#streams-form")
      |> render_change(%{"form" => %{"url" => "https://blog.example.com/"}})

      view |> element("#streams-discover") |> render_click()
      assert view |> element("#streams-discover-said") |> render() =~ "Found Feed"

      view |> element("#lead-#{lead.id}-promote") |> render_click()
      refute has_element?(view, "#lead-#{lead.id}")

      streams = Research.list_streams!(actor: admin)
      assert Enum.any?(streams, &(&1.url == "https://leadsite.example.com/feed.xml"))
      assert Ash.get!(StreamLead, lead.id, actor: admin).status == :saved

      # Re-bringing from a saved/watched site does not reopen the lead.
      {:ok, _third} =
        Research.bring_link(
          %{url: "https://leadsite.example.com/third", title: "Third article"},
          actor: someone
        )

      assert [] == Research.list_open_stream_leads!(actor: admin)
    end
  end

  describe "5. Package release-head parsing and collapsing" do
    test "parses GitHub semver tags safely, populates Source release fields, and collapses rapid patch bursts" do
      assert {:ok, %{key: "github:ash-project/ash:", version: "3.37.7"}} =
               Release.parse("https://github.com/ash-project/ash/releases/tag/v3.37.7")

      assert {:ok, %{key: "github:org/mono:@scope/pkg", version: "2.0.0-rc.1"}} =
               Release.parse("https://github.com/org/mono/releases/tag/%40scope%2Fpkg%402.0.0-rc.1")

      assert :none == Release.parse("https://github.com/org/repo/releases/tag/nightly")
      assert :none == Release.parse("https://github.com/org/repo/releases/tag/%ZZbad")
      assert :none == Release.parse("https://example.com/releases/tag/v1.0.0")

      # Source :collect automatically sets release_key and release_version.
      s1 =
        Research.collect_source!(
          %{
            url: "https://github.com/org/pkg/releases/tag/v1.2.1",
            title: "org/pkg v1.2.1",
            published_at: ~U[2026-05-01 10:00:00Z]
          },
          actor: %System{}
        )

      s2 =
        Research.collect_source!(
          %{
            url: "https://github.com/org/pkg/releases/tag/v1.2.2",
            title: "org/pkg v1.2.2",
            published_at: ~U[2026-05-01 11:00:00Z]
          },
          actor: %System{}
        )

      s10 =
        Research.collect_source!(
          %{
            url: "https://github.com/org/pkg/releases/tag/v1.2.10",
            title: "org/pkg v1.2.10",
            published_at: ~U[2026-05-01 12:00:00Z]
          },
          actor: %System{}
        )

      article =
        Research.collect_source!(
          %{
            url: "https://blog.example.com/ordinary-post",
            title: "Ordinary article mentioning v1.2.10"
          },
          actor: %System{}
        )

      assert {s10.release_key, s10.release_version} == {"github:org/pkg:", "1.2.10"}
      assert {article.release_key, article.release_version} == {nil, nil}

      # Collapses v1.2.1, v1.2.2, v1.2.10 to v1.2.10 (true semver: 1.2.10 > 1.2.2) while keeping article.
      collapsed = Release.collapse_heads([s1, article, s2, s10])
      assert Enum.map(collapsed, & &1.id) == [article.id, s10.id]

      superseded = Release.superseded_map([s1, article, s2, s10])
      assert superseded[s1.id].id == s10.id
      assert superseded[s2.id].id == s10.id
      refute Map.has_key?(superseded, s10.id)
      refute Map.has_key?(superseded, article.id)
    end
  end

  defp collect_streams do
    AshOban.schedule_and_run_triggers({Stream, :collect}, drain_queues?: true)
  end

  defp past_interval(stream) do
    Repo.query!(
      "UPDATE chainagent_app.research_streams SET checked_at = checked_at - interval '1 hour' WHERE id = $1",
      [Ecto.UUID.dump!(stream.id)]
    )
  end

  defp flush_http do
    receive do
      {:http_get, _, _} -> flush_http()
    after
      0 -> :ok
    end
  end

  defp visitor do
    build_conn()
    |> put_req_header("accept", "text/html")
    |> Plug.Conn.put_private(:live_view_connect_info, %{})
  end

  defp admin do
    did = "did:privy:tier1-admin-" <> Ecto.UUID.generate()
    for app <- [:chainagent, :regent_agents], do: restore(app, :admins, [did])
    %RegentAgents.Person{privy_user_id: did, role: :admin}
  end

  defp admin_conn(%{privy_user_id: did}) do
    wallet = "0x" <> Base.encode16(:crypto.strong_rand_bytes(20), case: :lower)
    account = Accounts.register_verified!(did, wallet, [wallet], actor: %System{})
    {:bootstrap, claim} = SessionAuthority.renew(nil)
    {:ok, :bind, claim} = SessionAuthority.sign_in(claim, account.id)
    Plug.Test.init_test_session(visitor(), SessionAuthority.session(claim))
  end

  defp restore(app, key, value) do
    old = Application.fetch_env(app, key)
    Application.put_env(app, key, value)

    on_exit(fn ->
      case old do
        {:ok, prev} -> Application.put_env(app, key, prev)
        :error -> Application.delete_env(app, key)
      end
    end)
  end

  defp restore_value(app, key, nil), do: Application.delete_env(app, key)
  defp restore_value(app, key, val), do: Application.put_env(app, key, val)
end
