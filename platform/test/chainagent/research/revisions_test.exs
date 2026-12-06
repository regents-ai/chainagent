defmodule Chainagent.Research.RevisionsTest do
  # Invariant: every accepted change to a chain moves it on by exactly one revision
  # and records one revision holding the chain as the change left it. A change
  # sent against a revision the chain has moved past is a conflict and writes
  # nothing, as does a refused one. Adding a link or citation already there
  # answers it and records nothing.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures

  alias Chainagent.Research
  alias Chainagent.Research.{Conflict, Refused}

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    {owner, _account} = person()
    %{owner: owner}
  end

  test "each accepted change records one revision with the chain as it then stood", %{
    owner: owner
  } do
    chain = chain!(owner)
    assert snapshot(chain.id, 0)["chain"]["title"] == "Port strike"

    point = point!(chain.id, owner)
    assert titles(chain.id, 1) == ["Prices rose"]

    evidence =
      evidence!(chain.id, owner, %{
        event_on: ~D[2026-01-02],
        sources: [source(%{url: "HTTPS://News.Example.com/a/?utm_source=x", first_hand: true})]
      })

    assert titles(chain.id, 2) == ["Prices rose", "The strike began"]

    assert [%{"url" => "https://news.example.com/a", "first_hand" => true, "node_id" => node_id}] =
             snapshot(chain.id, 2)["citations"]

    assert node_id == evidence.id

    second =
      Research.add_citation!(evidence.id, Map.put(source(), :expected_revision, 2), actor: owner)

    assert length(snapshot(chain.id, 3)["citations"]) == 2

    link = link!(chain.id, owner, evidence, point, :supports)

    assert [%{"id" => link_id, "relation" => "supports"}] = snapshot(chain.id, 4)["links"]
    assert link_id == link.id

    Research.edit_node!(point, %{title: "Prices doubled", expected_revision: 4, reason: "Fixed"},
      actor: owner
    )

    assert titles(chain.id, 5) == ["Prices doubled", "The strike began"]
    assert Research.get_revision!(chain.id, 5, actor: owner).reason == "Fixed"

    stored = Research.get_chain!(chain.id, actor: owner)

    stored =
      Research.edit_chain!(stored, %{title: "Dock strike", expected_revision: 5}, actor: owner)

    assert snapshot(chain.id, 6)["chain"]["title"] == "Dock strike"

    stored = Research.publish_chain!(stored, %{expected_revision: 6}, actor: owner)
    assert snapshot(chain.id, 7)["chain"]["visibility"] == "public"
    stored = Research.unpublish_chain!(stored, %{expected_revision: 7}, actor: owner)
    assert snapshot(chain.id, 8)["chain"]["visibility"] == "private"
    assert stored.revision == 8

    :ok = Research.remove_link!(link, %{expected_revision: 8}, actor: owner)
    assert snapshot(chain.id, 9)["links"] == []

    :ok = Research.remove_citation!(second, %{expected_revision: 9}, actor: owner)
    assert length(snapshot(chain.id, 10)["citations"]) == 1

    :ok = Research.remove_node!(evidence, %{expected_revision: 10}, actor: owner)
    assert titles(chain.id, 11) == ["Prices doubled"]
    assert snapshot(chain.id, 11)["citations"] == []

    revisions = all_revisions(chain.id, owner)
    assert Enum.map(revisions, & &1.number) == Enum.to_list(11..0//-1)
    assert revision(chain.id) == 11

    assert Enum.all?(
             revisions,
             &(&1.changed_by_id == owner.human_account_id and is_nil(&1.via_agent_id))
           )
  end

  test "a change sent against a revision the chain has moved past is a conflict and writes nothing",
       %{owner: owner} do
    chain = chain!(owner)
    point = point!(chain.id, owner)
    evidence = evidence!(chain.id, owner)
    stored = Research.get_chain!(chain.id, actor: owner)
    [citation] = Ash.load!(evidence, :citations, actor: owner).citations

    stale = [
      Research.edit_chain(stored, %{title: "Late", expected_revision: 1}, actor: owner),
      Research.publish_chain(stored, %{expected_revision: 1}, actor: owner),
      Research.unpublish_chain(stored, %{expected_revision: 1}, actor: owner),
      Research.add_node(chain.id, %{kind: :point, title: "Late", expected_revision: 1},
        actor: owner
      ),
      Research.edit_node(point, %{title: "Late", expected_revision: 1}, actor: owner),
      Research.remove_node(point, %{expected_revision: 1}, actor: owner),
      Research.add_citation(evidence.id, Map.put(source(), :expected_revision, 1), actor: owner),
      Research.remove_citation(citation, %{expected_revision: 1}, actor: owner),
      Research.add_link(
        chain.id,
        %{
          from_node_id: evidence.id,
          to_node_id: point.id,
          relation: :supports,
          expected_revision: 1
        },
        actor: owner
      )
    ]

    for result <- stale do
      assert {:error, %Ash.Error.Invalid{errors: [%Conflict{} = conflict]}} = result

      assert {conflict.chain_id, conflict.expected_revision, conflict.revision} ==
               {chain.id, 1, 2}
    end

    assert revision(chain.id) == 2
    assert length(all_revisions(chain.id, owner)) == 3
    assert Research.get_chain_for_display!(chain.id, actor: owner).nodes |> length() == 2
  end

  test "a refused change writes nothing", %{owner: owner} do
    chain = chain!(owner)
    later = point!(chain.id, owner, %{event_on: ~D[2026-03-01]})
    earlier = point!(chain.id, owner, %{event_on: ~D[2026-01-01]})

    assert {:error, %Ash.Error.Invalid{errors: [%Refused{code: :led_to_backward}]}} =
             link(chain.id, owner, later, earlier, :led_to)

    assert revision(chain.id) == 2
    assert length(all_revisions(chain.id, owner)) == 3
    assert Research.get_chain_for_display!(chain.id, actor: owner).links == []
  end

  test "an identical link or citation answers the one already there and records nothing",
       %{owner: owner} do
    chain = chain!(owner)
    point = point!(chain.id, owner)
    evidence = evidence!(chain.id, owner, %{sources: [source(%{url: "https://example.com/a"})]})
    link = link!(chain.id, owner, evidence, point, :supports)
    [citation] = Ash.load!(evidence, :citations, actor: owner).citations
    at = revision(chain.id)

    # Sent again, even against an older revision, each answers what is there.
    for expected <- [at, 0] do
      again =
        Research.add_link!(
          chain.id,
          %{
            from_node_id: evidence.id,
            to_node_id: point.id,
            relation: :supports,
            expected_revision: expected
          },
          actor: owner
        )

      assert again.id == link.id

      cited =
        Research.add_citation!(
          evidence.id,
          %{url: "HTTPS://EXAMPLE.com/a/#x", title: "Again", expected_revision: expected},
          actor: owner
        )

      assert cited.id == citation.id
    end

    # The same ends under another relation are another link.
    assert link!(chain.id, owner, evidence, point, :related).id != link.id
    assert revision(chain.id) == at + 1
    assert length(all_revisions(chain.id, owner)) == at + 2
  end

  test "an evidence node keeps a source, and only evidence cites sources", %{owner: owner} do
    chain = chain!(owner)
    point = point!(chain.id, owner)
    evidence = evidence!(chain.id, owner)
    [citation] = Ash.load!(evidence, :citations, actor: owner).citations

    assert {:error, %Ash.Error.Invalid{errors: [%Refused{code: :last_citation}]}} =
             Research.remove_citation(citation, %{expected_revision: 2}, actor: owner)

    assert {:error, %Ash.Error.Invalid{errors: [%Refused{code: :not_evidence}]}} =
             Research.add_citation(point.id, Map.put(source(), :expected_revision, 2),
               actor: owner
             )

    assert {:error, %Ash.Error.Invalid{errors: [%{field: :sources}]}} =
             Research.add_node(chain.id, %{kind: :evidence, title: "Bare", expected_revision: 2},
               actor: owner
             )

    assert revision(chain.id) == 2
  end

  test "publishing a chain keeps pre-publication private draft revisions hidden from non-owners",
       %{owner: owner} do
    {stranger, _stranger_account} = person()

    chain =
      chain!(owner, %{
        title: "Secret draft title",
        claim: "Draft claim before publication"
      })

    point = point!(chain.id, owner, %{title: "Draft point"})

    evidence =
      evidence!(chain.id, owner, %{
        title: "Published evidence",
        sources: [source(%{url: "https://news.example.com/public-report"})]
      })

    _link = link!(chain.id, owner, evidence, point, :supports)

    stored = Research.get_chain!(chain.id, actor: owner)

    stored =
      Research.edit_chain!(
        stored,
        %{
          title: "Final public title",
          claim: "Final public claim",
          expected_revision: stored.revision,
          reason: "Private draft cleanup before publish"
        },
        actor: owner
      )

    # Revision 5 is the publish snapshot (visibility becomes "public").
    published =
      Research.publish_chain!(
        stored,
        %{expected_revision: stored.revision, reason: "Ready to publish"},
        actor: owner
      )

    # Revision 6 is an edit made while public.
    _updated =
      Research.edit_chain!(
        published,
        %{
          title: "Final public title (clarified)",
          expected_revision: published.revision,
          reason: "Clarify wording after publication"
        },
        actor: owner
      )

    # Owner still sees complete history (0..6).
    owner_revisions = all_revisions(chain.id, owner)
    assert Enum.map(owner_revisions, & &1.number) == Enum.to_list(6..0//-1)

    # Non-owners (another signed-in human and anonymous reader) see ONLY public revisions (6, 5)
    # and never see pre-publication draft revisions (0..4).
    for non_owner <- [stranger, nil] do
      visible = all_revisions(chain.id, non_owner)
      assert Enum.map(visible, & &1.number) == [6, 5]

      refute Enum.any?(visible, fn rev ->
               rev.snapshot["chain"]["title"] == "Secret draft title" or
                 rev.reason == "Private draft cleanup before publish"
             end)
    end
  end

  defp snapshot(chain_id, number),
    do: Research.get_revision!(chain_id, number, authorize?: false).snapshot

  defp titles(chain_id, number), do: Enum.map(snapshot(chain_id, number)["nodes"], & &1["title"])

  defp all_revisions(chain_id, actor),
    do: Research.list_revisions!(chain_id, actor: actor, page: [limit: 50]).results
end
