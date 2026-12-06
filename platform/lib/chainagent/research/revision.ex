defmodule Chainagent.Research.Revision do
  @moduledoc """
  One accepted change to a chain: the chain's revision `number` after it, who made
  it (`changed_by`, and `via_agent` when a paired agent acted), the `reason` they
  gave, and a `snapshot` of the chain as the change left it
  (`Chainagent.Research.Revision.Snapshot`).

  Each is written in the transaction of the change it records
  (`Chainagent.Research.Changes.RecordRevision`), never afterwards, and the
  database holds one per chain and number. Revisions are never changed or
  removed. A chain's owner and their paired agents read every revision; other
  readers of a public chain see only revisions whose snapshot was public, so
  pre-publication private draft history stays private.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "research_revisions"
    repo(Chainagent.Repo)
  end

  attributes do
    uuid_primary_key :id
    attribute :number, :integer, allow_nil?: false, public?: true
    attribute :reason, :string, public?: true, constraints: [max_length: 500]
    attribute :snapshot, :map, allow_nil?: false, public?: true
    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :chain, Chainagent.Research.Chain do
      allow_nil? false
      public? true
      attribute_writable? true
    end

    belongs_to :changed_by, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
    end

    belongs_to :via_agent, Chainagent.Agents.Agent, public?: true
  end

  identities do
    identity :number, [:chain_id, :number]
  end

  actions do
    defaults [:read]

    # A chain's revisions, newest first.
    read :for_chain do
      argument :chain_id, :uuid, allow_nil?: false
      filter expr(chain_id == ^arg(:chain_id))
      prepare build(sort: [number: :desc])
      pagination keyset?: true, required?: true, default_limit: 20, max_page_size: 50
    end

    # Reached only from `Chainagent.Research.Changes.RecordRevision`, inside the
    # change it records.
    create :record do
      accept [:chain_id, :reason]
      change set_attribute(:changed_by_id, actor(:human_account_id))
      change set_attribute(:via_agent_id, actor(:acting_agent_id))
      change Chainagent.Research.Revision.Snapshot
    end

    # A page of a chain's revisions, as every agent surface answers it
    # (`Chainagent.Research.AgentRead`).
    action :chain_revisions, :map do
      argument :chain, :uuid,
        allow_nil?: false,
        description: "The chain's id, as chains_list, chains_mine or chains_create gives it."

      argument :limit, :integer,
        constraints: [min: 1, max: 50],
        description: "Revisions a page, 1 to 50; 20 when left out."

      argument :after, :string,
        constraints: [max_length: 2048],
        description: "The previous page's pagination.next_cursor, for older revisions."

      run {Chainagent.Research.AgentRead, read: :chain_revisions}
    end
  end

  policies do
    # Reads the chain and its revisions under the rules below, as the agent.
    policy action(:chain_revisions) do
      authorize_if actor_attribute_equals(:role, :agent)
    end

    policy [action_type(:read), actor_attribute_equals(:role, :agent)] do
      authorize_if expr(
                     chain.visibility == :public and
                       fragment("(? -> 'chain' ->> 'visibility') = 'public'", snapshot)
                   )

      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action_type(:read) do
      authorize_if expr(
                     chain.visibility == :public and
                       fragment("(? -> 'chain' ->> 'visibility') = 'public'", snapshot)
                   )

      authorize_if expr(chain.owner_id == ^actor(:human_account_id))
    end

    policy action_type(:create) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    # Checked against the row written, inside the change's transaction.
    policy action_type(:create) do
      authorize_if expr(chain.owner_id == ^actor(:human_account_id))
    end
  end
end
