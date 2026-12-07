defmodule Chainagent.Research.AccessTest do
  # Invariant: anyone, signed in or not, reads a public chain and its nodes,
  # citations, links and revisions; only the owner and the agents they paired read
  # a private one, and only they change any chain. A reference to a chain grants
  # nothing: the referenced chain is read under its own rules.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures

  require Ash.Query

  alias Chainagent.Research
  alias Chainagent.Research.{Citation, Link, Node}

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    {owner, owner_account} = person()
    {stranger, stranger_account} = person()

    readers = %{
      owner: owner,
      owners_agent: paired_agent(owner_account),
      stranger: stranger,
      strangers_agent: paired_agent(stranger_account),
      signed_out: nil
    }

    %{readers: readers, owner: owner, private: filled!(owner), public: published!(owner)}
  end

  test "a private chain and everything in it is read by its owner and their agents alone",
       %{readers: readers, private: private} do
    for {who, reader} <- readers do
      seen = sees(private, reader)

      if who in [:owner, :owners_agent],
        do: assert(seen == everything(private), "#{who} reads the private chain"),
        else: assert(seen == nothing(), "#{who} reads none of the private chain")
    end
  end

  test "a public chain and its public history are read by anyone, while pre-publish drafts stay owner-only",
       %{
         readers: readers,
         public: public
       } do
    for {who, reader} <- readers do
      expected =
        if who in [:owner, :owners_agent],
          do: everything(public),
          else: public_view(public)

      assert sees(public, reader) == expected, "#{who} reads the public chain"
    end
  end

  test "the lists show each reader only the chains they may read",
       %{readers: readers, owner: owner, private: private, public: public} do
    [%{source_id: source_id}] = public.evidence.citations

    for {who, reader} <- readers do
      by_owner = ids(Research.list_chains_by_owner!(owner.human_account_id, actor: reader))
      expected = if who in [:owner, :owners_agent], do: [public.id, private.id], else: [public.id]
      assert Enum.sort(by_owner) == Enum.sort(expected), "#{who} lists the owner's chains"

      assert public.id in ids(Research.list_public_chains!(actor: reader))
      refute private.id in ids(Research.list_public_chains!(actor: reader))
      assert ids(Research.list_public_chains_citing!(source_id, actor: reader)) == [public.id]
    end
  end

  test "public chains are listed newest first", %{owner: owner, public: public} do
    later = published!(owner)
    assert [first, second | _] = ids(Research.list_public_chains!(actor: nil))
    assert [first, second] == [later.id, public.id]
  end

  test "only the owner and their agents change a chain; anyone else changes nothing",
       %{readers: readers, private: private, public: public} do
    for {who, actor} <- readers, who not in [:owner, :owners_agent], chain <- [public, private] do
      before = revision(chain.id)

      for result <- attempts(chain, actor) do
        assert {:error, %error{}} = result
        assert error in [Ash.Error.Forbidden, Ash.Error.Invalid], "#{who}: #{inspect(result)}"

        if error == Ash.Error.Invalid,
          do: assert(chain.id == private.id and not_found?(result), "#{who}: #{inspect(result)}")
      end

      assert revision(chain.id) == before, "#{who} changed nothing"
    end
  end

  test "a signed-out visitor starts no chain and an agent acts for the person it is paired with",
       %{readers: readers, owner: owner} do
    assert {:error, %Ash.Error.Forbidden{}} =
             Research.create_chain(%{title: "Strike", claim: "Prices rose."}, actor: nil)

    agent = readers.owners_agent
    chain = chain!(agent)
    assert chain.owner_id == owner.human_account_id

    node = point!(chain.id, agent)

    assert {node.added_by_id, node.via_agent_id} ==
             {owner.human_account_id, agent.acting_agent_id}

    assert [%{changed_by_id: changed_by, via_agent_id: via} | _] =
             Research.list_revisions!(chain.id, actor: owner).results

    assert {changed_by, via} == {owner.human_account_id, agent.acting_agent_id}
  end

  test "a reference shows the referenced chain only to those who may read it",
       %{readers: readers, owner: owner, public: referenced} do
    stranger = readers.stranger

    # A chain the stranger may not read cannot be referred to at all.
    private = chain!(owner)

    assert {:error, error} =
             Research.add_node(
               chain!(stranger).id,
               %{kind: :chain, referenced_chain_id: private.id, expected_revision: 0},
               actor: stranger
             )

    assert not_found?({:error, error})

    # The stranger's public chain refers to the owner's public one, which the owner
    # then makes private.
    citing = chain!(stranger)
    point = point!(citing.id, stranger)
    reference = reference!(citing.id, stranger, referenced.id)
    link!(citing.id, stranger, reference, point, :supports)
    assert {:ok, _} = publish(citing.id, stranger)

    referenced_chain = Research.get_chain!(referenced.id, actor: owner)

    Research.unpublish_chain!(referenced_chain, %{expected_revision: referenced_chain.revision},
      actor: owner
    )

    for {who, reader} <- readers do
      %{nodes: nodes} = Research.get_chain_for_display!(citing.id, actor: reader)
      shown = Enum.find(nodes, &(&1.id == reference.id)).referenced_chain

      if who in [:owner, :owners_agent],
        do: assert(shown.id == referenced.id, "#{who} sees the chain referred to"),
        else: assert(is_nil(shown), "#{who} does not see the chain referred to")
    end
  end

  # A private chain with a point held up by evidence citing a source.
  defp filled!(owner) do
    chain = chain!(owner)
    point = point!(chain.id, owner)
    evidence = evidence!(chain.id, owner)
    link = link!(chain.id, owner, evidence, point, :supports)
    evidence = Ash.load!(evidence, :citations, authorize?: false)
    %{id: chain.id, point: point, evidence: evidence, link: link}
  end

  defp published!(owner) do
    chain = filled!(owner)
    {:ok, _} = publish(chain.id, owner)
    chain
  end

  # What a reader reads of a chain, through each way in.
  defp sees(chain, reader) do
    display = Research.get_chain_for_display!(chain.id, actor: reader)

    %{
      chain: Research.get_chain!(chain.id, actor: reader) && chain.id,
      display: display && {Enum.sort(ids(display.nodes)), ids(display.links)},
      nodes: Node |> Ash.Query.filter(chain_id == ^chain.id) |> rows(reader),
      citations: Citation |> Ash.Query.filter(node_id == ^chain.evidence.id) |> rows(reader),
      links: Link |> Ash.Query.filter(chain_id == ^chain.id) |> rows(reader),
      revisions: length(Research.list_revisions!(chain.id, actor: reader).results),
      revision: Research.get_revision!(chain.id, 0, actor: reader) && 0
    }
  end

  defp everything(chain) do
    %{
      chain: chain.id,
      display: {Enum.sort([chain.point.id, chain.evidence.id]), [chain.link.id]},
      nodes: Enum.sort([chain.point.id, chain.evidence.id]),
      citations: ids(chain.evidence.citations),
      links: [chain.link.id],
      revisions: revision(chain.id) + 1,
      revision: 0
    }
  end

  defp public_view(chain) do
    %{everything(chain) | revisions: 1, revision: nil}
  end

  defp nothing,
    do: %{
      chain: nil,
      display: nil,
      nodes: [],
      citations: [],
      links: [],
      revisions: 0,
      revision: nil
    }

  defp rows(query, reader), do: query |> Ash.read!(actor: reader) |> ids() |> Enum.sort()

  # Every change someone might try on the chain.
  defp attempts(chain, actor) do
    at = revision(chain.id)
    stored = Research.get_chain!(chain.id, authorize?: false)
    point = chain.point
    evidence = chain.evidence

    [
      Research.edit_chain(stored, %{title: "Taken", expected_revision: at}, actor: actor),
      Research.publish_chain(stored, %{expected_revision: at}, actor: actor),
      Research.unpublish_chain(stored, %{expected_revision: at}, actor: actor),
      Research.add_node(chain.id, %{kind: :point, title: "Taken", expected_revision: at},
        actor: actor
      ),
      Research.edit_node(point, %{title: "Taken", expected_revision: at}, actor: actor),
      Research.remove_node(point, %{expected_revision: at}, actor: actor),
      Research.add_citation(evidence.id, Map.put(source(), :expected_revision, at), actor: actor),
      Research.remove_citation(hd(evidence.citations), %{expected_revision: at}, actor: actor),
      Research.add_link(
        chain.id,
        %{
          from_node_id: point.id,
          to_node_id: evidence.id,
          relation: :related,
          expected_revision: at
        },
        actor: actor
      ),
      # The link already there is not answered to someone who may not add it.
      Research.add_link(
        chain.id,
        %{
          from_node_id: evidence.id,
          to_node_id: point.id,
          relation: :supports,
          expected_revision: at
        },
        actor: actor
      ),
      Research.remove_link(chain.link, %{expected_revision: at}, actor: actor)
    ]
    |> Enum.map(&normalise_destroy/1)
  end

  defp normalise_destroy(:ok), do: {:ok, :destroyed}
  defp normalise_destroy(result), do: result

  defp not_found?({:error, %{errors: errors}}),
    do: Enum.any?(errors, &match?(%Ash.Error.Query.NotFound{}, &1))

  defp ids(%Ash.Page.Keyset{results: results}), do: ids(results)
  defp ids(rows), do: Enum.map(rows, & &1.id)
end
