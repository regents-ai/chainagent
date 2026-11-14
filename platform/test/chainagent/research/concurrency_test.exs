defmodule Chainagent.Research.ConcurrencyTest do
  # Invariant: of changes sent at once against the same revision of a chain,
  # exactly one lands; each other one is a conflict and writes nothing. Two
  # references sent at once that would close a loop between chains cannot both
  # land.
  #
  # The races need separate connections that really commit (`RealCommits`). The
  # schedule is forced: the first change is held open inside its transaction,
  # with the chain's row (or the references lock) taken, until the second is seen
  # waiting on that lock in Postgres; only then does the first commit.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures

  alias Chainagent.{Repo, Research}
  alias Chainagent.Research.{Conflict, Refused}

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

    assert {:error, %Ash.Error.Invalid{errors: [%Conflict{expected_revision: ^at, revision: now}]}} =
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
