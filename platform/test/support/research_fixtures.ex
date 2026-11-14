defmodule Chainagent.ResearchFixtures do
  @moduledoc """
  What the chain tests act as and build with: a signed-in person, an agent paired
  with one, each made the way the site makes them, and chains filled through the
  domain's own actions, each change sent at the chain's current revision.
  """

  alias Chainagent.{Accounts, Agents, Repo, Research}
  alias Chainagent.Actors.{Agent, Human, System}

  @doc "A new signed-in person: `{actor, account}`."
  def person do
    wallet = wallet()

    account =
      Accounts.register_verified!(
        "did:privy:research-" <> Ecto.UUID.generate(),
        wallet,
        [wallet],
        actor: %System{}
      )

    {Human.for_account(account), account}
  end

  @doc "A new agent paired with `account`, acting for it."
  def paired_agent(account) do
    wallet = wallet()
    person = %RegentAgents.Person{privy_user_id: account.privy_user_id}
    code = RegentAgents.issue_pairing_code!(actor: person)
    RegentAgents.pair_agent!(code.code, "Agent", :codex, actor: %RegentAgents.Agent{wallet: wallet})
    record = Agents.sign_in_agent!(wallet, actor: %System{})
    {:ok, pairing} = RegentAgents.Authority.resolve(Repo, wallet)
    Agent.paired(record, account, pairing, Ecto.UUID.generate())
  end

  @doc "A new private chain owned by `actor`."
  def chain!(actor, attrs \\ %{}) do
    %{title: "Port strike", claim: "The port strike raised prices."}
    |> Map.merge(attrs)
    |> Research.create_chain!(actor: actor)
  end

  @doc "The revision `chain_id` is at now."
  def revision(chain_id), do: Research.get_chain!(chain_id, authorize?: false).revision

  @doc "Adds a node at the chain's current revision. Evidence gets one source unless given some."
  def node!(chain_id, actor, attrs) do
    attrs =
      case attrs do
        %{kind: :evidence, sources: _} -> attrs
        %{kind: :evidence} -> Map.put(attrs, :sources, [source()])
        _ -> attrs
      end

    Research.add_node!(chain_id, Map.put(attrs, :expected_revision, revision(chain_id)),
      actor: actor
    )
  end

  def point!(chain_id, actor, attrs \\ %{}),
    do: node!(chain_id, actor, Map.merge(%{kind: :point, title: "Prices rose"}, attrs))

  def evidence!(chain_id, actor, attrs \\ %{}),
    do: node!(chain_id, actor, Map.merge(%{kind: :evidence, title: "The strike began"}, attrs))

  def reference!(chain_id, actor, referenced_id),
    do: node!(chain_id, actor, %{kind: :chain, referenced_chain_id: referenced_id})

  @doc "Adds a link at the chain's current revision, answering `{:ok, link}` or `{:error, error}`."
  def link(chain_id, actor, from, to, relation) do
    Research.add_link(
      chain_id,
      %{
        from_node_id: from.id,
        to_node_id: to.id,
        relation: relation,
        expected_revision: revision(chain_id)
      },
      actor: actor
    )
  end

  def link!(chain_id, actor, from, to, relation) do
    {:ok, link} = link(chain_id, actor, from, to, relation)
    link
  end

  @doc "Publishes the chain at its current revision, answering `{:ok, chain}` or `{:error, error}`."
  def publish(chain_id, actor) do
    chain = Research.get_chain!(chain_id, actor: actor)
    Research.publish_chain(chain, %{expected_revision: chain.revision}, actor: actor)
  end

  @doc "A source as a new evidence node or citation names it."
  def source(attrs \\ %{}) do
    Map.merge(
      %{url: "https://news.example.com/" <> Ecto.UUID.generate(), title: "Strike report"},
      attrs
    )
  end

  defp wallet, do: "0x" <> Base.encode16(:crypto.strong_rand_bytes(20), case: :lower)
end
