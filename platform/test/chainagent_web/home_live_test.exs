defmodule ChainagentWeb.HomeLiveTest do
  # The home page (`ChainagentWeb.HomeLive`): the journey's still picture, the demo
  # whose Chain follows each choice, then the newest public chain whole, its claim,
  # Spine and the words of its Graph, and the next newest as tiles; with no public
  # chain, one line and New. A private chain never shows. How the page sits at each
  # width and theme is checked in the browser (test/browser/homepage.spec.ts and
  # test/browser/home_demo.spec.ts).
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.{Research, ResearchFixtures}
  alias ChainagentWeb.HomeLive

  @endpoint ChainagentWeb.Endpoint

  @line "Build a cause & effect chain."

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
  end

  test "with no public chain the page says so in one line and offers New" do
    {person, _account} = ResearchFixtures.person()
    private = ResearchFixtures.chain!(person, %{claim: "Kept to myself."})

    {:ok, view, html} = live(visitor(), "/")

    assert has_element?(
             view,
             "#home-empty",
             "Public Cause & Effect Chains show here once someone publishes one."
           )

    assert has_element?(view, ~s(#home-empty a[href="/app/chains"]), "New Claim")
    refute has_element?(view, "#home-chain")
    refute has_element?(view, "#home-recent")
    refute html =~ private.claim
  end

  test "the newest public chain stands whole, and the next newest follow as tiles" do
    {person, _account} = ResearchFixtures.person()

    older = ResearchFixtures.chain!(person, %{claim: "The older claim."})
    ResearchFixtures.evidence!(older.id, person)
    {:ok, _published} = ResearchFixtures.publish(older.id, person)

    newest = ResearchFixtures.chain!(person, %{claim: "The newest claim."})

    cause =
      ResearchFixtures.evidence!(newest.id, person, %{title: "Storm", event_on: ~D[2026-03-01]})

    effect =
      ResearchFixtures.evidence!(newest.id, person, %{
        title: "Harbour shut",
        event_on: ~D[2026-03-04]
      })

    ResearchFixtures.link!(newest.id, person, cause, effect, :led_to)
    {:ok, _published} = ResearchFixtures.publish(newest.id, person)

    {:ok, view, _html} = live(visitor(), "/")

    assert has_element?(view, ~s(#home-chain-claim a[href="/chains/#{newest.id}"]), newest.claim)

    assert has_element?(
             view,
             ~s(#home-spine li a[href="/chains/#{newest.id}?node=#{cause.id}"]),
             "Storm"
           )

    cards =
      view
      |> element("#home-canvas")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("a.canvas-card__link")
      |> LazyHTML.attribute("href")

    assert cards == [
             "/chains/#{newest.id}?node=#{cause.id}",
             "/chains/#{newest.id}?node=#{effect.id}"
           ]

    assert has_element?(view, ~s(#home-recent a.chain-tile__claim[href="/chains/#{older.id}"]))
    refute has_element?(view, "#home-empty")
  end

  test "the page and its agent copy read in the same order" do
    html = visitor() |> get("/") |> html_response(200)

    order = [
      @line,
      "Feed",
      "New Claim",
      "Agent-native",
      "WebMCP",
      "MCP",
      "CLI",
      "GitHub",
      "Agent guide"
    ]

    assert in_order?(text(html, "#home-content"), order)
    assert in_order?(HomeLive.agent_markdown(), ["# Chainagent" | order])
    assert text(html, "h1") == @line
  end

  test "hero puts Feed and New Claim on the left, Agent-native on the right, and removes /explore" do
    {:ok, view, _html} = live(visitor(), "/")

    refute has_element?(view, "#home-agent-tools-button")
    refute has_element?(view, "#home-header-github")
    refute has_element?(view, "#home-explore")

    assert has_element?(
             view,
             ~s(.home-hero__actions a#home-feed.home-cta--main[href="/feed"]),
             "Feed"
           )

    assert has_element?(view, ~s(.home-hero__actions a#home-new[href="/app/chains"]), "New Claim")
    assert has_element?(view, "#home-tour-start")

    assert has_element?(view, "#home-agent-native h2", "Agent-native")

    assert has_element?(
             view,
             ~s(#home-agent-native button#home-agent-webmcp[aria-controls="home-agent-tools"]),
             "WebMCP"
           )

    assert has_element?(
             view,
             ~s(#home-agent-native button#home-agent-mcp[aria-controls="home-agent-mcp-dialog"]),
             "MCP"
           )

    assert has_element?(
             view,
             ~s(#home-agent-native button#home-agent-cli[aria-controls="home-agent-cli-dialog"]),
             "CLI"
           )

    assert has_element?(
             view,
             ~s(#home-agent-native a#home-github[href="https://github.com/regents-ai/chainagent"]),
             "GitHub"
           )

    assert has_element?(view, ~s(#home-agent-native a#home-agents[href="/agents"]), "Agent guide")

    assert has_element?(view, "#home-agent-tools")
    assert has_element?(view, "#home-agent-mcp-dialog")
    assert has_element?(view, "#home-agent-cli-dialog")

    tour_html = view |> element("#home-tour") |> render()
    assert tour_html =~ ~s(data-target="#home-feed")
    assert tour_html =~ ~s(data-target="#home-new")
    assert tour_html =~ ~s(data-target="#home-agent-native")
    refute tour_html =~ ~s(data-target="#home-explore")

    assert visitor() |> get("/explore") |> Map.fetch!(:status) == 404
  end

  test "the journey's five chapters stand beside one still picture" do
    {:ok, view, html} = live(visitor(), "/")

    assert has_element?(view, "#home-journey[data-chapter='1']")

    for n <- 1..5,
        do: assert(has_element?(view, "#home-journey-ch-#{n}[data-chapter='#{n}'] h2"))

    stage = "#home-journey-stage[phx-update=ignore][inert][aria-hidden=true] #home-journey-chain"

    for layer <- ~w(simple detailed),
        do: assert(has_element?(view, "#{stage} [data-layer=#{layer}]"))

    picture = html |> LazyHTML.from_document() |> LazyHTML.query("#home-journey-chain")
    assert Enum.count(LazyHTML.query(picture, "path[data-wire][pathLength='100']")) > 0
    assert Enum.count(LazyHTML.query(picture, "[data-node]")) > 0
    assert Enum.empty?(LazyHTML.query(picture, "[data-node]:not([data-side])"))
  end

  test "each incoming item joins the chain on the side chosen, and Deal again starts over" do
    {:ok, view, _html} = live(visitor(), "/")

    assert has_element?(view, "#home-demo-chain[data-view=simple]")
    assert level?(view, 74)
    assert has_element?(view, "#home-demo-chain-take-momentum[data-running]")

    view |> element("#home-take-skip") |> render_click()
    refute has_element?(view, "#home-demo-chain [data-node='core-in-1']")
    assert level?(view, 74)

    view |> element("#home-reset") |> render_click()

    for {item, side} <- [
          {"core-in-1", "supports"},
          {"core-in-2", "disputes"},
          {"core-in-3", "supports"},
          {"core-in-4", "supports"}
        ] do
      assert has_element?(view, "#home-incoming-#{item}")
      view |> element("#home-take-#{side}") |> render_click()
      refute has_element?(view, "#home-incoming-#{item}")
      assert has_element?(view, "#home-demo-chain-lane-#{item}[data-side=#{side}][data-latest]")
      assert has_element?(view, "#home-demo-chain-node-#{item}[aria-pressed=true]")
    end

    assert has_element?(view, "#home-incoming-empty")
    refute has_element?(view, "#home-take-supports")
    refute level?(view, 74)
    assert has_element?(view, "#home-demo-chain-take-stand-aside[data-running]")
    refute has_element?(view, "#home-demo-chain-take-momentum[data-running]")

    view |> element("#home-deal") |> render_click()
    assert has_element?(view, "#home-incoming-core-in-1")
    refute has_element?(view, "#home-demo-chain [data-node='core-in-1']")
    assert level?(view, 74)
  end

  test "Agent Takes plays the agent's saved call on each item until the visitor's next change" do
    {:ok, view, _html} = live(visitor(), "/")
    call = "#home-agent-take .home-incoming__last"
    refute has_element?(view, call)

    # The core queue's saved calls: supports 85%, skip 100%, then disputes 10% last.
    view |> element("#home-agent-take") |> render_click()
    assert has_element?(view, "#home-demo-chain-lane-core-in-1[data-side=supports][data-latest]")
    assert has_element?(view, "#{call} [data-side=supports]")
    assert has_element?(view, call, "85%")

    view |> element("#home-agent-take") |> render_click()
    refute has_element?(view, "#home-demo-chain [data-node='core-in-2']")
    assert has_element?(view, "#home-demo-chain-lane-core-in-1[data-latest]")
    assert has_element?(view, "#{call} [data-side=skip]")
    assert has_element?(view, call, "100%")

    view |> element("#home-take-supports") |> render_click()
    assert has_element?(view, "#home-demo-chain-lane-core-in-3[data-side=supports]")
    refute has_element?(view, call)

    view |> element("#home-agent-take") |> render_click()
    assert has_element?(view, "#home-demo-chain-lane-core-in-4[data-side=disputes][data-latest]")
    assert has_element?(view, "#home-incoming-empty")
    refute has_element?(view, "#home-agent-take")
    assert has_element?(view, "#home-agent-last [data-side=disputes]")
    assert has_element?(view, "#home-agent-last", "10%")
    assert has_element?(view, "#home-deal")

    view |> element("#home-demo-chain-node-eth-n1") |> render_click()
    refute has_element?(view, "#home-agent-last")
    assert has_element?(view, "#home-deal")
  end

  test "in the detailed view a node can be weighed, switched off and removed" do
    {:ok, view, _html} = live(visitor(), "/")

    view |> element("#home-view input[value=detailed]") |> render_click(%{value: "detailed"})
    assert has_element?(view, "#home-demo-chain[data-view=detailed]")

    view |> form("#home-demo-chain-weight-eth-n4", %{importance: "5"}) |> render_change()
    assert has_element?(view, "#home-demo-chain-importance-eth-n4[value='5']")
    assert level?(view, 78)

    switch = "#home-demo-chain-switch-alpha-n5"
    view |> element(switch) |> render_click()
    assert has_element?(view, "#{switch}[aria-pressed=false]")
    refute has_element?(view, "#home-demo-chain-row-alpha-n5")
    refute level?(view, 78)
    view |> element(switch) |> render_click()
    assert has_element?(view, "#{switch}[aria-pressed=true]")
    assert level?(view, 78)

    refute has_element?(view, "#home-demo-chain-remove-eth-n4")
    view |> element("#home-take-supports") |> render_click()
    assert has_element?(view, "#home-demo-chain-row-core-in-1")
    view |> element("#home-demo-chain-remove-core-in-1") |> render_click()
    refute has_element?(view, "#home-demo-chain [data-node='core-in-1']")
    assert has_element?(view, "#home-incoming-core-in-2")
    assert level?(view, 78)

    view |> element("#home-reset") |> render_click()
    assert has_element?(view, "#home-demo-chain-importance-eth-n4[value='3']")
    assert has_element?(view, "#home-incoming-core-in-1")
    assert has_element?(view, "#home-demo-chain[data-view=detailed]")
    assert level?(view, 74)
  end

  test "each chain tab opens that chain with its own queue, and a chain's cube opens it too" do
    {:ok, view, _html} = live(visitor(), "/")

    assert has_element?(view, "#home-demo-tab-core[aria-selected=true]")
    assert has_element?(view, "#home-demo-chain-lane-macro[data-kind=chain][data-side=supports]")

    view |> element("#home-demo-tab-macro") |> render_click()
    assert has_element?(view, "#home-demo-tab-macro[aria-selected=true]")
    assert has_element?(view, "#home-incoming-macro-in-1")
    assert has_element?(view, "#home-demo-chain-lane-macro-1")
    refute has_element?(view, "#home-demo-chain-lane-eth-n1")
    assert level?(view, 74)

    for i <- 1..5,
        do: view |> element("#home-demo-chain-node-macro-#{i}") |> render_click()

    refute level?(view, 74)
    view |> element("#home-demo-tab-core") |> render_click()
    assert has_element?(view, "#home-incoming-core-in-1")
    assert has_element?(view, "#home-demo-chain-lane-macro[data-side=off]")

    view |> element("#home-demo-chain-node-drag") |> render_click()
    assert has_element?(view, "#home-demo-tab-drag[aria-selected=true]")
    assert has_element?(view, "#home-incoming-drag-in-1")
  end

  test "the top bar shows Sign in for visitors, an account link when signed in, and never loops on revoked sessions" do
    {:ok, visitor_view, _html} = live(visitor(), "/")

    assert has_element?(
             visitor_view,
             "#account-control [data-account-target='sign-in']",
             "Sign in"
           )

    {_person, account} = ResearchFixtures.person()
    {:bootstrap, claim} = SessionAuthority.renew(nil)
    {:ok, :bind, claim} = SessionAuthority.sign_in(claim, account.id)

    signed_in_conn =
      visitor()
      |> Plug.Test.init_test_session(SessionAuthority.session(claim))

    {:ok, signed_in_view, _html} = live(signed_in_conn, "/")
    assert has_element?(signed_in_view, ~s(#account-control a#account-chip[href="/account"]))
    assert has_element?(signed_in_view, "#account-control [data-account-target='profile']")
    refute has_element?(signed_in_view, "#account-control [data-account-target='sign-in']")

    SessionAuthority.revoke(claim)

    revoked_conn =
      visitor()
      |> Plug.Test.init_test_session(SessionAuthority.session(claim))

    {:ok, revoked_view, _html} = live(revoked_conn, "/")

    assert has_element?(
             revoked_view,
             "#account-control [data-account-target='sign-in']",
             "Sign in"
           )

    refute has_element?(revoked_view, "#account-control [data-account-target='profile']")
  end

  test "home page and public Markdown docs stay synced with the live WebMCP tool count" do
    count = ChainagentWeb.Components.AgentTools.count()
    assert count == ChainagentWeb.Capabilities.webmcp_count()

    html = visitor() |> get("/") |> html_response(200)
    assert html =~ "#{count} WebMCP research tools"
    assert html =~ "Agents see #{count} WebMCP Tools"

    for path <- ["/llms.txt", "/about.md", "/docs.md"] do
      body = build_conn() |> get(path) |> response(200)
      assert body =~ "#{count} Chainagent"
      refute body =~ "58 Chainagent"
    end

    # Home page quickstart matches anonymous /mcp/research copy control, separate from signed /mcp
    fragment = LazyHTML.from_fragment(html)

    assert fragment |> LazyHTML.query("#home-install-command") |> LazyHTML.text() =~
             "/mcp/research"

    public_btn = LazyHTML.query(fragment, "#home-agent-copy-mcp")
    assert public_btn |> LazyHTML.text() |> String.trim() |> String.starts_with?("Public MCP")
    assert LazyHTML.attribute(public_btn, "data-mcp-endpoint") == ["/mcp/research"]
    assert hd(LazyHTML.attribute(public_btn, "title")) =~ "/mcp/research"
    assert hd(LazyHTML.attribute(public_btn, "aria-label")) =~ "/mcp/research"
    [public_payload] = LazyHTML.attribute(public_btn, "data-copy-text")
    assert %{"params" => %{"name" => "chains_list"}} = Jason.decode!(public_payload)

    signed_btn = LazyHTML.query(fragment, "#home-agent-copy-signed-mcp")

    if Enum.any?(signed_btn) do
      assert signed_btn |> LazyHTML.text() |> String.trim() |> String.starts_with?("Signed MCP")
      assert LazyHTML.attribute(signed_btn, "data-mcp-endpoint") == ["/mcp"]
      [signed_title] = LazyHTML.attribute(signed_btn, "title")
      assert signed_title =~ "/mcp"
      refute signed_title =~ "/mcp/research"
      [signed_payload] = LazyHTML.attribute(signed_btn, "data-copy-text")
      assert %{"params" => %{"name" => "chains_get"}} = Jason.decode!(signed_payload)
    end
  end

  test "plain-English C&E Chain workbench renders a live visual Canvas and saves directly to /chains/:id" do
    {person, account} = ResearchFixtures.person()
    {:bootstrap, claim} = SessionAuthority.renew(nil)
    {:ok, :bind, claim} = SessionAuthority.sign_in(claim, account.id)

    signed_in_conn =
      visitor()
      |> Plug.Test.init_test_session(SessionAuthority.session(claim))

    {:ok, view, _html} = live(signed_in_conn, "/")

    # Stock Cryptography Scare demo is already created with a live visual Canvas and no redundant Create and view button
    assert has_element?(view, "#home-workbench-canvas")
    refute has_element?(view, "#home-workbench-submit")
    assert has_element?(view, "#home-workbench-save-chain", "Save C&E Chain")
    refute has_element?(view, "#home-workbench-save-chain[disabled]")
    refute has_element?(view, "#home-workbench-save-take")

    # Editing text shows Create and view and disables Save C&E Chain until created
    custom =
      "A major cloud outage hurts Amazon fulfillment while Palantir defense contracts rise."

    view |> form("#home-workbench-form", %{take: custom}) |> render_change()
    assert has_element?(view, "#home-workbench-submit", "Create and view")
    assert has_element?(view, "#home-workbench-save-chain[disabled]")

    view |> form("#home-workbench-form", %{take: custom}) |> render_submit()
    refute has_element?(view, "#home-workbench-submit")
    refute has_element?(view, "#home-workbench-save-chain[disabled]")
    assert has_element?(view, "#home-workbench-tokens-down", "AMZNc")
    assert has_element?(view, "#home-workbench-tokens-up", "PLTR")

    # Saving creates a full dated, linked C&E Chain and opens /chains/:id (not an empty Lookup page)
    {:error, {:live_redirect, %{to: chain_path}}} =
      view |> element("#home-workbench-save-chain") |> render_click()

    assert [_, chain_id] = Regex.run(~r"^/chains/([0-9a-f-]{36})$", chain_path)
    chain = Research.get_chain!(chain_id, actor: person, load: [:nodes, :links])
    assert length(chain.nodes) >= 2
    assert Enum.all?(chain.nodes, &(not is_nil(&1.event_on)))
    assert length(chain.links) >= 1
  end

  test "GET /api/v1/takes/scaffold returns structured C&E Chain JSON and validates input length" do
    take =
      "Rumors of cryptography breaking cause worry for blockchains because it loses security, so those tokens go down while cybersecurity tokens go up."

    ok_conn = build_conn() |> get("/api/v1/takes/scaffold", %{take: take})
    assert ok_conn.status == 200

    body = Jason.decode!(ok_conn.resp_body)
    assert is_list(body["chain"]["steps"])
    assert Enum.any?(body["affected_tokens"]["down"], &(&1["symbol"] == "BTC"))
    assert Enum.any?(body["affected_tokens"]["up"], &(&1["symbol"] == "PLTR"))

    bad_conn = build_conn() |> get("/api/v1/takes/scaffold", %{take: "hi"})
    assert bad_conn.status == 422
    assert Jason.decode!(bad_conn.resp_body)["error"]["code"] == "invalid_take"
  end

  defp visitor do
    build_conn()
    |> put_req_header("accept", "text/html")
    |> Plug.Conn.put_private(:live_view_connect_info, %{})
  end

  # The demo picture's conviction, which sets the level its thesis fills to.
  defp level?(view, conviction),
    do: has_element?(view, "#home-demo-chain[style^='--level: #{conviction};']")

  defp text(html, selector),
    do:
      html
      |> LazyHTML.from_document()
      |> LazyHTML.query(selector)
      |> LazyHTML.text()
      |> String.trim()

  defp in_order?(text, words) do
    Enum.reduce_while(words, 0, fn word, from ->
      case :binary.match(text, word, scope: {from, byte_size(text) - from}) do
        {at, length} -> {:cont, at + length}
        :nomatch -> {:halt, false}
      end
    end)
    |> is_integer()
  end
end
