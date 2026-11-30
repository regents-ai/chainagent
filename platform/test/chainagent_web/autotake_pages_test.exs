defmodule ChainagentWeb.AutotakePagesTest do
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.{Autotake, Repo}

  @endpoint ChainagentWeb.Endpoint

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  test "public Board, Take and Buzz reads exclude draft research in HTML and Markdown" do
    {actor, _account} = person()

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

    {:ok, public} = Autotake.publish_take(public, %{}, actor: actor)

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

    for {route, visible, hidden} <- [
          {"/board", public.title, draft.title},
          {"/buzz", "Public critique", "Private critique"}
        ] do
      {:ok, view, html} = live(visitor(), route)
      assert html =~ visible
      refute html =~ hidden
      refute has_element?(view, "form[phx-submit=post], form[phx-submit=create_take]")

      markdown =
        build_conn() |> put_req_header("accept", "text/markdown") |> get(route) |> response(200)

      assert markdown =~ visible
      refute markdown =~ hidden
    end

    {:ok, _view, html} = live(visitor(), "/takes/#{public.id}")
    assert html =~ public.description
    assert {:error, :not_found} = ChainagentWeb.TakeLive.agent_markdown(draft.id)
    assert {:error, :not_found} = ChainagentWeb.TakeLive.agent_markdown("malformed")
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

  defp visitor do
    build_conn()
    |> put_req_header("accept", "text/html")
    |> Plug.Conn.put_private(:live_view_connect_info, %{})
  end
end
