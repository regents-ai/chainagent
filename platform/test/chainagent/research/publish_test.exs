defmodule Chainagent.Research.PublishTest do
  # Invariant: a chain is published only when every point is held up by a
  # `supports` link from evidence or a chain, and every chain it refers to is
  # public; a refused publish writes nothing. Unpublishing is always allowed.
  # A chain moves only from private to public and back: publishing a public
  # chain, or unpublishing a private one, is refused and writes nothing.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures

  alias AshStateMachine.Errors.NoMatchingTransition
  alias Chainagent.Research
  alias Chainagent.Research.Refused

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    {owner, _account} = person()
    %{owner: owner}
  end

  test "a point not held up by evidence or a chain keeps the chain private", %{owner: owner} do
    chain = chain!(owner)
    point = point!(chain.id, owner)
    other = point!(chain.id, owner, %{title: "Wages rose"})
    evidence = evidence!(chain.id, owner)
    assert refused(chain.id, owner) == {:unsupported_point, Enum.sort([point.id, other.id])}

    # Another point, or evidence that contradicts it, does not hold a point up.
    link!(chain.id, owner, other, point, :supports)
    link!(chain.id, owner, evidence, point, :contradicts)
    link!(chain.id, owner, evidence, other, :led_to)
    assert refused(chain.id, owner) == {:unsupported_point, Enum.sort([point.id, other.id])}

    link!(chain.id, owner, evidence, point, :supports)
    assert refused(chain.id, owner) == {:unsupported_point, [other.id]}

    referenced = published_chain!(owner)
    reference = reference!(chain.id, owner, referenced.id)
    link!(chain.id, owner, reference, other, :supports)

    assert {:ok, %{visibility: :public, published_at: %DateTime{}}} = publish(chain.id, owner)
  end

  test "a chain referring to a private chain stays private", %{owner: owner} do
    chain = chain!(owner)
    private = chain!(owner)
    reference = reference!(chain.id, owner, private.id)
    point = point!(chain.id, owner)
    link!(chain.id, owner, reference, point, :supports)

    assert refused(chain.id, owner) == {:private_reference, [private.id]}

    {:ok, _} = publish(private.id, owner)
    assert {:ok, %{visibility: :public}} = publish(chain.id, owner)
  end

  test "a chain is always unpublished, whatever it then holds", %{owner: owner} do
    chain = published_chain!(owner)
    point!(chain.id, owner, %{title: "Unsupported"})
    stored = Research.get_chain!(chain.id, actor: owner)

    assert {:ok, %{visibility: :private, published_at: nil, revision: revision}} =
             Research.unpublish_chain(stored, %{expected_revision: stored.revision}, actor: owner)

    assert revision == stored.revision + 1
  end

  test "a public chain is not published again, nor a private one unpublished", %{owner: owner} do
    chain = published_chain!(owner)
    published = Research.get_chain!(chain.id, actor: owner)

    assert {:error, %Ash.Error.Invalid{errors: [%NoMatchingTransition{target: "public"}]}} =
             Research.publish_chain(published, %{expected_revision: published.revision},
               actor: owner
             )

    assert Research.get_chain!(chain.id, actor: owner) == published
    assert Research.get_revision!(chain.id, published.revision + 1, actor: owner) == nil

    {:ok, private} =
      Research.unpublish_chain(published, %{expected_revision: published.revision}, actor: owner)

    assert {:error, %Ash.Error.Invalid{errors: [%NoMatchingTransition{target: "private"}]}} =
             Research.unpublish_chain(private, %{expected_revision: private.revision},
               actor: owner
             )

    assert Research.get_chain!(chain.id, actor: owner).revision == private.revision
  end

  test "a chain needs its claim", %{owner: owner} do
    assert {:error, %Ash.Error.Invalid{errors: [%{field: :claim}]}} =
             Research.create_chain(%{title: "Port strike"}, actor: owner)

    stored = chain!(owner)

    assert {:error, %Ash.Error.Invalid{errors: [%{field: :claim}]}} =
             Research.edit_chain(stored, %{claim: nil, expected_revision: 0}, actor: owner)
  end

  # Publishes, expecting a refusal; nothing about the chain changes.
  defp refused(chain_id, owner) do
    before = Research.get_chain!(chain_id, actor: owner)

    assert {:error, %Ash.Error.Invalid{errors: [%Refused{code: code, ids: ids}]}} =
             publish(chain_id, owner)

    assert Research.get_chain!(chain_id, actor: owner) == before
    assert Research.get_revision!(chain_id, before.revision + 1, actor: owner) == nil
    {code, Enum.sort(ids)}
  end

  defp published_chain!(owner) do
    chain = chain!(owner)
    point = point!(chain.id, owner)
    evidence = evidence!(chain.id, owner)
    link!(chain.id, owner, evidence, point, :supports)
    {:ok, chain} = publish(chain.id, owner)
    chain
  end
end
