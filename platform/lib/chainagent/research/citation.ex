defmodule Chainagent.Research.Citation do
  @moduledoc """
  An evidence node citing one source: `first_hand` when the source saw the event
  itself, `added_by` the owner it was added for and `via_agent` the paired agent
  that added it, nil when the owner did. A node cites each source once, and adding
  a source the node already cites answers that citation
  (`Chainagent.Research.Changes.ReturnExisting`).

  Only evidence cites sources (`OnEvidence`), and an evidence node keeps at least
  one (`KeepOne`). An evidence node's first sources come with it
  (`:for_new_node`, reached only from `Chainagent.Research.Node` `:add`); each
  later one is its own change to the chain, as is each removal.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Chainagent.Research.Changes.{RecordRevision, ReturnExisting, TakeTurn}
  alias Chainagent.Research.Citation.{FindSource, KeepOne, OnEvidence}

  postgres do
    table "research_citations"
    repo(Chainagent.Repo)

    references do
      reference(:node, on_delete: :delete)
      reference(:source, index?: true)
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :first_hand, :boolean, allow_nil?: false, default: false, public?: true
    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :node, Chainagent.Research.Node do
      allow_nil? false
      public? true
      attribute_writable? true
    end

    belongs_to :source, Chainagent.Research.Source do
      allow_nil? false
      public? true
    end

    belongs_to :added_by, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
    end

    belongs_to :via_agent, Chainagent.Agents.Agent, public?: true
  end

  identities do
    identity :unique_citation, [:node_id, :source_id]
  end

  actions do
    defaults [:read]

    create :add do
      primary? true
      accept [:node_id, :first_hand]
      argument :url, :string, allow_nil?: false
      argument :title, :string, allow_nil?: false
      argument :publisher, :string
      argument :published_on, :date
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      argument :reason, :string, constraints: [max_length: 500]

      validate match(:reason, RegentFormat.Text.pattern()),
        message: "Use letters, numbers and marks you can see."

      change set_attribute(:added_by_id, actor(:human_account_id))
      change set_attribute(:via_agent_id, actor(:acting_agent_id))
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change OnEvidence
      change FindSource
      change {ReturnExisting, fields: [:node_id, :source_id]}
      change TakeTurn
      change RecordRevision
    end

    # One of a new evidence node's sources, written with the node and recorded in
    # its revision.
    create :for_new_node do
      accept [:first_hand]
      argument :url, :string, allow_nil?: false
      argument :title, :string, allow_nil?: false
      argument :publisher, :string
      argument :published_on, :date

      change set_attribute(:added_by_id, actor(:human_account_id))
      change set_attribute(:via_agent_id, actor(:acting_agent_id))
      change FindSource
    end

    destroy :remove do
      primary? true
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      argument :reason, :string, constraints: [max_length: 500]
      require_atomic? false

      validate match(:reason, RegentFormat.Text.pattern()),
        message: "Use letters, numbers and marks you can see."

      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change TakeTurn
      change KeepOne
      change RecordRevision
    end
  end

  policies do
    policy [action_type(:read), actor_attribute_equals(:role, :agent)] do
      authorize_if expr(node.chain.visibility == :public)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action_type(:read) do
      authorize_if expr(node.chain.visibility == :public)
      authorize_if expr(node.chain.owner_id == ^actor(:human_account_id))
    end

    policy action_type([:create, :destroy]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    # On an add, checked against the row written, inside the add's transaction.
    policy action_type([:create, :destroy]) do
      authorize_if expr(node.chain.owner_id == ^actor(:human_account_id))
    end

    policy action(:for_new_node) do
      authorize_if accessing_from(Chainagent.Research.Node, :citations)
    end
  end
end
