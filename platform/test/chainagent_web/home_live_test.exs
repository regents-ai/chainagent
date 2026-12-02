defmodule ChainagentWeb.HomeLiveTest do
  # The home page (`ChainagentWeb.HomeLive`): the newest public chain stands whole,
  # its claim, Spine and the words of its Graph, and the next newest follow as
  # tiles; with no public chain, one line and New. A private chain never shows. How
  # the page sits at each width and theme, and the picture itself, are checked in
  # the browser (test/browser/homepage.spec.ts).
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.ResearchFixtures
  alias ChainagentWeb.HomeLive

  @endpoint ChainagentWeb.Endpoint

  @line "Cause and effect, built from sources"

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
             "Public chains show here once someone publishes one."
           )

    assert has_element?(view, ~s(#home-empty a[href="/app/chains"]), "New")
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
    order = [@line, "Feed", "New", "Explore", "Agent guide"]

    assert in_order?(text(html, "#home-content"), order)
    assert in_order?(HomeLive.agent_markdown(), ["# Chainagent" | order])
    assert text(html, "h1") == @line
  end

  test "the seeded workbench updates the observatory and resets edits" do
    {:ok, view, _html} = live(visitor(), "/")
    hype = "#home-wb-node-eth-n3 .home-wb__row-btn"
    prior = "#home-wb-node-alpha-n5 .home-wb__row-btn"

    refute has_element?(
             view,
             "[phx-click=select_perspective], .home-wb__tabs, .home-perspectives"
           )

    assert has_element?(view, ".home-hero #home-observatory")
    assert has_element?(view, ".home-hero #home-workbench #home-wb-composer")
    assert has_element?(view, ".home-hero #home-workbench #home-wb-conclusion")
    refute has_element?(view, ".home-hero .home-install")
    assert has_element?(view, ".home-surfaces .home-install")

    assert has_element?(
             view,
             "#home-wb-conclusion",
             "Constructive thesis tempered by unlock drag"
           )

    assert has_element?(view, "#{hype}[aria-pressed=false]")
    assert has_element?(view, "#{prior}[aria-pressed=true]")
    assert has_element?(view, "#home-frontier .home-frontier__minus", "−1")
    # The disagreed hype series draws unlit, and the conclusion takes the verdict's ink.
    assert has_element?(view, "path.chain-field__series[data-lane='0'][data-powered=false]")
    assert has_element?(view, "path.chain-field__link--read[data-lane='0'][data-powered=false]")
    assert has_element?(view, "[data-field-node='output-core'].chain-field__ink--supports")

    view |> element(hype) |> render_click()
    assert has_element?(view, "#home-wb-node-eth-n3[data-just-toggled=true]")

    assert has_element?(
             view,
             "#home-wb-delta",
             "Agreed with Hype in ETH Core · Conviction 74% → 62%"
           )

    assert has_element?(
             view,
             "#home-wb-conclusion",
             "Mixed consensus with unverified hype"
           )

    assert has_element?(
             view,
             "[data-field-node='eth-n3'][data-powered=true].chain-field__ink--disputes"
           )

    refute has_element?(view, "path.chain-field__series[data-lane='0'][data-powered=false]")
    assert has_element?(view, "[data-field-node='output-core'].chain-field__ink--lit")

    view |> element(prior) |> render_click()
    assert has_element?(view, "#{prior}[aria-pressed=false]")
    refute has_element?(view, "#home-wb-node-eth-n3[data-just-toggled=true]")

    assert has_element?(
             view,
             "#home-wb-delta",
             "Disagreed with Prior in ETH Core · Conviction 62% → 54%"
           )

    view |> form("#home-wb-composer", %{title: "Old news", on: "2000-01-01"}) |> render_submit()
    refute has_element?(view, "#home-workbench", "Old news")

    view |> form("#home-wb-composer", %{title: "Custody update"}) |> render_submit()
    assert has_element?(view, "#home-field-status", "6")
    view |> element(~s(button[aria-label="Remove custom node: Custody update"])) |> render_click()
    refute has_element?(view, "#home-workbench", "Custody update")

    view
    |> form("#home-wb-composer", %{title: "Protocol hack forces liquidity halt", tag: "fact"})
    |> render_submit()

    assert has_element?(view, "[data-field-node='custom-2'].chain-field__ink--disputes")
    assert has_element?(view, "#home-wb-node-custom-2 .home-wb__toggle--sub")

    view |> element("#home-wb-reset") |> render_click()
    refute has_element?(view, "#home-wb-reset")
    refute has_element?(view, "#home-workbench [data-just-toggled=true]")
    refute has_element?(view, "#home-workbench", "Protocol hack forces liquidity halt")
    assert has_element?(view, "#{hype}[aria-pressed=false]")
    assert has_element?(view, "#{prior}[aria-pressed=true]")

    assert has_element?(
             view,
             "#home-wb-conclusion",
             "Constructive thesis tempered by unlock drag"
           )
  end

  test "an event's importance and a dated node move the conviction" do
    {:ok, view, _html} = live(visitor(), "/")
    today = Date.utc_today()

    view |> form("#home-wb-weight-eth-n4", %{importance: "5"}) |> render_change()

    assert has_element?(
             view,
             "#home-wb-delta",
             "Importance 5 for Event in ETH Core · Conviction 74% → 78%"
           )

    assert has_element?(view, "[role=meter][aria-valuenow='78']")
    assert has_element?(view, "#home-wb-node-eth-n4 .home-wb__weight-value", "5")
    assert has_element?(view, "#home-wb-importance-eth-n4[value='5']")

    view |> form("#home-wb-weight-alpha-n5", %{importance: "1"}) |> render_change()
    assert has_element?(view, "[role=meter][aria-valuenow='74']")

    view |> element("#home-wb-reset") |> render_click()
    assert has_element?(view, "[role=meter][aria-valuenow='74']")
    assert has_element?(view, "#home-wb-importance-eth-n4[value='3']")
    assert has_element?(view, "#home-wb-importance-alpha-n5[value='3']")

    on = Date.add(today, -10)
    view |> element("[data-chain-id=drag][phx-click=select_chain]") |> render_click()

    view
    |> form("#home-wb-composer", %{
      title: "Treasury buybacks",
      tag: "fact",
      on: Date.to_iso8601(on)
    })
    |> render_submit()

    assert has_element?(view, ~s(#home-wb-node-custom-1 time[datetime="#{Date.to_iso8601(on)}"]))
    assert has_element?(view, "[data-field-node='custom-1'][data-lane='2']")
    assert has_element?(view, "[role=meter][aria-valuenow='77']")

    view |> form("#home-wb-weight-custom-1", %{importance: "5"}) |> render_change()
    assert has_element?(view, "[data-chain-id=drag]", "−5%")
    assert has_element?(view, "[role=meter][aria-valuenow='79']")
  end

  test "the feeder chips, conclusion and meter follow the same verdict through a thin core" do
    {:ok, view, _} = live(visitor(), "/")
    macro = "#home-wb-feeders [data-chain-id=macro]"
    drag = "#home-wb-feeders [data-chain-id=drag]"
    assert has_element?(view, "#{macro}[data-stance=supporting]", "+12%")
    assert has_element?(view, "#{drag}[data-stance=disputing]", "−10%")

    for lane <- [1, 2] do
      assert has_element?(view, "path[data-feeder-lane='#{lane}']")
      assert has_element?(view, "[data-field-node][data-lane='#{lane}']")
    end

    for {tab, id, score, label, title, added_score} <- [
          {macro, "macro-1", 71, "Macro Flows", "ETF outflows accelerate sharply", 68},
          {drag, "drag-5", 77, "Unlock Drag", "Treasury buybacks ease yield pressure", 80}
        ] do
      view |> element("#{tab}[phx-click=select_chain]") |> render_click()
      assert has_element?(view, "#{tab}[role=tab][aria-selected=true]")
      assert has_element?(view, "[role=meter][aria-valuenow='74']")
      assert has_element?(view, "input[placeholder='Add to #{label}…']")
      view |> element("#home-wb-node-#{id} .home-wb__row-btn") |> render_click()
      assert has_element?(view, "[role=meter][aria-valuenow='#{score}']")
      assert has_element?(view, "#home-wb-node-#{id} button[aria-pressed=false]")
      view |> form("#home-wb-composer", %{title: title, tag: "fact"}) |> render_submit()
      assert has_element?(view, "[role=meter][aria-valuenow='#{added_score}']")

      assert has_element?(
               view,
               "[data-field-node='custom-1'][data-lane='#{if tab == macro, do: 1, else: 2}']"
             )

      view |> element("button[aria-label='Remove custom node: #{title}']") |> render_click()
      assert has_element?(view, "[role=meter][aria-valuenow='#{score}']")
      view |> element("#home-wb-reset") |> render_click()
      assert has_element?(view, "[data-chain-id=core][aria-selected=true]")
    end

    for {tab, chain, stance, score, ink} <- [
          {macro, "macro", "Contested thesis", 62, "lit"},
          {drag, "drag", "Core and macro flows align", 84, "supports"}
        ] do
      view |> element(tab) |> render_click()

      for i <- 1..5,
          do: view |> element("#home-wb-node-#{chain}-#{i} .home-wb__row-btn") |> render_click()

      assert has_element?(view, "#{tab}[data-stance=muted]", "0%")
      assert has_element?(view, "#home-wb-conclusion", stance)
      assert has_element?(view, "[role=meter][aria-valuenow='#{score}']")
      assert has_element?(view, "[data-field-node='output-core'].chain-field__ink--#{ink}")
      assert has_element?(view, "path[data-feeder-lane][data-powered=false]")
      view |> element("#home-wb-reset") |> render_click()
    end

    for id <- ~w(eth-n2 eth-n4 alpha-n5),
        do: view |> element("#home-wb-node-#{id} .home-wb__row-btn") |> render_click()

    assert has_element?(view, "#home-wb-conclusion", "Thin evidence")

    assert has_element?(
             view,
             "#home-wb-conclusion",
             "Core 1/5 · Macro Flows +12% · Unlock Drag −10%"
           )

    assert has_element?(view, "#home-wb-conclusion [role=meter][aria-valuenow='26']")
    assert has_element?(view, "[data-field-node='output-core'].chain-field__ink--lit")
    assert has_element?(view, "#home-frontier .home-frontier__minus", "−2")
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

  defp visitor do
    build_conn()
    |> put_req_header("accept", "text/html")
    |> Plug.Conn.put_private(:live_view_connect_info, %{})
  end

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
