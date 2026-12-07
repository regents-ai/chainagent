defmodule Chainagent.Research.NodeLibraryTest do
  use ExUnit.Case, async: false

  alias Chainagent.{Research, ResearchFixtures}
  alias Chainagent.Research.NodeLibrary

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
  end

  test "stock_nodes/0 stocks every user's Node Library with common example nodes" do
    {alice, _acct} = ResearchFixtures.person()
    library = NodeLibrary.list_for_actor(alice)

    assert library.archived_count == 0
    assert library.stock_count >= 10
    assert Enum.any?(library.stock, &(&1.title == "Cryptography break rumors surface"))
    assert Enum.any?(library.stock, &(&1.title == "Softer inflation lets Fed cut rates"))
    assert length(library.all) == library.stock_count
  end

  test "archiving a chain node removes it from the chain and saves a private library copy" do
    {alice, _a} = ResearchFixtures.person()
    {bob, _b} = ResearchFixtures.person()
    chain = ResearchFixtures.chain!(alice, %{title: "Quantum risk"})

    {:ok, node} =
      Research.add_node(
        chain.id,
        %{
          kind: :point,
          title: "Quantum break rumors surface",
          comment: "Security researchers debate timeline.",
          event_on: ~D[2026-12-02],
          importance: 5,
          expected_revision: chain.revision
        },
        actor: alice
      )

    chain = Research.get_chain_for_display!(chain.id, actor: alice)
    assert {:ok, saved} = NodeLibrary.archive_chain_node(chain, node.id, alice)
    assert saved.title == "Quantum break rumors surface"
    assert saved.source_chain_title == "Quantum risk"

    # Removed from chain and visible only to owner in Node Library.
    updated_chain = Research.get_chain_for_display!(chain.id, actor: alice)
    assert updated_chain.nodes == []

    assert %{archived_count: 1, archived: [archived_entry]} = NodeLibrary.list_for_actor(alice)
    assert archived_entry.id == saved.id

    assert %{archived_count: 0, archived: []} = NodeLibrary.list_for_actor(bob)
    assert {:ok, nil} = Research.get_library_node(saved.id, actor: bob)
    assert {:error, %Ash.Error.Forbidden{}} = Research.remove_library_node(saved, actor: bob)

    # Restore archived node and a stocked example node back onto the chain.
    assert {:ok, restored} =
             NodeLibrary.restore_node(updated_chain, "archived", saved.id, ~D[2026-12-04], alice)

    assert restored.title == "Quantum break rumors surface"
    assert restored.event_on == ~D[2026-12-04]

    updated_chain = Research.get_chain_for_display!(chain.id, actor: alice)

    assert {:ok, from_stock} =
             NodeLibrary.restore_node(
               updated_chain,
               "stock",
               "stock-cyber-demand",
               ~D[2026-12-05],
               alice
             )

    assert from_stock.title == "Cybersecurity & defense demand rises"
    assert from_stock.event_on == ~D[2026-12-05]
  end

  test "synthesize_node_from_prompt/3 turns spoken or typed agent instructions into structured nodes" do
    {alice, _a} = ResearchFixtures.person()
    chain = ResearchFixtures.chain!(alice, %{claim: "Cryptography fears move crypto and cyber."})

    assert {:ok, attrs} =
             NodeLibrary.synthesize_node_from_prompt(
               "Hey agent, add a node about urgent quantum key recovery on 2026-12-06 impacting BTC",
               chain,
               event_on: ~D[2026-12-03]
             )

    assert attrs.kind == :point
    assert attrs.title =~ "Urgent quantum key recovery"
    assert attrs.event_on == ~D[2026-12-06]
    assert attrs.importance == 5
    assert is_binary(attrs.comment) and attrs.comment != ""

    assert {:error, :empty_prompt} = NodeLibrary.synthesize_node_from_prompt("   ", chain)
  end
end
