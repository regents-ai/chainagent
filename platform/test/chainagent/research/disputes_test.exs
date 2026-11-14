defmodule Chainagent.Research.DisputesTest do
  # Invariant: a dispute never changes the chain by itself; accepting one writes
  # exactly one revision, adding its source as evidence credited to the person
  # who sent it with a contradicts link to the disputed node (or the disputed
  # link's end), and closes it in the same transaction; a refused accept leaves
  # both as they were. Each is settled once, whatever the order of answers.
  # Disputes are read with the chain, and only a public chain takes them.
  use ExUnit.Case, async: false
  use ExUnitProperties

  import Chainagent.ResearchFixtures

  alias Chainagent.Research
  alias Chainagent.Research.{Refused, Settled}

  setup do
    sandbox = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(sandbox) end)

    {owner, owner_account} = person()
    {stranger, stranger_account} = person()
    chain = chain!(owner)
    cause = evidence!(chain.id, owner, %{title: "The strike began", event_on: ~D[2026-03-01]})
    effect = evidence!(chain.id, owner, %{title: "Prices rose", event_on: ~D[2026-03-09]})
    link = link!(chain.id, owner, cause, effect, :led_to)
    {:ok, _chain} = publish(chain.id, owner)

    %{
      owner: owner,
      owner_account: owner_account,
      stranger: stranger,
      stranger_account: stranger_account,
      chain: chain,
      cause: cause,
      effect: effect,
      link: link
    }
  end

  defp dispute(chain, actor, target, attrs \\ %{}) do
    Research.dispute(
      chain.id,
      %{reason: "The strike began a week later.", title: "Harbour log"}
      |> Map.merge(%{url: source().url})
      |> Map.merge(target)
      |> Map.merge(attrs),
      actor: actor
    )
  end

  defp dispute!(chain, actor, target, attrs \\ %{}) do
    {:ok, dispute} = dispute(chain, actor, target, attrs)
    dispute
  end

  defp accept(dispute, actor, attrs \\ %{}) do
    Research.accept_dispute(
      dispute,
      Map.put(attrs, :expected_revision, revision(dispute.chain_id)),
      actor: actor
    )
  end

  defp revisions(chain, owner),
    do: length(Research.list_revisions!(chain.id, page: [limit: 50], actor: owner).results)

  defp refused?(error, code),
    do: Enum.any?(Ash.Error.to_error_class(error).errors, &match?(%Refused{code: ^code}, &1))

  defp settled?(error),
    do: Enum.any?(Ash.Error.to_error_class(error).errors, &match?(%Settled{}, &1))

  defp counts(chain, actor) do
    chain = Research.get_chain_for_display!(chain.id, actor: actor, load: [:open_dispute_count])

    {chain.open_dispute_count, Map.new(chain.nodes, &{&1.id, &1.open_dispute_count}),
     Map.new(chain.links, &{&1.id, &1.open_dispute_count})}
  end

  describe "disputing" do
    test "a dispute leaves the chain as it was, is open and keeps its source",
         %{chain: chain, stranger: stranger, stranger_account: account, cause: cause} do
      at = revision(chain.id)
      dispute = dispute!(chain, stranger, %{node_id: cause.id}, %{title: "Harbour log"})
      loaded = Ash.load!(dispute, [:source, :disputer], actor: stranger)

      assert dispute.state == :open
      assert dispute.chain_revision == at
      assert dispute.disputed_by_id == account.id
      assert loaded.source.title == "Harbour log"
      assert revision(chain.id) == at
    end

    test "it names one node or one link of the chain",
         %{chain: chain, stranger: stranger, owner: owner, cause: cause, link: link} do
      other = evidence!(chain!(owner).id, owner)

      assert {:error, _neither} = dispute(chain, stranger, %{})
      assert {:error, _both} = dispute(chain, stranger, %{node_id: cause.id, link_id: link.id})
      assert {:error, error} = dispute(chain, stranger, %{node_id: other.id})
      assert refused?(error, :not_in_chain)
      assert {:ok, _} = dispute(chain, stranger, %{link_id: link.id})
    end

    test "a source and a line are required", %{chain: chain, stranger: stranger, cause: cause} do
      assert {:error, _} = dispute(chain, stranger, %{node_id: cause.id}, %{url: nil})
      assert {:error, _} = dispute(chain, stranger, %{node_id: cause.id}, %{title: nil})
      assert {:error, _} = dispute(chain, stranger, %{node_id: cause.id}, %{reason: nil})
    end

    test "counts show on the chain, the node and the link, for anyone reading it",
         %{chain: chain, stranger: stranger, cause: cause, link: link, owner: owner} do
      dispute!(chain, stranger, %{node_id: cause.id})
      dispute!(chain, stranger, %{node_id: cause.id})
      dispute!(chain, stranger, %{link_id: link.id})

      for actor <- [owner, stranger, nil] do
        {total, nodes, links} = counts(chain, actor)
        assert total == 3
        assert nodes[cause.id] == 2
        assert links[link.id] == 1
      end
    end
  end

  describe "accepting" do
    test "a disputed node: one revision, its source as evidence credited to its sender, contradicting it",
         %{chain: chain, stranger: stranger, stranger_account: account, owner: owner, cause: cause} do
      dispute = dispute!(chain, stranger, %{node_id: cause.id}, %{title: "Harbour log"})
      at = revision(chain.id)
      before = revisions(chain, owner)

      assert {:ok, accepted} = accept(dispute, owner, %{event_on: ~D[2026-03-08]})
      assert accepted.state == :accepted
      assert revision(chain.id) == at + 1
      assert revisions(chain, owner) == before + 1

      node =
        Research.get_node!(accepted.__metadata__.made.id,
          actor: owner,
          load: [:links_from, citations: :source]
        )

      assert node.kind == :evidence
      assert node.title == "Harbour log"
      assert node.event_on == ~D[2026-03-08]
      assert node.contributed_by_id == account.id
      assert [%{source_id: source_id}] = node.citations
      assert source_id == dispute.source_id
      assert [%{to_node_id: to, relation: :contradicts}] = node.links_from
      assert to == cause.id
    end

    test "a disputed link: the new evidence contradicts the link's end",
         %{chain: chain, stranger: stranger, owner: owner, link: link, effect: effect} do
      dispute = dispute!(chain, stranger, %{link_id: link.id})
      at = revision(chain.id)

      assert {:ok, accepted} = accept(dispute, owner, %{title: "Prices held steady"})
      assert revision(chain.id) == at + 1

      node = Research.get_node!(accepted.__metadata__.made.id, actor: owner, load: [:links_from])
      assert node.title == "Prices held steady"
      assert [%{to_node_id: to, relation: :contradicts}] = node.links_from
      assert to == effect.id
    end

    test "a refused accept writes nothing and leaves it open",
         %{chain: chain, stranger: stranger, owner: owner, cause: cause} do
      dispute = dispute!(chain, stranger, %{node_id: cause.id})
      at = revision(chain.id)
      before = revisions(chain, owner)

      assert {:error, _stale} =
               Research.accept_dispute(dispute, %{expected_revision: at - 1}, actor: owner)

      assert {:error, _bad_title} = accept(dispute, owner, %{title: "Bad\u0000title"})

      assert revision(chain.id) == at
      assert revisions(chain, owner) == before
      assert Research.get_dispute!(dispute.id, actor: owner).state == :open
    end

    test "accepting twice applies once", %{chain: chain, stranger: stranger, owner: owner, cause: cause} do
      dispute = dispute!(chain, stranger, %{node_id: cause.id})
      assert {:ok, _} = accept(dispute, owner)
      at = revision(chain.id)

      assert {:error, error} = accept(dispute, owner)
      assert settled?(error)
      assert revision(chain.id) == at
    end
  end

  describe "replying and withdrawing" do
    test "the owner replies with a line and an evidence node; it is answered",
         %{chain: chain, stranger: stranger, owner: owner, cause: cause, effect: effect, link: link} do
      dispute = dispute!(chain, stranger, %{link_id: link.id})
      at = revision(chain.id)

      assert {:ok, %{state: :answered, answer: "The log is for another port.", answer_node_id: id}} =
               Research.reply_to_dispute(
                 dispute,
                 %{answer: "The log is for another port.", answer_node_id: effect.id},
                 actor: owner
               )

      assert id == effect.id
      assert revision(chain.id) == at
      _ = cause
    end

    test "a reply names an evidence node of this chain, and needs its line",
         %{chain: chain, stranger: stranger, owner: owner, cause: cause} do
      point = point!(chain.id, owner)
      elsewhere = evidence!(chain!(owner).id, owner)
      dispute = dispute!(chain, stranger, %{node_id: cause.id})

      assert {:error, error} =
               Research.reply_to_dispute(dispute, %{answer: "See this.", answer_node_id: point.id},
                 actor: owner
               )

      assert refused?(error, :not_evidence)

      assert {:error, error} =
               Research.reply_to_dispute(
                 dispute,
                 %{answer: "See this.", answer_node_id: elsewhere.id},
                 actor: owner
               )

      assert refused?(error, :not_in_chain)
      assert {:error, _} = Research.reply_to_dispute(dispute, %{answer: nil}, actor: owner)
      assert Research.get_dispute!(dispute.id, actor: owner).state == :open
    end

    test "the sender withdraws their own while it is open",
         %{chain: chain, stranger: stranger, owner: owner, cause: cause} do
      withdrawn = dispute!(chain, stranger, %{node_id: cause.id})
      answered = dispute!(chain, stranger, %{node_id: cause.id})

      assert {:error, %Ash.Error.Forbidden{}} = Research.withdraw_dispute(withdrawn, %{}, actor: owner)
      assert {:ok, %{state: :withdrawn}} = Research.withdraw_dispute(withdrawn, %{}, actor: stranger)

      {:ok, _} = Research.reply_to_dispute(answered, %{answer: "No."}, actor: owner)
      assert {:error, error} = Research.withdraw_dispute(answered, %{}, actor: stranger)
      assert settled?(error)

      ids = Enum.map(Research.list_chain_disputes!(chain.id, actor: nil), & &1.id)
      assert ids == [answered.id]
    end

    test "a dispute whose node was removed says so, is no longer open and stays readable",
         %{chain: chain, stranger: stranger, owner: owner} do
      doomed = evidence!(chain.id, owner, %{title: "Doomed"})
      dispute = dispute!(chain, stranger, %{node_id: doomed.id})
      Research.remove_node!(doomed, %{expected_revision: revision(chain.id)}, actor: owner)

      read = Research.get_dispute!(dispute.id, actor: nil, load: [:target_removed])
      assert read.target_removed
      assert {total, _nodes, _links} = counts(chain, owner)
      assert total == 0
      assert Research.list_open_disputes!(chain.id, page: [limit: 50], actor: owner).results == []

      for answer <- [
            fn -> accept(dispute, owner) end,
            fn -> Research.reply_to_dispute(dispute, %{answer: "Gone."}, actor: owner) end,
            fn -> Research.withdraw_dispute(dispute, %{}, actor: stranger) end
          ] do
        assert {:error, error} = answer.()
        assert refused?(error, :target_removed)
      end

      assert Research.get_dispute!(dispute.id, actor: stranger).state == :open
    end
  end

  describe "reading" do
    test "unpublishing hides a chain's disputes, its sender's own included",
         %{chain: chain, stranger: stranger, owner: owner, cause: cause} do
      dispute!(chain, stranger, %{node_id: cause.id})
      current = Research.get_chain!(chain.id, actor: owner)
      Research.unpublish_chain!(current, %{expected_revision: current.revision}, actor: owner)

      assert Research.list_chain_disputes!(chain.id, actor: stranger) == []
      assert Research.list_chain_disputes!(chain.id, actor: nil) == []
      assert Research.list_my_disputes!(page: [limit: 50], actor: stranger).results == []
      assert [_] = Research.list_chain_disputes!(chain.id, actor: owner)
      assert {1, _nodes, _links} = counts(chain, owner)
    end

    test "a chain's disputes, one node's or one link's, and my own",
         %{chain: chain, stranger: stranger, owner: owner, cause: cause, link: link} do
      {other, _} = person()
      on_node = dispute!(chain, stranger, %{node_id: cause.id})
      on_link = dispute!(chain, other, %{link_id: link.id})

      ids = &Enum.map(&1, fn dispute -> dispute.id end)
      assert ids.(Research.list_chain_disputes!(chain.id, actor: nil)) == [on_node.id, on_link.id]
      assert ids.(Research.list_chain_disputes!(chain.id, %{node_id: cause.id}, actor: nil)) == [on_node.id]
      assert ids.(Research.list_chain_disputes!(chain.id, %{link_id: link.id}, actor: nil)) == [on_link.id]
      assert ids.(Research.list_my_disputes!(page: [limit: 50], actor: stranger).results) == [on_node.id]
      _ = owner
    end

    test "the owner's inbox lists the chains with an open dispute",
         %{chain: chain, stranger: stranger, owner: owner, cause: cause} do
      quiet = chain!(owner)
      dispute = dispute!(chain, stranger, %{node_id: cause.id})

      inbox = fn -> Enum.map(Research.list_inbox_chains!(page: [limit: 50], actor: owner).results, & &1.id) end
      assert chain.id in inbox.()
      refute quiet.id in inbox.()

      {:ok, _} = Research.reply_to_dispute(dispute, %{answer: "No."}, actor: owner)
      refute chain.id in inbox.()
    end
  end

  describe "limits" do
    test "a person sends at most 10 a day to one chain", %{chain: chain, stranger: stranger, cause: cause} do
      for _ <- 1..10, do: dispute!(chain, stranger, %{node_id: cause.id})

      assert {:error, error} = dispute(chain, stranger, %{node_id: cause.id})

      assert Enum.any?(
               Ash.Error.to_error_class(error).errors,
               &match?(%Ash.Error.Changes.InvalidAttribute{field: :reason}, &1)
             )
    end
  end

  describe "who may" do
    setup %{owner: owner, owner_account: owner_account, stranger: stranger, stranger_account: stranger_account} do
      private = chain!(owner)
      node = evidence!(private.id, owner)

      %{
        private: private,
        private_node: node,
        actors: [
          owner: owner,
          owner_agent: paired_agent(owner_account),
          stranger: stranger,
          stranger_agent: paired_agent(stranger_account),
          signed_out: nil
        ]
      }
    end

    test "dispute: anyone signed in or paired, on a public chain only",
         %{chain: chain, cause: cause, private: private, private_node: node, actors: actors} do
      signed_in = [:owner, :owner_agent, :stranger, :stranger_agent]

      for {label, on, target, may} <- [
            {:public, chain, cause, signed_in},
            {:private, private, node, []}
          ],
          {who, actor} <- actors do
        sent = dispute(on, actor, %{node_id: target.id})
        assert match?({:ok, _}, sent) == who in may, "#{who} disputing the #{label} chain: #{inspect(sent)}"
      end
    end

    test "read: everyone on a public chain, the owner's side on a private one",
         %{chain: chain, cause: cause, private: private, actors: actors, owner: owner} do
      {sender, _} = person()
      dispute!(chain, sender, %{node_id: cause.id})
      # A dispute written while the chain was public stays with it once private.
      {:ok, public_again} = publish(private.id, owner)
      [node] = Research.get_chain_for_display!(private.id, actor: owner).nodes
      dispute!(public_again, sender, %{node_id: node.id})
      current = Research.get_chain!(private.id, actor: owner)
      Research.unpublish_chain!(current, %{expected_revision: current.revision}, actor: owner)

      read = fn on, actor ->
        length(Research.list_chain_disputes!(on.id, actor: actor))
      end

      for {who, actor} <- actors do
        assert read.(chain, actor) == 1, "#{who} reading the public chain"
        assert read.(private, actor) == if(who in [:owner, :owner_agent], do: 1, else: 0),
               "#{who} reading the private chain"
      end
    end

    test "accept and reply: only the owner's side; withdraw: only the sender's side",
         %{chain: chain, cause: cause, actors: actors} do
      {other, _account} = person()

      for {who, actor} <- actors do
        to_accept = dispute!(chain, other, %{node_id: cause.id})
        accepted = accept(to_accept, actor)
        assert match?({:ok, _}, accepted) == who in [:owner, :owner_agent], "#{who} accepting"

        to_reply = dispute!(chain, other, %{node_id: cause.id})
        replied = Research.reply_to_dispute(to_reply, %{answer: "No."}, actor: actor)
        assert match?({:ok, _}, replied) == who in [:owner, :owner_agent], "#{who} replying"

        to_withdraw = dispute!(chain, actors[:stranger], %{node_id: cause.id})
        withdrawn = Research.withdraw_dispute(to_withdraw, %{}, actor: actor)
        assert match?({:ok, _}, withdrawn) == who in [:stranger, :stranger_agent], "#{who} withdrawing"
      end
    end
  end

  describe "settling in any order" do
    property "each dispute ends in exactly one final state, and the chain moves once for each accepted",
             %{owner: owner} do
      check all(
              answers <-
                list_of({member_of([:accept, :reply, :withdraw]), integer(0..3)},
                  min_length: 1,
                  max_length: 10
                ),
              max_runs: 20
            ) do
        chain = chain!(owner)
        target = evidence!(chain.id, owner)
        {:ok, _public} = publish(chain.id, owner)
        {sender, _account} = person()
        sent = for n <- 0..3, do: dispute!(chain, sender, %{node_id: target.id}, %{title: "Log #{n}"})
        at = revision(chain.id)
        before = revisions(chain, owner)

        for {answer, i} <- answers, do: settle(answer, Enum.at(sent, i), owner, sender)

        first = answers |> Enum.uniq_by(&elem(&1, 1)) |> Map.new(fn {answer, i} -> {i, answer} end)
        states = %{accept: :accepted, reply: :answered, withdraw: :withdrawn}

        for {dispute, i} <- Enum.with_index(sent) do
          assert Research.get_dispute!(dispute.id, actor: owner).state ==
                   Map.get(states, first[i], :open)
        end

        accepted = Enum.count(first, &match?({_i, :accept}, &1))
        assert revision(chain.id) == at + accepted
        assert revisions(chain, owner) == before + accepted
      end
    end
  end

  # Settles `dispute` as it was sent: a later answer finds it settled.
  defp settle(:accept, dispute, owner, _sender), do: accept(dispute, owner)

  defp settle(:reply, dispute, owner, _sender),
    do: Research.reply_to_dispute(dispute, %{answer: "No."}, actor: owner)

  defp settle(:withdraw, dispute, _owner, sender), do: Research.withdraw_dispute(dispute, %{}, actor: sender)
end
