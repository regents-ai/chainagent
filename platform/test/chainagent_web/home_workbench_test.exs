defmodule ChainagentWeb.HomeWorkbenchTest do
  use ExUnit.Case, async: true
  alias ChainagentWeb.HomeWorkbench, as: Workbench

  test "a single fact cannot borrow a thesis from the feeding chains" do
    thin =
      Enum.reduce(~w(eth-n2 eth-n4 alpha-n5), Workbench.new(), &Workbench.toggle_node(&2, &1))

    for state <- [
          thin,
          Workbench.toggle_chain(thin, "macro"),
          Workbench.toggle_chain(thin, "drag")
        ] do
      summary = Workbench.summary(state)
      assert summary.active_count == 1
      assert summary.subtracted_count == 4
      assert summary.conviction in 1..40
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

    state = thin |> Workbench.toggle_chain("drag") |> Workbench.select_composer_tag("fact")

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
      muted = Workbench.toggle_chain(state, chain.id)
      summary = Workbench.summary(muted)
      assert Workbench.dirty?(muted)
      assert {summary.stance, summary.terminal_effect} == {stance, sign}
      assert summary.conviction == baseline.conviction - chain.impact
      assert Workbench.summary(Workbench.toggle_chain(muted, chain.id)) == baseline
      assert Workbench.reset(muted) == state
    end

    assert Workbench.summary(Workbench.toggle_chain(state, drag.id)).conviction in 82..94

    assert state
           |> Workbench.toggle_chain(macro.id)
           |> Workbench.toggle_chain(drag.id)
           |> Workbench.summary()
           |> Map.fetch!(:stance) == :constructive

    assert Workbench.toggle_chain(state, "unknown") == state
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
      |> Workbench.toggle_chain("drag")
      |> Workbench.summary()

    assert partial.stance == :partial
    assert partial.tone == :neutral
    assert partial.headline =~ "Partial thesis"
  end
end
