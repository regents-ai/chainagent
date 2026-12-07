defmodule ChainagentWeb.ChainAttachPagesTest do
  # Attached on a chain's page (`ChainagentWeb.ChainLive`, `ChainagentWeb.ChainAttachLive`):
  # - anyone reads the chains attached to a public chain, grouped Supporting,
  #   Disputing and Other, with the counts beside its claim, and the attached
  #   chain's page shows where it is attached; each only while both chains are
  #   public;
  # - Attach is offered to a signed-in reader on a public chain, with only their
  #   own public chains that have a node and are not attached to it already, or the
  #   way to start one; it attaches what was chosen and changes nothing on the chain;
  # - the reader changes the stance of their own attachment on its tile and
  #   detaches it; nobody else is offered either;
  # - once the chain's claim changes, its attachments show under Earlier claim, not
  #   counted, until each author presses Confirm; the chain's owner hides an
  #   attached chain into Hidden, shown to every reader with its stance and not
  #   counted, and shows it again; nobody else is offered Confirm or Hide.
  # test/browser/chain_attach.spec.ts walks the pages themselves.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.Research

  @endpoint ChainagentWeb.Endpoint

  setup do
    sandbox = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(sandbox) end)

    {owner, owner_account} = person()
    {attacher, attacher_account} = person()

    %{
      owner: owner,
      owner_account: owner_account,
      attacher: attacher,
      attacher_account: attacher_account,
      target: public_chain!(owner, "The canal reopened in spring.")
    }
  end

  test "anyone reads the attached chains by stance, while both chains are public",
       %{owner: owner, attacher: attacher, target: target} do
    [supporting, disputing, other] =
      for {claim, stance} <- [
            {"The locks were repaired.", :supports},
            {"The barges stayed moored.", :disputes},
            {"The canal has a long history.", :none}
          ] do
        chain = public_chain!(attacher, claim)
        {:ok, _attachment} = attach(chain, target, attacher, stance)
        chain
      end

    {:ok, view, _html} = live(visitor(), "/chains/#{target.id}")
    assert has_element?(view, "#chain-supporting", ~r/Supporting\s*1/)
    assert has_element?(view, "#chain-disputing", ~r/Disputing\s*1/)

    for {group, chain} <- [supporting: supporting, disputing: disputing, other: other] do
      assert has_element?(view, "#chain-attached-#{group} h3")
      assert has_element?(view, "#chain-attached-#{group} a[href='/chains/#{chain.id}']", chain.claim)
    end

    refute has_element?(view, "#chain-attach")
    refute has_element?(view, "#chain-attached form")
    refute has_element?(view, "#chain-attached [id$='-detach']")

    {:ok, view, _html} = live(visitor(), "/chains/#{disputing.id}")
    assert has_element?(view, "#chain-attached-to a[href='/chains/#{target.id}']", target.claim)
    assert has_element?(view, "#chain-attached-to .rg-status", "Disputes")

    unpublish!(supporting, attacher)
    {:ok, view, _html} = live(visitor(), "/chains/#{target.id}")
    refute has_element?(view, "#chain-supporting")
    refute has_element?(view, "#chain-attached-supporting")
    assert has_element?(view, "#chain-attached-disputing")

    {:ok, _public} = publish(supporting.id, attacher)
    unpublish!(target, owner)
    {:ok, view, _html} = live(visitor(), "/chains/#{disputing.id}")
    refute has_element?(view, "#chain-attached-to")

    {:ok, _public} = publish(target.id, owner)
    {:ok, view, _html} = live(visitor(), "/chains/#{target.id}")
    assert has_element?(view, "#chain-supporting", ~r/Supporting\s*1/)
    assert has_element?(view, "#chain-attached-supporting")
  end

  test "a signed-in reader attaches their own public chain, changes its stance and detaches it",
       %{owner_account: owner_account, attacher: attacher, target: target} = context do
    mine = public_chain!(attacher, "The barges stayed moored.")
    private = chain!(attacher, %{title: "Hidden", claim: "A private chain."})
    evidence!(private.id, attacher)
    empty = chain!(attacher, %{title: "Empty", claim: "A chain with no node."})
    {:ok, _public} = publish(empty.id, attacher)
    at = revision(target.id)

    {:ok, view, _html} = live(signed_in(context.attacher_account), "/chains/#{target.id}")
    assert has_element?(view, "#chain-attached-empty")
    refute has_element?(view, "#chain-attach-panel")
    view |> element("#chain-attach-open") |> render_click()
    assert has_element?(view, "#chain-attach-chain option[value='#{mine.id}']")
    refute has_element?(view, "#chain-attach-chain option[value='#{private.id}']")
    refute has_element?(view, "#chain-attach-chain option[value='#{empty.id}']")

    view
    |> form("#chain-attach-form", form: %{attached_chain_id: mine.id, stance: "disputes"})
    |> render_submit()

    assert has_element?(view, "#chain-attach-said", "Attached.")
    refute has_element?(view, "#chain-attach-chain option[value='#{mine.id}']")
    [attachment] = Research.list_chain_attachments!(target.id, page: [limit: 50]).results
    assert attachment.stance == :disputes
    assert revision(target.id) == at

    assert has_element?(view, "#chain-disputing", ~r/Disputing\s*1/)
    tile = "#attached-#{attachment.id}"
    assert has_element?(view, "#chain-attached-disputing #{tile}")

    view |> form("#{tile}-stance") |> render_change(%{"stance" => "supports"})
    assert has_element?(view, "#chain-attached-supporting #{tile}")
    refute has_element?(view, "#chain-disputing")
    assert has_element?(view, "#chain-supporting", ~r/Supporting\s*1/)

    {:ok, other_view, _html} = live(signed_in(owner_account), "/chains/#{target.id}")
    assert has_element?(other_view, tile)
    refute has_element?(other_view, "#{tile}-stance")
    refute has_element?(other_view, "#{tile}-detach")

    view |> element("#{tile}-detach") |> render_click()
    refute has_element?(view, tile)
    refute has_element?(view, "#chain-supporting")
    assert has_element?(view, "#chain-attached-empty")
    assert Research.list_chain_attachments!(target.id, page: [limit: 50]).results == []
    assert revision(target.id) == at
  end

  test "a changed claim sends attachments to Earlier claim until confirmed; the owner hides and shows one",
       %{owner: owner, owner_account: owner_account, attacher: attacher, attacher_account: attacher_account, target: target} do
    mine = public_chain!(attacher, "The locks were repaired.")
    {:ok, attachment} = attach(mine, target, attacher, :supports)
    tile = "#attached-#{attachment.id}"

    chain = Research.get_chain!(target.id, actor: owner)

    {:ok, _edited} =
      Research.edit_chain(chain, %{claim: "The canal reopened in May.", expected_revision: chain.revision},
        actor: owner
      )

    {:ok, view, _html} = live(visitor(), "/chains/#{target.id}")
    assert has_element?(view, "#chain-attached-earlier #{tile}")
    assert has_element?(view, "#chain-attached-earlier #{tile} .rg-status", "Supports")
    refute has_element?(view, "#chain-supporting")
    refute has_element?(view, "#{tile}-confirm")

    {:ok, owners, _html} = live(signed_in(owner_account), "/chains/#{target.id}")
    refute has_element?(owners, "#{tile}-confirm")

    {:ok, authors, _html} = live(signed_in(attacher_account), "/chains/#{target.id}")
    refute has_element?(authors, "#{tile}-hide")
    authors |> element("#{tile}-confirm") |> render_click()
    assert has_element?(authors, "#chain-attached-supporting #{tile}")
    refute has_element?(authors, "#chain-attached-earlier")
    refute has_element?(authors, "#{tile}-confirm")
    assert has_element?(authors, "#chain-supporting", ~r/Supporting\s*1/)

    # The owner hides it: every reader finds it under Hidden, with its stance, not counted.
    {:ok, owners, _html} = live(signed_in(owner_account), "/chains/#{target.id}")
    owners |> element("#{tile}-hide") |> render_click()
    assert has_element?(owners, "#chain-attached-hidden #{tile}")
    refute has_element?(owners, "#chain-supporting")

    {:ok, view, _html} = live(visitor(), "/chains/#{target.id}")
    assert has_element?(view, "#chain-attached-hidden summary", "Hidden")
    assert has_element?(view, "#chain-attached-hidden #{tile} .rg-status", "Supports")
    refute has_element?(view, "#chain-supporting")

    # Its author still changes and detaches it.
    {:ok, authors, _html} = live(signed_in(attacher_account), "/chains/#{target.id}")
    assert has_element?(authors, "#chain-attached-hidden #{tile}-stance")
    assert has_element?(authors, "#chain-attached-hidden #{tile}-detach")

    owners |> element("#{tile}-unhide") |> render_click()
    assert has_element?(owners, "#chain-attached-supporting #{tile}")
    refute has_element?(owners, "#chain-attached-hidden")
    assert has_element?(owners, "#chain-supporting", ~r/Supporting\s*1/)
  end

  test "a reader with no public chain that has a node is shown the way to start one",
       %{owner_account: owner_account, target: target} do
    {:ok, view, _html} = live(signed_in(owner_account), "/chains/#{target.id}")
    view |> element("#chain-attach-open") |> render_click()
    assert has_element?(
             view,
             "#chain-attach-none a[href='/app/chains#chain-new']",
             "New C&E Chain"
           )
    refute has_element?(view, "#chain-attach-form")
  end

  defp public_chain!(actor, claim) do
    chain = chain!(actor, %{title: claim, claim: claim})
    evidence!(chain.id, actor)
    {:ok, chain} = publish(chain.id, actor)
    chain
  end

  defp attach(attached, target, actor, stance),
    do:
      Research.attach_chain(target.id, %{attached_chain_id: attached.id, stance: stance},
        actor: actor
      )

  defp unpublish!(chain, actor) do
    chain = Research.get_chain!(chain.id, actor: actor)
    Research.unpublish_chain!(chain, %{expected_revision: chain.revision}, actor: actor)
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
