defmodule ChainagentWeb.ChainsPagesTest do
  # The chain pages (`ChainagentWeb.ChainLive`, `ChainagentWeb.ChainEditLive`):
  # - a private chain is the ordinary not-found page for everyone but its owner, on
  #   its page and in its editor, and the editor is not found for anyone but the
  #   owner even when the chain is public;
  # - a change sent from the editor against a revision that has moved on is refused
  #   as a conflict: the page reads the chain again, keeps what was typed, and the
  #   next press lands on the new revision.
  # test/browser/chains.spec.ts walks the pages themselves.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.{Research, ResearchFixtures}

  @endpoint ChainagentWeb.Endpoint

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
  end

  test "a private chain is not found for anyone but its owner, and its editor is the owner's alone" do
    {owner, owner_account} = ResearchFixtures.person()
    {_stranger, stranger_account} = ResearchFixtures.person()
    chain = ResearchFixtures.chain!(owner)
    page = "/chains/#{chain.id}"
    editor = "/app/chains/#{chain.id}/edit"

    assert_error_sent 404, fn -> get(visitor(), page) end
    assert_error_sent 404, fn -> get(signed_in(stranger_account), page) end
    assert_error_sent 404, fn -> get(signed_in(stranger_account), editor) end
    assert_raise ChainagentWeb.NotFoundError, fn -> live(signed_in(stranger_account), page) end

    # A visitor is asked to sign in, and shown nothing of the chain.
    {:ok, view, _html} = live(visitor(), editor)
    assert has_element?(view, "#chain-edit-signed-out")
    refute render(view) =~ chain.claim

    {:ok, view, _html} = live(signed_in(owner_account), page)
    assert has_element?(view, "#chain-page h1", chain.claim)
    assert has_element?(view, "#chain-edit")

    {:ok, view, _html} = live(signed_in(owner_account), editor)
    render_async(view)
    assert has_element?(view, "#lookup-form")

    ResearchFixtures.evidence!(chain.id, owner)
    {:ok, _public} = ResearchFixtures.publish(chain.id, owner)

    {:ok, view, _html} = live(visitor(), page)
    assert has_element?(view, "#chain-page h1", chain.claim)
    refute has_element?(view, "#chain-edit")
    assert_error_sent 404, fn -> get(signed_in(stranger_account), editor) end
  end

  test "a change against a revision that moved on is a conflict; the page reloads and keeps what was typed" do
    {owner, account} = ResearchFixtures.person()
    chain = ResearchFixtures.chain!(owner)
    {:ok, view, _html} = live(signed_in(account), "/app/chains/#{chain.id}/edit?show=edit")

    # A change made elsewhere that this page is not told of, so its next press is
    # sent against the revision it still shows.
    {:ok, elsewhere, _notifications} =
      Research.edit_chain(chain, %{title: "Elsewhere", expected_revision: chain.revision},
        actor: owner,
        return_notifications?: true
      )

    view |> form("#details-form", details: %{claim: "Mine, typed here."}) |> render_submit()

    assert has_element?(view, "#details-said p")
    assert has_element?(view, "#details-claim[value='Mine, typed here.']")
    assert has_element?(view, "#details-title[value='Elsewhere']")
    assert Research.get_chain!(chain.id, actor: owner).claim == chain.claim

    view |> form("#details-form") |> render_submit()

    refute has_element?(view, "#details-said p")
    saved = Research.get_chain!(chain.id, actor: owner)
    assert {saved.title, saved.claim} == {"Elsewhere", "Mine, typed here."}
    assert saved.revision == elsewhere.revision + 1
  end

  test "a content change against a revision that moved on is a conflict and keeps the form" do
    {owner, account} = ResearchFixtures.person()
    chain = ResearchFixtures.chain!(owner)
    {:ok, view, _html} = live(signed_in(account), "/app/chains/#{chain.id}/edit")

    {:ok, _elsewhere, _notifications} =
      Research.edit_chain(chain, %{title: "Elsewhere", expected_revision: chain.revision},
        actor: owner,
        return_notifications?: true
      )

    view |> form("#point-form", point: %{title: "Prices rose"}) |> render_submit()

    assert has_element?(view, "#point-said p")
    assert has_element?(view, "#point-title[value='Prices rose']")
    assert Research.get_chain_for_display!(chain.id, actor: owner).nodes == []

    view |> form("#point-form") |> render_submit()

    refute has_element?(view, "#point-said p")

    assert [%{title: "Prices rose"}] =
             Research.get_chain_for_display!(chain.id, actor: owner).nodes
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
