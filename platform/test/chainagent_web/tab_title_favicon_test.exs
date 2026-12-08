defmodule ChainagentWeb.TabTitleFaviconTest do
  use ExUnit.Case, async: false

  import Phoenix.ConnTest

  alias ChainagentWeb.PublicDocuments

  @endpoint ChainagentWeb.Endpoint
  @static_dir Path.expand("../../priv/static", __DIR__)

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    %{conn: build_conn()}
  end

  test "ships unique Graphite Teal favicon files across SVG, PNG, and ICO" do
    svg = File.read!(Path.join(@static_dir, "favicon.svg"))
    assert svg =~ ~s(fill="#248791")
    assert svg =~ ~s(fill="#FFFFFF")

    for file <- ~w(favicon-32.png favicon-192.png favicon.ico apple-touch-icon.png) do
      path = Path.join(@static_dir, file)
      assert File.exists?(path), "missing #{path}"
      assert File.stat!(path).size > 100
    end
  end

  test "formats root as Chainagent and subroutes as Chainagent · Subroute" do
    [page_title: root_title, page_description: root_desc] = PublicDocuments.page("/")
    assert root_title == "Chainagent"
    root_meta = PublicDocuments.metadata("/", root_title, root_desc)
    assert root_meta.title == "Chainagent"
    assert root_meta.prefix == ""

    for {path, expected} <- [
          {"/app", "Chainagent · App"},
          {"/feed", "Chainagent · Feed"},
          {"/board", "Chainagent · Board"},
          {"/buzz", "Chainagent · Buzz Chat"},
          {"/account", "Chainagent · Account"}
        ] do
      [page_title: title, page_description: desc] = PublicDocuments.page(path)
      meta = PublicDocuments.metadata(path, title, desc)
      assert meta.title == expected
      assert meta.prefix == "Chainagent · "
    end
  end

  test "GET / renders Chainagent title and v4 teal favicon links", %{conn: conn} do
    conn = get(conn, "/")
    assert conn.status == 200

    assert conn.resp_body =~ ~s(<title data-prefix="">Chainagent</title>)
    assert conn.resp_body =~ ~s(href="/favicon.svg?v=4")
    assert conn.resp_body =~ ~s(href="/favicon-32.png?v=4")
    assert conn.resp_body =~ ~s(href="/favicon.ico?v=4")
  end
end
