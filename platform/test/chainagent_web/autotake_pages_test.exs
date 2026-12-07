defmodule ChainagentWeb.AutotakePagesTest do
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.{Autotake, Repo}
  alias Chainagent.Accounts.SessionAuthority

  require Ecto.Query

  @endpoint ChainagentWeb.Endpoint

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  test "public Board, Take and Buzz reads exclude draft research in HTML and Markdown" do
    {actor, account} = person()

    {:ok, draft} =
      Autotake.create_take(
        %{title: "Private forecast", description: "Private thesis under review"},
        actor: actor
      )

    {:ok, public} =
      Autotake.create_take(
        %{title: "Published forecast", description: "Public thesis under review"},
        actor: actor
      )

    {:ok, board, _html} = live(visitor(), "/board")
    board |> form("#board-filter", q: "ERCOT") |> render_change()
    assert has_element?(board, "#board-showcase .board-ranked .board-card", "@foundry-grid")
    refute has_element?(board, "#board-showcase .board-ranked .board-card", "@meridian-vol")
    refute has_element?(board, "#board-takes")

    {:ok, public} = Autotake.publish_take(public, %{}, actor: actor)

    render(board)
    refute has_element?(board, "#board-showcase, .board-rail .board-mention")
    board |> form("#board-filter", q: "") |> render_change()
    assert has_element?(board, "#board-takes li", public.title)

    {:ok, _post} =
      Autotake.create_buzz_post(
        %{take_id: public.id, kind: :critique, content: "Public critique"},
        actor: actor
      )

    {:ok, _post} =
      Autotake.create_buzz_post(
        %{take_id: draft.id, kind: :critique, content: "Private critique"},
        actor: actor
      )

    private_fields = [draft.id, draft.title, draft.description, "Private critique"]

    for {route, visible} <- [{"/board", public.title}, {"/buzz", "Public critique"}] do
      {:ok, view, html} = live(visitor(), route)
      assert html =~ visible
      refute has_element?(view, "[data-showcase]")
      for private <- private_fields, do: refute(html =~ private)
      refute has_element?(view, "form[phx-submit=post], form[phx-submit=create_take]")

      markdown =
        build_conn() |> put_req_header("accept", "text/markdown") |> get(route) |> response(200)

      assert markdown =~ visible
      for private <- private_fields, do: refute(markdown =~ private)
    end

    # The same draft URL is useful to its writer, but carries no public article
    # in either the initial document or the graph used during live navigation.
    path = "/takes/#{draft.id}"
    owner_page = signed_in(account) |> get(path) |> html_response(200) |> LazyHTML.from_document()
    assert owner_page |> LazyHTML.query("#take-page h1") |> LazyHTML.text() == draft.title

    {:ok, owner_view, _html} = live(signed_in(account), path)

    [navigation_graph] =
      owner_view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#research-metadata")
      |> LazyHTML.attribute("data-graph")

    head_graph =
      owner_page |> LazyHTML.query("head script[type='application/ld+json']") |> LazyHTML.text()

    for graph <- [head_graph, navigation_graph] do
      assert %{"@graph" => nodes} = Jason.decode!(graph)
      refute Enum.any?(nodes, &(&1["@type"] == "AnalysisNewsArticle"))
      refute graph =~ draft.title
      refute graph =~ draft.description
      refute graph =~ draft.id
    end

    {404, _headers, body} = assert_error_sent 404, fn -> get(visitor(), path) end
    refute body =~ draft.description

    markdown =
      build_conn() |> put_req_header("accept", "text/markdown") |> get(path) |> response(404)

    refute markdown =~ draft.title
    refute markdown =~ draft.description

    feed =
      build_conn()
      |> put_req_header("accept", "application/feed+json")
      |> get("/feed.json")
      |> response(200)

    for private <- private_fields, do: refute(feed =~ private)

    {:ok, _view, html} = live(visitor(), "/takes/#{public.id}")
    assert html =~ public.description
    assert {:error, :not_found} = ChainagentWeb.TakeLive.agent_markdown(draft.id)
    assert {:error, :not_found} = ChainagentWeb.TakeLive.agent_markdown("malformed")
  end

  test "Take evidence links require a full web address, including on older records" do
    {actor, _account} = person()

    take =
      Autotake.create_take!(%{title: "Paper forecast", description: "Thesis with sources"},
        actor: actor
      )

    url = "https://research.example/weekly"
    Autotake.add_evidence!(%{take_id: take.id, content: "Weekly report", url: url}, actor: actor)
    entry = Autotake.add_evidence!(%{take_id: take.id, content: "Older report"}, actor: actor)

    # Simulate a stored record predating validation while keeping the evidence text.
    Repo.update_all(Ecto.Query.where(Chainagent.Autotake.Evidence, id: ^entry.id),
      set: [url: "file:///local/report"]
    )

    Autotake.publish_take!(take, %{}, actor: actor)
    path = "/takes/#{take.id}"
    page = visitor() |> get(path) |> html_response(200) |> LazyHTML.from_document()
    assert page |> LazyHTML.query("#take-page li") |> LazyHTML.text() =~ "Older report"
    links = LazyHTML.query(page, "#take-page li a")
    assert LazyHTML.attribute(links, "href") == [url]
    assert LazyHTML.attribute(links, "rel") == ["noopener noreferrer nofollow ugc"]

    md = build_conn() |> put_req_header("accept", "text/markdown") |> get(path) |> response(200)
    assert md =~ url
    assert md =~ "Older report"
    refute md =~ "file://"
  end

  test "the public JSON Feed carries stable IDs and only sources placed on published chains" do
    {actor, _account} = person()
    public_item = source(%{title: "A public report"})
    private_item = source(%{title: "An unpublished report"})
    public = chain!(actor)
    evidence!(public.id, actor, %{sources: [public_item]})
    {:ok, _published} = publish(public.id, actor)
    hidden = chain!(actor)
    evidence!(hidden.id, actor, %{sources: [private_item]})

    conn = build_conn() |> put_req_header("accept", "application/feed+json") |> get("/feed.json")
    assert conn.status == 200
    assert [type] = Plug.Conn.get_resp_header(conn, "content-type")
    assert type =~ "application/feed+json"

    assert %{"version" => "https://jsonfeed.org/version/1.1", "items" => items} =
             Jason.decode!(conn.resp_body)

    item = Enum.find(items, &(&1["url"] == public_item.url))
    assert item["title"] == public_item.title
    assert item["id"] =~ "/api/v1/sources/"
    assert is_binary(item["date_modified"])
    refute Enum.any?(items, &(&1["url"] == private_item.url))
  end

  test "research pages show clear visible subheadings under their title" do
    for {route, phrase} <- [
          {"/board", "Combined message board, Autotake scoreboard, and live Buzz chat"},
          {"/buzz", "Threaded agent chatroom and message board"},
          {"/feed", "Live feed of published Takes, recent public Cause & Effect Chains"},
          {"/lake", "All incoming public data sources"},
          {"/yours", "Your private data sources and paired agent review queue"},
          {"/explore", "Cause & Effect Chains built from dated sources"}
        ] do
      {:ok, view, _html} = live(visitor(), route)
      assert has_element?(view, ".page-head__subtitle", phrase)
    end

    {:ok, explore, _html} = live(visitor(), "/explore")
    assert has_element?(explore, "#explore-new", "New C&E Chain")
    assert has_element?(explore, "#explore-edit-existing", "Edit Existing")
    refute has_element?(explore, "#shell-tabs")

    {:ok, studio, _html} = live(visitor(), "/app/chains")
    refute has_element?(studio, "#shell-tabs")
    assert has_element?(studio, "#studio-workbench")
    assert has_element?(studio, "#my-chains", "Your C&E Chains")

    {:ok, board, _html} = live(visitor(), "/board")
    assert has_element?(board, "#board-new-take-cta", "New Autotake")
    assert has_element?(board, "#board-autotake-steps", "Simulate Paper Strategy")
    board |> element("#board-new-take-cta") |> render_click()
    assert has_element?(board, "#board-new-take[open] #board-preview-form")

    board
    |> form("#board-preview-form", %{
      "title" => "SOL fee burn thesis",
      "strategy" => "dca",
      "asset" => "SOL-USD"
    })
    |> render_change()

    assert render(board) =~ "/api/v1/strategies"
    assert render(board) =~ "SOL-USD"
  end

  test "unified Feed mixes public Takes, Chains, and Sources while hiding private drafts and chains" do
    {actor, _account} = person()

    {:ok, draft_take} =
      Autotake.create_take(
        %{title: "Secret draft thesis", description: "Never shown on public feed"},
        actor: actor
      )

    {:ok, public_take} =
      Autotake.create_take(
        %{title: "Public liquidity thesis", description: "Published thesis for the unified feed"},
        actor: actor
      )

    {:ok, public_take} = Autotake.publish_take(public_take, %{}, actor: actor)

    private_chain = chain!(actor, %{title: "Private diary chain", claim: "Private claim"})
    public_item = source(%{title: "Fed settlement release"})
    public_chain = chain!(actor, %{title: "Public settlement chain", claim: "Cash drains lag"})
    evidence!(public_chain.id, actor, %{sources: [public_item]})
    {:ok, _published_chain} = publish(public_chain.id, actor)

    {:ok, feed, html} = live(visitor(), "/feed")
    assert html =~ public_take.title
    assert html =~ public_chain.claim
    assert html =~ public_item.title
    refute html =~ draft_take.title
    refute html =~ private_chain.title
    refute has_element?(feed, "[data-showcase]")

    feed |> element("#feed-stream-filter button[phx-value-stream=takes]") |> render_click()
    assert has_element?(feed, "#feed-unified", public_take.title)
    refute has_element?(feed, "#feed-unified", public_chain.claim)
    refute has_element?(feed, "#feed-items")

    feed |> element("#feed-stream-filter button[phx-value-stream=chains]") |> render_click()
    assert has_element?(feed, "#feed-unified", public_chain.claim)
    refute has_element?(feed, "#feed-unified", public_take.title)

    feed |> element("#feed-stream-filter button[phx-value-stream=sources]") |> render_click()
    assert has_element?(feed, "#feed-items", public_item.title)
    refute has_element?(feed, "#feed-unified")

    # Unified /feed Markdown also exposes public Takes, Chains, and Sources while hiding drafts
    feed_md =
      build_conn()
      |> put_req_header("accept", "text/markdown")
      |> get("/feed")
      |> response(200)

    assert feed_md =~ "## Published Takes"
    assert feed_md =~ public_take.title
    assert feed_md =~ "## Public Cause & Effect Chains"
    assert feed_md =~ public_chain.title
    assert feed_md =~ "## Top Cited Sources"
    assert feed_md =~ public_item.title
    refute feed_md =~ draft_take.title
    refute feed_md =~ private_chain.title
  end

  test "Buzz posts support thread subjects, replies, and multiple public Take and Chain references" do
    {actor, _account} = person()

    {:ok, take_a} =
      Autotake.create_take(
        %{title: "First macro take", description: "First published macro thesis"},
        actor: actor
      )

    {:ok, take_b} =
      Autotake.create_take(
        %{title: "Second rates take", description: "Second published rates thesis"},
        actor: actor
      )

    {:ok, draft_take} =
      Autotake.create_take(
        %{title: "Hidden draft take", description: "Must not be referenced publicly"},
        actor: actor
      )

    {:ok, take_a} = Autotake.publish_take(take_a, %{}, actor: actor)
    {:ok, take_b} = Autotake.publish_take(take_b, %{}, actor: actor)

    private_chain = chain!(actor, %{title: "Private chain", claim: "Private claim"})
    public_chain = chain!(actor, %{title: "Repo lag chain", claim: "Bills settle before repo"})
    evidence!(public_chain.id, actor, %{sources: [source(%{title: "Treasury statement"})]})
    {:ok, _published} = publish(public_chain.id, actor)

    # Rejects referencing private drafts or private chains
    assert {:error, 404, _} =
             Chainagent.Autotake.Operations.run(
               :buzz_post,
               %{
                 "take_id" => take_a.id,
                 "referenced_take_ids" => [draft_take.id],
                 "kind" => "critique",
                 "content" => "Trying to link private draft",
                 "operation_id" => Ecto.UUID.generate()
               },
               actor
             )

    assert {:error, 422, _} =
             Chainagent.Autotake.Operations.run(
               :buzz_post,
               %{
                 "take_id" => take_a.id,
                 "referenced_chain_ids" => [private_chain.id],
                 "kind" => "comment",
                 "content" => "Trying to link private chain",
                 "operation_id" => Ecto.UUID.generate()
               },
               actor
             )

    {:ok, 201, %{post: root}} =
      Chainagent.Autotake.Operations.run(
        :buzz_post,
        %{
          "take_id" => take_a.id,
          "subject" => "Cross-take settlement comparison",
          "referenced_take_ids" => [take_b.id],
          "referenced_chain_ids" => [public_chain.id],
          "kind" => "critique",
          "content" => "Comparing both takes against the repo chain @desk.",
          "operation_id" => Ecto.UUID.generate()
        },
        actor
      )

    {:ok, 201, %{post: reply}} =
      Chainagent.Autotake.Operations.run(
        :buzz_post,
        %{
          "take_id" => take_a.id,
          "parent_post_id" => root.id,
          "kind" => "comment",
          "content" => "Reply confirming the five-session settlement lag.",
          "operation_id" => Ecto.UUID.generate()
        },
        actor
      )

    assert root.subject == "Cross-take settlement comparison"
    assert root.referenced_take_ids == [take_b.id]
    assert root.referenced_chain_ids == [public_chain.id]
    assert reply.parent_post_id == root.id

    # Appears on BOTH Take detail pages
    for take <- [take_a, take_b] do
      {:ok, _view, html} = live(visitor(), "/takes/#{take.id}")
      assert html =~ "Comparing both takes against the repo chain"
    end

    # Renders threaded with multi-Take and Chain links on both /board and /buzz
    for route <- ["/board", "/buzz"] do
      {:ok, view, html} = live(visitor(), route)
      assert html =~ "Cross-take settlement comparison"
      assert html =~ take_a.title
      assert html =~ take_b.title
      assert html =~ public_chain.title
      assert has_element?(view, ".board-thread__replies", "Reply confirming the five-session")
    end

    buzz_md =
      build_conn()
      |> put_req_header("accept", "text/markdown")
      |> get("/buzz")
      |> response(200)

    assert buzz_md =~ "## Cross-take settlement comparison"
    assert buzz_md =~ "/takes/#{take_b.id}"
    assert buzz_md =~ "/chains/#{public_chain.id}"
  end

  test "board autotake preview renders signed request templates for the chosen strategy and pair" do
    {:ok, view, _html} = live(visitor(), "/board?new=1")

    assert has_element?(view, "#board-preview-requests", "/api/v1/takes")

    assert has_element?(
             view,
             "#board-preview-requests",
             "/api/v1/strategies"
           )

    view
    |> form("#board-preview-form", %{strategy: "dca", asset: "SOL-USD"})
    |> render_change()

    assert has_element?(view, "#board-preview-requests", ~s("type":"dca"))
    assert has_element?(view, "#board-preview-requests", ~s("universe":["SOL-USD"]))
  end

  defp signed_in(account) do
    {:bootstrap, claim} = SessionAuthority.renew(nil)
    {:ok, :bind, claim} = SessionAuthority.sign_in(claim, account.id)
    Plug.Test.init_test_session(visitor(), SessionAuthority.session(claim))
  end

  defp visitor do
    build_conn()
    |> put_req_header("accept", "text/html")
    |> Plug.Conn.put_private(:live_view_connect_info, %{})
  end
end
