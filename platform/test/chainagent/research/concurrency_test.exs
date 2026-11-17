defmodule Chainagent.Research.ConcurrencyTest do
  # Invariant: of changes sent at once against the same revision of a chain,
  # exactly one lands; each other one is a conflict and writes nothing. Two
  # references sent at once that would close a loop between chains cannot both
  # land. A keep placed and removed at once takes the two in turn: a keep
  # removed ends on no chain, and a place after a remove is refused. A link
  # brought twice at once is brought once, with one "arrived" entry.
  #
  # The races need separate connections that really commit (`RealCommits`). The
  # schedule is forced: the first change is held open inside its transaction,
  # with the chain's row (or the references lock) taken, until the second is seen
  # waiting on that lock in Postgres; only then does the first commit.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures

  require Ash.Query

  alias Chainagent.{Repo, Research}
  alias Chainagent.Actors.System
  alias Chainagent.Research.{AgentRefused, Conflict, LakeChange, Refused}

  setup do
    Chainagent.RealCommits.start()
    {owner, _account} = person()
    %{owner: owner}
  end

  test "the second of two changes at the same revision waits for the first, then conflicts",
       %{owner: owner} do
    chain = chain!(owner)
    at = revision(chain.id)

    first = held_open(&add_point(chain.id, at, owner, &1))
    second = Task.async(fn -> add_point(chain.id, at, owner) end)
    await_waiting_on_lock()
    assert {:ok, _, _} = release(first)

    assert {:error,
            %Ash.Error.Invalid{errors: [%Conflict{expected_revision: ^at, revision: now}]}} =
             Task.await(second)

    assert now == at + 1
    assert written(chain.id, owner) == {at + 1, 1, at + 2}
  end

  test "of several changes sent at once at the same revision, exactly one lands", %{owner: owner} do
    chain = chain!(owner)
    at = revision(chain.id)

    results =
      1..4
      |> Task.async_stream(fn _ -> add_point(chain.id, at, owner) end, max_concurrency: 4)
      |> Enum.map(fn {:ok, result} -> result end)

    assert [{:ok, _}] = Enum.filter(results, &match?({:ok, _}, &1))

    for {:error, error} <- results,
        do: assert(%Ash.Error.Invalid{errors: [%Conflict{expected_revision: ^at}]} = error)

    assert written(chain.id, owner) == {at + 1, 1, at + 2}
  end

  test "two references at once that would close a loop cannot both land", %{owner: owner} do
    a = chain!(owner)
    b = chain!(owner)

    first = held_open(&refer(a.id, b.id, owner, &1))
    second = Task.async(fn -> refer(b.id, a.id, owner) end)
    await_waiting_on_lock()
    assert {:ok, _, _} = release(first)

    assert {:error, %Ash.Error.Invalid{errors: [%Refused{code: :reference_cycle}]}} =
             Task.await(second)

    assert revision(b.id) == 0
  end

  test "a person removing a keep while it is placed waits, then takes the node off" do
    %{person: person, chain: chain, keep: keep} = waiting_keep()

    placing =
      held_open(&Research.place_keep(keep, %{expected_revision: 0}, [actor: person] ++ &1))

    removing = Task.async(fn -> Research.remove_keep(keep, actor: person) end)
    await_waiting_on_lock()
    assert {:ok, %{node_id: node_id}, _notifications} = release(placing)
    assert node_id

    assert {:ok, %{state: :removed, node_id: nil}} = Task.await(removing)
    assert Research.get_node(node_id, actor: person) == {:ok, nil}
    assert written(chain.id, person) == {2, 0, 3}
  end

  test "an agent placing a keep while its person removes it waits, then is refused" do
    %{person: person, agent: agent, chain: chain, keep: keep} = waiting_keep()

    removing = held_open(&Research.remove_keep(keep, [actor: person] ++ &1))
    placing = Task.async(fn -> place(agent, keep.id, 0) end)
    await_waiting_on_lock()
    assert {:ok, %{state: :removed}, _notifications} = release(removing)

    assert {:error, %Ash.Error.Invalid{errors: [%AgentRefused{code: "keep_removed"}]}} =
             Task.await(placing)

    assert written(chain.id, person) == {0, 0, 1}
  end

  test "Brings of one link at once bring it once, with one arrived entry", %{owner: owner} do
    url = "https://news.example.com/" <> Ecto.UUID.generate()

    brought =
      1..6
      |> Task.async_stream(fn _ -> Research.bring_link(%{url: url}, actor: owner) end,
        max_concurrency: 6
      )
      |> Enum.map(fn {:ok, {:ok, source}} -> source end)

    assert [id] = brought |> Enum.map(& &1.id) |> Enum.uniq()
    assert Enum.count(brought, & &1.__metadata__.brought) == 1

    arrived =
      LakeChange
      |> Ash.Query.for_read(:sweep, %{}, actor: %System{})
      |> Ash.Query.filter(source_id == ^id and kind == :arrived)
      |> Ash.read!(page: [limit: 50])

    assert [_once] = arrived.results
  end

  # A keep its person's agent kept for a chain, waiting to be placed.
  defp waiting_keep do
    {person, account} = person()
    agent = paired_agent(account)
    chain = chain!(person)

    source =
      Research.collect_source!(
        %{url: "https://harbour.example.com/" <> Ecto.UUID.generate(), title: "Port strike ends"},
        actor: %System{}
      )

    {:ok, %{id: id}} =
      Research.agent_keep(
        %{
          source: source.id,
          chain: chain.id,
          bearing: :supports,
          reason: "Bears on the claim",
          operation_id: Ecto.UUID.generate()
        },
        actor: agent
      )

    %{person: person, agent: agent, chain: chain, keep: Research.get_keep!(id, actor: person)}
  end

  defp place(agent, keep_id, at) do
    Research.agent_place_keep(
      %{keep: keep_id, expected_revision: at, operation_id: Ecto.UUID.generate()},
      actor: agent
    )
  end

  defp add_point(chain_id, at, owner, opts \\ []) do
    Research.add_node(
      chain_id,
      %{kind: :point, title: "Prices rose", expected_revision: at},
      [actor: owner] ++ opts
    )
  end

  defp refer(chain_id, referenced_id, owner, opts \\ []) do
    Research.add_node(
      chain_id,
      %{kind: :chain, referenced_chain_id: referenced_id, expected_revision: 0},
      [actor: owner] ++ opts
    )
  end

  # Runs `change` in a transaction left open until `release/1`. Inside a
  # transaction it does not own, an action hands back its notifications.
  defp held_open(change) do
    test = self()

    task =
      Task.async(fn ->
        Repo.transaction(fn ->
          result = change.(return_notifications?: true)
          send(test, {:written, self()})
          receive do: (:commit -> result)
        end)
      end)

    assert_receive {:written, pid}, 5_000
    {task, pid}
  end

  defp release({task, pid}) do
    send(pid, :commit)
    {:ok, result} = Task.await(task)
    result
  end

  # Waits until a session in this database is blocked on a lock.
  defp await_waiting_on_lock(tries \\ 200) do
    %{rows: [[waiting]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'"
      )

    cond do
      waiting > 0 ->
        :ok

      tries == 0 ->
        flunk("no change waited on the lock")

      true ->
        Process.sleep(10)
        await_waiting_on_lock(tries - 1)
    end
  end

  # The chain's revision, its node count and its revision count.
  defp written(chain_id, owner) do
    chain = Research.get_chain_for_display!(chain_id, actor: owner)
    revisions = Research.list_revisions!(chain_id, actor: owner, page: [limit: 50]).results
    {chain.revision, length(chain.nodes), length(revisions)}
  end
end
