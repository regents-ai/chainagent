defmodule Chainagent.Research.LakeChangesTest do
  # Invariant: the change stream a paired agent sweeps
  # (`Chainagent.Research.LakeChange`, `lake_changes`) answers what happened in
  # the order it committed:
  # - each item that came into the Lake, brought by a Stream, a person or a public
  #   chain citing it, and each label Jev gives later, once;
  # - each steering of a keep, to its person's own agents alone;
  # - a page at a time, resumed exactly from the cursor however often it is read:
  #   a label given after the agent read up to an item is a new entry after it;
  # - each read marks when the agent last synced; a page holds at most 50.
  # Jev is `Jev` below, a local server; no test calls the real one.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures

  alias Chainagent.{Agents, Repo, Research}
  alias Chainagent.Actors.System
  alias Chainagent.Research.{AgentRefused, Source}

  defmodule Jev do
    # Answers every question "fact".
    @moduledoc false
    @behaviour Plug

    @impl true
    def init(opts), do: opts

    @impl true
    def call(conn, _opts) do
      answer = %{
        "model" => "jev-test",
        "answers" => %{
          "label" => %{"choice" => "fact_event"},
          "hype" => %{"choice" => "0"},
          "fact" => %{"choice" => "3"},
          "signal" => %{"choice" => "1"}
        },
        "usage" => %{"input_tokens" => 1, "output_tokens" => 1, "cost" => 0.0001}
      }

      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(200, JSON.encode!(answer))
    end
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    jev = start_supervised!({Bandit, plug: Jev, ip: :loopback, port: 0, startup_log: false})
    {:ok, {_ip, port}} = ThousandIsland.listener_info(jev)
    restore(:regent_jev, :endpoint, "http://127.0.0.1:#{port}/")
    restore(:regent_jev, :api_key, "test-key")

    {person, account} = person()
    {_stranger, stranger_account} = person()
    agent = paired_agent(account)
    theirs = paired_agent(stranger_account)

    # Each agent starts from where the stream stands now.
    %{
      person: person,
      account: account,
      agent: agent,
      theirs: theirs,
      chain: chain!(person),
      start: sweep(agent, nil).cursor,
      their_start: sweep(theirs, nil).cursor
    }
  end

  test "entries come in the order their changes committed, and a late label after them", ctx do
    streamed = collect!("https://harbour.example.com/" <> Ecto.UUID.generate())

    {:ok, brought} =
      Research.bring_link(%{url: "https://news.example.com/" <> Ecto.UUID.generate()},
        actor: ctx.person
      )

    {:ok, %{id: keep_id}} = keep(ctx.agent, streamed, ctx.chain)

    {:ok, _} =
      Research.review_keep(Research.get_keep!(keep_id, actor: ctx.person), :approved,
        actor: ctx.person
      )

    cited = source()
    evidence!(ctx.chain.id, ctx.person, %{sources: [cited]})
    {:ok, _} = publish(ctx.chain.id, ctx.person)
    cited = Research.get_source_by_url!(cited.url, actor: ctx.person)

    read = sweep(ctx.agent, ctx.start)

    assert kinds(read.entries) == [
             {:arrived, streamed.id},
             {:arrived, brought.id},
             {:steered, streamed.id},
             {:arrived, cited.id}
           ]

    assert [%{keep: %{id: ^keep_id, state: :approved, reason: "Bears on the claim"}}] =
             Enum.filter(read.entries, &(&1.kind == :steered))

    # Jev answers after the agent read up to them, once the links a person brought
    # and cited are read: each label is a new entry after its cursor.
    for item <- [brought, cited], do: read!(item)
    AshOban.Test.schedule_and_run_triggers({Source, :label})
    late = sweep(ctx.agent, read.cursor)

    assert Enum.sort(kinds(late.entries)) ==
             Enum.sort(for item <- [streamed, brought, cited], do: {:labelled, item.id})

    assert Enum.all?(late.entries, &(&1.item.label == :fact))

    # Another person's agent hears of every item and label, and of no steering of this person's.
    assert kinds(sweep(ctx.theirs, ctx.their_start).entries) ==
             Enum.reject(kinds(read.entries ++ late.entries), &match?({:steered, _}, &1))
  end

  test "a page at a time, resumed exactly from its cursor however often it is read", ctx do
    items = for _ <- 1..5, do: collect!("https://harbour.example.com/" <> Ecto.UUID.generate())
    whole = sweep(ctx.agent, ctx.start)
    assert kinds(whole.entries) == for(item <- items, do: {:arrived, item.id})

    # Two at a time, and each page read twice, answers the same entries once each.
    paged =
      Stream.unfold({ctx.start, true}, fn
        {_cursor, false} ->
          nil

        {cursor, true} ->
          page = changes!(ctx.agent, %{after: cursor, limit: 2})
          assert changes!(ctx.agent, %{after: cursor, limit: 2}) == page
          {page.entries, {page.pagination.next_cursor, page.pagination.has_more}}
      end)
      |> Enum.concat()

    assert paged == whole.entries

    # At the end there is nothing more, and the cursor stays where it was.
    assert %{entries: [], pagination: %{has_more: false, next_cursor: cursor}} =
             changes!(ctx.agent, %{after: whole.cursor})

    assert cursor == whole.cursor
  end

  test "steering is told to the person's own agents alone, as the keep stands now", ctx do
    item = collect!("https://harbour.example.com/" <> Ecto.UUID.generate())
    {:ok, %{id: keep_id}} = keep(ctx.agent, item, ctx.chain)
    second = paired_agent(ctx.account)
    start = sweep(second, nil).cursor

    {:ok, removed} =
      Research.remove_keep(Research.get_keep!(keep_id, actor: ctx.person), actor: ctx.person)

    {:ok, restored} = Research.review_keep(removed, :kept, actor: ctx.person)
    {:ok, _} = Research.set_keep_bearing(restored, :contradicts, actor: ctx.person)

    # Each entry names the keep as it is now: put back, and against the claim.
    for agent <- [ctx.agent, second] do
      steered = Enum.filter(sweep(agent, start).entries, &(&1.kind == :steered))
      assert length(steered) == 3

      assert Enum.all?(
               steered,
               &match?(%{keep: %{id: ^keep_id, state: :kept, bearing: :contradicts}}, &1)
             )
    end

    refute Enum.any?(sweep(ctx.theirs, ctx.their_start).entries, &(&1.kind == :steered))
  end

  test "each read marks when the agent last synced, and a page holds at most 50", ctx do
    second = paired_agent(ctx.account)
    assert Agents.get_agent!(second.agent_id).synced_at == nil
    changes!(second, %{})
    synced = Agents.get_agent!(second.agent_id).synced_at
    assert synced
    changes!(second, %{})
    assert DateTime.after?(Agents.get_agent!(second.agent_id).synced_at, synced)

    assert {:error, %Ash.Error.Invalid{}} = Research.lake_changes(%{limit: 51}, actor: second)
    assert refused(Research.lake_changes(%{after: "nonsense"}, actor: second)) == "invalid_cursor"

    wallet = "0x" <> Base.encode16(:crypto.strong_rand_bytes(20), case: :lower)
    unpaired = Chainagent.Actors.Agent.for_agent(Agents.sign_in_agent!(wallet, actor: %System{}))
    assert refused(Research.lake_changes(%{}, actor: unpaired)) == "agent_not_paired"
  end

  # Every entry after `cursor`, read to the end, and the cursor to resume from.
  defp sweep(agent, cursor, entries \\ []) do
    page = changes!(agent, if(cursor, do: %{after: cursor}, else: %{}))
    entries = entries ++ page.entries

    if page.pagination.has_more,
      do: sweep(agent, page.pagination.next_cursor, entries),
      else: %{entries: entries, cursor: page.pagination.next_cursor}
  end

  defp changes!(agent, args) do
    {:ok, page} = Research.lake_changes(args, actor: agent)
    page
  end

  defp kinds(entries), do: Enum.map(entries, &{&1.kind, &1.item.id})

  defp keep(agent, item, chain) do
    Research.agent_keep(
      %{
        source: item.id,
        chain: chain.id,
        bearing: :supports,
        reason: "Bears on the claim",
        operation_id: Ecto.UUID.generate()
      },
      actor: agent
    )
  end

  defp collect!(url) do
    Research.collect_source!(
      %{
        url: url,
        title: "Port strike ends",
        publisher: "Harbour Post",
        summary: "The strike ended."
      },
      actor: %System{}
    )
  end

  defp read!(source),
    do:
      Ash.Seed.update!(source, %{
        fetch_state: :retrieved,
        read_at: DateTime.utc_now(),
        excerpt: "Read."
      })

  defp refused({:error, %Ash.Error.Invalid{errors: [%AgentRefused{code: code}]}}), do: code
  defp refused(other), do: other

  defp restore(app, key, value) do
    old = Application.fetch_env(app, key)
    Application.put_env(app, key, value)

    on_exit(fn ->
      case old do
        {:ok, value} -> Application.put_env(app, key, value)
        :error -> Application.delete_env(app, key)
      end
    end)
  end
end
