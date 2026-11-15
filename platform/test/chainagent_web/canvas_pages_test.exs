defmodule ChainagentWeb.CanvasPagesTest do
  # The canvas (`ChainagentWeb.Components.Canvas`) on a chain's page and on the Feed:
  # - a chain's attached chains are layers: those counted beside its claim are on at
  #   first, those under Earlier claim and Hidden off; a layer switched on is kept in
  #   the address, and the address opens the same picture again;
  # - a layer is only ever a public chain the reader may read: never one made
  #   private, nor any chain the address names that is not attached to this one;
  # - its cards follow time, dated first in date order, then the undated, so the
  #   keyboard meets them in that order;
  # - the canvas filling the window is in the address too, and opens so again;
  # - the Lake beneath a chain is its dates' items in the Lake, never one cited only
  #   on a private chain, for any reader;
  # - on the Feed, the layers are the public chains that placed the slice's items,
  #   the first few on at first, never a private one; every item on no chain on is
  #   a dot linking to it; and the address opens the same picture again.
  # test/browser/canvas.spec.ts drags and zooms the picture itself, and measures it.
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

  test "the counted attached chains are on at first, Earlier claim and Hidden off, and the address reopens the picture",
       %{owner: owner, attacher: attacher, target: target} do
    earlier = public_chain!(attacher, "The canal stayed shut.")
    {:ok, _attachment} = attach(earlier, target, attacher, :disputes)
    chain = Research.get_chain!(target.id, actor: owner)

    {:ok, _edited} =
      Research.edit_chain(chain, %{claim: "The canal reopened in May.", expected_revision: chain.revision},
        actor: owner
      )

    supporting = public_chain!(attacher, "The locks were repaired.")
    {:ok, _attachment} = attach(supporting, target, attacher, :supports)
    disputing = public_chain!(attacher, "The barges stayed moored.")
    {:ok, _attachment} = attach(disputing, target, attacher, :disputes)
    hidden = public_chain!(attacher, "The canal has a long history.")
    {:ok, hiding} = attach(hidden, target, attacher, :none)
    Research.hide_attachment!(hiding, %{}, actor: owner)

    {:ok, view, _html} = live(visitor(), "/chains/#{target.id}")
    assert lanes(view) == ["chain", "a-#{supporting.id}", "a-#{disputing.id}"]

    for {chain, on} <- [{supporting, "true"}, {disputing, "true"}, {earlier, "false"}, {hidden, "false"}],
        do: assert(has_element?(view, ~s(#chain-layers-#{chain.id}[aria-pressed="#{on}"])))

    assert has_element?(view, "#chain-layers-group-earlier #chain-layers-#{earlier.id}")
    assert has_element?(view, "#chain-layers-group-hidden #chain-layers-#{hidden.id}")

    view |> element("#chain-layers-#{earlier.id}") |> render_click()
    assert layers_in(assert_patch(view)) == MapSet.new([supporting.id, disputing.id, earlier.id])
    assert lanes(view) == ["chain", "a-#{supporting.id}", "a-#{disputing.id}", "a-#{earlier.id}"]

    view |> element("#chain-layers-#{supporting.id}") |> render_click()
    address = assert_patch(view)
    assert layers_in(address) == MapSet.new([disputing.id, earlier.id])
    shown = lanes(view)
    assert shown == ["chain", "a-#{disputing.id}", "a-#{earlier.id}"]

    {:ok, again, _html} = live(visitor(), address)
    assert lanes(again) == shown
    assert has_element?(again, ~s(#chain-layers-#{supporting.id}[aria-pressed="false"]))

    # With every layer off, the address says so, and stays so.
    {:ok, none, _html} = live(visitor(), "/chains/#{target.id}?layers=")
    assert lanes(none) == ["chain"]
  end

  test "a layer is never a chain made private, nor one the address names that is not attached",
       %{owner_account: owner_account, attacher: attacher, attacher_account: attacher_account, target: target} do
    layer = public_chain!(attacher, "The locks were repaired.")
    {:ok, _attachment} = attach(layer, target, attacher, :supports)
    private = chain!(attacher, %{title: "Diary", claim: "A private chain."})
    evidence!(private.id, attacher)
    loose = public_chain!(attacher, "A public chain attached to nothing.")

    address = "/chains/#{target.id}?#{URI.encode_query(layers: Enum.join([layer.id, private.id, loose.id], ","))}"

    for conn <- [visitor(), signed_in(owner_account), signed_in(attacher_account)] do
      {:ok, view, _html} = live(conn, address)
      assert lanes(view) == ["chain", "a-#{layer.id}"]
      refute render(view) =~ private.claim
    end

    unpublish!(layer, attacher)

    for conn <- [visitor(), signed_in(owner_account), signed_in(attacher_account)] do
      {:ok, view, _html} = live(conn, address)
      assert lanes(view) == ["chain"]
      refute has_element?(view, "#chain-layers-#{layer.id}")
    end
  end

  test "cards follow time, dated in date order and then the undated, as the keyboard meets them",
       %{owner: owner, attacher: attacher} do
    chain = chain!(owner, %{title: "Order", claim: "Prices rose in autumn."})
    late = evidence!(chain.id, owner, %{title: "Late", event_on: ~D[2026-09-01]})
    undated = evidence!(chain.id, owner, %{title: "Undated"})
    early = evidence!(chain.id, owner, %{title: "Early", event_on: ~D[2026-08-01]})
    {:ok, chain} = publish(chain.id, owner)

    layer = chain!(attacher, %{title: "Beside", claim: "Wages rose too."})
    beside = evidence!(layer.id, attacher, %{title: "Beside", event_on: ~D[2026-08-01]})
    {:ok, layer} = publish(layer.id, attacher)
    {:ok, _attachment} = attach(layer, chain, attacher, :supports)

    {:ok, view, _html} = live(visitor(), "/chains/#{chain.id}")

    assert cards(view, "#chain-canvas") == [
             "n-#{early.id}",
             "a-#{layer.id}-#{beside.id}",
             "n-#{late.id}",
             "n-#{undated.id}"
           ]
  end

  test "the expanded canvas and its layers open again from the address",
       %{attacher: attacher, target: target} do
    supporting = public_chain!(attacher, "The locks were repaired.")
    {:ok, _attachment} = attach(supporting, target, attacher, :supports)

    {:ok, view, _html} = live(visitor(), "/chains/#{target.id}?layers=")
    assert has_element?(view, ~s(#chain-canvas[data-full="false"]))
    view |> element("#chain-canvas-expand") |> render_click()
    address = assert_patch(view)
    assert has_element?(view, ~s(#chain-canvas[data-full="true"]))

    {:ok, again, _html} = live(visitor(), address)
    assert has_element?(again, ~s(#chain-canvas[data-full="true"]))
    assert lanes(again) == ["chain"]

    again |> element("#chain-layers-#{supporting.id}") |> render_click()
    address = assert_patch(again)
    assert has_element?(again, ~s(#chain-canvas[data-full="true"]))
    assert lanes(again) == ["chain", "a-#{supporting.id}"]

    again |> element("#chain-canvas-close") |> render_click()
    assert_patch(again)
    assert has_element?(again, ~s(#chain-canvas[data-full="false"]))
    assert lanes(again) == ["chain", "a-#{supporting.id}"]

    {:ok, reopened, _html} = live(visitor(), address)
    assert has_element?(reopened, ~s(#chain-canvas[data-full="true"]))
    assert lanes(reopened) == ["chain", "a-#{supporting.id}"]
  end

  test "the Lake beneath a chain never shows an item cited only on a private chain",
       %{owner: owner, attacher: attacher, attacher_account: attacher_account} do
    chain = chain!(owner, %{title: "Canal", claim: "The canal reopened."})
    evidence!(chain.id, owner, %{title: "Reopening", event_on: ~D[2026-08-01]})
    {:ok, chain} = publish(chain.id, owner)

    elsewhere = chain!(attacher, %{title: "Elsewhere", claim: "Barges returned."})
    open = source(%{title: "Barges return", published_on: ~D[2026-08-01]})
    evidence!(elsewhere.id, attacher, %{sources: [open]})
    {:ok, _elsewhere} = publish(elsewhere.id, attacher)

    diary = chain!(attacher, %{title: "Diary", claim: "A private chain."})
    kept = source(%{title: "Private lock notes", published_on: ~D[2026-08-01]})
    evidence!(diary.id, attacher, %{sources: [kept]})

    [open, kept] = Enum.map([open, kept], &Research.get_source_by_url!(&1.url, authorize?: false))

    {:ok, off, _html} = live(visitor(), "/chains/#{chain.id}")
    assert has_element?(off, ~s(#chain-layers-lake[aria-pressed="false"]))
    refute has_element?(off, "[data-canvas-dot]")

    for conn <- [visitor(), signed_in(attacher_account)] do
      {:ok, view, _html} = live(conn, "/chains/#{chain.id}?layers=lake")
      assert has_element?(view, ~s(#chain-canvas-dot-d-#{open.id}[href="/sources/#{open.id}"]))
      refute has_element?(view, "#chain-canvas-dot-d-#{kept.id}")
      refute render(view) =~ "Private lock notes"
    end
  end

  test "the Feed's layers are the public chains that placed its items, the first few on, kept in the address",
       %{target: target} do
    {owner, owner_account} = person()
    {other, other_account} = person()
    strike = source(%{url: "https://harbour.example.com/strike", title: "Strike"})
    ships = source(%{url: "https://harbour.example.com/ships", title: "Ships"})

    first = feed_chain!(owner, "First", [ships, strike])
    others = feed_chain!(other, "Other", [strike])
    private = chain!(other, %{title: "Private harbour diary"})
    evidence!(private.id, other, %{sources: [ships]})
    [strike, ships] = Enum.map([strike, ships], &Research.get_source_by_url!(&1.url))

    for conn <- [visitor(), signed_in(owner_account), signed_in(other_account)] do
      {:ok, view, _html} = live(conn, "/feed?view=canvas")
      # The most placing first, then by title: the setup's chain placed one too.
      assert lanes(view, "#feed-canvas") == ["c-#{first.id}", "c-#{others.id}", "c-#{target.id}"]

      assert has_element?(
               view,
               ~s(#feed-canvas-card-c-#{first.id}-#{strike.id} a[href="/sources/#{strike.id}"])
             )

      assert has_element?(view, "#feed-canvas-card-c-#{others.id}-#{strike.id}")
      assert has_element?(view, ~s(#feed-layers-#{first.id}[aria-pressed="true"]))
      refute has_element?(view, "#feed-layers-#{private.id}")
      refute render(view) =~ "Private harbour diary"
    end

    # None leaves every item in the Lake beneath, each a dot linking to it.
    {:ok, view, _html} = live(visitor(), "/feed?view=canvas")
    view |> element("#feed-layers-none") |> render_click()
    assert_patch(view, "/feed?#{URI.encode_query(view: "canvas", layers: "")}")
    assert lanes(view, "#feed-canvas") == []

    for item <- [strike, ships],
        do: assert(has_element?(view, ~s(#feed-canvas-dot-d-#{item.id}[href="/sources/#{item.id}"])))

    view |> element("#feed-layers-#{others.id}") |> render_click()
    address = "/feed?#{URI.encode_query(view: "canvas", layers: others.id)}"
    assert_patch(view, address)
    assert lanes(view, "#feed-canvas") == ["c-#{others.id}"]
    refute has_element?(view, "#feed-canvas-dot-d-#{strike.id}")
    assert has_element?(view, "#feed-canvas-dot-d-#{ships.id}")

    {:ok, again, _html} = live(visitor(), address)
    assert lanes(again, "#feed-canvas") == ["c-#{others.id}"]

    # The address naming the private chain brings nothing in, even for its owner.
    {:ok, view, _html} = live(signed_in(other_account), "/feed?view=canvas&layers=#{private.id}")
    assert lanes(view, "#feed-canvas") == []
  end

  test "the River and the Canvas open the same chains from the same address, and the switch keeps them",
       %{target: target} do
    {owner, _owner_account} = person()
    {other, other_account} = person()
    strike = source(%{url: "https://harbour.example.com/strike", title: "Strike"})
    ships = source(%{url: "https://harbour.example.com/ships", title: "Ships"})

    first = feed_chain!(owner, "First", [ships, strike])
    others = feed_chain!(other, "Other", [strike])
    private = chain!(other, %{title: "Private harbour diary"})
    evidence!(private.id, other, %{sources: [ships]})
    [strike, ships] = Enum.map([strike, ships], &Research.get_source_by_url!(&1.url))

    # With none named, the first few, as on the Canvas; a card at each item's row.
    for conn <- [visitor(), signed_in(other_account)] do
      {:ok, view, _html} = live(conn, "/feed?view=river")
      assert columns(view) == [first.id, others.id, target.id]
      assert has_element?(view, ~s(#feed-river-card-#{first.id}-#{strike.id} a[href="/chains/#{first.id}"]))
      assert has_element?(view, "#feed-river-row-#{ships.id}-chip-#{first.id}")
      refute has_element?(view, "#feed-river-chain-#{private.id}")
      refute render(view) =~ "Private harbour diary"
    end

    # One chain named: that one alone, in either view, and across the switch.
    address = URI.encode_query(view: "river", layers: others.id)
    {:ok, view, _html} = live(visitor(), "/feed?" <> address)
    assert columns(view) == [others.id]
    refute has_element?(view, "#feed-river-card-#{others.id}-#{ships.id}")

    view |> form("#feed-switch", %{view: "canvas"}) |> render_change()
    assert_patch(view, "/feed?" <> URI.encode_query(view: "canvas", layers: others.id))
    assert lanes(view, "#feed-canvas") == ["c-#{others.id}"]

    view |> element("#feed-layers-#{first.id}") |> render_click()
    both = Enum.join([others.id, first.id], ",")
    assert_patch(view, "/feed?" <> URI.encode_query(view: "canvas", layers: both))

    view |> form("#feed-switch", %{view: "river"}) |> render_change()
    assert_patch(view, "/feed?" <> URI.encode_query(view: "river", layers: both))
    assert columns(view) == [first.id, others.id]

    # A layer turned off on the River stays off on the Canvas.
    view |> element("#feed-river-layers-panel-#{first.id}") |> render_click()
    assert_patch(view, "/feed?" <> URI.encode_query(view: "river", layers: others.id))
    {:ok, canvas, _html} = live(visitor(), "/feed?" <> URI.encode_query(view: "canvas", layers: others.id))
    assert lanes(canvas, "#feed-canvas") == ["c-#{others.id}"]

    # The address naming the private chain brings nothing in, even for its owner.
    {:ok, view, _html} = live(signed_in(other_account), "/feed?view=river&layers=#{private.id}")
    assert columns(view) == []
  end

  defp columns(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("section.river-chain")
    |> LazyHTML.attribute("id")
    |> Enum.map(&String.replace_prefix(&1, "feed-river-chain-", ""))
  end

  defp layers_in(address) do
    %{"layers" => layers} = address |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
    layers |> String.split(",") |> MapSet.new()
  end

  defp lanes(view, canvas \\ "#chain-canvas") do
    [lanes] =
      view
      |> element(canvas)
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(canvas)
      |> LazyHTML.attribute("data-lanes")

    String.split(lanes, " ", trim: true)
  end

  defp cards(view, canvas) do
    prefix = String.trim_leading(canvas, "#") <> "-card-"

    view
    |> element(canvas)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-canvas-card]")
    |> LazyHTML.attribute("id")
    |> Enum.map(&String.replace_prefix(&1, prefix, ""))
  end

  defp public_chain!(actor, claim) do
    chain = chain!(actor, %{title: claim, claim: claim})
    evidence!(chain.id, actor)
    {:ok, chain} = publish(chain.id, actor)
    chain
  end

  defp feed_chain!(owner, title, sources) do
    chain = chain!(owner, %{title: title})
    evidence!(chain.id, owner, %{sources: sources})
    {:ok, chain} = publish(chain.id, owner)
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
