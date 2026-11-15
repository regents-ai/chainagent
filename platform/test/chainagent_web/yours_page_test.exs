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
  #   a visitor is asked to sign in.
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

    # Move a placed keep to another chain: its node comes off and it waits there.
    move(view, placed, other.id)
    assert %{chain_id: chain_id, node_id: nil} = keep!(ctx, placed)
    assert chain_id == other.id
    assert Research.get_node(ctx.node_id, actor: ctx.person) == {:ok, nil}
    assert has_element?(view, ~s(#keep-#{placed}-place a[href="/chains/#{other.id}"]))

    # Undo: back on its first chain, placed again.
    view |> element("#keep-#{placed}-undo") |> render_click()
    assert %{chain_id: chain_id, node_id: node_id} = keep!(ctx, placed)
    assert chain_id == ctx.chain.id
    assert {:ok, %{chain_id: ^chain_id}} = Research.get_node(node_id, actor: ctx.person)

    # Move to Loose, and back.
    move(view, waiting, "")
    assert %{chain_id: nil} = keep!(ctx, waiting)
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

  defp yours(account) do
    {:ok, view, _html} = live(signed_in(account), "/yours")
    view
  end

  defp move(view, id, chain_id),
    do: view |> form("#keep-#{id}-move", %{chain: chain_id}) |> render_change()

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
