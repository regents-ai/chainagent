defmodule Chainagent.Research.SuggestionsTest do
  # Invariant: a suggestion never changes the chain by itself; accepting one
  # writes exactly one revision, credited to the person who sent it, and closes
  # it in the same transaction; a refused accept leaves both as they were. Each
  # is answered once, whatever the order of answers sent to it. Who suggests,
  # reads, answers and withdraws follows the chain's owner and its visibility.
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
    {:ok, _chain} = publish(chain.id, owner)

    %{
      owner: owner,
      owner_account: owner_account,
      stranger: stranger,
      stranger_account: stranger_account,
      chain: chain,
      cause: cause
    }
  end

  defp suggest(chain, actor, attrs) do
    Research.suggest(chain.id, Map.merge(%{reason: "It shows the cause."}, attrs), actor: actor)
  end

  defp evidence_suggestion(chain, actor, attrs \\ %{}) do
    {:ok, suggestion} =
      suggest(
        chain,
        actor,
        Map.merge(
          %{kind: :evidence, title: "Ships waited offshore", url: source().url},
          attrs
        )
      )

    suggestion
  end

  defp accept(suggestion, actor, attrs \\ %{}) do
    Research.accept_suggestion(
      suggestion,
      Map.put(attrs, :expected_revision, revision(suggestion.chain_id)),
      actor: actor
    )
  end

  defp chain_now(chain, actor),
    do: Research.get_chain_for_display!(chain.id, actor: actor, load: [:open_suggestion_count])

  describe "suggesting" do
    test "a suggestion leaves the chain as it was and is open", %{chain: chain, stranger: stranger} do
      at = revision(chain.id)
      suggestion = evidence_suggestion(chain, stranger)

      assert suggestion.state == :open
      assert suggestion.chain_revision == at
      assert revision(chain.id) == at
    end

    test "a link the chain already cites is flagged, and still sent",
         %{chain: chain, stranger: stranger, cause: cause, owner: owner} do
      [citation] = Research.get_node!(cause.id, actor: owner, load: [citations: :source]).citations
      suggestion = evidence_suggestion(chain, stranger, %{url: citation.source.url})
      fresh = evidence_suggestion(chain, stranger)

      assert Ash.load!(suggestion, :already_here, actor: owner).already_here
      refute Ash.load!(fresh, :already_here, actor: owner).already_here
    end

    test "a node the chain does not have is refused", %{chain: chain, stranger: stranger, owner: owner} do
      elsewhere = chain!(owner)
      other = evidence!(elsewhere.id, owner)

      assert {:error, %Ash.Error.Invalid{} = error} =
               suggest(chain, stranger, %{kind: :source, node_id: other.id, title: "Report", url: source().url})

      assert Enum.any?(error.errors, &match?(%Refused{code: :not_in_chain}, &1))
    end

    test "only the owner suggests to a private chain", %{owner: owner, stranger: stranger} do
      private = chain!(owner)

      assert {:error, _not_theirs} =
               suggest(private, stranger, %{kind: :evidence, title: "A", url: source().url})

      assert {:ok, _} = suggest(private, owner, %{kind: :evidence, title: "A", url: source().url})
      assert [_] = Research.list_open_suggestions!(private.id, page: [limit: 50], actor: owner).results
    end

    test "signed out, nobody suggests", %{chain: chain} do
      assert {:error, %Ash.Error.Forbidden{}} =
               suggest(chain, nil, %{kind: :evidence, title: "A", url: source().url})
    end
  end

  describe "accepting" do
    test "evidence with its placement lands as one revision credited to its sender",
         %{chain: chain, stranger: stranger, stranger_account: account, owner: owner, cause: cause} do
      suggestion =
        evidence_suggestion(chain, stranger, %{
          event_on: ~D[2026-03-05],
          to_node_id: cause.id,
          relation: :supports
        })

      at = revision(chain.id)
      recorded = fn ->
        length(Research.list_revisions!(chain.id, page: [limit: 50], actor: owner).results)
      end
      before = recorded.()
      assert {:ok, accepted} = accept(suggestion, owner)
      assert accepted.state == :accepted
      assert revision(chain.id) == at + 1
      assert recorded.() == before + 1

      made = accepted.__metadata__.made
      node = Research.get_node!(made.id, actor: owner, load: [:citations, :links_from])
      assert node.contributed_by_id == account.id
      assert [%{contributed_by_id: by}] = node.citations
      assert by == account.id

      assert [%{to_node_id: to, relation: :supports, contributed_by_id: ^by}] = node.links_from
      assert to == cause.id
    end

    test "the owner adjusts the title, date and placement while accepting",
         %{chain: chain, stranger: stranger, owner: owner, cause: cause} do
      suggestion = evidence_suggestion(chain, stranger, %{event_on: ~D[2026-01-01]})

      assert {:ok, accepted} =
               accept(suggestion, owner, %{
                 title: "Ships queued offshore",
                 event_on: ~D[2026-03-09],
                 to_node_id: cause.id,
                 relation: :related
               })

      node = Research.get_node!(accepted.__metadata__.made.id, actor: owner, load: [:links_from])
      assert node.title == "Ships queued offshore"
      assert node.event_on == ~D[2026-03-09]
      assert [%{relation: :related}] = node.links_from
    end

    test "a change the chain's rules refuse writes nothing and leaves it open",
         %{chain: chain, stranger: stranger, owner: owner, cause: cause} do
      # Led to from a later day to an earlier one.
      suggestion =
        evidence_suggestion(chain, stranger, %{
          event_on: ~D[2026-04-01],
          to_node_id: cause.id,
          relation: :led_to
        })

      at = revision(chain.id)
      assert {:error, error} = accept(suggestion, owner)
      assert Enum.any?(Ash.Error.to_error_class(error).errors, &match?(%Refused{code: :led_to_backward}, &1))
      assert revision(chain.id) == at
      assert Research.get_suggestion!(suggestion.id, actor: owner).state == :open
    end

    test "a further source and a link land, and one the chain has is refused",
         %{chain: chain, stranger: stranger, stranger_account: account, owner: owner, cause: cause} do
      point = point!(chain.id, owner)

      {:ok, more} = suggest(chain, stranger, %{kind: :source, node_id: cause.id, title: "Report", url: source().url})
      {:ok, link} = suggest(chain, stranger, %{kind: :link, from_node_id: cause.id, to_node_id: point.id, relation: :supports})
      {:ok, again} = suggest(chain, stranger, %{kind: :link, from_node_id: cause.id, to_node_id: point.id, relation: :supports})

      assert {:ok, %{__metadata__: %{made: citation}}} = accept(more, owner)
      assert citation.contributed_by_id == account.id
      assert {:ok, %{__metadata__: %{made: made}}} = accept(link, owner)
      assert made.contributed_by_id == account.id

      at = revision(chain.id)
      assert {:error, error} = accept(again, owner)
      assert Enum.any?(Ash.Error.to_error_class(error).errors, &match?(%Refused{code: :already_in_chain}, &1))
      assert revision(chain.id) == at
    end

    test "a suggestion whose node was removed says so and is refused",
         %{chain: chain, stranger: stranger, owner: owner} do
      doomed = evidence!(chain.id, owner, %{title: "Doomed"})
      {:ok, suggestion} = suggest(chain, stranger, %{kind: :source, node_id: doomed.id, title: "R", url: source().url})
      Research.remove_node!(doomed, %{expected_revision: revision(chain.id)}, actor: owner)

      assert Ash.load!(suggestion, :target_removed, actor: owner).target_removed
      assert {:error, error} = accept(suggestion, owner)
      assert Enum.any?(Ash.Error.to_error_class(error).errors, &match?(%Refused{code: :target_removed}, &1))
      assert {:ok, %{state: :dismissed}} = Research.dismiss_suggestion(suggestion, %{}, actor: owner)
    end

    test "accepting twice applies once", %{chain: chain, stranger: stranger, owner: owner} do
      suggestion = evidence_suggestion(chain, stranger)
      assert {:ok, _} = accept(suggestion, owner)
      at = revision(chain.id)

      assert {:error, error} = accept(suggestion, owner)
      assert Enum.any?(Ash.Error.to_error_class(error).errors, &match?(%Settled{}, &1))
      assert revision(chain.id) == at
    end

    test "only the owner or their agent accepts or dismisses",
         %{chain: chain, stranger: stranger, stranger_account: stranger_account, owner: owner, owner_account: owner_account} do
      suggestion = evidence_suggestion(chain, stranger)

      assert {:error, %Ash.Error.Forbidden{}} = accept(suggestion, stranger)
      assert {:error, %Ash.Error.Forbidden{}} = accept(suggestion, paired_agent(stranger_account))
      assert {:error, %Ash.Error.Forbidden{}} = Research.dismiss_suggestion(suggestion, %{}, actor: stranger)

      assert {:ok, %{state: :accepted, answered_by_id: by}} = accept(suggestion, paired_agent(owner_account))
      assert by == owner_account.id
      _ = owner
    end
  end

  describe "dismissing and withdrawing" do
    test "the owner dismisses with a reason; the sender withdraws their own open one",
         %{chain: chain, stranger: stranger, owner: owner} do
      dismissed = evidence_suggestion(chain, stranger)
      withdrawn = evidence_suggestion(chain, stranger)

      assert {:ok, %{state: :dismissed, answer: "Not about the strike."}} =
               Research.dismiss_suggestion(dismissed, %{answer: "Not about the strike."}, actor: owner)

      assert {:error, %Ash.Error.Forbidden{}} = Research.withdraw_suggestion(withdrawn, %{}, actor: owner)
      assert :ok = Research.withdraw_suggestion(withdrawn, %{}, actor: stranger)
      assert {:ok, nil} = Research.get_suggestion(withdrawn.id, actor: owner)

      assert {:error, error} = Research.withdraw_suggestion(dismissed, %{}, actor: stranger)
      assert Enum.any?(Ash.Error.to_error_class(error).errors, &match?(%Settled{}, &1))
    end
  end

  describe "reading" do
    test "the owner reads all open ones, the sender their own, nobody else any",
         %{chain: chain, stranger: stranger, owner: owner} do
      {other, _} = person()
      mine = evidence_suggestion(chain, stranger)
      theirs = evidence_suggestion(chain, other)
      read = &Research.list_open_suggestions!(chain.id, page: [limit: 50], actor: &1).results

      assert Enum.map(read.(owner), & &1.id) == [mine.id, theirs.id]
      assert Enum.map(read.(stranger), & &1.id) == [mine.id]
      assert {:error, %Ash.Error.Forbidden{}} =
               Research.list_open_suggestions(chain.id, page: [limit: 50], actor: nil)

      assert chain_now(chain, owner).open_suggestion_count == 2
      assert chain_now(chain, stranger).open_suggestion_count == 1
      assert chain_now(chain, nil).open_suggestion_count == 0
    end

    test "unpublishing hides the sender's own from them", %{chain: chain, stranger: stranger, owner: owner} do
      evidence_suggestion(chain, stranger)
      current = Research.get_chain!(chain.id, actor: owner)
      Research.unpublish_chain!(current, %{expected_revision: current.revision}, actor: owner)

      assert Research.list_my_suggestions!(page: [limit: 50], actor: stranger).results == []
      assert [_] = Research.list_open_suggestions!(chain.id, page: [limit: 50], actor: owner).results
    end

    test "the owner's inbox lists the chains with something open", %{chain: chain, stranger: stranger, owner: owner} do
      quiet = chain!(owner)
      evidence_suggestion(chain, stranger)

      ids = Enum.map(Research.list_inbox_chains!(page: [limit: 50], actor: owner).results, & &1.id)
      assert chain.id in ids
      refute quiet.id in ids
    end
  end

  describe "who may" do
    setup %{owner: owner, owner_account: owner_account, stranger: stranger, stranger_account: stranger_account} do
      %{
        private: chain!(owner),
        actors: [
          owner: owner,
          owner_agent: paired_agent(owner_account),
          stranger: stranger,
          stranger_agent: paired_agent(stranger_account),
          signed_out: nil
        ]
      }
    end

    test "suggest: anyone signed in to a public chain, only the owner's side to a private one",
         %{chain: chain, private: private, actors: actors} do
      for {label, on, may} <- [
            {:public, chain, [:owner, :owner_agent, :stranger, :stranger_agent]},
            {:private, private, [:owner, :owner_agent]}
          ],
          {who, actor} <- actors do
        sent = suggest(on, actor, %{kind: :evidence, title: "From #{who}", url: source().url})
        assert match?({:ok, _}, sent) == who in may, "#{who} suggesting to the #{label} chain: #{inspect(sent)}"
      end
    end

    test "read: the owner's side all of them; on a public chain, a sender their own",
         %{chain: chain, private: private, actors: actors} do
      for on <- [chain, private], {who, actor} <- actors do
        suggest(on, actor, %{kind: :evidence, title: "From #{who}", url: source().url})
      end

      read = fn on, actor ->
        case Research.list_open_suggestions(on.id, page: [limit: 50], actor: actor) do
          {:ok, page} -> page.results |> Enum.map(& &1.title) |> Enum.sort()
          {:error, %Ash.Error.Forbidden{}} -> :forbidden
        end
      end

      everyone = ["From owner", "From owner_agent", "From stranger", "From stranger_agent"]
      stranger = ["From stranger", "From stranger_agent"]
      owner = ["From owner", "From owner_agent"]

      expected = %{
        public: [owner: everyone, owner_agent: everyone, stranger: stranger, stranger_agent: stranger, signed_out: :forbidden],
        private: [owner: owner, owner_agent: owner, stranger: [], stranger_agent: [], signed_out: :forbidden]
      }

      for {label, on} <- [public: chain, private: private], {who, actor} <- actors do
        assert read.(on, actor) == expected[label][who], "#{who} reading the #{label} chain"
      end
    end

    test "answer: only the owner's side; withdraw: only the sender's side",
         %{chain: chain, actors: actors} do
      {other, _account} = person()

      for {who, actor} <- actors do
        to_dismiss = evidence_suggestion(chain, other)
        dismissed = Research.dismiss_suggestion(to_dismiss, %{}, actor: actor)
        assert match?({:ok, _}, dismissed) == who in [:owner, :owner_agent], "#{who} dismissing"

        to_withdraw = evidence_suggestion(chain, actors[:stranger])
        withdrawn = Research.withdraw_suggestion(to_withdraw, %{}, actor: actor)
        assert (withdrawn == :ok) == who in [:stranger, :stranger_agent], "#{who} withdrawing"
      end
    end
  end

  describe "answering in any order" do
    property "each suggestion ends in the state of its first answer, and the chain moves once for each accepted",
             %{owner: owner} do
      check all(
              answers <- list_of({member_of([:accept, :dismiss]), integer(0..3)}, min_length: 1, max_length: 10),
              max_runs: 20
            ) do
        chain = chain!(owner)
        {:ok, _public} = publish(chain.id, owner)
        {sender, _account} = person()
        sent = for n <- 0..3, do: evidence_suggestion(chain, sender, %{title: "Report #{n}"})
        at = revision(chain.id)
        recorded = fn -> length(Research.list_revisions!(chain.id, page: [limit: 50], actor: owner).results) end
        before = recorded.()

        for {answer, i} <- answers, do: answer(answer, Enum.at(sent, i), owner)

        first = answers |> Enum.uniq_by(&elem(&1, 1)) |> Map.new(fn {answer, i} -> {i, answer} end)
        states = %{accept: :accepted, dismiss: :dismissed}

        for {suggestion, i} <- Enum.with_index(sent) do
          assert Research.get_suggestion!(suggestion.id, actor: owner).state == Map.get(states, first[i], :open)
        end

        accepted = Enum.count(first, &match?({_i, :accept}, &1))
        assert revision(chain.id) == at + accepted
        assert recorded.() == before + accepted
      end
    end
  end

  # Answers `suggestion` as it was sent: a later answer finds it settled.
  defp answer(:accept, suggestion, owner), do: accept(suggestion, owner)
  defp answer(:dismiss, suggestion, owner), do: Research.dismiss_suggestion(suggestion, %{}, actor: owner)
end
