defmodule ChainagentWeb.HomeWorkbenchTest do
  use ExUnit.Case, async: true
  alias ChainagentWeb.HomeWorkbench, as: Workbench

  test "a single fact cannot borrow a thesis from the feeding chains" do
    thin =
      Enum.reduce(~w(eth-n2 eth-n4 alpha-n5), Workbench.new(), &Workbench.toggle_node(&2, &1))

    for state <- [
          thin,
          toggle_all(thin, "macro"),
          toggle_all(thin, "drag")
        ] do
      summary = Workbench.summary(state)
      assert summary.active_count == 1
      assert summary.subtracted_count == 4
      assert summary.conviction in 1..35
      assert summary.stance == :thin
      assert summary.terminal_effect == -1
      refute summary.tone == :bull
      assert summary.dsl =~ "insufficient_evidence"
      empty = state |> Workbench.toggle_node("eth-n1") |> Workbench.summary()
      assert {empty.stance, empty.conviction, empty.terminal_effect} == {:empty, 0, -1}
    end
  end

  test "repeated facts cannot replace a missing causal link" do
    thin =
      Enum.reduce(~w(eth-n2 eth-n4 alpha-n5), Workbench.new(), &Workbench.toggle_node(&2, &1))

    state =
      thin
      |> toggle_all("drag")
      |> Workbench.select_chain("core")
      |> Workbench.select_composer_tag("fact")

    repeated =
      Enum.reduce(1..6, state, fn i, wb -> Workbench.add_node(wb, "Fund creation #{i}") end)

    assert %{stance: :thin, conviction: score, terminal_effect: -1} = Workbench.summary(repeated)
    assert score <= 40
  end

  test "flow and drag are independently reversible and can change the terminal verdict" do
    state = Workbench.new()
    [macro, drag] = Workbench.feeding_chains(state)
    assert Enum.map(macro.nodes, & &1.tag) == [:fact, :signal, :event, :signal, :fact]
    assert Enum.map(drag.nodes, & &1.tag) == [:fact, :signal, :hype, :risk, :risk]
    baseline = Workbench.summary(state)
    assert baseline.stance == :tempered
    assert baseline.conviction in 66..79
    assert baseline.drivers == "Core 4/5 · Macro Flows +12% · Unlock Drag −10%"

    for {chain, stance, sign} <- [{macro, :contested, -1}, {drag, :aligned, 1}] do
      muted = toggle_all(state, chain.id)
      summary = Workbench.summary(muted)
      assert Workbench.dirty?(muted)
      assert {summary.stance, summary.terminal_effect} == {stance, sign}
      assert summary.conviction == baseline.conviction - chain.impact
      assert Workbench.summary(toggle_all(muted, chain.id)) == baseline
      assert Workbench.reset(muted) == state
    end

    assert Workbench.summary(toggle_all(state, drag.id)).conviction in 82..94

    assert state
           |> toggle_all(macro.id)
           |> toggle_all(drag.id)
           |> Workbench.summary()
           |> Map.fetch!(:stance) == :constructive

    assert Workbench.select_chain(state, "unknown") == state
    assert Workbench.toggle_node(state, "unknown") == state
  end

  test "select_chain changes only the visible evidence and a remote vote selects its owner" do
    state = Workbench.new()

    for {id, node_id, expected} <- [{"macro", "macro-1", 9}, {"drag", "drag-5", -7}] do
      tab = Workbench.select_chain(state, id)
      assert Workbench.summary(tab) == Workbench.summary(state)
      assert Enum.all?(Workbench.selected_nodes(tab), &(&1.chain == id))
      edited = Workbench.toggle_node(state, node_id)
      assert edited.selected_chain == id
      assert [^node_id] = for(n <- Workbench.selected_nodes(edited), n.subtracted?, do: n.id)
      assert Enum.find(Workbench.feeding_chains(edited), &(&1.id == id)).impact == expected
      assert edited.delta =~ "Disagreed with"
      assert Workbench.summary(Workbench.toggle_node(edited, node_id)) == Workbench.summary(state)
    end
  end

  test "each chain accepts six custom nodes, with signed counter-evidence and reversible votes" do
    full =
      Enum.reduce(~w(core macro drag), Workbench.new(), fn id, state ->
        title =
          if id == "macro", do: "ETF outflows accelerate sharply", else: "Custody inflows rise"

        selected = Workbench.select_chain(state, id)
        filled = Enum.reduce(1..6, selected, fn _, acc -> Workbench.add_node(acc, title) end)
        assert length(Workbench.selected_nodes(filled)) == 11
        assert Workbench.add_node(filled, title) == filled
        filled
      end)

    [macro, drag] = Workbench.feeding_chains(full)
    assert {macro.impact, macro.stance} == {-6, :disputing}
    assert {drag.impact, drag.stance} == {8, :supporting}
    node = List.last(macro.nodes)
    voted = Workbench.toggle_node(full, node.id)
    assert voted.selected_chain == "macro"
    assert hd(Workbench.feeding_chains(voted)).impact == -3
    assert Workbench.summary(Workbench.toggle_node(voted, node.id)) == Workbench.summary(full)
    removed = full |> Workbench.select_chain("drag") |> Workbench.remove_custom_node(node.id)
    assert length(Workbench.selected_nodes(removed)) == 11
    assert length(hd(Workbench.feeding_chains(removed)).nodes) == 10
    assert hd(Workbench.feeding_chains(removed)).impact == -3
    assert Workbench.remove_custom_node(full, "eth-n3") == full
    assert Workbench.reset(removed) == Workbench.new()
  end

  test "balanced evidence keeps its individual votes while its net contribution is zero" do
    state = Workbench.new() |> Workbench.select_chain("macro")
    balanced = Enum.reduce(1..4, state, fn _, acc -> Workbench.add_node(acc, "ETF outflows") end)
    assert %{impact: 0, stance: :balanced, active?: true} = hd(Workbench.feeding_chains(balanced))
    refute Enum.any?(Workbench.selected_nodes(balanced), & &1.subtracted?)
    assert Workbench.summary(balanced).conviction == 62

    for {tag, weight} <- [{"hype", -1}, {"risk", -2}] do
      next = balanced |> Workbench.select_composer_tag(tag) |> Workbench.add_node("Unlock update")
      assert hd(Workbench.feeding_chains(next)).impact == weight
      assert Workbench.summary(next).conviction == 62 + weight
    end
  end

  defp toggle_all(state, chain_id) do
    chain = Enum.find(Workbench.feeding_chains(state), &(&1.id == chain_id))
    Enum.reduce(chain.nodes, state, &Workbench.toggle_node(&2, &1.id))
  end

  test "hype, bearish facts and risk caps have distinct effects" do
    state = Workbench.new()
    baseline = Workbench.summary(state)
    noisy = Workbench.toggle_node(state, "eth-n3")
    assert Workbench.summary(noisy).stance == :unfiltered
    assert Workbench.summary(noisy).conviction < baseline.conviction
    assert noisy |> Workbench.toggle_node("eth-n3") |> Workbench.summary() == baseline

    for {tag, title} <- [{"fact", "ETF outflows accelerate"}, {"signal", "Protocol hack"}] do
      next = state |> Workbench.select_composer_tag(tag) |> Workbench.add_node(title)
      assert %{polarity: :bearish, effect: -1} = List.last(Workbench.nodes(next))
      assert Workbench.summary(next).conviction < baseline.conviction

      invalid =
        Enum.reduce(~w(eth-n1 eth-n2 eth-n4 alpha-n5), next, &Workbench.toggle_node(&2, &1))

      assert %{stance: :invalidated, tone: :bear, terminal_effect: -1} =
               Workbench.summary(invalid)
    end

    assert Workbench.summary(Workbench.new("beta")).stance == :risk_capped

    partial =
      Workbench.new()
      |> Workbench.toggle_node("eth-n4")
      |> Workbench.toggle_node("alpha-n5")
      |> toggle_all("drag")
      |> Workbench.summary()

    assert partial.stance == :partial
    assert partial.tone == :neutral
    assert partial.headline =~ "Partial thesis"
  end
end
