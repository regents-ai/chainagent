defmodule Chainagent.Research.AttachmentsTest do
  # Invariant: an attachment is seen, by everyone and in every read and count,
  # exactly while both its chains are public; only the attached chain's owner
  # and their agents attach, change or detach it; attaching changes nothing on
  # either chain.
  use ExUnit.Case, async: false
  use ExUnitProperties

  import Chainagent.ResearchFixtures

  alias Chainagent.Research
  alias Chainagent.Research.Refused

  setup do
    sandbox = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(sandbox) end)

    {owner, owner_account} = person()
    {attacher, attacher_account} = person()
    target = public_chain!(owner, "Grain prices rose.")
    mine = public_chain!(attacher, "The drought cut the harvest.")

    %{
      owner: owner,
      owner_account: owner_account,
      attacher: attacher,
      attacher_account: attacher_account,
      target: target,
      mine: mine
    }
  end

  defp public_chain!(actor, claim) do
    chain = chain!(actor, %{title: claim, claim: claim})
    evidence!(chain.id, actor)
    {:ok, chain} = publish(chain.id, actor)
    chain
  end

  defp attach(attached, target, actor, stance \\ :none),
    do:
      Research.attach_chain(target.id, %{attached_chain_id: attached.id, stance: stance},
        actor: actor
      )

  defp unpublish!(chain, actor) do
    chain = Research.get_chain!(chain.id, actor: actor)
    Research.unpublish_chain!(chain, %{expected_revision: chain.revision}, actor: actor)
  end

  # Everything every reader sees of the chain's attachments, read signed out.
  defp seen(chain) do
    on = Research.list_chain_attachments!(chain.id, page: [limit: 50]).results
    from = Research.list_attached_to!(chain.id, page: [limit: 50]).results

    counts =
      Research.get_chain!(chain.id, load: [:supporting_count, :disputing_count, :other_count])

    %{
      on: Enum.map(on, &{&1.attached_chain_id, &1.stance}),
      from: Enum.map(from, &{&1.target_chain_id, &1.stance}),
      counts: counts && {counts.supporting_count, counts.disputing_count, counts.other_count}
    }
  end

  defp refusal({:error, %Ash.Error.Invalid{errors: errors}}),
    do: Enum.find_value(errors, &(is_struct(&1, Refused) && {&1.code, &1.ids}))

  defp limited?({:error, %Ash.Error.Invalid{errors: errors}}),
    do: Enum.any?(errors, &match?(%{vars: [retry_after: seconds]} when seconds > 0, &1))

  defp limited?(_result), do: false

  describe "attaching" do
    test "puts the chain beside the target with a stance, and changes neither",
         %{attacher: attacher, owner: owner, target: target, mine: mine, attacher_account: account} do
      shown = fn chain ->
        chain = Research.get_chain_for_display!(chain.id, actor: owner)
        {chain.revision, Enum.map(chain.nodes, & &1.id), Enum.map(chain.links, & &1.id)}
      end

      history = fn chain -> length(Research.list_revisions!(chain.id, page: [limit: 50]).results) end
      before = {shown.(target), shown.(mine), history.(target), history.(mine)}

      assert {:ok, attachment} = attach(mine, target, attacher, :disputes)
      assert attachment.stance == :disputes
      assert attachment.attached_by_id == account.id
      assert attachment.via_agent_id == nil

      assert {shown.(target), shown.(mine), history.(target), history.(mine)} == before
      assert seen(target).on == [{mine.id, :disputes}]
      assert seen(target).counts == {0, 1, 0}
      assert seen(mine).from == [{target.id, :disputes}]
    end

    test "again answers the attachment already there, its stance unchanged",
         %{attacher: attacher, target: target, mine: mine} do
      {:ok, first} = attach(mine, target, attacher, :supports)
      assert {:ok, again} = attach(mine, target, attacher, :disputes)

      assert again.id == first.id
      assert again.stance == :supports
      assert again.__metadata__[:research_existing]
      assert seen(target).on == [{mine.id, :supports}]
    end

    test "an agent attaches for its person, and is recorded",
         %{attacher_account: account, target: target, mine: mine} do
      agent = paired_agent(account)

      assert {:ok, attachment} = attach(mine, target, agent)
      assert attachment.attached_by_id == account.id
      assert attachment.via_agent_id == agent.agent_id
    end

    test "needs both chains public", %{attacher: attacher, owner: owner, target: target, mine: mine} do
      private = chain!(attacher)
      evidence!(private.id, attacher)
      assert refusal(attach(private, target, attacher)) == {:not_public, [private.id]}

      unpublish!(target, owner)
      assert refusal(attach(mine, target, attacher)) == {:not_public, [target.id]}

      own_private = chain!(attacher)
      assert refusal(attach(mine, own_private, attacher)) == {:not_public, [own_private.id]}
    end

    test "needs a node on the attached chain, and another chain",
         %{attacher: attacher, target: target, mine: mine} do
      empty = chain!(attacher)
      {:ok, empty} = publish(empty.id, attacher)

      assert refusal(attach(empty, target, attacher)) == {:empty_chain, [empty.id]}
      assert refusal(attach(mine, mine, attacher)) == {:same_chain, [mine.id]}
    end

    test "is held to 20 a day on one chain", %{attacher: attacher, target: target, mine: mine} do
      for _ <- 1..20, do: assert({:ok, _} = attach(mine, target, attacher))
      assert limited?(attach(mine, target, attacher))
    end

    test "is held to 50 a day on all of them", %{attacher: attacher, owner: owner, mine: mine} do
      [first, second, third, fourth] = for n <- 1..4, do: public_chain!(owner, "Claim #{n}.")

      for {target, times} <- [{first, 20}, {second, 20}, {third, 10}], _ <- 1..times,
          do: assert({:ok, _} = attach(mine, target, attacher))

      assert limited?(attach(mine, fourth, attacher))
      assert seen(fourth).on == []
    end
  end

  describe "who may" do
    test "only the attached chain's owner and their agents attach, change and detach it",
         %{
           attacher: attacher,
           attacher_account: attacher_account,
           owner: owner,
           owner_account: owner_account,
           target: target,
           mine: mine
         } do
      {stranger, stranger_account} = person()

      actors = [
        attacher: attacher,
        attacher_agent: paired_agent(attacher_account),
        target_owner: owner,
        target_owner_agent: paired_agent(owner_account),
        stranger: stranger,
        stranger_agent: paired_agent(stranger_account),
        signed_out: nil
      ]

      allowed = [:attacher, :attacher_agent]

      for {who, actor} <- actors do
        attached = attach(mine, target, actor)
        assert match?({:ok, _}, attached) == who in allowed, "#{who} attaching"
      end

      {:ok, attachment} = attach(mine, target, attacher)

      for {who, actor} <- actors do
        changed = Research.set_attachment_stance(attachment, %{stance: :supports}, actor: actor)
        assert match?({:ok, _}, changed) == who in allowed, "#{who} changing the stance"
      end

      for {who, actor} <- actors, who not in allowed do
        assert {:error, %Ash.Error.Forbidden{}} =
                 Research.detach_chain(attachment, %{}, actor: actor),
               "#{who} detaching"
      end

      assert :ok = Research.detach_chain(attachment, %{}, actor: attacher)
      assert seen(target).on == []

      {:ok, again} = attach(mine, target, attacher)
      assert :ok = Research.detach_chain(again, %{}, actor: actors[:attacher_agent])
      assert seen(target).on == []
    end
  end

  describe "seen" do
    test "only while both chains are public, and back once they are",
         %{attacher: attacher, owner: owner, target: target, mine: mine} do
      {:ok, _attachment} = attach(mine, target, attacher, :supports)
      visible = seen(target)

      unpublish!(mine, attacher)
      assert seen(target) == %{on: [], from: [], counts: {0, 0, 0}}
      assert Research.list_my_attachments!(page: [limit: 50], actor: attacher).results == []
      {:ok, _} = publish(mine.id, attacher)
      assert seen(target) == visible

      unpublish!(target, owner)
      assert seen(mine).from == []
      assert Research.list_chain_attachments!(target.id, page: [limit: 50], actor: owner).results == []
      {:ok, _} = publish(target.id, owner)
      assert seen(target) == visible
      assert [_] = Research.list_my_attachments!(page: [limit: 50], actor: attacher).results
    end

    property "the attachments seen are exactly those whose two chains are both public" do
      check all(
              steps <-
                list_of(
                  one_of([
                    tuple({constant(:attach), integer(0..3), integer(0..3), member_of([:supports, :disputes, :none])}),
                    tuple({constant(:stance), integer(0..3), integer(0..3), member_of([:supports, :disputes, :none])}),
                    tuple({constant(:detach), integer(0..3), integer(0..3)}),
                    tuple({constant(:publish), integer(0..3)}),
                    tuple({constant(:unpublish), integer(0..3)})
                  ]),
                  max_length: 15
                ),
              max_runs: 15
            ) do
        {one, _} = person()
        {two, _} = person()
        owners = [one, one, two, two]
        chains = for {owner, n} <- Enum.with_index(owners), do: public_chain!(owner, "Claim #{n}.")
        world = %{rows: %{}, public: MapSet.new(0..3)}

        world = Enum.reduce(steps, world, &step(&1, &2, chains, owners))

        for {chain, t} <- Enum.with_index(chains) do
          expected_on =
            for {{a, ^t}, stance} <- world.rows,
                MapSet.member?(world.public, a) and MapSet.member?(world.public, t),
                do: {Enum.at(chains, a).id, stance}

          expected_from =
            for {{^t, target}, stance} <- world.rows,
                MapSet.member?(world.public, t) and MapSet.member?(world.public, target),
                do: {Enum.at(chains, target).id, stance}

          now = seen(chain)
          assert Enum.sort(now.on) == Enum.sort(expected_on)
          assert Enum.sort(now.from) == Enum.sort(expected_from)

          if MapSet.member?(world.public, t) do
            stances = Enum.map(expected_on, &elem(&1, 1))
            counted = for s <- [:supports, :disputes, :none], do: Enum.count(stances, &(&1 == s))
            assert now.counts == List.to_tuple(counted)
          end
        end
      end
    end
  end

  # One step against the site and the model of it: the rows written, and which
  # chains are public. A row is changed or detached only while it is seen.
  defp step({:attach, a, t, stance}, world, chains, owners) do
    result = attach(Enum.at(chains, a), Enum.at(chains, t), Enum.at(owners, a), stance)
    both_public = MapSet.member?(world.public, a) and MapSet.member?(world.public, t)

    cond do
      a == t ->
        assert {:error, _} = result
        world

      not both_public ->
        assert {:error, _} = result
        world

      true ->
        assert {:ok, _} = result
        %{world | rows: Map.put_new(world.rows, {a, t}, stance)}
    end
  end

  defp step({:stance, a, t, stance}, world, chains, owners) do
    case seen_row(world, a, t, chains) do
      nil ->
        world

      row ->
        {:ok, _} = Research.set_attachment_stance(row, %{stance: stance}, actor: Enum.at(owners, a))
        %{world | rows: Map.put(world.rows, {a, t}, stance)}
    end
  end

  defp step({:detach, a, t}, world, chains, owners) do
    case seen_row(world, a, t, chains) do
      nil ->
        world

      row ->
        :ok = Research.detach_chain(row, %{}, actor: Enum.at(owners, a))
        %{world | rows: Map.delete(world.rows, {a, t})}
    end
  end

  defp step({:publish, c}, world, chains, owners) do
    if MapSet.member?(world.public, c) do
      world
    else
      {:ok, _} = publish(Enum.at(chains, c).id, Enum.at(owners, c))
      %{world | public: MapSet.put(world.public, c)}
    end
  end

  defp step({:unpublish, c}, world, chains, owners) do
    if MapSet.member?(world.public, c) do
      unpublish!(Enum.at(chains, c), Enum.at(owners, c))
      %{world | public: MapSet.delete(world.public, c)}
    else
      world
    end
  end

  # The row of `a` attached to `t` as its owner reads it: nil when there is none,
  # or while either chain is private.
  defp seen_row(world, a, t, chains) do
    found =
      Research.list_attached_to!(Enum.at(chains, a).id, page: [limit: 50]).results
      |> Enum.find(&(&1.target_chain_id == Enum.at(chains, t).id))

    seen? =
      Map.has_key?(world.rows, {a, t}) and MapSet.member?(world.public, a) and
        MapSet.member?(world.public, t)

    assert !!found == seen?
    found
  end
end
