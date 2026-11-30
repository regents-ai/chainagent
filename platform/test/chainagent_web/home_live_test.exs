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
    assert has_element?(view, "#home-wb-conclusion", "Reflexive breakout toward $5,000")
    assert has_element?(view, "#{hype}[aria-pressed=false]")
    assert has_element?(view, "#{prior}[aria-pressed=true]")
    assert has_element?(view, "#home-frontier .home-frontier__minus", "−1")
    assert has_element?(view, ".chain-field__rail.chain-field__feed--risk line")
    assert has_element?(view, ".chain-field__feed.chain-field__feed--hype path")

    view |> element(hype) |> render_click()
    assert has_element?(view, "#home-wb-node-eth-n3[data-just-toggled=true]")
    assert has_element?(view, "#home-wb-delta", "Added Hype · Conviction 90% → 68%")

    assert has_element?(
             view,
             "#home-wb-conclusion",
             "Mixed consensus with unverified retail hype"
           )

    assert has_element?(view, ".chain-field__rail.chain-field__feed--hype line")
    refute has_element?(view, ".chain-field__rail.chain-field__feed--risk")

    view |> element(prior) |> render_click()
    assert has_element?(view, "#{prior}[aria-pressed=false]")
    refute has_element?(view, "#home-wb-node-eth-n3[data-just-toggled=true]")
    assert has_element?(view, "#home-wb-delta", "Subtracted Prior · Conviction 68% → 64%")
    assert has_element?(view, "#home-frontier .home-frontier__minus", "−1")

    view |> form("#home-wb-composer", %{title: "Custody update"}) |> render_submit()
    assert has_element?(view, "#home-field-status", "6")
    view |> element(~s(button[aria-label="Remove custom node: Custody update"])) |> render_click()
    refute has_element?(view, "#home-workbench", "Custody update")

    view
    |> form("#home-wb-composer", %{title: "Protocol hack forces liquidity halt"})
    |> render_submit()

    view |> element("#home-wb-reset") |> render_click()
    refute has_element?(view, "#home-wb-reset")
    refute has_element?(view, "#home-workbench [data-just-toggled=true]")
    refute has_element?(view, "#home-workbench", "Protocol hack forces liquidity halt")
    assert has_element?(view, "#{hype}[aria-pressed=false]")
    assert has_element?(view, "#{prior}[aria-pressed=true]")
    assert has_element?(view, "#home-wb-conclusion", "Reflexive breakout toward $5,000")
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
