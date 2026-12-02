defmodule ChainagentWeb.HomeWorkbenchTest do
  use ExUnit.Case, async: true
  alias ChainagentWeb.HomeNetwork
  alias ChainagentWeb.HomeWorkbench, as: Workbench

  @today ~D[2026-12-02]

  test "a single fact cannot borrow a thesis from the feeding chains" do
    thin = Enum.reduce(~w(eth-n2 eth-n4 alpha-n5), new(), &Workbench.toggle_node(&2, &1))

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
      refute summary.tone == :bull
      assert summary.dsl =~ "insufficient_evidence"
      empty = state |> Workbench.toggle_node("eth-n1") |> Workbench.summary()
      assert {empty.stance, empty.conviction, empty.tone} == {:empty, 0, :neutral}
    end
  end

  test "repeated facts cannot replace a missing causal link" do
    thin = Enum.reduce(~w(eth-n2 eth-n4 alpha-n5), new(), &Workbench.toggle_node(&2, &1))

    state =
      thin
      |> toggle_all("drag")
      |> Workbench.select_chain("core")
      |> Workbench.select_composer_tag("fact")

    repeated = Enum.reduce(1..6, state, fn i, wb -> add(wb, "Fund creation #{i}") end)

    assert Enum.count(repeated.custom_nodes) == 6
    assert %{stance: :thin, conviction: score} = Workbench.summary(repeated)
    assert score <= 40
  end

  test "flow and drag are independently reversible and can change the verdict" do
    state = new()
    [macro, drag] = Workbench.feeding_chains(state)
    assert Enum.map(macro.nodes, & &1.tag) == [:fact, :signal, :event, :signal, :fact]
    assert Enum.map(drag.nodes, & &1.tag) == [:fact, :signal, :hype, :risk, :risk]
    baseline = Workbench.summary(state)
    assert baseline.stance == :tempered
    assert baseline.conviction in 66..79
    assert baseline.drivers == "Core 4/5 · Macro Flows +12% · Unlock Drag −10%"

    for {chain, stance, tone} <- [{macro, :contested, :neutral}, {drag, :aligned, :bull}] do
      muted = toggle_all(state, chain.id)
      summary = Workbench.summary(muted)
      assert Workbench.dirty?(muted)
      assert {summary.stance, summary.tone} == {stance, tone}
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
    state = new()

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
      Enum.reduce(~w(core macro drag), new(), fn id, state ->
        title =
          if id == "macro", do: "ETF outflows accelerate sharply", else: "Custody inflows rise"

        selected = Workbench.select_chain(state, id)
        filled = Enum.reduce(1..6, selected, fn _, acc -> add(acc, title) end)
        assert Enum.count(Workbench.selected_nodes(filled)) == 11
        assert add(filled, title) == filled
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
    assert Enum.count(Workbench.selected_nodes(removed)) == 11
    assert Enum.count(hd(Workbench.feeding_chains(removed)).nodes) == 10
    assert hd(Workbench.feeding_chains(removed)).impact == -3
    assert Workbench.remove_custom_node(full, "eth-n3") == full
    assert Workbench.reset(removed) == new()
  end

  test "a visitor's node is dated inside the window that ends today" do
    state = new()
    start = Workbench.window_start(state)

    for on <- [Date.add(start, -1), Date.add(@today, 1)] do
      assert add(state, "Custody update", on) == state
    end

    assert Workbench.add_node(state, "Custody update", "not a date") == state
    assert add(state, "   ", @today) == state

    for on <- [start, @today] do
      added = add(state, "Custody update", on)

      assert %{id: "custom-1", kind: :event, importance: 3, at: ^on} =
               List.last(Workbench.nodes(added))
    end
  end

  test "an event's importance moves its chain's impact and the conviction" do
    state = new()
    baseline = Workbench.summary(state).conviction

    # Weighed above the middle, a supporting core event raises conviction; below, it lowers it.
    convictions =
      for value <- 1..5,
          do: state |> Workbench.set_importance("eth-n4", value) |> Workbench.summary()

    assert Enum.map(convictions, & &1.conviction) == [70, 72, 74, 76, 78]
    assert Enum.at(convictions, 2).conviction == baseline

    raised = Workbench.set_importance(state, "eth-n4", 5)

    assert %{importance: 5, at: ~D[2026-11-14]} =
             Enum.find(Workbench.nodes(raised), &(&1.id == "eth-n4"))

    assert raised.delta =~ "74% → 78%"
    assert Workbench.dirty?(raised)
    assert Workbench.reset(raised) == state

    # The importance it already has changes nothing; set back to where it started, the
    # event is no longer an edit.
    assert Workbench.set_importance(state, "eth-n4", 3) == state
    assert Workbench.set_importance(raised, "eth-n4", 5) == raised
    refute raised |> Workbench.set_importance("eth-n4", 3) |> Workbench.dirty?()

    # A feeder event's importance is its weight: supporting adds, disputing subtracts.
    for {id, value, chain, impact, conviction} <- [
          {"macro-3", 5, "macro", 15, 77},
          {"macro-3", 1, "macro", 11, 73},
          {"drag-5", 5, "drag", -12, 72},
          {"drag-5", 1, "drag", -8, 76}
        ] do
      weighed = Workbench.set_importance(state, id, value)
      assert Enum.find(Workbench.feeding_chains(weighed), &(&1.id == chain)).impact == impact
      assert Workbench.summary(weighed).conviction == conviction
    end

    # A visitor's own event weighs in the same way.
    balanced =
      Enum.reduce(1..4, Workbench.select_chain(state, "macro"), fn _, acc ->
        add(acc, "ETF outflows")
      end)

    assert %{impact: 0, stance: :balanced, active?: true} = hd(Workbench.feeding_chains(balanced))
    refute Enum.any?(Workbench.selected_nodes(balanced), & &1.subtracted?)
    assert Workbench.summary(balanced).conviction == 62

    for tag <- ~w(hype risk) do
      next = balanced |> Workbench.select_composer_tag(tag) |> add("Unlock update")
      assert hd(Workbench.feeding_chains(next)).impact == -3
      assert Workbench.summary(next).conviction == 59
      lighter = Workbench.set_importance(next, next.last_toggled, 1)
      assert hd(Workbench.feeding_chains(lighter)).impact == -1
      assert Workbench.summary(lighter).conviction == 61
    end

    # A disagreed event carries no weight, whatever its importance.
    disagreed = Workbench.toggle_node(state, "macro-3")

    for value <- [1, 5] do
      weighed = Workbench.set_importance(disagreed, "macro-3", value)
      assert Workbench.summary(weighed).conviction == Workbench.summary(disagreed).conviction
    end

    # Only an event takes an importance, and only from 1 to 5.
    assert Workbench.set_importance(state, "eth-n1", 5) == state
    assert Workbench.set_importance(state, "eth-n4", 0) == state
    assert Workbench.set_importance(state, "eth-n4", 6) == state
    assert Workbench.set_importance(state, "unknown", 4) == state
  end

  test "a series' latest reading sets its side and strength" do
    state = new()
    series = for node <- all_nodes(state), node.kind == :series, into: %{}, do: {node.id, node}

    for {id, polarity, strength, weight} <- [
          {"eth-n3", :noise, 3, -3},
          {"macro-1", :bullish, 3, 3},
          {"macro-2", :bullish, 2, 2},
          # Rising, against the thesis.
          {"drag-1", :bearish, 2, -2},
          {"drag-2", :bearish, 2, -2}
        ] do
      node = Map.fetch!(series, id)
      assert {node.polarity, node.strength, node.weight} == {polarity, strength, weight}
    end

    # Their readings mostly sat below zero; only the latest counts.
    for id <- ~w(eth-n3 drag-1) do
      assert Enum.sum(series[id].readings) < 0
      assert List.last(series[id].readings) > 0
    end

    assert Enum.all?(series, fn {_id, node} -> node.at == @today end)

    # Disagreeing with a series takes away its whole strength.
    macro = state |> Workbench.toggle_node("macro-1") |> Workbench.feeding_chains() |> hd()
    assert macro.impact == 12 - 3
  end

  test "every node sits at its date in the scene, and nothing else is drawn" do
    state = new() |> Workbench.select_chain("macro") |> add("Custody update", ~D[2026-11-02])
    scene = scene(state)
    nodes = Map.new(scene.nodes, &{&1.id, &1})
    [first | _] = scene.axis.ticks
    now = List.last(scene.axis.ticks)
    from = ~D[2026-10-07]
    at = fn date -> hd(first.p) + (hd(now.p) - hd(first.p)) * Date.diff(date, from) / 56 end

    assert {first.label, now.label} == {"7 Oct", "Now"}

    assert Map.keys(nodes) |> Enum.sort() ==
             Enum.sort(
               Enum.map(all_nodes(state), & &1.id) ++ ~w(output-core output-macro output-drag)
             )

    for node <- all_nodes(state) do
      drawn = Map.fetch!(nodes, node.id)

      case node.kind do
        :event ->
          assert drawn.kind == "event"
          assert_in_delta hd(drawn.p), at.(node.on), 0.002

        :series ->
          assert drawn.kind == "series"
          assert_in_delta hd(hd(drawn.path)), at.(node.since), 0.002
          assert_in_delta hd(drawn.p), hd(now.p), 0.002
          assert drawn.p == List.last(drawn.path)
      end
    end

    assert %{kind: "event", chain: "macro", when: "2 Nov", importance: 3} = nodes["custom-1"]
    assert Enum.all?(~w(output-core output-macro output-drag), &(hd(nodes[&1].p) > hd(now.p)))

    for %{kind: "rail", a: a, b: b} <- scene.links,
        do: assert(hd(nodes[a].p) < hd(nodes[b].p))

    heavier = state |> Workbench.set_importance("eth-n4", 5) |> scene()
    assert Enum.find(heavier.nodes, &(&1.id == "eth-n4")).r > nodes["eth-n4"].r

    # A disagreed node keeps the ink of the side its own data takes.
    disagreed = state |> Workbench.toggle_node("eth-n1") |> scene()

    assert %{ink: "supports", subtracted: true, powered: false} =
             Enum.find(disagreed.nodes, &(&1.id == "eth-n1"))
  end

  test "hype, bearish facts and risk caps have distinct effects" do
    state = new()
    baseline = Workbench.summary(state)
    noisy = Workbench.toggle_node(state, "eth-n3")
    assert Workbench.summary(noisy).stance == :unfiltered
    assert Workbench.summary(noisy).conviction < baseline.conviction
    assert noisy |> Workbench.toggle_node("eth-n3") |> Workbench.summary() == baseline

    for {tag, title} <- [{"fact", "ETF outflows accelerate"}, {"signal", "Protocol hack"}] do
      next = state |> Workbench.select_composer_tag(tag) |> add(title)
      assert %{polarity: :bearish, effect: -1} = List.last(Workbench.nodes(next))
      assert Workbench.summary(next).conviction < baseline.conviction

      invalid =
        Enum.reduce(~w(eth-n1 eth-n2 eth-n4 alpha-n5), next, &Workbench.toggle_node(&2, &1))

      assert %{stance: :invalidated, tone: :bear} = Workbench.summary(invalid)
    end

    assert Workbench.summary(new("beta")).stance == :risk_capped

    partial =
      new()
      |> Workbench.toggle_node("eth-n4")
      |> Workbench.toggle_node("alpha-n5")
      |> toggle_all("drag")
      |> Workbench.summary()

    assert partial.stance == :partial
    assert partial.tone == :neutral
    assert partial.headline =~ "Partial thesis"
  end

  defp new(perspective \\ "alpha"), do: Workbench.new(perspective, @today)

  defp add(state, title, on \\ @today), do: Workbench.add_node(state, title, Date.to_iso8601(on))

  defp all_nodes(state),
    do: Workbench.nodes(state) ++ Enum.flat_map(Workbench.feeding_chains(state), & &1.nodes)

  defp scene(state) do
    HomeNetwork.scene(
      Workbench.nodes(state),
      Workbench.feeding_chains(state),
      Workbench.summary(state),
      state.today
    )
  end

  defp toggle_all(state, chain_id) do
    chain = Enum.find(Workbench.feeding_chains(state), &(&1.id == chain_id))
    Enum.reduce(chain.nodes, state, &Workbench.toggle_node(&2, &1.id))
  end
end
