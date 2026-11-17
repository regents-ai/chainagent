defmodule ChainagentWeb.YoursPageTest do
  # Yours (`ChainagentWeb.YoursLive`), the signed-in person's page of what their
  # agents kept:
  # - a slice's counts (arrived, kept, placed, loose) and the keeps grouped by
  #   Jev's label, each showing where it is: on its chain, waiting for it, or loose;
  # - Approve, Move and Remove steer a keep with one press each, and Undo puts it
  #   back, on its chain again when it was placed; approving a removed keep takes it
  #   back, so its agent may keep it for that chain again;
  # - a keep an agent makes while the page is open shows without a reload, and a
  #   chain the person makes or renames while it is open is offered under Move;
  # - when each paired agent last synced, how to pair one when there is none, and
  #   a visitor is asked to sign in;
  # - the Edition (`?view=edition`): the same keeps in columns by label, one card
  #   per item with a row for each chain it is kept for, each steered apart to
  #   the same saved state as the list, Fold hiding the placed ones, the person's chains each
  #   folding open to its dated items, and the switch keeping the slice on screen;
  #   another person's chains never show or open;
  # - the River (`?view=river`): each item once beside the person's chains, a card
  #   where it is kept, steered to the same saved state as the list.
  # test/browser/yours.spec.ts walks the page itself.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]
  import Chainagent.ResearchFixtures

  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.Actors.System
  alias Chainagent.{Repo, Research}

  @endpoint ChainagentWeb.Endpoint
  @reasons %{hype: "promotion", fact: "event", signal: "early_sign"}

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    {person, account} = person()
    agent = paired_agent(account)
    chain = chain!(person)

    {:ok, %{id: placed, node_id: node_id}} =
      Research.agent_keep_and_place(
        %{
          source: item!(:hype).id,
          chain: chain.id,
          bearing: :supports,
          reason: "Bears on the claim",
          expected_revision: 0,
          operation_id: Ecto.UUID.generate()
        },
        actor: agent
      )

    {:ok, %{id: waiting}} = keep(agent, item!(:fact), chain)
    {:ok, %{id: loose}} = keep(agent, item!(:signal), nil)
    removed_item = item!(nil)
    {:ok, %{id: removed}} = keep(agent, removed_item, chain)
    {:ok, _} = Research.remove_keep(Research.get_keep!(removed, actor: person), actor: person)

    %{
      person: person,
      account: account,
      agent: agent,
      chain: chain,
      node_id: node_id,
      removed_item: removed_item,
      keeps: %{placed: placed, waiting: waiting, loose: loose, removed: removed}
    }
  end

  test "the slice's counts, and each keep under its label with where it is", ctx do
    view = yours(ctx.account)
    %{placed: placed, waiting: waiting, loose: loose, removed: removed} = ctx.keeps

    assert counts(view) == %{arrived: "4", kept: "3", placed: "1", loose: "1"}

    for {label, id} <- [hype: placed, fact: waiting, signal: loose, none: removed] do
      assert has_element?(view, "#yours-group-#{label} #keep-#{id}")
      assert has_element?(view, "#keep-#{id}-reason")
    end

    assert has_element?(view, ~s(#keep-#{placed}-place a[href="/chains/#{ctx.chain.id}?node=#{ctx.node_id}"]))
    assert has_element?(view, ~s(#keep-#{waiting}-place a[href="/chains/#{ctx.chain.id}"]))
    refute has_element?(view, "#keep-#{loose}-place a")

    # A removed keep stays listed, with the chain it was for, to be taken back.
    assert has_element?(view, ~s(#keep-#{removed}[data-state="removed"]))
    assert has_element?(view, ~s(#keep-#{removed}-place a[href="/chains/#{ctx.chain.id}"]))
    assert has_element?(view, "#keep-#{removed}-approve")
    refute has_element?(view, "#keep-#{removed}-remove")
    refute has_element?(view, "#keep-#{removed}-move")
  end

  test "each press steers a keep, and Undo puts it back", ctx do
    other = chain!(ctx.person, %{title: "Shipping", claim: "Shipping slowed."})
    view = yours(ctx.account)
    %{placed: placed, waiting: waiting, removed: removed} = ctx.keeps

    # Approve, and undo.
    view |> element("#keep-#{waiting}-approve") |> render_click()
    assert has_element?(view, ~s(#keep-#{waiting}[data-state="approved"]))
    view |> element("#keep-#{waiting}-undo") |> render_click()
    assert has_element?(view, ~s(#keep-#{waiting}[data-state="kept"]))
    refute has_element?(view, "#keep-#{waiting}-undo")

    # Change a keep's bearing, and undo.
    view |> form("#keep-#{waiting}-bearing", %{bearing: "contradicts"}) |> render_change()
    assert keep!(ctx, waiting).bearing == :contradicts
    view |> element("#keep-#{waiting}-undo") |> render_click()
    assert keep!(ctx, waiting).bearing == :neither

    # Moving to another chain first asks the bearing there, and Cancel moves nothing.
    move(view, placed, other.id)
    assert has_element?(view, "#keep-#{placed}-moving")
    refute has_element?(view, "#keep-#{placed}-bearing")
    view |> element("#keep-#{placed}-move-cancel") |> render_click()
    refute has_element?(view, "#keep-#{placed}-moving")
    assert keep!(ctx, placed).chain_id == ctx.chain.id

    # Moved with a bearing: its node comes off and it waits there.
    move(view, placed, other.id)
    view |> element("#keep-#{placed}-move-contradicts") |> render_click()
    assert %{chain_id: chain_id, bearing: :contradicts, node_id: nil} = keep!(ctx, placed)
    assert chain_id == other.id
    assert Research.get_node(ctx.node_id, actor: ctx.person) == {:ok, nil}
    assert has_element?(view, ~s(#keep-#{placed}-place a[href="/chains/#{other.id}"]))

    # Undo: back on its first chain with its first bearing, placed again.
    view |> element("#keep-#{placed}-undo") |> render_click()
    assert %{chain_id: chain_id, bearing: :supports, node_id: node_id} = keep!(ctx, placed)
    assert chain_id == ctx.chain.id
    assert {:ok, %{chain_id: ^chain_id}} = Research.get_node(node_id, actor: ctx.person)

    # Move to Loose, and back.
    move(view, waiting, "")
    assert %{chain_id: nil, bearing: nil} = keep!(ctx, waiting)
    refute has_element?(view, "#keep-#{waiting}-bearing")
    refute has_element?(view, "#keep-#{waiting}-place a")
    view |> element("#keep-#{waiting}-undo") |> render_click()
    assert keep!(ctx, waiting).chain_id == ctx.chain.id

    # Remove a placed keep: its node comes off; Undo puts both back.
    view |> element("#keep-#{placed}-remove") |> render_click()
    assert %{state: :removed, node_id: nil} = keep!(ctx, placed)
    assert counts(view).placed == "0"
    view |> element("#keep-#{placed}-undo") |> render_click()
    assert %{state: :kept, node_id: node_id} = keep!(ctx, placed)
    assert node_id
    assert counts(view).placed == "1"

    # Approving a removed keep takes it back: its agent's keep for that chain is the same one.
    assert {:error, %Ash.Error.Invalid{}} = keep(ctx.agent, ctx.removed_item, ctx.chain)
    view |> element("#keep-#{removed}-approve") |> render_click()
    assert has_element?(view, ~s(#keep-#{removed}[data-state="approved"]))
    assert {:ok, %{outcome: "duplicate", id: ^removed}} = keep(ctx.agent, ctx.removed_item, ctx.chain)
    refute has_element?(view, "#yours-notice")
  end

  test "a keep an agent makes while the page is open shows without a reload", ctx do
    view = yours(ctx.account)
    {:ok, %{id: id}} = keep(ctx.agent, item!(:fact), nil)
    render(view)
    assert has_element?(view, "#yours-group-fact #keep-#{id}")
    assert counts(view).loose == "2"
  end

  test "a chain made or renamed while the page is open is offered under Move without a reload", ctx do
    view = yours(ctx.account)
    loose = ctx.keeps.loose
    refute view |> element("#keep-#{loose}-move") |> render() =~ "Grain prices"

    made = chain!(ctx.person, %{title: "Grain prices"})
    render(view)
    assert has_element?(view, ~s(#keep-#{loose}-move option[value="#{made.id}"]))
    assert view |> element("#keep-#{loose}-move") |> render() =~ "Grain prices"

    made = Research.get_chain!(made.id, actor: ctx.person)

    {:ok, _renamed} =
      Research.edit_chain(made, %{title: "Wheat prices", expected_revision: made.revision},
        actor: ctx.person
      )

    render(view)
    assert view |> element("#keep-#{loose}-move") |> render() =~ "Wheat prices"

    # Someone else's new chain is never offered.
    {someone, _account} = person()
    theirs = chain!(someone, %{title: "Not yours"})
    render(view)
    refute has_element?(view, ~s(#keep-#{loose}-move option[value="#{theirs.id}"]))
  end

  test "when each agent last synced, how to pair one, and sign-in for a visitor", ctx do
    {:ok, [paired]} =
      RegentAgents.list_my_agents(actor: %RegentAgents.Person{privy_user_id: ctx.account.privy_user_id})

    synced = "#yours-agent-#{paired.id}-synced"
    view = yours(ctx.account)
    assert has_element?(view, synced)
    refute has_element?(view, "#{synced} time")

    {:ok, _changes} = Research.lake_changes(%{}, actor: ctx.agent)
    assert has_element?(yours(ctx.account), "#{synced} time[datetime]")

    # No agent paired: the page points to pairing one.
    {_person, lone} = person()
    view = yours(lone)
    assert has_element?(view, ~s(#yours-empty #yours-pair[href="/account/agents"]))
    refute has_element?(view, "#yours-agents")

    {:ok, view, _html} = live(visitor(), "/yours")
    assert has_element?(view, "#yours-signed-out")
    refute has_element?(view, "#yours-counts")
  end

  test "the Edition: columns by label, steered as the list is, folded, and each chain opened", ctx do
    {:ok, view, _html} = live(signed_in(ctx.account), "/yours?view=edition")
    %{placed: placed, waiting: waiting, loose: loose, removed: removed} = ctx.keeps

    for {label, id} <- [hype: placed, fact: waiting, signal: loose, none: removed],
        do: assert(has_element?(view, "#yours-edition-#{label} #keep-#{id}"))

    refute has_element?(view, "#yours-group-hype")
    assert text(view, "#yours-status-waiting") == "1"

    # Steering from the Edition reaches the same saved state as from the list.
    view |> element("#keep-#{waiting}-approve") |> render_click()
    assert keep!(ctx, waiting).state == :approved
    move(view, waiting, "")
    assert keep!(ctx, waiting).chain_id == nil
    view |> element("#keep-#{waiting}-undo") |> render_click()
    assert keep!(ctx, waiting).chain_id == ctx.chain.id
    view |> element("#keep-#{loose}-remove") |> render_click()
    assert keep!(ctx, loose).state == :removed
    refute has_element?(view, "#yours-notice")

    # Fold hides the placed keep; its column counts it still.
    view |> element("#yours-fold") |> render_click()
    refute has_element?(view, "#keep-#{placed}")
    assert text(view, "#yours-edition-hype-count") == "0 of 1"
    view |> element("#yours-fold") |> render_click()
    assert has_element?(view, "#keep-#{placed}")

    # The chain folds open in place, the node this slice placed marked; Loose too.
    view |> element("#yours-chains-#{ctx.chain.id}") |> render_click()
    assert has_element?(view, ~s(#yours-chains-open-node-#{ctx.node_id}[data-placed]))
    assert has_element?(view, ~s(#yours-chains-#{ctx.chain.id}[aria-expanded="true"]))
    view |> element("#yours-chains-open-close") |> render_click()
    refute has_element?(view, "#yours-chains-open")
    move(view, waiting, "")
    view |> element("#yours-chains-loose") |> render_click()
    assert has_element?(view, "#yours-chains-open-keep-#{waiting}")
  end

  test "the Edition shows an item kept for two chains as one card, each chain steered apart", ctx do
    other = chain!(ctx.person, %{title: "Shipping", claim: "Shipping slowed."})
    item = item!(:fact)
    {:ok, %{id: first}} = keep(ctx.agent, item, ctx.chain)
    {:ok, %{id: second}} = keep(ctx.agent, item, other)
    {:ok, view, _html} = live(signed_in(ctx.account), "/yours?view=edition")

    card = "#yours-edition-fact #yours-item-#{item.id}"
    assert has_element?(view, "#{card} #keep-#{first}")
    assert has_element?(view, "#{card} #keep-#{second}")
    assert has_element?(view, ~s(#{card} #keep-#{second}-place a[href="/chains/#{other.id}"]))
    assert text(view, "#yours-edition-fact-count") == "2"

    # Each row is its own keep: approving one leaves the other as it was.
    view |> element("#keep-#{second}-approve") |> render_click()
    assert keep!(ctx, second).state == :approved
    assert keep!(ctx, first).state == :kept
    assert has_element?(view, ~s(#keep-#{second}[data-state="approved"]))
    assert has_element?(view, "#keep-#{first}-approve")

    # The list is unchanged: one entry per keep.
    view |> form("#yours-switch", %{view: "list"}) |> render_change()
    assert has_element?(view, "#yours-group-fact > ol > #keep-#{first}")
    assert has_element?(view, "#yours-group-fact > ol > #keep-#{second}")
    refute has_element?(view, "#yours-item-#{item.id}")
  end

  test "the River: each item beside the chains it is kept for, steered to the same saved state as the list",
       ctx do
    %{placed: placed, waiting: waiting, loose: loose, removed: removed} = ctx.keeps
    {:ok, view, _html} = live(signed_in(ctx.account), "/yours?view=river")
    [placed_item, waiting_item, loose_item] =
      Enum.map([placed, waiting, loose], &keep!(ctx, &1).source_id)

    # The chain's card for the placed item opens its node; the waiting one waits.
    assert has_element?(
             view,
             ~s(#yours-river-card-#{ctx.chain.id}-#{placed_item}[data-waiting="false"] a[href="/chains/#{ctx.chain.id}?node=#{ctx.node_id}"])
           )

    assert has_element?(view, ~s(#yours-river-card-#{ctx.chain.id}-#{waiting_item}[data-waiting="true"]))
    refute has_element?(view, "#yours-river-card-#{ctx.chain.id}-#{loose_item}")
    assert has_element?(view, "#yours-river-row-#{loose_item}-mark")
    assert has_element?(view, "#keep-#{waiting}-reason")

    view |> element("#keep-#{waiting}-approve") |> render_click()
    assert keep!(ctx, waiting).state == :approved
    view |> element("#keep-#{waiting}-undo") |> render_click()
    assert keep!(ctx, waiting).state == :kept

    move(view, waiting, "")
    assert keep!(ctx, waiting).chain_id == nil
    refute has_element?(view, "#yours-river-card-#{ctx.chain.id}-#{waiting_item}")
    view |> element("#keep-#{waiting}-undo") |> render_click()
    assert keep!(ctx, waiting).chain_id == ctx.chain.id

    view |> element("#keep-#{placed}-remove") |> render_click()
    assert %{state: :removed, node_id: nil} = keep!(ctx, placed)
    refute has_element?(view, "#yours-river-card-#{ctx.chain.id}-#{placed_item}")
    view |> element("#keep-#{placed}-undo") |> render_click()
    assert %{state: :kept, node_id: node_id} = keep!(ctx, placed)
    assert node_id

    view |> element("#keep-#{removed}-approve") |> render_click()
    assert keep!(ctx, removed).state == :approved
    refute has_element?(view, "#yours-notice")
  end

  test "the switch keeps the slice, and the view lives only in the address", ctx do
    view = yours(ctx.account)
    view |> element("#yours-slice-earlier") |> render_click()
    earlier = text(view, "#yours-slice-name")

    view |> form("#yours-switch", %{view: "edition"}) |> render_change()
    assert_patch(view, "/yours?view=edition")
    assert text(view, "#yours-slice-name") == earlier
    assert has_element?(view, "#yours-chains")

    view |> form("#yours-switch", %{view: "list"}) |> render_change()
    assert_patch(view, "/yours")
    assert text(view, "#yours-slice-name") == earlier
    refute has_element?(view, "#yours-chains")
  end

  test "another person's Edition never shows or opens this person's chain", ctx do
    {_someone, account} = person()
    {:ok, view, _html} = live(signed_in(account), "/yours?view=edition")
    refute has_element?(view, "#yours-chains-#{ctx.chain.id}")

    view |> element("#yours-chains-loose") |> render_click(%{"chain" => ctx.chain.id})
    refute has_element?(view, "#yours-chains-open")
    refute render(view) =~ ctx.chain.id
  end

  defp yours(account) do
    {:ok, view, _html} = live(signed_in(account), "/yours")
    view
  end

  defp move(view, id, chain_id),
    do: view |> form("#keep-#{id}-move", %{chain: chain_id}) |> render_change()

  defp text(view, selector) do
    view
    |> element(selector)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.split()
    |> Enum.join(" ")
  end

  defp keep!(ctx, id), do: Research.get_keep!(id, actor: ctx.person)

  defp counts(view) do
    for name <- [:arrived, :kept, :placed, :loose], into: %{} do
      {name, view |> element("#yours-count-#{name}") |> render() |> LazyHTML.from_fragment() |> LazyHTML.text()}
    end
  end

  defp keep(agent, item, chain) do
    Research.agent_keep(
      %{
        source: item.id,
        chain: chain && chain.id,
        bearing: chain && :neither,
        reason: "Bears on the claim",
        operation_id: Ecto.UUID.generate()
      }
      |> Map.reject(fn {_key, value} -> is_nil(value) end),
      actor: agent
    )
  end

  # A new Lake item, with Jev's label when given.
  defp item!(label) do
    item =
      Research.collect_source!(
        %{url: "https://harbour.example.com/" <> Ecto.UUID.generate(), title: "Port strike ends"},
        actor: %System{}
      )

    if label do
      Repo.query!(
        """
        UPDATE chainagent_app.research_sources
        SET label = $2, label_reason = $3, label_version = 1, label_basis = 'supplied',
            label_model = 'jev-test', labelled_at = now(), label_asked_at = now()
        WHERE id = $1
        """,
        [Ecto.UUID.dump!(item.id), Atom.to_string(label), Map.fetch!(@reasons, label)]
      )
    end

    item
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
