defmodule Chainagent.Research.KeepFoundTest do
  # Invariant: a chain's owner, in person or through an agent they paired, keeps
  # a found page for that chain with its bearing and places it, in one change:
  # - its page becomes a source (found when the site has it), it is kept, and it
  #   is placed as an evidence node titled and dated by the event, citing the
  #   page, at one new revision;
  # - a stale revision, someone else's chain or a page already kept for that
  #   chain writes nothing at all.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures

  alias Chainagent.Actors.{Agent, System}
  alias Chainagent.{Agents, Research}
  alias Chainagent.Research.{Conflict, Refused}

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    {person, account} = person()
    %{person: person, account: account, chain: chain!(person)}
  end

  test "a find is kept and placed at one new revision, for each bearing", ctx do
    agent = paired_agent(ctx.account)

    for {bearing, actor, at} <- [
          {:supports, ctx.person, 0},
          {:contradicts, agent, 1},
          {:neither, ctx.person, 2}
        ] do
      find =
        find(ctx.chain, %{
          bearing: bearing,
          expected_revision: at,
          url: "https://news.example.com/strike-#{bearing}"
        })

      assert {:ok, keep} = Research.keep_found(find, actor: actor)
      assert revision(ctx.chain.id) == at + 1

      assert {keep.chain_id, keep.bearing, keep.state, keep.reason, keep.kept_by_agent_id} ==
               {ctx.chain.id, bearing, :kept, find.reason, actor.acting_agent_id}

      node = Research.get_node!(keep.node_id, actor: ctx.person, load: [citations: :source])

      assert {node.chain_id, node.kind, node.title, node.event_on} ==
               {ctx.chain.id, :evidence, find.title, find.on}

      assert [%{source: source}] = node.citations
      assert source.id == keep.source_id

      assert {source.url, source.title, source.publisher, source.published_on} ==
               {find.url, find.page_title, find.publisher, find.on}
    end
  end

  test "a page the site has already is found, not made again", ctx do
    {:ok, _first} = Research.keep_found(find(ctx.chain, %{}), actor: ctx.person)
    other = chain!(ctx.person)

    find = find(other, %{url: "https://news.example.com/strike?utm_source=feed"})
    existing = Research.get_source_by_url!(find(other, %{}).url, actor: %System{})

    assert {:ok, keep} = Research.keep_found(find, actor: ctx.person)
    assert keep.source_id == existing.id
  end

  test "a stale revision writes nothing", ctx do
    point!(ctx.chain.id, ctx.person)
    find = find(ctx.chain, %{expected_revision: 0})

    assert {:error, %Ash.Error.Invalid{errors: [%Conflict{revision: 1}]}} =
             Research.keep_found(find, actor: ctx.person)

    assert nothing_written(ctx, find)
  end

  test "only the chain's owner and the agents they paired keep a find for it", ctx do
    {stranger, stranger_account} = person()
    public = chain!(ctx.person)
    {:ok, _public} = publish(public.id, ctx.person)
    wallet = "0x" <> Base.encode16(:crypto.strong_rand_bytes(20), case: :lower)
    unpaired = Agent.for_agent(Agents.sign_in_agent!(wallet, actor: %System{}))

    for actor <- [stranger, paired_agent(stranger_account), unpaired],
        chain <- [ctx.chain, public] do
      find = find(chain, %{expected_revision: revision(chain.id)})

      assert {:error, %Ash.Error.Invalid{errors: [%Refused{code: :not_chain_owner}]}} =
               Research.keep_found(find, actor: actor)
    end

    assert nothing_written(ctx, find(ctx.chain, %{}))
    assert revision(public.id) == 1
  end

  test "a page already kept for the chain is refused, and nothing else changes", ctx do
    {:ok, kept} = Research.keep_found(find(ctx.chain, %{}), actor: ctx.person)

    assert {:error, %Ash.Error.Invalid{errors: [%{field: :owner_id}]}} =
             Research.keep_found(
               find(ctx.chain, %{title: "Told again", expected_revision: 1}),
               actor: ctx.person
             )

    assert revision(ctx.chain.id) == 1

    assert {:ok, %{results: [%{id: id}]}} =
             Research.list_my_keeps(%{}, page: [limit: 5], actor: ctx.person)

    assert id == kept.id
  end

  defp find(chain, attrs) do
    Map.merge(
      %{
        chain_id: chain.id,
        bearing: :supports,
        reason: "The strike is where the price move began",
        url: "https://news.example.com/strike",
        page_title: "Strike begins at the port",
        publisher: "Harbour Post",
        title: "Dock workers walked out",
        on: ~D[2026-11-02],
        expected_revision: 0
      },
      attrs
    )
  end

  defp nothing_written(ctx, find) do
    assert {:ok, %{results: []}} =
             Research.list_my_keeps(%{}, page: [limit: 5], actor: ctx.person)

    assert Research.get_source_by_url(find.url, actor: %System{}) == {:ok, nil}
    true
  end
end
