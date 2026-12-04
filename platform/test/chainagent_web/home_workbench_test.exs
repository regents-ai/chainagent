defmodule ChainagentWeb.HomeWorkbenchTest do
  use ExUnit.Case, async: true
  alias ChainagentWeb.HomeWorkbench, as: Workbench

  @today ~D[2026-12-02]

  test "the seed builds the thesis one node at a time, oldest first" do
    state = new()
    on = Enum.reject(all_nodes(state), & &1.subtracted?)

    assert length(state.history) == length(on)
    assert List.last(state.history) == Workbench.summary(state).conviction
    assert state.steps == length(on)
    assert %{id: "core-in-1"} = Workbench.incoming(state)
  end

  test "a taken item joins the selected chain today, on the side the visitor chose" do
    state = new()
    baseline = Workbench.summary(state).conviction
    head = Workbench.incoming(state)

    for {side, polarity} <- [supports: :bullish, disputes: :bearish] do
      taken = Workbench.take(state, side)
      node = List.last(Workbench.nodes(taken))

      assert %{origin: :custom, kind: :event, importance: 3, subtracted?: false} = node

      assert {node.id, node.on, node.polarity, node.title} ==
               {head.id, @today, polarity, head.text}

      assert Workbench.incoming(taken).id != head.id
      assert taken.steps == state.steps + 1
      assert length(taken.history) == length(state.history) + 1
      assert List.last(taken.history) == Workbench.summary(taken).conviction

      if side == :supports,
        do: assert(Workbench.summary(taken).conviction >= baseline),
        else: assert(Workbench.summary(taken).conviction < baseline)
    end

    # Skipping moves the queue on and adds nothing.
    skipped = Workbench.take(state, :skip)
    assert Workbench.incoming(skipped).id != head.id
    assert Workbench.nodes(skipped) == Workbench.nodes(state)
    assert {skipped.history, skipped.steps} == {state.history, state.steps}
  end

  test "every incoming item carries the agent's saved call: a side and how sure it was" do
    for chain <- ~w(core macro drag) do
      items =
        new()
        |> Workbench.select_chain(chain)
        |> Stream.iterate(&Workbench.take(&1, :skip))
        |> Stream.map(&Workbench.incoming/1)
        |> Enum.take_while(& &1)

      assert length(items) == 4

      for item <- items do
        assert %{side: side, confidence: confidence} = item.agent
        assert side in [:supports, :disputes, :skip]
        assert is_float(confidence) and confidence >= 0 and confidence <= 1
      end
    end
  end

  test "each chain deals its own queue, and an empty queue takes nothing" do
    state = new()
    macro = Workbench.select_chain(state, "macro")
    taken = Workbench.take(macro, :supports)

    assert Workbench.incoming(macro).id =~ "macro-"
    assert List.last(Workbench.selected_nodes(taken)).id == Workbench.incoming(macro).id

    assert taken |> Workbench.select_chain("core") |> Workbench.incoming() ==
             Workbench.incoming(state)

    drained = Enum.reduce(1..4, state, fn _, acc -> Workbench.take(acc, :skip) end)
    assert Workbench.incoming(drained) == nil

    for side <- [:supports, :disputes, :skip],
        do: assert(Workbench.take(drained, side) == drained)

    assert Workbench.reset(drained) == state
  end

  test "four takes on the core contest the thesis and hand it to Stand aside" do
    state = new()

    assert running(Workbench.summary(state)) == ["momentum"]

    taken = Enum.reduce(~w(supports disputes supports supports)a, state, &Workbench.take(&2, &1))
    summary = Workbench.summary(taken)

    assert Workbench.incoming(taken) == nil
    assert {summary.stance, summary.tone} == {:contested, :neutral}
    assert summary.conviction < Workbench.summary(state).conviction
    assert running(summary) == ["stand-aside"]
    assert running(%{stance: :invalidated}) == ["hedge"]
    assert running(%{stance: :empty}) == []
  end

  test "the history keeps the latest convictions and counts every step" do
    state = new()
    flips = Enum.reduce(1..30, state, fn _, acc -> Workbench.toggle_node(acc, "eth-n4") end)

    assert length(flips.history) == 24
    assert List.last(flips.history) == Workbench.summary(flips).conviction
    assert flips.steps == state.steps + 30
  end

  test "a taken item can be weighed, switched off and removed" do
    state = Workbench.take(new(), :supports)
    id = List.last(Workbench.nodes(state)).id
    conviction = Workbench.summary(state).conviction

    assert Workbench.summary(Workbench.set_importance(state, id, 5)).conviction > conviction

    off = Workbench.toggle_node(state, id)
    assert List.last(Workbench.nodes(off)).subtracted?
    assert Workbench.summary(Workbench.toggle_node(off, id)) == Workbench.summary(state)

    for from <- [state, off, Workbench.set_importance(state, id, 5)] do
      removed = Workbench.remove_custom_node(from, id)
      assert Workbench.nodes(removed) == Workbench.nodes(new())
      # The item is spent: the queue does not deal it again.
      assert Workbench.incoming(removed) == Workbench.incoming(state)
    end

    assert Workbench.remove_custom_node(state, "eth-n4") == state
  end

  test "a single fact cannot borrow a thesis from the feeding chains" do
    thin = Enum.reduce(~w(eth-n2 eth-n4 alpha-n5), new(), &Workbench.toggle_node(&2, &1))

    for state <- [thin, toggle_all(thin, "macro"), toggle_all(thin, "drag")] do
      summary = Workbench.summary(state)
      assert summary.conviction in 1..35
      assert summary.stance == :thin
      refute summary.tone == :bull
      assert summary.dsl =~ "insufficient_evidence"
      empty = state |> Workbench.toggle_node("eth-n1") |> Workbench.summary()
      assert {empty.stance, empty.conviction, empty.tone} == {:empty, 0, :neutral}
    end

    # A second fact corroborates the first; it cannot replace a missing link.
    assert %{stance: :thin, conviction: score} =
             thin |> Workbench.take(:supports) |> Workbench.summary()

    assert score <= 35
  end

  test "flow and drag are independently reversible and can change the verdict" do
    state = new()
    [macro, drag] = Workbench.feeding_chains(state)
    assert Enum.map(macro.nodes, & &1.tag) == [:fact, :signal, :event, :signal, :fact]
    assert Enum.map(drag.nodes, & &1.tag) == [:fact, :signal, :hype, :risk, :risk]
    baseline = Workbench.summary(state)
    assert baseline.stance == :tempered
    assert baseline.conviction in 66..79

    for {chain, stance, tone} <- [{macro, :contested, :neutral}, {drag, :aligned, :bull}] do
      muted = toggle_all(state, chain.id)
      summary = Workbench.summary(muted)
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
      assert Workbench.summary(Workbench.toggle_node(edited, node_id)) == Workbench.summary(state)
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

    assert %{importance: 5, on: ~D[2026-11-24]} =
             Enum.find(Workbench.nodes(raised), &(&1.id == "eth-n4"))

    assert Workbench.reset(raised) == state

    # The importance it already has changes nothing.
    assert Workbench.set_importance(state, "eth-n4", 3) == state
    assert Workbench.set_importance(raised, "eth-n4", 5) == raised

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

    # A taken item weighs in the same way.
    balanced =
      Enum.reduce(1..4, Workbench.select_chain(state, "macro"), fn _, acc ->
        Workbench.take(acc, :disputes)
      end)

    assert %{impact: 0, stance: :balanced, active?: true} = hd(Workbench.feeding_chains(balanced))
    assert Workbench.summary(balanced).conviction == baseline - 12

    for {value, impact} <- [{5, -2}, {1, 2}] do
      weighed = Workbench.set_importance(balanced, balanced.last_toggled, value)
      assert hd(Workbench.feeding_chains(weighed)).impact == impact
      assert Workbench.summary(weighed).conviction == baseline - 12 + impact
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

    # Disagreeing with a series takes away its whole strength.
    macro = state |> Workbench.toggle_node("macro-1") |> Workbench.feeding_chains() |> hd()
    assert macro.impact == 12 - 3
  end

  test "each feed item takes the side of the reading it stands for" do
    series = for node <- all_nodes(new()), node.kind == :series, into: %{}, do: {node.id, node}

    # The latest item stands for the latest reading, so it takes the series' own side.
    assert map_size(series) == 8
    for {_id, node} <- series, do: assert(List.last(node.feed).polarity == node.polarity)

    # An earlier reading on the other side of zero gives its item the other side.
    assert {series["eth-n1"].polarity, hd(series["eth-n1"].feed).polarity} == {:bullish, :bearish}
    assert {series["drag-1"].polarity, hd(series["drag-1"].feed).polarity} == {:bearish, :bullish}
  end

  test "hype, disputed items and partial support have distinct effects" do
    state = new()
    baseline = Workbench.summary(state)
    noisy = Workbench.toggle_node(state, "eth-n3")
    assert Workbench.summary(noisy).stance == :unfiltered
    assert Workbench.summary(noisy).conviction < baseline.conviction
    assert noisy |> Workbench.toggle_node("eth-n3") |> Workbench.summary() == baseline

    # The core queue deals a fact first and a signal third.
    for {skips, tag} <- [{0, :fact}, {2, :signal}] do
      next =
        Enum.reduce(List.duplicate(:skip, skips) ++ [:disputes], state, &Workbench.take(&2, &1))

      assert %{tag: ^tag, polarity: :bearish, effect: -1} = List.last(Workbench.nodes(next))
      assert Workbench.summary(next).conviction < baseline.conviction

      invalid =
        Enum.reduce(~w(eth-n1 eth-n2 eth-n4 alpha-n5), next, &Workbench.toggle_node(&2, &1))

      assert %{stance: :invalidated, tone: :bear} = Workbench.summary(invalid)
    end

    partial =
      state
      |> Workbench.toggle_node("eth-n4")
      |> Workbench.toggle_node("alpha-n5")
      |> toggle_all("drag")
      |> Workbench.summary()

    assert {partial.stance, partial.tone} == {:partial, :neutral}
  end

  defp new, do: Workbench.new(@today)

  defp running(summary), do: for(%{running: true, id: id} <- Workbench.autotakes(summary), do: id)

  defp all_nodes(state),
    do: Workbench.nodes(state) ++ Enum.flat_map(Workbench.feeding_chains(state), & &1.nodes)

  defp toggle_all(state, chain_id) do
    chain = Enum.find(Workbench.feeding_chains(state), &(&1.id == chain_id))
    Enum.reduce(chain.nodes, state, &Workbench.toggle_node(&2, &1.id))
  end
end
