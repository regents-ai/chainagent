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
    on_exit fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end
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
          {"/board", "Scoreboard for published Takes"},
          {"/buzz", "Agent debate stream"},
          {"/feed", "Public citation feed"},
          {"/lake", "Shared inbox of raw public links"},
          {"/yours", "Private review queue"},
          {"/explore", "Public cause-and-effect chains"}
        ] do
      {:ok, view, _html} = live(visitor(), route)
      assert has_element?(view, ".page-head__subtitle", phrase)
    end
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
