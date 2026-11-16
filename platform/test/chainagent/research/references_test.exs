defmodule Chainagent.Research.ReferencesTest do
  # Invariant: references between chains never form a loop, at any depth, and a
  # reference is pinned to the revision its chain was at when it was added.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures

  alias Chainagent.Research
  alias Chainagent.Research.Refused

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    {owner, _account} = person()
    %{owner: owner}
  end

  test "a chain cannot refer to itself, or to a chain that already reaches it", %{owner: owner} do
    [a, b, c] = for _ <- 1..3, do: chain!(owner)

    assert refused(a.id, a.id, owner) == :reference_cycle

    # Depth 1: a refers to b, so b may not refer to a.
    reference!(a.id, owner, b.id)
    assert refused(b.id, a.id, owner) == :reference_cycle

    # Depth 2: b refers to c, so c may not refer to a, nor to b.
    reference!(b.id, owner, c.id)
    assert refused(c.id, a.id, owner) == :reference_cycle
    assert refused(c.id, b.id, owner) == :reference_cycle

    # Referring the other way round along the same chains is no loop.
    assert %{kind: :chain} = reference!(a.id, owner, c.id)
  end

  test "a reference is pinned to the revision its chain was at", %{owner: owner} do
    referenced = chain!(owner)
    point!(referenced.id, owner)
    chain = chain!(owner)

    reference = reference!(chain.id, owner, referenced.id)
    assert reference.referenced_revision == 1

    point!(referenced.id, owner)
    assert revision(referenced.id) == 2

    assert Research.get_chain_for_display!(chain.id, actor: owner).nodes
           |> hd()
           |> Map.get(:referenced_revision) == 1
  end

  # Adds a reference from `chain_id` to `referenced_id`, expecting a refusal that
  # writes nothing.
  defp refused(chain_id, referenced_id, owner) do
    before = revision(chain_id)

    assert {:error, %Ash.Error.Invalid{errors: [%Refused{code: code}]}} =
             Research.add_node(
               chain_id,
               %{kind: :chain, referenced_chain_id: referenced_id, expected_revision: before},
               actor: owner
             )

    assert revision(chain_id) == before
    code
  end
end
