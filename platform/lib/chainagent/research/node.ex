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
  agent that added it, nil when the owner did. A change of `event_on` that would
  make a `led_to` link point backward is refused (`KeepLedToForward`).

  Each add, edit and removal is one change to the chain (`Chainagent.Research`):
  it names the chain's `expected_revision` and records one revision. Removing a
  node removes its citations and its links with it.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Chainagent.Research.Changes.{RecordRevision, TakeTurn}
  alias Chainagent.Research.Node.{KeepLedToForward, PinReference}

  @shown_text "Use letters, numbers and marks you can see."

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

    # In the order they were added, as a revision's snapshot lists them.
    has_many :citations, Chainagent.Research.Citation do
      public? true
      sort inserted_at: :asc, id: :asc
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
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change TakeTurn
      change PinReference, where: [attribute_equals(:kind, :chain)]

      change manage_relationship(:sources, :citations,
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
  end

  policies do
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
