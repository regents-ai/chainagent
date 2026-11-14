defmodule Chainagent.Research.DisputeRaceTest do
  # Invariant: a dispute is settled once, however many answers arrive at once.
  # Of two accepts sent together, the second waits for the first and is refused
  # as already accepted, and the chain moves one revision; an accept or a
  # withdrawal sent while a reply is being written is refused as already
  # answered, and the chain does not move.
  #
  # The races need separate connections that really commit (`RealCommits`). The
  # schedule is forced: the first answer is held open inside its transaction, with
  # the dispute's row taken, until the second is seen waiting on that lock in
  # Postgres; only then does the first commit.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures

  alias Chainagent.{Repo, Research}
  alias Chainagent.Research.Settled

  setup do
    Chainagent.RealCommits.start()
    {owner, _account} = person()
    {sender, _account} = person()
    chain = chain!(owner)
    node = evidence!(chain.id, owner)
    {:ok, _public} = publish(chain.id, owner)

    {:ok, dispute} =
      Research.dispute(
        chain.id,
        %{node_id: node.id, title: "Harbour log", url: source().url, reason: "It began later."},
        actor: sender
      )

    %{owner: owner, sender: sender, chain: chain, dispute: dispute}
  end

  test "of two accepts at once, one applies", %{owner: owner, chain: chain, dispute: dispute} do
    at = revision(chain.id)

    first = held_open(&accept(dispute, at, owner, &1))
    second = Task.async(fn -> accept(dispute, at, owner) end)
    await_waiting_on_lock()
    assert {:ok, %{state: :accepted}, _notifications} = release(first)

    assert {:error, error} = Task.await(second)
    assert settled?(error, "accepted")
    assert revision(chain.id) == at + 1
  end

  test "an accept and a withdrawal sent while a reply is written find it answered",
       %{owner: owner, sender: sender, chain: chain, dispute: dispute} do
    at = revision(chain.id)

    first = held_open(&Research.reply_to_dispute(dispute, %{answer: "No."}, [actor: owner] ++ &1))
    accepting = Task.async(fn -> accept(dispute, at, owner) end)
    withdrawing = Task.async(fn -> Research.withdraw_dispute(dispute, %{}, actor: sender) end)
    await_waiting_on_lock(2)
    assert {:ok, %{state: :answered}, _notifications} = release(first)

    assert {:error, error} = Task.await(accepting)
    assert settled?(error, "answered")
    assert {:error, error} = Task.await(withdrawing)
    assert settled?(error, "answered")
    assert revision(chain.id) == at
    assert Research.get_dispute!(dispute.id, actor: owner).state == :answered
  end

  defp accept(dispute, at, owner, opts \\ []),
    do: Research.accept_dispute(dispute, %{expected_revision: at}, [actor: owner] ++ opts)

  defp settled?(error, state),
    do: Enum.any?(Ash.Error.to_error_class(error).errors, &match?(%Settled{state: ^state}, &1))

  # Runs `answer` in a transaction left open until `release/1`. Inside a
  # transaction it does not own, an action hands back its notifications.
  defp held_open(answer) do
    test = self()

    task =
      Task.async(fn ->
        Repo.transaction(fn ->
          result = answer.(return_notifications?: true)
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

  # Waits until `count` sessions in this database are blocked on a lock.
  defp await_waiting_on_lock(count \\ 1, tries \\ 200) do
    %{rows: [[waiting]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'"
      )

    cond do
      waiting >= count ->
        :ok

      tries == 0 ->
        flunk("no answer waited on the lock")

      true ->
        Process.sleep(10)
        await_waiting_on_lock(count, tries - 1)
    end
  end
end
