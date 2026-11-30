defmodule Chainagent.SharedStateConcurrencyTest do
  # Real-commit concurrency reproduction suite covering shared-state races
  # between a signed-in person and their paired agent, or between two concurrent
  # agent routes (CLI / HTTP / MCP / WebMCP).
  #
  # Every test uses Chainagent.RealCommits so each concurrent caller gets its own
  # PostgreSQL connection and real commit semantics, synchronized with a barrier.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures
  import Plug.Conn
  import Plug.Test

  require Ash.Query

  alias Chainagent.{Autotake, Chat, Dms, Repo, Research, Rooms}
  alias Chainagent.Actors.System
  alias Chainagent.Autotake.{BuzzPost, Runner, Take}
  alias Chainagent.Research.{Attachment, Keep, LakeChange, Source}
  alias Chainagent.Rooms.Message

  @endpoint ChainagentWeb.Endpoint

  setup do
    Chainagent.RealCommits.start()
    Req.Test.set_req_test_to_shared()

    old = Application.fetch_env(:regent_agents, :req_options)
    Application.put_env(:regent_agents, :req_options, plug: {Req.Test, RegentAgents.Broker})

    on_exit(fn ->
      case old do
        {:ok, opts} -> Application.put_env(:regent_agents, :req_options, opts)
        :error -> Application.delete_env(:regent_agents, :req_options)
      end
    end)

    Req.Test.stub(RegentAgents.Broker, fn conn ->
      {:ok, body, conn} = read_body(conn)
      headers = Jason.decode!(body)["headers"]
      wallet = headers["x-agent-wallet-address"]

      Req.Test.json(conn, %{
        code: "http_envelope_valid",
        data: %{
          verified: true,
          walletAddress: wallet,
          agentBook: nil,
          agentRegistration: nil,
          principal: %{
            kind: "wallet",
            wallet_address: wallet,
            chain_id: 8453,
            audience: "chainagent"
          }
        }
      })
    end)

    {owner, account} = person()
    agent1 = paired_agent(account)
    agent2 = paired_agent(account)

    %{
      owner: owner,
      account: account,
      agent1: agent1,
      agent2: agent2,
      from: {10, :rand.uniform(250), :rand.uniform(250), :rand.uniform(250)}
    }
  end

  test "concurrent unlike by human and paired agent decrements like_count once and both succeed",
       %{owner: owner, agent1: agent1, agent2: agent2, account: account, from: from} do
    message =
      Rooms.post_message!(%{room: "general", body: "Race unlike me"},
        actor: owner,
        context: %{client_key: account.id}
      )

    {:ok, _like} =
      Rooms.like_message(message.id, actor: owner, context: %{client_key: account.id})

    assert %{like_count: 1} = Ash.get!(Message, message.id, authorize?: false)

    # Human unliking via Rooms.unlike_message while two paired agents hit HTTP
    # DELETE /api/v1/rooms/general/messages/:id/like at the same instant.
    results =
      at_barrier([
        fn ->
          Rooms.unlike_message(message.id, actor: owner, context: %{client_key: account.id})
        end,
        fn ->
          signed(from, agent1, :delete, "/api/v1/rooms/general/messages/#{message.id}/like", %{})
        end,
        fn ->
          signed(from, agent2, :delete, "/api/v1/rooms/general/messages/#{message.id}/like", %{})
        end
      ])

    updated = Ash.get!(Message, message.id, authorize?: false)
    assert updated.like_count == 0
    assert :ok = Enum.at(results, 0)
    assert Enum.at(results, 1).status == 200
    assert Enum.at(results, 2).status == 200
  end

  test "concurrent bring_link on an already-cited source marks it brought once with one arrived entry",
       %{owner: owner, agent1: agent1} do
    chain = chain!(owner)
    url = "https://cited-first.example.com/" <> Ecto.UUID.generate()

    # Cite the URL on a private chain first so the Source row already exists with brought_at: nil.
    {:ok, _node} =
      Research.add_node(
        chain.id,
        %{
          kind: :evidence,
          title: "Private citation",
          expected_revision: 0,
          sources: [%{url: url, title: "Private citation"}]
        },
        actor: owner
      )

    # Hold the first bring open inside an outer Ash.transact after it has locked
    # & updated the Source row, while the second starts and reads brought_at: nil
    # under READ COMMITTED.
    first =
      held_open_ash(Source, fn ->
        Research.bring_link(%{url: url}, actor: owner)
      end)

    second = Task.async(fn -> Research.agent_bring_link(%{url: url}, actor: agent1) end)
    await_waiting_on_lock()
    assert {:ok, %Source{id: source_id} = first_source} = release_ash(first)
    assert {:ok, %{outcome: second_outcome, source: %{id: ^source_id}}} = Task.await(second)

    assert first_source.__metadata__.brought == true
    assert second_outcome == "duplicate"

    arrived =
      LakeChange
      |> Ash.Query.for_read(:sweep, %{}, actor: %System{})
      |> Ash.Query.filter(source_id == ^source_id and kind == :arrived)
      |> Ash.read!(page: [limit: 50])

    assert length(arrived.results) == 1

    # Also verify `:mark_brought` itself when two processes race past
    # `find_or_create` with `brought_at: nil`.
    url2 = "https://cited-mark-race.example.com/" <> Ecto.UUID.generate()

    {:ok, _node2} =
      Research.add_node(
        chain.id,
        %{
          kind: :evidence,
          title: "Private citation 2",
          expected_revision: 1,
          sources: [%{url: url2, title: "Private citation 2"}]
        },
        actor: owner
      )

    {:ok, cited_source} =
      Ash.create(Source, %{url: url2, title: "Private citation 2"},
        action: :find_or_create,
        actor: owner
      )

    assert is_nil(cited_source.brought_at)

    mark_results =
      at_barrier([
        fn -> Ash.update(cited_source, %{}, action: :mark_brought, actor: owner) end,
        fn -> Ash.update(cited_source, %{}, action: :mark_brought, actor: agent1) end,
        fn -> Ash.update(cited_source, %{}, action: :mark_brought, actor: owner) end
      ])

    assert Enum.all?(mark_results, &match?({:ok, %Source{}}, &1))

    brought_flags =
      Enum.map(mark_results, fn {:ok, s} ->
        Ash.Resource.get_metadata(s, :already_brought) != true
      end)

    assert Enum.count(brought_flags, & &1) == 1

    arrived2 =
      LakeChange
      |> Ash.Query.for_read(:sweep, %{}, actor: %System{})
      |> Ash.Query.filter(source_id == ^cited_source.id and kind == :arrived)
      |> Ash.read!(page: [limit: 50])

    assert length(arrived2.results) == 1
  end

  test "concurrent agent_keep for the same (source, chain) with different operation_ids settles as one accepted and rest duplicate",
       %{owner: owner, agent1: agent1, agent2: agent2} do
    chain = chain!(owner)

    source =
      Research.collect_source!(
        %{url: "https://keep-race.example.com/" <> Ecto.UUID.generate(), title: "Keep race item"},
        actor: %System{}
      )

    results =
      at_barrier([
        fn ->
          Research.agent_keep(
            %{
              source: source.id,
              chain: chain.id,
              bearing: :supports,
              reason: "Agent 1 keeping item",
              operation_id: Ecto.UUID.generate()
            },
            actor: agent1
          )
        end,
        fn ->
          Research.agent_keep(
            %{
              source: source.id,
              chain: chain.id,
              bearing: :supports,
              reason: "Agent 2 keeping same item",
              operation_id: Ecto.UUID.generate()
            },
            actor: agent2
          )
        end
      ])

    assert Enum.all?(results, &match?({:ok, %{outcome: _}}, &1)),
           "expected all calls to succeed with accepted/duplicate, got: #{inspect(results)}"

    answers = Enum.map(results, fn {:ok, ans} -> ans end)
    assert Enum.count(answers, &(&1.outcome == "accepted")) == 1
    assert Enum.count(answers, &(&1.outcome == "duplicate")) == 1
    assert [keep_id] = answers |> Enum.map(& &1.id) |> Enum.uniq()
    assert {:ok, %Keep{id: ^keep_id}} = Research.get_keep(keep_id, actor: owner)
  end

  test "concurrent agent_attach for the same chain pair with different operation_ids returns one accepted and one duplicate",
       %{owner: owner, agent1: agent1, agent2: agent2} do
    attached = chain!(owner)
    target = chain!(owner)
    evidence!(attached.id, owner)
    evidence!(target.id, owner)
    {:ok, _} = publish(attached.id, owner)
    {:ok, _} = publish(target.id, owner)

    op1 = Ecto.UUID.generate()
    op2 = Ecto.UUID.generate()

    results =
      at_barrier([
        fn ->
          Research.agent_attach(
            %{chain: attached.id, target: target.id, stance: :supports, operation_id: op1},
            actor: agent1
          )
        end,
        fn ->
          Research.agent_attach(
            %{chain: attached.id, target: target.id, stance: :supports, operation_id: op2},
            actor: agent2
          )
        end
      ])

    assert Enum.all?(results, &match?({:ok, %{outcome: _}}, &1)),
           "expected ok answers, got: #{inspect(results)}"

    answers = Enum.map(results, fn {:ok, ans} -> ans end)
    assert [att_id] = answers |> Enum.map(& &1.id) |> Enum.uniq()
    assert Enum.count(answers, &(&1.outcome == "accepted")) == 1
    assert Enum.count(answers, &(&1.outcome == "duplicate")) == 1
    assert {:ok, %Attachment{id: ^att_id}} = Research.get_attachment(att_id, actor: owner)
  end

  test "concurrent attach_chain and last-node removal cannot create an attachment on an empty chain",
       %{owner: owner} do
    attached = chain!(owner)
    target = chain!(owner)
    node = evidence!(attached.id, owner)
    evidence!(target.id, owner)
    {:ok, attached} = publish(attached.id, owner)
    {:ok, _target} = publish(target.id, owner)

    # Hold node removal open inside a transaction after TakeTurn locks attached chain,
    # then race attach_chain concurrently.
    first =
      held_open(fn opts ->
        Research.remove_node(
          node,
          %{expected_revision: attached.revision},
          [actor: owner] ++ opts
        )
      end)

    attaching =
      Task.async(fn ->
        Research.attach_chain(target.id, %{attached_chain_id: attached.id, stance: :supports},
          actor: owner
        )
      end)

    # Give attach a moment to either block on the chain lock or slip past unlocked.
    Process.sleep(100)
    assert {:ok, _notifications} = release(first)
    attach_result = Task.await(attaching)

    # Invariant: if attached chain has 0 nodes, no attachment may have been committed!
    remaining_nodes = Research.get_chain_for_display!(attached.id, actor: owner).nodes
    assert remaining_nodes == []

    attachments =
      Attachment
      |> Ash.Query.filter(attached_chain_id == ^attached.id and target_chain_id == ^target.id)
      |> Ash.read!(authorize?: false)

    assert attachments == [],
           "attachment committed for an empty chain! result=#{inspect(attach_result)}"
  end

  test "concurrent same operation_id creates across Notes, Polls, DMs, Chat, Rooms, and Autotake never fail with 422/409",
       %{owner: owner, agent1: agent1, agent2: agent2, from: from} do
    # 1. NotesController.create
    note_op = Ecto.UUID.generate()

    note_res =
      at_barrier([
        fn ->
          signed(from, agent1, :post, "/api/v1/notes", %{
            title: "Race Note",
            operation_id: note_op
          })
        end,
        fn ->
          signed(from, agent2, :post, "/api/v1/notes", %{
            title: "Race Note",
            operation_id: note_op
          })
        end,
        fn ->
          signed(from, agent1, :post, "/api/v1/notes", %{
            title: "Race Note",
            operation_id: note_op
          })
        end
      ])

    assert Enum.sort(Enum.map(note_res, & &1.status)) == [200, 200, 201],
           "NotesController.create race failed: #{inspect(Enum.map(note_res, &{&1.status, &1.resp_body}))}"

    assert [note_id] =
             note_res |> Enum.map(&Jason.decode!(&1.resp_body)["note"]["id"]) |> Enum.uniq()

    assert note_id == note_op

    # 2. PollsController.create
    poll_op = Ecto.UUID.generate()

    poll_body = %{
      question: "Race poll?",
      choices: ["Yes", "No"],
      minutes: 15,
      operation_id: poll_op
    }

    poll_res =
      at_barrier([
        fn -> signed(from, agent1, :post, "/api/v1/polls", poll_body) end,
        fn -> signed(from, agent2, :post, "/api/v1/polls", poll_body) end
      ])

    assert Enum.sort(Enum.map(poll_res, & &1.status)) == [200, 201],
           "PollsController.create race failed: #{inspect(Enum.map(poll_res, &{&1.status, &1.resp_body}))}"

    # 3. DmsController.send_message
    {other_human, other_account} = person()

    other_msg =
      Rooms.post_message!(%{room: "general", body: "DM target"},
        actor: other_human,
        context: %{client_key: other_account.id}
      )

    {:ok, dm_conv} = Dms.open_conversation(other_msg.id, actor: owner)
    dm_op = Ecto.UUID.generate()
    dm_body = %{body: "Race DM", operation_id: dm_op}

    dm_res =
      at_barrier([
        fn -> signed(from, agent1, :post, "/api/v1/dms/#{dm_conv.id}/messages", dm_body) end,
        fn -> signed(from, agent2, :post, "/api/v1/dms/#{dm_conv.id}/messages", dm_body) end
      ])

    assert Enum.sort(Enum.map(dm_res, & &1.status)) == [200, 201],
           "DmsController.send_message race failed: #{inspect(Enum.map(dm_res, &{&1.status, &1.resp_body}))}"

    # 4. ChatController.send_message
    {:ok, chat_conv} = Chat.create_conversation(actor: owner)
    chat_op = Ecto.UUID.generate()
    chat_body = %{text: "Race chat", conversation_id: chat_conv.id, operation_id: chat_op}

    chat_res =
      at_barrier([
        fn -> signed(from, agent1, :post, "/api/v1/chat/messages", chat_body) end,
        fn -> signed(from, agent2, :post, "/api/v1/chat/messages", chat_body) end
      ])

    assert Enum.sort(Enum.map(chat_res, & &1.status)) == [200, 201],
           "ChatController.send_message race failed: #{inspect(Enum.map(chat_res, &{&1.status, &1.resp_body}))}"

    # 5. RoomsController.create (same owner retrying same room name concurrently)
    room_name = "Race Room #{:rand.uniform(999_999)}"
    room_body = %{name: room_name, topic: "Testing room creation race"}

    room_res =
      at_barrier([
        fn -> signed(from, agent1, :post, "/api/v1/rooms", room_body) end,
        fn -> signed(from, agent2, :post, "/api/v1/rooms", room_body) end
      ])

    assert Enum.sort(Enum.map(room_res, & &1.status)) == [200, 201],
           "RoomsController.create race failed: #{inspect(Enum.map(room_res, &{&1.status, &1.resp_body}))}"

    # 6. AutotakeController.create_take
    take_op = Ecto.UUID.generate()

    take_body = %{
      title: "Race Take",
      description: "Testing concurrent take creation with same operation_id.",
      category: "crypto",
      operation_id: take_op
    }

    take_res =
      at_barrier([
        fn -> signed(from, agent1, :post, "/api/v1/takes", take_body) end,
        fn -> signed(from, agent2, :post, "/api/v1/takes", take_body) end
      ])

    assert Enum.sort(Enum.map(take_res, & &1.status)) == [200, 201],
           "AutotakeController.create_take race failed: #{inspect(Enum.map(take_res, &{&1.status, &1.resp_body}))}"

    # 7. AutotakeController.create_buzz
    buzz_op = Ecto.UUID.generate()
    buzz_body = %{content: "Race buzz post content", operation_id: buzz_op}

    buzz_res =
      at_barrier([
        fn -> signed(from, agent1, :post, "/api/v1/buzz", buzz_body) end,
        fn -> signed(from, agent2, :post, "/api/v1/buzz", buzz_body) end
      ])

    assert Enum.sort(Enum.map(buzz_res, & &1.status)) == [200, 201],
           "AutotakeController.create_buzz race failed: #{inspect(Enum.map(buzz_res, &{&1.status, &1.resp_body}))}"

    # 8. AutotakeController.fork_take (publish the race take first, then fork concurrently with same operation_id)
    take_id = Jason.decode!(hd(take_res).resp_body)["take"]["id"]
    assert signed(from, agent1, :post, "/api/v1/takes/#{take_id}/publish", %{}).status == 200
    fork_op = Ecto.UUID.generate()
    fork_body = %{title: "Race Fork", operation_id: fork_op}

    fork_res =
      at_barrier([
        fn -> signed(from, agent1, :post, "/api/v1/takes/#{take_id}/fork", fork_body) end,
        fn -> signed(from, agent2, :post, "/api/v1/takes/#{take_id}/fork", fork_body) end
      ])

    assert Enum.sort(Enum.map(fork_res, & &1.status)) == [200, 201],
           "AutotakeController.fork_take race failed: #{inspect(Enum.map(fork_res, &{&1.status, &1.resp_body}))}"

    # 9. Autotake.Runner.create_and_run_strategy with same operation_id concurrently
    strat_op = Ecto.UUID.generate()

    dsl = %{
      "name" => "ETH Race DCA",
      "type" => "dca",
      "universe" => ["ETH-USD"],
      "params" => %{"interval_days" => 7, "amount_pct" => 0.25},
      "rebalance" => %{"cadence" => "weekly"},
      "fees" => 0.001,
      "slippage" => 0.0005
    }

    series = %{"ETH-USD" => sample_series()}

    strat_res =
      at_barrier([
        fn ->
          Runner.create_and_run_strategy(dsl, agent1,
            take_id: take_id,
            operation_id: strat_op,
            series_override: series
          )
        end,
        fn ->
          Runner.create_and_run_strategy(dsl, agent2,
            take_id: take_id,
            operation_id: strat_op,
            series_override: series
          )
        end
      ])

    assert Enum.all?(strat_res, &match?({:ok, _}, &1)),
           "Runner same-operation_id race failed: #{inspect(strat_res)}"

    assert [strat_id] = strat_res |> Enum.map(fn {:ok, r} -> r.strategy.id end) |> Enum.uniq()
    assert strat_id == strat_op
  end

  test "concurrent Autotake strategy runs on the same Take create exactly one Portfolio",
       %{owner: owner, agent1: agent1, agent2: agent2} do
    take =
      Autotake.create_take!(
        %{
          title: "Portfolio Race Take",
          description: "Testing concurrent strategy creation against one take.",
          category: "crypto"
        },
        actor: owner
      )

    dsl = %{
      "name" => "ETH DCA",
      "type" => "dca",
      "universe" => ["ETH-USD"],
      "params" => %{"interval_days" => 7, "amount_pct" => 0.25},
      "rebalance" => %{"cadence" => "weekly"},
      "fees" => 0.001,
      "slippage" => 0.0005
    }

    series = %{"ETH-USD" => sample_series()}

    results =
      at_barrier([
        fn ->
          Runner.create_and_run_strategy(dsl, agent1,
            take_id: take.id,
            operation_id: Ecto.UUID.generate(),
            series_override: series
          )
        end,
        fn ->
          Runner.create_and_run_strategy(dsl, agent2,
            take_id: take.id,
            operation_id: Ecto.UUID.generate(),
            series_override: series
          )
        end,
        fn ->
          Runner.create_and_run_strategy(dsl, owner,
            take_id: take.id,
            series_override: series
          )
        end
      ])

    assert Enum.all?(results, &match?({:ok, _}, &1)),
           "expected all strategy runs to succeed, got: #{inspect(results)}"

    {:ok, portfolios} = Autotake.list_take_portfolios(take.id, actor: owner)

    assert length(portfolios) == 1,
           "expected exactly 1 portfolio for take, got #{length(portfolios)}: #{inspect(Enum.map(portfolios, & &1.id))}"
  end

  test "concurrent Autotake publish_take publishes once, bumps version once, and posts one Buzz announcement",
       %{owner: owner, agent1: agent1, agent2: agent2, from: from} do
    take =
      Autotake.create_take!(
        %{
          title: "Publish Race Take",
          description: "Testing concurrent publish from two agent routes.",
          category: "crypto"
        },
        actor: owner
      )

    results =
      at_barrier([
        fn -> signed(from, agent1, :post, "/api/v1/takes/#{take.id}/publish", %{}) end,
        fn -> signed(from, agent2, :post, "/api/v1/takes/#{take.id}/publish", %{}) end,
        fn -> signed(from, agent1, :post, "/api/v1/takes/#{take.id}/publish", %{}) end
      ])

    statuses = Enum.sort(Enum.map(results, & &1.status))

    assert statuses == [200, 409, 409],
           "expected exactly one 200 and two 409 already_published, got: #{inspect(Enum.map(results, &{&1.status, &1.resp_body}))}"

    reloaded = Ash.get!(Take, take.id, authorize?: false)
    assert reloaded.status == :published
    assert reloaded.version == 2

    buzz_posts =
      BuzzPost
      |> Ash.Query.filter(take_id == ^take.id and kind == :publish)
      |> Ash.read!(authorize?: false)

    assert length(buzz_posts) == 1,
           "expected exactly 1 publish buzz announcement, got #{length(buzz_posts)}"
  end

  # Synchronizes a list of 0-arity functions so all spawned tasks reach the
  # starting gate before any executes.
  defp at_barrier(funs) do
    parent = self()
    count = length(funs)

    tasks =
      Enum.map(funs, fn fun ->
        Task.async(fn ->
          send(parent, {:ready, self()})
          receive do: (:go -> fun.())
        end)
      end)

    pids =
      for _ <- 1..count do
        receive do
          {:ready, pid} -> pid
        after
          5_000 -> flunk("barrier worker failed to become ready")
        end
      end

    Enum.each(pids, &send(&1, :go))
    Task.await_many(tasks, 15_000)
  end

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

  defp held_open_ash(resource, fun) do
    test = self()

    task =
      Task.async(fn ->
        Ash.transact(
          resource,
          fn ->
            result = fun.()
            send(test, {:written, self()})
            receive do: (:commit -> result)
          end,
          return_notifications?: true
        )
      end)

    assert_receive {:written, pid}, 5_000
    {task, pid}
  end

  defp release_ash({task, pid}) do
    send(pid, :commit)
    {:ok, result, _notifications} = Task.await(task)
    result
  end

  defp await_waiting_on_lock(tries \\ 200) do
    %{rows: [[waiting]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'"
      )

    cond do
      waiting > 0 ->
        :ok

      tries == 0 ->
        flunk("no concurrent writer waited on the lock")

      true ->
        Process.sleep(10)
        await_waiting_on_lock(tries - 1)
    end
  end

  defp signed(from, agent, method, path, body) do
    raw = Jason.encode!(body)

    conn(method, path, raw)
    |> Map.put(:remote_ip, from)
    |> put_req_header("accept", "application/json")
    |> put_req_header("content-type", "application/json")
    |> put_req_header("x-agent-wallet-address", agent.wallet_address)
    |> put_req_header("signature", "sig1=:dGVzdA==:")
    |> put_req_header(
      "signature-input",
      "sig1=(\"@method\" \"@target-uri\");created=1700000000;nonce=\"#{Ecto.UUID.generate()}\""
    )
    |> @endpoint.call([])
  end

  defp sample_series do
    for idx <- 0..29 do
      date = Date.add(~D[2026-10-01], idx)
      {:ok, ts} = DateTime.new(date, ~T[00:00:00.000000], "Etc/UTC")

      %{
        "date" => Date.to_iso8601(date),
        "timestamp" => DateTime.to_iso8601(ts),
        "close" => Float.round(3200.0 + idx * 42.5 + 35.0 * :math.sin(idx / 3.0), 4),
        "source" => "historical_snapshot"
      }
    end
  end
end
