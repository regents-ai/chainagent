defmodule ChainagentWeb.SourcePagesTest do
  # A source's page (`ChainagentWeb.SourceLive`) and Explore's lookup
  # (`ChainagentWeb.ExploreLive`):
  # - the page lists every public chain citing the source; a private chain citing it
  #   is shown only to its owner, under Private, and nobody else sees or counts it;
  # - pasting any spelling of a link into Explore's search answers the public chains
  #   citing it, and a link nobody cited offers to start a chain;
  # - an open chain page, and the source's own, shows its new state once the site
  #   has read it, without being reloaded;
  # - a signed-in reader asks for an unavailable source to be read again, and a
  #   visitor is not offered it;
  # - a node with no date is offered the date its source says it was published.
  # The internet is `Site` below. test/browser/sources.spec.ts walks the pages
  # themselves.
  use ExUnit.Case, async: false
  use Oban.Testing, repo: Chainagent.Repo, prefix: "chainagent_app"

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.{Research, ResearchFixtures}
  alias Chainagent.Research.Source.Workers.Retrieve

  @endpoint ChainagentWeb.Endpoint

  defmodule Site do
    # Every page these tests read: a report stating its title, an excerpt and the
    # day it was published; a link ending in "-gone" has no page.
    @page """
    <html><head><title>Port strike ends</title>
    <meta name="description" content="The strike ended at noon.">
    <meta property="article:published_time" content="2026-05-02T09:00:00Z">
    </head></html>
    """

    def request(:get, url, _opts) do
      if String.ends_with?(url, "-gone"),
        do: {:ok, %{status: 404, headers: [], body: ""}},
        else: {:ok, %{status: 200, headers: [{"content-type", "text/html"}], body: @page}}
    end
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    Application.put_env(:regent_http, :public_client, Site)
    on_exit(fn -> Application.delete_env(:regent_http, :public_client) end)

    # Each test reads its own site, so no test spends another's `source_host`.
    %{site: "https://site-#{System.unique_integer([:positive])}.example.com"}
  end

  test "a private chain citing a source is shown to its owner alone, apart from the public ones" do
    {builder, _} = ResearchFixtures.person()
    {owner, owner_account} = ResearchFixtures.person()
    {_stranger, stranger_account} = ResearchFixtures.person()
    report = ResearchFixtures.source()

    public = ResearchFixtures.chain!(builder, %{claim: "The strike closed the port."})
    cited = ResearchFixtures.evidence!(public.id, builder, %{sources: [report]})
    {:ok, _} = ResearchFixtures.publish(public.id, builder)

    private = ResearchFixtures.chain!(owner, %{claim: "My own notes on the strike."})
    ResearchFixtures.evidence!(private.id, owner, %{sources: [report]})

    source = Research.get_source_by_url!(report.url)
    page = "/sources/#{source.id}"

    for conn <- [visitor(), signed_in(stranger_account)] do
      {:ok, view, html} = live(conn, page)
      assert has_element?(view, "#source-chains-list-#{public.id}")
      assert has_element?(view, "#source-chains-list-#{public.id}-node-#{cited.id}")
      refute has_element?(view, "#source-private")
      refute html =~ private.claim
    end

    {:ok, view, _html} = live(signed_in(owner_account), page)
    assert has_element?(view, "#source-chains-list-#{public.id}")
    refute has_element?(view, "#source-chains-list-#{private.id}")
    assert has_element?(view, "#source-private-list-#{private.id}")
  end

  test "a link pasted in Explore in any spelling answers the public chains citing it",
       %{site: site} do
    {builder, _} = ResearchFixtures.person()
    {owner, _account} = ResearchFixtures.person()
    report = ResearchFixtures.source(%{url: site <> "/strike"})

    public = ResearchFixtures.chain!(builder, %{claim: "The strike closed the port."})
    cited = ResearchFixtures.evidence!(public.id, builder, %{sources: [report]})
    {:ok, _} = ResearchFixtures.publish(public.id, builder)
    private = ResearchFixtures.chain!(owner, %{claim: "My own notes on the strike."})
    ResearchFixtures.evidence!(private.id, owner, %{sources: [report]})
    source = Research.get_source_by_url!(report.url)

    {:ok, view, _html} = live(visitor(), "/explore")
    spelling = String.upcase(site) <> "/strike/?utm_source=feed#top"
    view |> form("#explore-search", %{link: spelling}) |> render_change()

    assert has_element?(view, ~s(#explore-found-source a[href="/sources/#{source.id}"]))
    assert has_element?(view, "#explore-found-chains-#{public.id}-node-#{cited.id}")
    refute has_element?(view, "#explore-found-chains-#{private.id}")
    refute has_element?(view, "#explore-chains")

    view |> form("#explore-search", %{link: site <> "/never-cited"}) |> render_change()
    assert has_element?(view, "#explore-found-empty #explore-found-start")
    refute has_element?(view, "#explore-found-chains")

    # A link only the private chain cites is answered as one nobody cited.
    only_private = ResearchFixtures.source(%{url: site <> "/notes"})
    ResearchFixtures.evidence!(private.id, owner, %{sources: [only_private]})
    view |> form("#explore-search", %{link: only_private.url}) |> render_submit()
    assert has_element?(view, "#explore-found-empty")
    refute has_element?(view, "#explore-found-chains")

    view |> form("#explore-search", %{link: ""}) |> render_change()
    assert has_element?(view, "#explore-#{public.id}")
    refute has_element?(view, "#explore-found")
  end

  test "Explore ranks chains by source count across the public list and a source lookup" do
    {builder, _} = ResearchFixtures.person()
    common = ResearchFixtures.source()
    older = ResearchFixtures.chain!(builder)
    ResearchFixtures.evidence!(older.id, builder, %{sources: [common, ResearchFixtures.source()]})
    {:ok, _} = ResearchFixtures.publish(older.id, builder)
    newer = ResearchFixtures.chain!(builder)
    ResearchFixtures.evidence!(newer.id, builder, %{sources: [common]})
    {:ok, _} = ResearchFixtures.publish(newer.id, builder)

    {:ok, view, _} = live(visitor(), "/explore")

    claims = fn selector ->
      view
      |> render()
      |> LazyHTML.from_document()
      |> LazyHTML.query(selector <> " .chain-tile__claim")
      |> LazyHTML.attribute("href")
      |> Enum.filter(&(&1 in ["/chains/#{older.id}", "/chains/#{newer.id}"]))
    end

    assert claims.("#explore-chains") == ["/chains/#{newer.id}", "/chains/#{older.id}"]
    view |> form("#explore-order", %{sort: "sources"}) |> render_change()
    assert claims.("#explore-chains") == ["/chains/#{older.id}", "/chains/#{newer.id}"]
    view |> form("#explore-search", %{link: common.url}) |> render_change()
    assert claims.("#explore-found-chains") == ["/chains/#{older.id}", "/chains/#{newer.id}"]
    assert has_element?(view, "#explore-stats div:nth-child(2) dd", "3")
    view |> form("#explore-order", %{sort: "newest"}) |> render_change()
    assert claims.("#explore-found-chains") == ["/chains/#{newer.id}", "/chains/#{older.id}"]
  end

  test "an open chain page and the source's own show its new state once read, without a reload",
       %{site: site} do
    {builder, _} = ResearchFixtures.person()
    report = ResearchFixtures.source(%{url: site <> "/strike"})
    chain = ResearchFixtures.chain!(builder)
    ResearchFixtures.evidence!(chain.id, builder, %{sources: [report]})
    {:ok, _} = ResearchFixtures.publish(chain.id, builder)
    source = Research.get_source_by_url!(report.url)

    {:ok, chain_view, _html} = live(visitor(), "/chains/#{chain.id}")
    {:ok, source_view, _html} = live(visitor(), "/sources/#{source.id}")
    assert has_element?(chain_view, ~s([data-fetch-state="link_supplied"]))
    assert has_element?(source_view, "#source-waiting")

    Oban.drain_queue(queue: :source_reads)

    # The first render takes the news; the shell's update to the page lands after it.
    for view <- [chain_view, source_view], do: render(view)
    assert has_element?(chain_view, ~s([data-fetch-state="retrieved"]))
    refute has_element?(chain_view, ~s([data-fetch-state="link_supplied"]))
    assert has_element?(source_view, ~s(#source-state[data-fetch-state="retrieved"]))
    assert has_element?(source_view, "#source-excerpt")
    refute has_element?(source_view, "#source-waiting")
  end

  test "a signed-in reader asks for an unavailable source to be read again; a visitor is not offered it",
       %{site: site} do
    {builder, _} = ResearchFixtures.person()
    {_reader, reader_account} = ResearchFixtures.person()
    gone = ResearchFixtures.source(%{url: site <> "/strike-gone"})
    chain = ResearchFixtures.chain!(builder)
    ResearchFixtures.evidence!(chain.id, builder, %{sources: [gone]})
    {:ok, _public} = ResearchFixtures.publish(chain.id, builder)
    Oban.drain_queue(queue: :source_reads)
    source = Research.get_source_by_url!(gone.url)
    page = "/sources/#{source.id}"

    {:ok, view, _html} = live(visitor(), page)
    assert has_element?(view, ~s(#source-state[data-fetch-state="unavailable"]))
    assert has_element?(view, "#source-reason")
    refute has_element?(view, "#source-retry")

    {:ok, view, _html} = live(signed_in(reader_account), page)
    view |> element("#source-retry") |> render_click()
    assert has_element?(view, ~s(#source-state[data-fetch-state="link_supplied"]))
    refute has_element?(view, "#source-retry")
    assert_enqueued(worker: Retrieve, args: %{primary_key: %{id: source.id}})
  end

  test "a node with no date is offered the date its source says it was published",
       %{site: site} do
    {owner, owner_account} = ResearchFixtures.person()
    chain = ResearchFixtures.chain!(owner)

    undated =
      ResearchFixtures.evidence!(chain.id, owner, %{
        sources: [ResearchFixtures.source(%{url: site <> "/a"})]
      })

    dated =
      ResearchFixtures.evidence!(chain.id, owner, %{
        event_on: ~D[2026-05-01],
        sources: [ResearchFixtures.source(%{url: site <> "/b"})]
      })

    Oban.drain_queue(queue: :source_reads)
    {:ok, view, _html} =
      live(signed_in(owner_account), "/app/chains/#{chain.id}/edit?show=timeline")

    view |> element("#node-#{dated.id} a.chain-node__title") |> render_click()
    assert has_element?(view, "#node-#{dated.id}-form")
    refute has_element?(view, "#node-#{dated.id}-offer")

    view |> element("#node-#{undated.id} a.chain-node__title") |> render_click()
    view |> element("#node-#{undated.id}-use-date") |> render_click()
    assert has_element?(view, ~s(#node-#{undated.id}-date[value="2026-05-02"]))
    refute has_element?(view, "#node-#{undated.id}-offer")

    view |> form("#node-#{undated.id}-form") |> render_submit()
    assert Ash.get!(Chainagent.Research.Node, undated.id, actor: owner).event_on == ~D[2026-05-02]
  end

  defp visitor do
    build_conn()
    |> put_req_header("accept", "text/html")
    |> Plug.Conn.put_private(:live_view_connect_info, %{})
  end

  defp signed_in(account) do
    {:bootstrap, claim} = SessionAuthority.renew(nil)
    {:ok, :bind, claim} = SessionAuthority.sign_in(claim, account.id)
    Plug.Test.init_test_session(visitor(), SessionAuthority.session(claim))
  end
end
