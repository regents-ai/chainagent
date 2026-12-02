defmodule Chainagent.Research.AgentReplayTest do
  # Invariant: whatever changes an agent sends to a chain, sending every accepted
  # one again with its operation_id and input answers the first answer, as a
  # duplicate, and leaves the chain, its revision and its history as they were.
  #
  # Each run builds a chain through the agent actions every surface runs, with a
  # new operation_id for each change at the chain's revision as it stands, then
  # replays the accepted ones in order. Twenty-five runs, or as many as half a
  # minute holds on a busy machine.
  use ExUnit.Case, async: false
  use ExUnitProperties

  import Chainagent.ResearchFixtures

  alias Chainagent.Research

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    {_owner, account} = person()
    %{agent: paired_agent(account)}
  end

  property "replaying accepted changes with their operation_ids changes nothing", %{agent: agent} do
    check all(
            steps <- list_of(step(), min_length: 1, max_length: 10),
            max_runs: 25,
            max_run_time: 30_000
          ) do
      {:ok, %{outcome: "accepted", chain_id: chain}} =
        Research.agent_create_chain(
          %{
            title: "Port strike",
            claim: "The strike raised prices.",
            operation_id: Ecto.UUID.generate()
          },
          actor: agent
        )

      sent = Enum.flat_map(steps, &send_step(&1, chain, agent))
      before = shown(chain, agent)

      for {action, input, answer} <- sent,
          do: assert(action.(input, actor: agent) == {:ok, %{answer | outcome: "duplicate"}})

      assert shown(chain, agent) == before
    end
  end

  defp step do
    one_of([
      constant(:point),
      constant(:evidence),
      constant(:edit_chain),
      tuple({constant(:edit_node), integer(0..9)}),
      tuple({constant(:add_source), integer(0..9)}),
      tuple(
        {constant(:link), integer(0..9), integer(0..9),
         member_of(~w(led_to supports contradicts related))}
      ),
      tuple({constant(:remove_node), integer(0..9)})
    ])
  end

  # Sends one change at the chain's revision now, answering the call when it was
  # accepted and nothing when the chain's rules refused it.
  defp send_step(step, chain, agent) do
    %{chain: %{revision: revision, nodes: nodes}} = shown(chain, agent)
    base = %{chain: chain, expected_revision: revision, operation_id: Ecto.UUID.generate()}

    case call(step, base, nodes) do
      nil ->
        []

      {action, input} ->
        case action.(input, actor: agent) do
          {:ok, %{outcome: "accepted"} = answer} -> [{action, input, answer}]
          {:ok, %{outcome: "duplicate"}} -> []
          {:error, %Ash.Error.Invalid{}} -> []
        end
    end
  end

  defp call(:point, base, _nodes),
    do:
      {&Research.agent_add_point/2,
       Map.merge(base, %{title: "Prices rose", event_on: ~D[2026-03-10]})}

  defp call(:evidence, base, _nodes),
    do:
      {&Research.agent_add_evidence/2,
       Map.merge(base, %{title: "The strike began", sources: [source()]})}

  defp call(:edit_chain, base, _nodes),
    do:
      {&Research.agent_edit_chain/2,
       Map.put(base, :description, "Edited " <> Ecto.UUID.generate())}

  defp call(_step, _base, []), do: nil

  defp call({:edit_node, i}, base, nodes),
    do:
      {&Research.agent_edit_node/2,
       Map.merge(base, %{node: pick(nodes, i).id, comment: "Seen again"})}

  defp call({:add_source, i}, base, nodes),
    do:
      {&Research.agent_add_source/2,
       Map.merge(base, %{node: pick(nodes, i).id, url: source().url, title: "Another report"})}

  defp call({:link, i, j, relation}, base, nodes) do
    {&Research.agent_add_link/2,
     Map.merge(base, %{
       from_node_id: pick(nodes, i).id,
       to_node_id: pick(nodes, j).id,
       relation: relation
     })}
  end

  defp call({:remove_node, i}, base, nodes),
    do: {&Research.agent_remove_node/2, Map.put(base, :node, pick(nodes, i).id)}

  defp pick(nodes, i), do: Enum.at(nodes, rem(i, length(nodes)))

  # The chain as an agent reads it, with its history.
  defp shown(chain, agent) do
    {:ok, shown} = Research.read_chain(%{chain: chain}, actor: agent)
    {:ok, history} = Research.chain_revisions(%{chain: chain, limit: 50}, actor: agent)
    Map.put(shown, :history, history)
  end
end
