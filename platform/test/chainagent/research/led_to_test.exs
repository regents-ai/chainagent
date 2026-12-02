defmodule Chainagent.Research.LedToTest do
  # Invariant: whatever links and date changes are tried on a chain, its led_to
  # links never point from a later date to an earlier one and never form a loop,
  # and every try that keeps both is accepted. A link with an undated end points
  # neither way.
  #
  # Each run sends generated tries through the real actions, keeping a model of
  # what should be accepted; the chain read back must match the model. Fifty
  # runs, or as many as half a minute holds on a busy machine.
  use ExUnit.Case, async: false
  use ExUnitProperties

  import Chainagent.ResearchFixtures

  alias Chainagent.Research
  alias Chainagent.Research.{Node, Refused}

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    {owner, _account} = person()
    %{owner: owner}
  end

  property "led_to links keep time and never loop", %{owner: owner} do
    check all(
            dates <- list_of(day(), min_length: 2, max_length: 6),
            tries <- list_of(try_on(length(dates)), min_length: 1, max_length: 12),
            max_runs: 50,
            max_run_time: 30_000
          ) do
      chain = chain!(owner)
      nodes = Enum.map(dates, &point!(chain.id, owner, %{event_on: &1}))

      model = %{
        dates: Map.new(Enum.with_index(dates), fn {on, i} -> {i, on} end),
        edges: MapSet.new()
      }

      model = Enum.reduce(tries, model, &apply_try(&1, &2, chain.id, nodes, owner))

      shown = Research.get_chain_for_display!(chain.id, actor: owner)
      index = nodes |> Enum.with_index() |> Map.new(fn {node, i} -> {node.id, i} end)

      edges =
        for %{relation: :led_to} = l <- shown.links,
            into: MapSet.new(),
            do: {index[l.from_node_id], index[l.to_node_id]}

      on = Map.new(shown.nodes, &{index[&1.id], &1.event_on})

      assert edges == model.edges
      assert on == model.dates
      refute Enum.any?(edges, fn {from, to} -> backward?(on[from], on[to]) end)
      assert acyclic?(edges)
    end
  end

  defp apply_try({:link, from, to}, model, chain_id, nodes, owner) do
    keeps? =
      not backward?(model.dates[from], model.dates[to]) and
        (MapSet.member?(model.edges, {from, to}) or not reaches?(model.edges, to, from))

    case link(chain_id, owner, Enum.at(nodes, from), Enum.at(nodes, to), :led_to) do
      {:ok, _} ->
        assert keeps?, "accepted #{from} -> #{to} in #{inspect(model)}"
        %{model | edges: MapSet.put(model.edges, {from, to})}

      {:error, %Ash.Error.Invalid{errors: [%Refused{code: code}]}} ->
        refute keeps?, "refused #{from} -> #{to} (#{code}) in #{inspect(model)}"
        model
    end
  end

  defp apply_try({:date, at, on}, model, chain_id, nodes, owner) do
    dates = Map.put(model.dates, at, on)
    keeps? = not Enum.any?(model.edges, fn {from, to} -> backward?(dates[from], dates[to]) end)
    # The node as it is now: an edit changes what differs from the record given.
    node = Ash.get!(Node, Enum.at(nodes, at).id, actor: owner)

    case Research.edit_node(node, %{event_on: on, expected_revision: revision(chain_id)},
           actor: owner
         ) do
      {:ok, _} ->
        assert keeps?, "accepted #{at} on #{inspect(on)} in #{inspect(model)}"
        %{model | dates: dates}

      {:error, %Ash.Error.Invalid{errors: [%Refused{code: :led_to_backward}]}} ->
        refute keeps?, "refused #{at} on #{inspect(on)} in #{inspect(model)}"
        model
    end
  end

  defp backward?(%Date{} = from, %Date{} = to), do: Date.after?(from, to)
  defp backward?(_from, _to), do: false

  defp reaches?(edges, from, target) do
    graph = digraph(edges)
    :digraph.add_vertex(graph, from)
    reached = :digraph_utils.reachable([from], graph)
    :digraph.delete(graph)
    target in reached
  end

  defp acyclic?(edges) do
    graph = digraph(edges)
    acyclic? = :digraph_utils.is_acyclic(graph)
    :digraph.delete(graph)
    acyclic?
  end

  defp digraph(edges) do
    graph = :digraph.new()

    for {from, to} <- edges do
      :digraph.add_vertex(graph, from)
      :digraph.add_vertex(graph, to)
      :digraph.add_edge(graph, from, to)
    end

    graph
  end

  # A few close dates, or none, so ties and undated ends come up often.
  defp day, do: one_of([constant(nil), map(integer(1..4), &Date.new!(2026, 1, &1))])

  defp try_on(count) do
    node = integer(0..(count - 1))

    one_of([
      bind({node, node}, fn
        {same, same} -> constant({:link, same, rem(same + 1, count)})
        {from, to} -> constant({:link, from, to})
      end),
      map({node, day()}, fn {at, on} -> {:date, at, on} end)
    ])
  end
end
