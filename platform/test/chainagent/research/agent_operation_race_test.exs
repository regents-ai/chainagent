defmodule Chainagent.Research.AgentOperationRaceTest do
  # One operation_id sent several times at once makes one change: one call
  # answers `accepted`, every other the same answer as `duplicate`, and the chain
  # holds one change. A new chain races on the key alone; an add to a chain races
  # on the chain's turn too.
  #
  # The race needs separate connections that really commit; every run uses its
  # own person and agent.
  use ExUnit.Case, async: false
  use ExUnitProperties

  import Chainagent.ResearchFixtures

  alias Chainagent.Research

  setup do
    Chainagent.RealCommits.start()
  end

  property "one operation_id sent at once makes one change, answered to every call" do
    check all(calls <- integer(2..4), max_runs: 6) do
      {_owner, account} = person()
      agent = paired_agent(account)

      create = %{
        title: "Port strike",
        claim: "The strike raised prices.",
        operation_id: Ecto.UUID.generate()
      }

      %{chain_id: chain} =
        created = one_change(&Research.agent_create_chain/2, create, calls, agent)

      assert created.revision == 0

      evidence = %{
        chain: chain,
        expected_revision: 0,
        title: "The strike began",
        event_on: ~D[2026-03-01],
        sources: [source()],
        operation_id: Ecto.UUID.generate()
      }

      added = one_change(&Research.agent_add_evidence/2, evidence, calls, agent)
      assert added.revision == 1

      {:ok, %{chain: shown}} = Research.read_chain(%{chain: chain}, actor: agent)
      assert shown.revision == 1
      assert [%{id: node}] = shown.nodes
      assert node == added.id
      assert {:ok, %{chains: [%{id: ^chain}]}} = Research.my_chains(%{}, actor: agent)
    end
  end

  # Sends `input` `calls` times at once: exactly one call is accepted and every
  # other answers its answer as a duplicate.
  defp one_change(action, input, calls, agent) do
    answers =
      List.duplicate(input, calls)
      |> Task.async_stream(&action.(&1, actor: agent), max_concurrency: calls)
      |> Enum.map(fn {:ok, {:ok, answer}} -> answer end)

    assert [accepted] = Enum.filter(answers, &(&1.outcome == "accepted"))
    assert Enum.all?(answers, &(&1 == accepted or &1 == %{accepted | outcome: "duplicate"}))
    accepted
  end
end
