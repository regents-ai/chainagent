defmodule Chainagent.Research.Node do
  @moduledoc """
  One node of a chain, of one of three kinds:

  - **evidence**: something that happened, with a title and at least one source,
    each through a `Chainagent.Research.Citation`. Another report of the same
    event is another citation on the same node, not another node.
  - **point**: a statement the author makes, with a title and no source.
  - **chain**: a reference to another chain, pinned at the revision that chain was
    at when the reference was added. References never form a loop
    (`PinReference`), and a reference grants nothing: the referenced chain is read
    under its own rules.

  `event_on` is the date the node is drawn on, only when someone gave one; it is
  never taken from when the node was added. `inserted_at` is when the site learned
  of the node, `added_by` the owner it was added for and `via_agent` the paired
  agent that added it, nil when the owner did. A node the owner took from someone
  else's suggestion or dispute is credited to them: `contributed_by` and
  `contributed_via_agent` (`Chainagent.Research.Changes.Credit`). A change of
  `event_on` that would make a `led_to` link point backward is refused
  (`KeepLedToForward`).

  Each add, edit and removal is one change to the chain (`Chainagent.Research`):
  it names the chain's `expected_revision` and records one revision. A new node
  may bring one link from itself to a node already in the chain (`link`), in the
  same revision. Removing a node removes its citations and its links with it.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Chainagent.Research.AgentChange
  alias Chainagent.Research.Changes.{Credit, RecordRevision, TakeTurn}
  alias Chainagent.Research.Node.{KeepLedToForward, PinReference}

  @shown_text "Use letters, numbers and marks you can see."

  # The words every agent tool gives the inputs it shares.
  @chain_input "The chain's id, as chains_list, chains_mine or chains_create gives it."
  @node_input "The node's id, as chains_get gives it."
  @title_input "What happened or what you say, one line of up to 300 characters."
  @comment_input "More about the node, up to 5,000 characters."
  @event_on_input "The day it happened (YYYY-MM-DD), never the day you found it. Leave it out when nobody knows."
  @expected_input "The chain's revision you read, as chains_get gives it. When the chain has moved on since, nothing changes and the answer is revision_conflict: read it again and decide."
  @reason_input "Why you made the change, up to 500 characters, kept with the chain's history."
  @operation_input "A UUID you make for this change. Keep it when retrying: a retry answers the first change and changes nothing, and a UUID already used for another change is refused."

  postgres do
    table "research_nodes"
    repo(Chainagent.Repo)

    references do
      reference(:chain, index?: true)
      reference(:referenced_chain, index?: true)
    end

    check_constraints do
      check_constraint(:kind, "research_nodes_kind",
        check: "kind IN ('evidence', 'point', 'chain')"
      )

      check_constraint(:title, "research_nodes_titled",
        check: "kind = 'chain' OR title IS NOT NULL"
      )

      check_constraint(:referenced_chain_id, "research_nodes_reference",
        check:
          "(kind = 'chain') = (referenced_chain_id IS NOT NULL) AND (kind = 'chain') = (referenced_revision IS NOT NULL)"
      )

      check_constraint(:referenced_chain_id, "research_nodes_not_self_reference",
        check: "referenced_chain_id <> chain_id"
      )
    end

    custom_indexes do
      # The pair a link's ends match, so both ends of a link are in its chain.
      index([:id, :chain_id], unique: true)
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :kind, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:evidence, :point, :chain]]

    attribute :title, :string, public?: true, constraints: [max_length: 300]
    attribute :comment, :string, public?: true, constraints: [max_length: 5000]
    attribute :event_on, :date, public?: true
    attribute :referenced_revision, :integer, public?: true
    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :chain, Chainagent.Research.Chain do
      allow_nil? false
      public? true
      attribute_writable? true
    end

    belongs_to :referenced_chain, Chainagent.Research.Chain do
      public? true
      attribute_writable? true
    end

    belongs_to :added_by, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
    end

    belongs_to :via_agent, Chainagent.Agents.Agent, public?: true

    belongs_to :contributed_by, Chainagent.Accounts.HumanAccount, attribute_type: :integer
    belongs_to :contributed_via_agent, Chainagent.Agents.Agent, public?: true

    # In the order they were added, as a revision's snapshot lists them.
    has_many :citations, Chainagent.Research.Citation do
      public? true
      sort inserted_at: :asc, id: :asc
    end

    # The links that start at this node; a new node brings one through `:add`.
    has_many :links_from, Chainagent.Research.Link, destination_attribute: :from_node_id
    has_many :disputes, Chainagent.Research.Dispute
  end

  calculations do
    # How others see the person it is credited to, nil when nobody (`Person`).
    calculate :contributor, :map, {Chainagent.Research.Person, field: :contributed_by_id},
      public?: true
  end

  aggregates do
    count :open_dispute_count, :disputes do
      filter expr(state == :open)
      public? true
    end
  end

  actions do
    defaults [:read]

    create :add do
      primary? true
      accept [:chain_id, :kind, :title, :comment, :event_on, :referenced_chain_id]
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      argument :reason, :string, constraints: [max_length: 500]

      # An evidence node's sources, each found or added (`Chainagent.Research.Source`).
      argument :sources, {:array, :map},
        constraints: [
          min_length: 1,
          max_length: 20,
          items: [
            fields: [
              url: [type: :string, allow_nil?: false],
              title: [type: :string, allow_nil?: false],
              publisher: [type: :string],
              published_on: [type: :date],
              first_hand: [type: :boolean]
            ]
          ]
        ]

      # One link from the new node to a node already in the chain, kept by the
      # chain's rules (`Chainagent.Research.Link` `:for_new_node`).
      argument :link, :map,
        constraints: [
          fields: [
            chain_id: [type: :uuid, allow_nil?: false],
            to_node_id: [type: :uuid, allow_nil?: false],
            relation: [
              type: :atom,
              allow_nil?: false,
              constraints: [one_of: [:led_to, :supports, :contradicts, :related]]
            ]
          ]
        ]

      validate present(:title), where: [attribute_does_not_equal(:kind, :chain)]
      validate present(:sources), where: [attribute_equals(:kind, :evidence)]
      validate absent(:sources), where: [attribute_does_not_equal(:kind, :evidence)]
      validate present(:referenced_chain_id), where: [attribute_equals(:kind, :chain)]
      validate absent(:referenced_chain_id), where: [attribute_does_not_equal(:kind, :chain)]
      validate match(:title, RegentFormat.Name.pattern()), message: @shown_text
      validate match(:comment, RegentFormat.Text.pattern()), message: @shown_text
      validate match(:reason, RegentFormat.Text.pattern()), message: @shown_text

      change set_attribute(:added_by_id, actor(:human_account_id))
      change set_attribute(:via_agent_id, actor(:acting_agent_id))
      change Credit
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change TakeTurn
      change PinReference, where: [attribute_equals(:kind, :chain)]

      change manage_relationship(:sources, :citations,
               type: :create,
               on_no_match: {:create, :for_new_node}
             )

      change manage_relationship(:link, :links_from,
               type: :create,
               on_no_match: {:create, :for_new_node}
             )

      change RecordRevision
    end

    update :edit do
      primary? true
      accept [:title, :comment, :event_on]
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      argument :reason, :string, constraints: [max_length: 500]
      require_atomic? false

      validate present(:title), where: [attribute_does_not_equal(:kind, :chain)]

      validate match(:title, RegentFormat.Name.pattern()),
        message: @shown_text,
        where: changing(:title)

      validate match(:comment, RegentFormat.Text.pattern()),
        message: @shown_text,
        where: changing(:comment)

      validate match(:reason, RegentFormat.Text.pattern()), message: @shown_text

      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change TakeTurn
      change KeepLedToForward, where: [changing(:event_on)]
      change RecordRevision
    end

    destroy :remove do
      primary? true
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      argument :reason, :string, constraints: [max_length: 500]
      require_atomic? false
      validate match(:reason, RegentFormat.Text.pattern()), message: @shown_text
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change TakeTurn
      change RecordRevision
    end

    # An agent's changes, as every agent surface answers them (`AgentChange`).
    action :agent_add_evidence, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :title, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description: @title_input

      argument :comment, :string, constraints: [max_length: 5000], description: @comment_input
      argument :event_on, :date, description: @event_on_input

      argument :sources, {:array, :map},
        allow_nil?: false,
        constraints: [
          min_length: 1,
          max_length: 20,
          items: [
            fields: [
              url: [
                type: :string,
                allow_nil?: false,
                description: "The full http or https link."
              ],
              title: [
                type: :string,
                allow_nil?: false,
                description: "The source's own title."
              ],
              publisher: [type: :string, description: "Who published it."],
              published_on: [type: :date, description: "The day it was published (YYYY-MM-DD)."],
              first_hand: [
                type: :boolean,
                description: "true when the source saw the event itself."
              ]
            ]
          ]
        ],
        description:
          "The reports of this one event, 1 to 20. Another report of the same event belongs on the same node (chains_add_source), never on a new one."

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :add_evidence}
    end

    action :agent_add_point, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :title, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description: "The point you make, one line of up to 300 characters."

      argument :comment, :string, constraints: [max_length: 5000], description: @comment_input
      argument :event_on, :date, description: @event_on_input

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :add_point}
    end

    action :agent_add_reference, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :referenced_chain_id, :uuid,
        allow_nil?: false,
        description:
          "The id of the chain this one builds on, pinned at its revision now. It must be one you can read."

      argument :comment, :string, constraints: [max_length: 5000], description: @comment_input
      argument :event_on, :date, description: @event_on_input

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :add_reference}
    end

    action :agent_edit_node, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input
      argument :node, :uuid, allow_nil?: false, description: @node_input

      argument :title, :string,
        constraints: [max_length: 300],
        description: "A new title, one line of up to 300 characters; left as it is when left out."

      argument :comment, :string,
        constraints: [max_length: 5000],
        description: "A new comment, up to 5,000 characters; null removes it."

      argument :event_on, :date,
        description:
          "The day it happened (YYYY-MM-DD), never the day you found it; null removes it."

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :edit_node}
    end

    action :agent_remove_node, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input
      argument :node, :uuid, allow_nil?: false, description: @node_input

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :remove_node}
    end
  end

  policies do
    # Each reads and writes the chain under the rules below, as the agent.
    policy action([
             :agent_add_evidence,
             :agent_add_point,
             :agent_add_reference,
             :agent_edit_node,
             :agent_remove_node
           ]) do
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

    policy action_type([:create, :update, :destroy]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    # On an add, checked against the row written, inside the add's transaction.
    policy action_type([:create, :update, :destroy]) do
      authorize_if expr(chain.owner_id == ^actor(:human_account_id))
    end
  end
end
