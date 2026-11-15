defmodule ChainagentWeb.CanvasPagesTest do
  # The canvas (`ChainagentWeb.Components.Canvas`) on a chain's page and on the Feed:
  # - a chain's attached chains are layers: those counted beside its claim are on at
  #   first, those under Earlier claim and Hidden off; a layer switched on is kept in
  #   the address, and the address opens the same picture again;
  # - a layer is only ever a public chain the reader may read: never one made
  #   private, nor any chain the address names that is not attached to this one;
  # - its cards follow time, dated first in date order, then the undated, so the
  #   keyboard meets them in that order;
  # - on the Feed, the layers are the public chains that placed the slice's items,
  #   never a private one, and the address opens the same picture again.
  # test/browser/canvas.spec.ts drags and zooms the picture itself.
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

    assert has_element?(view, "#chain-layers-earlier #chain-layers-#{earlier.id}")
    assert has_element?(view, "#chain-layers-hidden #chain-layers-#{hidden.id}")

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

  test "the Feed's layers are the public chains that placed its items, kept in the address" do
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
      assert lanes(view, "#feed-canvas") == ["lake"]
      assert has_element?(view, ~s(#feed-canvas-card-i-#{strike.id} a[href="/sources/#{strike.id}"]))
      assert has_element?(view, "#feed-canvas-card-i-#{ships.id}")
      assert has_element?(view, ~s(#feed-layers-#{first.id}[aria-pressed="false"]))
      assert has_element?(view, "#feed-layers-#{others.id}")
      refute has_element?(view, "#feed-layers-#{private.id}")
      refute render(view) =~ "Private harbour diary"
    end

    {:ok, view, _html} = live(visitor(), "/feed?view=canvas")
    view |> element("#feed-layers-#{first.id}") |> render_click()
    address = "/feed?#{URI.encode_query(view: "canvas", layers: first.id)}"
    assert_patch(view, address)
    assert lanes(view, "#feed-canvas") == ["lake", "c-#{first.id}"]

    {:ok, again, _html} = live(visitor(), address)
    assert lanes(again, "#feed-canvas") == ["lake", "c-#{first.id}"]

    # The address naming the private chain brings nothing in, even for its owner.
    {:ok, view, _html} = live(signed_in(other_account), "/feed?view=canvas&layers=#{private.id}")
    assert lanes(view, "#feed-canvas") == ["lake"]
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

    String.split(lanes, " ")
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
