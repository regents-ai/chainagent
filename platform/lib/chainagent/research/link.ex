defmodule Chainagent.Research.Link do
  @moduledoc """
  A link from one node of a chain to another node of the same chain:

  - `led_to`: cause to effect;
  - `supports`, `contradicts`, `related`: how one node bears on another.

  The database holds the rules it can: no link from a node to itself, both ends
  in the link's chain (each end's foreign key matches the node and the chain
  together), and one link for each pair of ends and relation, so adding an
  identical link answers the one already there
  (`Chainagent.Research.Changes.ReturnExisting`).

  `CheckEnds` holds the rest, with the chain locked: a `led_to` link never points
  from a later date to an earlier one, and `led_to` links never form a loop.

  Each add and removal is one change to the chain (`Chainagent.Research`), and a
  new node may bring one link from itself in its own change (`:for_new_node`). A
  link the owner took from someone else's suggestion is credited to them
  (`contributed_by`, `Chainagent.Research.Changes.Credit`).
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Chainagent.Research.AgentChange
  alias Chainagent.Research.Changes.{Credit, RecordRevision, ReturnExisting, TakeTurn}
  alias Chainagent.Research.Link.CheckEnds

  # The words every agent tool gives the inputs it shares.
  @chain_input "The chain's id, as chains_list, chains_mine or chains_create gives it."
  @expected_input "The chain's revision you read, as chains_get gives it. When the chain has moved on since, nothing changes and the answer is revision_conflict: read it again and decide."
  @reason_input "Why you made the change, up to 500 characters, kept with the chain's history."
  @operation_input "A UUID you make for this change. Keep it when retrying: a retry answers the first change and changes nothing, and a UUID already used for another change is refused."

  postgres do
    table "research_links"
    repo(Chainagent.Repo)

    references do
      reference(:chain, index?: true)

      reference(:from_node,
        match_with: [chain_id: :chain_id],
        match_type: :full,
        on_delete: :delete
      )

      reference(:to_node,
        match_with: [chain_id: :chain_id],
        match_type: :full,
        on_delete: :delete,
        index?: true
      )
    end

    check_constraints do
      check_constraint(:to_node_id, "research_links_not_to_itself",
        check: "from_node_id <> to_node_id"
      )

      check_constraint(:relation, "research_links_relation",
        check: "relation IN ('led_to', 'supports', 'contradicts', 'related')"
      )
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :relation, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:led_to, :supports, :contradicts, :related]]

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :chain, Chainagent.Research.Chain do
      allow_nil? false
      public? true
      attribute_writable? true
    end

    belongs_to :from_node, Chainagent.Research.Node do
      allow_nil? false
      public? true
      attribute_writable? true
    end

    belongs_to :to_node, Chainagent.Research.Node do
      allow_nil? false
      public? true
      attribute_writable? true
    end

    # Who sent it in, when the owner took it from someone else (`Credit`).
    belongs_to :contributed_by, Chainagent.Accounts.HumanAccount, attribute_type: :integer
    belongs_to :contributed_via_agent, Chainagent.Agents.Agent, public?: true

    has_many :disputes, Chainagent.Research.Dispute
  end

  calculations do
    calculate :contributor, :map, {Chainagent.Research.Person, field: :contributed_by_id},
      public?: true
  end

  aggregates do
    count :open_dispute_count, :disputes do
      filter expr(state == :open)
      public? true
    end
  end

  identities do
    identity :unique_link, [:from_node_id, :to_node_id, :relation]
  end

  actions do
    defaults [:read]

    create :add do
      primary? true
      accept [:chain_id, :from_node_id, :to_node_id, :relation]
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      argument :reason, :string, constraints: [max_length: 500]

      validate match(:reason, RegentFormat.Text.pattern()),
        message: "Use letters, numbers and marks you can see."

      validate fn changeset, _context ->
        from = Ash.Changeset.get_attribute(changeset, :from_node_id)

        if from && from == Ash.Changeset.get_attribute(changeset, :to_node_id),
          do: {:error, field: :to_node_id, message: "Link two different nodes."},
          else: :ok
      end

      change Credit
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change {ReturnExisting, fields: [:chain_id, :from_node_id, :to_node_id, :relation]}
      change TakeTurn
      change CheckEnds
      change RecordRevision
    end

    # The link a new node brings from itself, written with the node and recorded in
    # its revision (`Chainagent.Research.Node` `:add`).
    create :for_new_node do
      accept [:chain_id, :to_node_id, :relation]
      change Credit
      change CheckEnds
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
      change RecordRevision
    end

    # An agent's changes, as every agent surface answers them (`AgentChange`).
    action :agent_add_link, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :from_node_id, :uuid,
        allow_nil?: false,
        description: "The node the link starts at: for led_to, the cause."

      argument :to_node_id, :uuid,
        allow_nil?: false,
        description: "The node the link ends at: for led_to, the effect."

      argument :relation, :atom,
        allow_nil?: false,
        constraints: [one_of: [:led_to, :supports, :contradicts, :related]],
        description:
          "led_to only for cause to effect, never from a later day to an earlier one; supports or contradicts for how one node bears on another; related for anything else."

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :add_link}
    end

    action :agent_remove_link, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :link, :uuid,
        allow_nil?: false,
        description: "The link's id, as chains_get gives it."

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :remove_link}
    end
  end

  policies do
    # Each reads and writes the chain under the rules below, as the agent.
    policy action([:agent_add_link, :agent_remove_link]) do
      authorize_if actor_attribute_equals(:role, :agent)
    end

    policy [action_type(:read), actor_attribute_equals(:role, :agent)] do
      authorize_if expr(chain.visibility == :public)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action_type(:read) do
      authorize_if expr(chain.visibility == :public)
      authorize_if expr(chain.owner_id == ^actor(:human_account_id))
    end

    policy action_type([:create, :destroy]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    # On an add, checked against the row written, inside the add's transaction.
    policy action_type([:create, :destroy]) do
      authorize_if expr(chain.owner_id == ^actor(:human_account_id))
    end

    policy action(:for_new_node) do
      authorize_if accessing_from(Chainagent.Research.Node, :links_from)
    end
  end
end
