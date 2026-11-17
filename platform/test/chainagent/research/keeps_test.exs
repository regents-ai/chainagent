defmodule Chainagent.Research.KeepsTest do
  # Invariant: a paired agent keeps Lake items for its person's chains, or loose,
  # and places them through the chain's own add, once for each key; only its
  # person steers them, and a removed keep is never kept again by the agent.
  # Each keep is its owner's alone: no other person or their agent reads it.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures

  alias AshStateMachine.Errors.NoMatchingTransition
  alias Chainagent.Actors.System
  alias Chainagent.Research
  alias Chainagent.Research.{AgentRefused, Refused}

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    {person, account} = person()
    agent = paired_agent(account)
    chain = chain!(person)
    item = collect!(~D[2026-11-02])
    %{person: person, agent: agent, chain: chain, item: item}
  end

  describe "keeping and placing" do
    test "an agent keeps an item for its person's chain and places it there", ctx do
      assert {:ok,
              %{outcome: "accepted", id: keep_id, chain_id: chain_id, revision: 0, node_id: nil}} =
               keep(ctx.agent, ctx.item, ctx.chain)

      assert chain_id == ctx.chain.id

      assert {:ok, %{outcome: "accepted", id: ^keep_id, revision: 1, node_id: node_id}} =
               Research.agent_place_keep(
                 %{keep: keep_id, expected_revision: 0, operation_id: Ecto.UUID.generate()},
                 actor: ctx.agent
               )

      node = Research.get_node!(node_id, actor: ctx.person, load: [citations: :source])
      assert {node.chain_id, node.kind, node.title} == {ctx.chain.id, :evidence, ctx.item.title}
      assert node.event_on == ~D[2026-11-02]
      assert [%{source: %{id: source_id}}] = node.citations
      assert source_id == ctx.item.id
      assert node.via_agent_id == ctx.agent.agent_id
      refute node.comment
    end

    test "keep and place is one change: a retry with its key changes nothing more", ctx do
      input = %{
        source: ctx.item.id,
        chain: ctx.chain.id,
        bearing: :supports,
        reason: "Bears on the claim about prices",
        expected_revision: 0,
        operation_id: Ecto.UUID.generate()
      }

      assert {:ok, %{outcome: "accepted", revision: 1, node_id: node_id} = first} =
               Research.agent_keep_and_place(input, actor: ctx.agent)

      assert node_id

      assert Research.agent_keep_and_place(input, actor: ctx.agent) ==
               {:ok, %{first | outcome: "duplicate"}}

      # The same item for the same chain under a new key answers the placed keep.
      assert {:ok, %{outcome: "duplicate", id: same, node_id: ^node_id, revision: 1}} =
               Research.agent_keep_and_place(%{input | operation_id: Ecto.UUID.generate()},
                 actor: ctx.agent
               )

      assert same == first.id
      assert revision(ctx.chain.id) == 1

      # Another input under the same key is refused.
      assert {:error, %Ash.Error.Invalid{errors: [%AgentRefused{code: "idempotency_conflict"}]}} =
               Research.agent_keep_and_place(%{input | reason: "Something else"},
                 actor: ctx.agent
               )
    end

    test "a stale revision keeps and places nothing", ctx do
      point!(ctx.chain.id, ctx.person)

      assert {:error,
              %Ash.Error.Invalid{errors: [%AgentRefused{code: "revision_conflict", revision: 1}]}} =
               Research.agent_keep_and_place(
                 %{
                   source: ctx.item.id,
                   chain: ctx.chain.id,
                   bearing: :supports,
                   reason: "Bears on the claim",
                   expected_revision: 0,
                   operation_id: Ecto.UUID.generate()
                 },
                 actor: ctx.agent
               )

      assert {:ok, %{results: []}} =
               Research.list_my_keeps(%{}, page: [limit: 5], actor: ctx.person)
    end

    test "a loose keep has no chain to be placed on", ctx do
      assert {:ok, %{outcome: "accepted", id: id, chain_id: nil, revision: nil}} =
               keep(ctx.agent, ctx.item, nil)

      assert refused(
               Research.agent_place_keep(
                 %{keep: id, expected_revision: 0, operation_id: Ecto.UUID.generate()},
                 actor: ctx.agent
               )
             ) == "keep_loose"

      # Loose once: keeping it loose again answers the same keep.
      assert {:ok, %{outcome: "duplicate", id: ^id}} = keep(ctx.agent, ctx.item, nil)
    end
  end

  describe "steering" do
    setup ctx do
      {:ok, %{id: id}} =
        Research.agent_keep_and_place(
          %{
            source: ctx.item.id,
            chain: ctx.chain.id,
            bearing: :supports,
            reason: "Bears on the claim",
            expected_revision: 0,
            operation_id: Ecto.UUID.generate()
          },
          actor: ctx.agent
        )

      %{keep: Research.get_keep!(id, actor: ctx.person)}
    end

    test "approve and its undo", ctx do
      {:ok, keep} = Research.review_keep(ctx.keep, :approved, actor: ctx.person)
      assert keep.state == :approved
      {:ok, keep} = Research.review_keep(keep, :kept, actor: ctx.person)
      assert {keep.state, keep.node_id} == {:kept, ctx.keep.node_id}
    end

    test "moving a placed keep takes its node off the old chain; it waits for the new one", ctx do
      other = chain!(ctx.person, %{title: "Shipping", claim: "Shipping slowed."})
      {:ok, moved} = Research.move_keep(ctx.keep, other.id, :neither, actor: ctx.person)

      assert {moved.chain_id, moved.node_id, moved.state} == {other.id, nil, :kept}
      assert Research.get_node(ctx.keep.node_id, actor: ctx.person) == {:ok, nil}
      assert revision(ctx.chain.id) == 2

      # Undo: back to the old chain, placed again.
      {:ok, back} = Research.move_keep(moved, ctx.chain.id, :supports, actor: ctx.person)
      {:ok, back} = Research.place_keep(back, %{expected_revision: 2}, actor: ctx.person)
      assert back.chain_id == ctx.chain.id
      assert {:ok, %{chain_id: chain_id}} = Research.get_node(back.node_id, actor: ctx.person)
      assert chain_id == ctx.chain.id

      # Loose.
      {:ok, loose} = Research.move_keep(back, nil, nil, actor: ctx.person)
      assert {loose.chain_id, loose.node_id} == {nil, nil}
    end

    test "removing a placed keep takes its node off; undo puts both back", ctx do
      {:ok, removed} = Research.remove_keep(ctx.keep, actor: ctx.person)
      assert {removed.state, removed.node_id} == {:removed, nil}
      assert Research.get_node(ctx.keep.node_id, actor: ctx.person) == {:ok, nil}

      {:ok, restored} = Research.review_keep(removed, :kept, actor: ctx.person)

      {:ok, restored} =
        Research.place_keep(restored, %{expected_revision: revision(ctx.chain.id)},
          actor: ctx.person
        )

      assert restored.state == :kept
      assert restored.node_id
    end

    test "the agent never keeps a removed item for that chain again", ctx do
      {:ok, _removed} = Research.remove_keep(ctx.keep, actor: ctx.person)

      assert refused(keep(ctx.agent, ctx.item, ctx.chain)) == "keep_removed"

      assert refused(
               Research.agent_keep_and_place(
                 %{
                   source: ctx.item.id,
                   chain: ctx.chain.id,
                   bearing: :supports,
                   reason: "Bears on the claim",
                   expected_revision: revision(ctx.chain.id),
                   operation_id: Ecto.UUID.generate()
                 },
                 actor: ctx.agent
               )
             ) == "keep_removed"

      assert refused(
               Research.agent_place_keep(
                 %{
                   keep: ctx.keep.id,
                   expected_revision: revision(ctx.chain.id),
                   operation_id: Ecto.UUID.generate()
                 },
                 actor: ctx.agent
               )
             ) == "keep_removed"

      # For another chain it is a new keep.
      other = chain!(ctx.person, %{title: "Shipping", claim: "Shipping slowed."})
      assert {:ok, %{outcome: "accepted"}} = keep(ctx.agent, ctx.item, other)
    end

    test "a removed keep is not removed again or moved; Approve takes it back", ctx do
      {:ok, removed} = Research.remove_keep(ctx.keep, actor: ctx.person)

      assert {:error, %Ash.Error.Invalid{errors: [%NoMatchingTransition{old_state: :removed}]}} =
               Research.remove_keep(removed, actor: ctx.person)

      other = chain!(ctx.person, %{title: "Shipping", claim: "Shipping slowed."})

      assert {:error, %Ash.Error.Invalid{errors: [%Refused{code: :keep_removed}]}} =
               Research.move_keep(removed, other.id, :neither, actor: ctx.person)

      {:ok, approved} = Research.review_keep(removed, :approved, actor: ctx.person)

      assert {approved.state, approved.chain_id, approved.node_id} ==
               {:approved, ctx.chain.id, nil}
    end

    test "a person removing the placed node in the editor removes its keep", ctx do
      node = Research.get_node!(ctx.keep.node_id, actor: ctx.person)

      :ok =
        Research.remove_node!(node, %{expected_revision: revision(ctx.chain.id)},
          actor: ctx.person
        )

      keep = Research.get_keep!(ctx.keep.id, actor: ctx.person, load: [:placement])
      assert {keep.state, keep.node_id, keep.placement} == {:removed, nil, :removed}

      # The agent never places it again on its own.
      assert refused(
               Research.agent_place_keep(
                 %{
                   keep: keep.id,
                   expected_revision: revision(ctx.chain.id),
                   operation_id: Ecto.UUID.generate()
                 },
                 actor: ctx.agent
               )
             ) == "keep_removed"
    end

    test "the agent removing the node it placed leaves its keep waiting", ctx do
      assert {:ok, %{outcome: "accepted"}} =
               Research.agent_remove_node(
                 %{
                   chain: ctx.chain.id,
                   node: ctx.keep.node_id,
                   expected_revision: revision(ctx.chain.id),
                   operation_id: Ecto.UUID.generate()
                 },
                 actor: ctx.agent
               )

      keep = Research.get_keep!(ctx.keep.id, actor: ctx.person, load: [:placement])
      assert {keep.state, keep.node_id, keep.placement} == {:kept, nil, :waiting}

      assert {:ok, %{node_id: node_id}} =
               Research.agent_place_keep(
                 %{
                   keep: keep.id,
                   expected_revision: revision(ctx.chain.id),
                   operation_id: Ecto.UUID.generate()
                 },
                 actor: ctx.agent
               )

      assert node_id
    end

    test "only the person steers: their agent cannot", ctx do
      assert {:error, %Ash.Error.Forbidden{}} = Research.remove_keep(ctx.keep, actor: ctx.agent)

      assert {:error, %Ash.Error.Forbidden{}} =
               Research.review_keep(ctx.keep, :approved, actor: ctx.agent)
    end

    test "a keep moves only to its owner's own chain", ctx do
      {stranger, _account} = person()
      theirs = chain!(stranger)

      assert {:error, %Ash.Error.Invalid{}} =
               Research.move_keep(ctx.keep, theirs.id, :neither, actor: ctx.person)
    end
  end

  describe "bearing" do
    test "a keep for a chain has one, a loose keep none, and the database holds it", ctx do
      assert {:ok, %{outcome: "accepted", id: id, bearing: :contradicts}} =
               keep(ctx.agent, ctx.item, ctx.chain)

      assert {:ok, %{bearing: nil}} = keep(ctx.agent, ctx.item, nil)

      assert refused(
               Research.agent_keep(
                 %{
                   source: ctx.item.id,
                   chain: ctx.chain.id,
                   reason: "Bears on the claim",
                   operation_id: Ecto.UUID.generate()
                 },
                 actor: ctx.agent
               )
             ) == "invalid_change"

      assert refused(
               Research.agent_keep(
                 %{
                   source: collect!(~D[2026-11-03]).id,
                   bearing: :supports,
                   reason: "Bears on the claim",
                   operation_id: Ecto.UUID.generate()
                 },
                 actor: ctx.agent
               )
             ) == "invalid_change"

      assert {:error, %Postgrex.Error{postgres: %{constraint: "research_keeps_bearing_for_chain"}}} =
               Chainagent.Repo.query(
                 "UPDATE chainagent_app.research_keeps SET bearing = NULL WHERE id = $1",
                 [Ecto.UUID.dump!(id)]
               )
    end

    test "the person's bearing stands: the agent keeping it again answers it", ctx do
      {:ok, %{id: id}} = keep(ctx.agent, ctx.item, ctx.chain)
      keep = Research.get_keep!(id, actor: ctx.person)

      {:ok, steered} = Research.set_keep_bearing(keep, :supports, actor: ctx.person)
      assert steered.bearing == :supports

      assert {:ok, %{outcome: "duplicate", id: ^id, bearing: :supports}} =
               keep(ctx.agent, ctx.item, ctx.chain)

      assert {:ok, %{keeps: [%{id: ^id, bearing: :supports}]}} =
               Research.my_keeps(%{}, actor: ctx.agent)

      # Only the person sets it, on a keep for a chain that is not removed.
      assert {:error, %Ash.Error.Forbidden{}} =
               Research.set_keep_bearing(steered, :neither, actor: ctx.agent)

      {:ok, removed} = Research.remove_keep(steered, actor: ctx.person)

      assert {:error, %Ash.Error.Invalid{errors: [%Refused{code: :keep_removed}]}} =
               Research.set_keep_bearing(removed, :neither, actor: ctx.person)

      {:ok, %{id: loose_id}} = keep(ctx.agent, collect!(~D[2026-11-03]), nil)
      loose = Research.get_keep!(loose_id, actor: ctx.person)

      assert {:error, %Ash.Error.Invalid{}} =
               Research.set_keep_bearing(loose, :supports, actor: ctx.person)
    end
  end

  describe "another person" do
    test "their agent reads, places and keeps nothing of this person's", ctx do
      {:ok, %{id: id}} = keep(ctx.agent, ctx.item, ctx.chain)

      {stranger, account} = person()
      theirs = paired_agent(account)

      assert Research.get_keep(id, actor: theirs) == {:ok, nil}
      assert Research.get_keep(id, actor: stranger) == {:ok, nil}
      assert {:error, %Ash.Error.Forbidden{}} = Research.get_keep(id)

      assert {:ok, %{keeps: []}} = Research.my_keeps(%{}, actor: theirs)

      assert refused(
               Research.agent_place_keep(
                 %{keep: id, expected_revision: 0, operation_id: Ecto.UUID.generate()},
                 actor: theirs
               )
             ) == "keep_not_found"

      assert refused(keep(theirs, ctx.item, ctx.chain)) == "chain_not_found"

      published = chain!(ctx.person, %{title: "Public", claim: "Public claim."})
      {:ok, _} = publish(published.id, ctx.person)
      assert refused(keep(theirs, ctx.item, published)) == "not_chain_owner"

      # Their own keep of the same item is theirs alone.
      assert {:ok, %{outcome: "accepted"}} = keep(theirs, ctx.item, nil)
      assert {:ok, %{keeps: [mine]}} = Research.my_keeps(%{}, actor: ctx.agent)
      assert mine.id == id
    end

    test "an unpaired agent keeps nothing", ctx do
      wallet = "0x" <> Base.encode16(:crypto.strong_rand_bytes(20), case: :lower)
      record = Chainagent.Agents.sign_in_agent!(wallet, actor: %System{})
      unpaired = Chainagent.Actors.Agent.for_agent(record)
      assert refused(keep(unpaired, ctx.item, ctx.chain)) == "agent_not_paired"
      assert refused(Research.my_keeps(%{}, actor: unpaired)) == "agent_not_paired"
    end
  end

  defp keep(agent, item, chain) do
    Research.agent_keep(
      %{
        source: item.id,
        chain: chain && chain.id,
        bearing: chain && :contradicts,
        reason: "Bears on the claim",
        operation_id: Ecto.UUID.generate()
      }
      |> Map.reject(fn {_key, value} -> is_nil(value) end),
      actor: agent
    )
  end

  defp refused({:error, %Ash.Error.Invalid{errors: [%AgentRefused{code: code}]}}), do: code
  defp refused(other), do: other

  defp collect!(published_on) do
    Research.collect_source!(
      %{
        url: "https://harbour.example.com/" <> Ecto.UUID.generate(),
        title: "Port strike ends",
        publisher: "Harbour Post",
        summary: "The strike ended at noon.",
        published_at: DateTime.new!(published_on, ~T[09:00:00])
      },
      actor: %System{}
    )
  end
end
