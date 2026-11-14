defmodule Chainagent.Research.SuggestionRaceTest do
  # Invariant: a suggestion is answered once, however many answers arrive at
  # once. Of two accepts sent together, the second waits for the first and is
  # refused as already accepted, and the chain moves one revision; an accept sent
  # while a dismiss is being written is refused as already dismissed, and the
  # chain does not move.
  #
  # The races need separate connections that really commit (`RealCommits`). The
  # schedule is forced: the first answer is held open inside its transaction, with
  # the suggestion's row taken, until the second is seen waiting on that lock in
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
    evidence!(chain.id, owner)
    {:ok, _public} = publish(chain.id, owner)

    {:ok, suggestion} =
      Research.suggest(
        chain.id,
        %{kind: :evidence, title: "Ships waited offshore", url: source().url, reason: "It belongs."},
        actor: sender
      )

    %{owner: owner, chain: chain, suggestion: suggestion}
  end

  test "of two accepts at once, one applies", %{owner: owner, chain: chain, suggestion: suggestion} do
    at = revision(chain.id)

    first = held_open(&accept(suggestion, at, owner, &1))
    second = Task.async(fn -> accept(suggestion, at, owner) end)
    await_waiting_on_lock()
    assert {:ok, %{state: :accepted}, _notifications} = release(first)

    assert {:error, error} = Task.await(second)
    assert Enum.any?(Ash.Error.to_error_class(error).errors, &match?(%Settled{state: "accepted"}, &1))
    assert revision(chain.id) == at + 1
  end

  test "an accept sent while a dismiss is written finds it dismissed",
       %{owner: owner, chain: chain, suggestion: suggestion} do
    at = revision(chain.id)

    first = held_open(&Research.dismiss_suggestion(suggestion, %{}, [actor: owner] ++ &1))
    second = Task.async(fn -> accept(suggestion, at, owner) end)
    await_waiting_on_lock()
    assert {:ok, %{state: :dismissed}, _notifications} = release(first)

    assert {:error, error} = Task.await(second)
    assert Enum.any?(Ash.Error.to_error_class(error).errors, &match?(%Settled{state: "dismissed"}, &1))
    assert revision(chain.id) == at
  end

  defp accept(suggestion, at, owner, opts \\ []),
    do: Research.accept_suggestion(suggestion, %{expected_revision: at}, [actor: owner] ++ opts)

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
        flunk("no answer waited on the lock")

      true ->
        Process.sleep(10)
        await_waiting_on_lock(tries - 1)
    end
  end
end
