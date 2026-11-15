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

  alias Chainagent.Research.AgentChange
  alias Chainagent.Research.Changes.{RecordRevision, ReturnExisting, TakeTurn}
  alias Chainagent.Research.Citation.{FindSource, KeepOne, OnEvidence}

  # The words every agent tool gives the inputs it shares.
  @chain_input "The chain's id, as chains_list, chains_mine or chains_create gives it."
  @expected_input "The chain's revision you read, as chains_get gives it. When the chain has moved on since, nothing changes and the answer is revision_conflict: read it again and decide."
  @reason_input "Why you made the change, up to 500 characters, kept with the chain's history."
  @operation_input "A UUID you make for this change. Keep it when retrying: a retry answers the first change and changes nothing, and a UUID already used for another change is refused."

  postgres do
    table "research_citations"
    repo(Chainagent.Repo)

    references do
      reference(:node, on_delete: :delete)
      reference(:source, index?: true)
    end

    custom_indexes do
      # The Feed's slices: the placements made in an hour, a day or a week.
      index([:inserted_at])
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

  calculations do
    # The chain the citing node is in, and the person whose chain it is, so a
    # source counts the chains and the people placing it.
    calculate :chain_id, :uuid, expr(node.chain_id)
    calculate :owner_id, :integer, expr(node.chain.owner_id)

    # When the placement counts on the Feed: when it was made, or when its chain
    # was published if that came later; nil while the chain is private.
    calculate :counted_at,
              :utc_datetime_usec,
              expr(
                if inserted_at > node.chain.published_at,
                  do: inserted_at,
                  else: node.chain.published_at
              )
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
      change {Chainagent.Research.LakeChange.Enter, from: :citation}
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
      change {Chainagent.Research.LakeChange.Enter, from: :citation}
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

    # An agent's changes, as every agent surface answers them (`AgentChange`).
    action :agent_add_source, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :node, :uuid,
        allow_nil?: false,
        description: "The evidence node's id, as chains_get gives it."

      argument :url, :string,
        allow_nil?: false,
        constraints: [max_length: 2048],
        description: "The full http or https link of another report of the node's event."

      argument :title, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description: "The source's own title."

      argument :publisher, :string,
        constraints: [max_length: 200],
        description: "Who published it."

      argument :published_on, :date, description: "The day it was published (YYYY-MM-DD)."
      argument :first_hand, :boolean, description: "true when the source saw the event itself."

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :add_source}
    end

    action :agent_remove_source, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :citation, :uuid,
        allow_nil?: false,
        description: "The citation's id, as chains_get gives it on the node's citations."

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :remove_source}
    end
  end

  policies do
    # Each reads and writes the chain under the rules below, as the agent.
    policy action([:agent_add_source, :agent_remove_source]) do
      authorize_if actor_attribute_equals(:role, :agent)
    end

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
