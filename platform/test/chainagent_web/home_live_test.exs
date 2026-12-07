defmodule ChainagentWeb.HomeLiveTest do
  # The home page (`ChainagentWeb.HomeLive`): the plain-English Take workbench
  # (scaffolding a Cause & Effect Chain, affected prediction markets, affected
  # onchain tokens up/down, and watching data feeds), then the newest public
  # C&E Chain whole with its Spine and canvas plus recent public C&E Chains,
  # and the personal agent quickstart. Visual layout at desktop/mobile and
  # light/dark themes is checked in test/browser/homepage.spec.ts and
  # test/browser/home_demo.spec.ts.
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

  test "with no public chain the page says so in one line and offers New C&E Chain" do
    {person, _account} = ResearchFixtures.person()
    private = ResearchFixtures.chain!(person, %{claim: "Kept to myself."})

    {:ok, view, html} = live(visitor(), "/")

    assert has_element?(
             view,
             "#home-empty",
             "Public Cause & Effect Chains appear here once someone publishes one."
           )

    assert has_element?(view, ~s(#home-empty a[href="/app/chains"]), "New C&E Chain")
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
    order = [@line, "Public Cause & Effect Chains", "Works with your personal agent", "Agent guide"]

    assert in_order?(text(html, "#home-content"), order)
    assert in_order?(HomeLive.agent_markdown(), ["# Chainagent" | order])
    assert text(html, "h1") == @line
  end

  test "plain-English Take workbench scaffolds steps, predictions, onchain tokens, and data feeds" do
    {:ok, view, _html} = live(visitor(), "/")

    # Default Cryptography Scare starter is already created: no Create and view button, sign-in save enabled
    assert has_element?(view, "#home-workbench-steps")
    refute has_element?(view, "#home-workbench-submit")
    refute has_element?(view, "#home-workbench-sign-in[disabled]")
    assert has_element?(view, "#home-workbench-tokens-down", "BTC")
    assert has_element?(view, "#home-workbench-tokens-down", "ETH")
    assert has_element?(view, "#home-workbench-tokens-up", "PLTR")
    assert has_element?(view, "#home-workbench-tokens-up", "MSFTc")
    assert has_element?(view, "#home-workbench-predictions li")
    assert has_element?(view, "#home-workbench-feeds a")

    # Resting state has no perpetual "4 of 4 steps active" telemetry; toggling a step off reveals count + Reset
    refute has_element?(view, "#home-workbench-reset-steps")
    assert has_element?(view, "#home-workbench-step-s3[aria-pressed=true]")
    view |> element("#home-workbench-step-s3") |> render_click()
    assert has_element?(view, "#home-workbench-step-s3[aria-pressed=false]")
    assert has_element?(view, "#home-workbench-reset-steps")
    view |> element("#home-workbench-reset-steps") |> render_click()
    assert has_element?(view, "#home-workbench-step-s3[aria-pressed=true]")
    refute has_element?(view, "#home-workbench-reset-steps")

    # Toggling all steps off disables save and shows a clean reset message instead of a ghosted grid
    for step_id <- ~w(s1 s2 s3 s4) do
      view |> element("#home-workbench-step-#{step_id}") |> render_click()
    end

    assert has_element?(view, "#home-workbench-muted-empty")
    assert has_element?(view, "#home-workbench-sign-in[disabled]")
    view |> element("#home-workbench-reset-steps") |> render_click()
    refute has_element?(view, "#home-workbench-muted-empty")
    refute has_element?(view, "#home-workbench-sign-in[disabled]")

    # Typing a too-short Take reveals disabled Create and view, disables save, and submitting explains minimum length
    view |> form("#home-workbench-form", %{take: "hi"}) |> render_change()
    assert has_element?(view, "#home-workbench-submit[disabled]", "Create and view")
    assert has_element?(view, "#home-workbench-sign-in[disabled]")
    view |> form("#home-workbench-form", %{take: "hi"}) |> render_submit()
    assert has_element?(view, ".take-result__notice", "5+ characters")

    # Switching starters updates the scaffold immediately and hides Create and view again
    view |> element("#home-workbench-starter-rate_cut") |> render_click()
    refute has_element?(view, "#home-workbench-submit")
    refute has_element?(view, "#home-workbench-sign-in[disabled]")
    assert has_element?(view, "#home-workbench-tokens-up", "BTC")
    assert has_element?(view, "#home-workbench-tokens-down", "SGOV")

    # Typing an arbitrary custom Take reveals Create and view and pauses Save until created
    custom = "A major cloud outage hurts Amazon fulfillment while Palantir defense contracts rise."
    view |> form("#home-workbench-form", %{take: custom}) |> render_change()
    assert has_element?(view, "#home-workbench-submit", "Create and view")
    refute has_element?(view, "#home-workbench-submit[disabled]")
    assert has_element?(view, "#home-workbench-sign-in[disabled]")

    view |> form("#home-workbench-form", %{take: custom}) |> render_submit()

    refute has_element?(view, "#home-workbench-submit")
    refute has_element?(view, "#home-workbench-sign-in[disabled]")
    assert has_element?(view, "#home-workbench-tokens-down", "AMZNc")
    assert has_element?(view, "#home-workbench-tokens-up", "PLTR")
  end

  test "signed-in person can save a created Cause & Effect Chain and cannot save when dirty or empty" do
    {person, account} = ResearchFixtures.person()
    {:bootstrap, claim} = SessionAuthority.renew(nil)
    {:ok, :bind, claim} = SessionAuthority.sign_in(claim, account.id)

    signed_in_conn =
      visitor()
      |> Plug.Test.init_test_session(SessionAuthority.session(claim))

    {:ok, view, _html} = live(signed_in_conn, "/")
    assert has_element?(view, "#home-workbench-save-chain", "Save C&E Chain")
    refute has_element?(view, "#home-workbench-save-chain[disabled]")
    refute has_element?(view, "#home-workbench-save-take")

    # Editing text disables Save C&E Chain until Create and view builds the new chain
    view
    |> form("#home-workbench-form", %{
      take: "A major cloud outage hurts Amazon fulfillment while Palantir defense contracts rise."
    })
    |> render_change()

    assert has_element?(view, "#home-workbench-save-chain[disabled]")
    assert has_element?(view, "#home-workbench-submit", "Create and view")

    view
    |> form("#home-workbench-form", %{
      take: "A major cloud outage hurts Amazon fulfillment while Palantir defense contracts rise."
    })
    |> render_submit()

    refute has_element?(view, "#home-workbench-save-chain[disabled]")
    refute has_element?(view, "#home-workbench-submit")

    {:error, {:live_redirect, %{to: edit_path}}} =
      view |> element("#home-workbench-save-chain") |> render_click()

    assert [_, chain_id] = Regex.run(~r"^/app/chains/([0-9a-f-]{36})/edit$", edit_path)
    chain = Research.get_chain!(chain_id, actor: person, load: [:nodes, :links])
    assert length(chain.nodes) >= 2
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
    assert body["affected_predictions"] != []
    assert body["watching_feeds"] != []

    bad_conn = build_conn() |> get("/api/v1/takes/scaffold", %{take: "hi"})
    assert bad_conn.status == 422
    assert Jason.decode!(bad_conn.resp_body)["error"]["code"] == "invalid_take"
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
