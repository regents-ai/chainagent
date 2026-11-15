defmodule Chainagent.Research.Keep do
  @moduledoc """
  An item of the Lake a person's agent kept for one of their chains, or for none
  (loose), with a one-line `reason`: shown on screen as Kept, on the person's
  Yours page (`ChainagentWeb.YoursLive`).

  A keep is always its owner's alone, whatever its chain's visibility: only they
  and the agents they paired read it. Its reason is never shown to anyone else,
  never copied into a node, never counted, never sent to Jev and never logged
  (the attribute is sensitive, so it is redacted wherever a keep is inspected).

  A person keeps an item once for each chain, and once loose. `kept_by_agent`
  is the paired agent that kept it, nil when the person did.

  - **Keep** (`:keep`): a paired agent keeps an item it may read for one of its
    person's chains or loose. Keeping it again for the same chain answers the
    keep already there (`Once`); one the person removed is refused.
  - **Place** (`:place`): puts the item on the keep's chain as an evidence node
    through the chain's own add (`Chainagent.Research.Node` `:add`), dated by the
    item's published day when known, at the chain's `expected_revision` under the
    same rules as every change, and records the node (`Place`).
  - **Steering**, the person's own: `:review` sets the review state (`:kept` or
    `:approved`); `:remove` sets `:removed`; `:move` takes it to another of their
    chains or loose. Removing or moving a placed keep takes its node off the
    chain through the chain's own remove (`Unplace`); a moved keep waits to be
    placed on its new chain. Each records an entry in the agents' change stream
    (`Chainagent.Research.LakeChange`), so the agent hears of it on its next read.

  A removed keep stays on record, so its agent is told and does not keep the
  item for that chain again. Only the person puts it back (`:review`).

  Each change is told after it commits to the owner's open pages on
  `topic/1`; only the keep's id leaves.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias Chainagent.Research.AgentChange
  alias Chainagent.Research.Keep.{Once, OwnChain, Place, Placeable, Unplace}
  alias Chainagent.Research.LakeChange.Note

  @shown_text "Use letters, numbers and marks you can see."
  @operation_input "A UUID you make for this change. Keep it when retrying: a retry answers the first change and changes nothing, and a UUID already used for another change is refused."
  @expected_input "The chain's revision you read, as chains_get gives it. When the chain has moved on since, nothing changes and the answer is revision_conflict: read it again and decide."
  @reason_input "Why you kept it, one line of up to 300 characters, private to your person. Write what you would be content for the site to hold, never the secret behind it."

  postgres do
    table "research_keeps"
    repo(Chainagent.Repo)

    references do
      reference(:source, index?: true)
      # A chain's keeps go with it.
      reference(:chain, on_delete: :delete, index?: true)
      # A node removed by any change leaves its keep waiting to be placed.
      reference(:node, on_delete: :nilify)
    end

    custom_indexes do
      # A person's keeps in a slice of time (Yours) and newest first (agents).
      index([:owner_id, :inserted_at])
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :reason, :string do
      allow_nil? false
      public? true
      sensitive? true
      constraints min_length: 1, max_length: 300, trim?: true
    end

    attribute :state, :atom,
      allow_nil?: false,
      default: :kept,
      public?: true,
      constraints: [one_of: [:kept, :approved, :removed]]

    timestamps(public?: true)
  end

  relationships do
    belongs_to :owner, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
    end

    belongs_to :source, Chainagent.Research.Source, allow_nil?: false, public?: true
    belongs_to :chain, Chainagent.Research.Chain, public?: true
    belongs_to :node, Chainagent.Research.Node, public?: true
    belongs_to :kept_by_agent, Chainagent.Agents.Agent, public?: true
  end

  identities do
    identity :unique_keep, [:owner_id, :source_id, :chain_id],
      nils_distinct?: false,
      message: "is already kept for that chain"
  end

  actions do
    defaults [:read]

    # The person's keeps kept from `since` to `until`, newest first.
    read :in_slice do
      argument :since, :utc_datetime_usec, allow_nil?: false
      argument :until, :utc_datetime_usec, allow_nil?: false

      filter expr(
               owner_id == ^actor(:human_account_id) and inserted_at >= ^arg(:since) and
                 inserted_at < ^arg(:until)
             )

      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    # The person's keeps, newest first, of one review state when given.
    read :mine do
      argument :state, :atom, constraints: [one_of: [:kept, :approved, :removed]]

      filter expr(
               owner_id == ^actor(:human_account_id) and
                 (is_nil(^arg(:state)) or state == ^arg(:state))
             )

      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    create :keep do
      accept [:source_id, :chain_id, :reason]
      validate match(:reason, RegentFormat.Name.pattern()), message: @shown_text
      change set_attribute(:owner_id, actor(:human_account_id))
      change set_attribute(:kept_by_agent_id, actor(:acting_agent_id))
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      validate OwnChain
      change Once
    end

    update :place do
      accept []
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      require_atomic? false
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      validate Placeable
      change Place
    end

    update :review do
      argument :state, :atom, allow_nil?: false, constraints: [one_of: [:kept, :approved]]
      require_atomic? false
      change set_attribute(:state, arg(:state))
      change {Note, kind: :steered}
    end

    update :remove do
      accept []
      require_atomic? false
      change Unplace
      change set_attribute(:state, :removed)
      change {Note, kind: :steered}
    end

    update :move do
      accept [:chain_id]
      require_atomic? false
      validate OwnChain
      change Unplace
      change {Note, kind: :steered}
    end

    # What every agent surface answers (`AgentChange`, `AgentRead`).
    action :agent_keep, :map do
      argument :source, :uuid,
        allow_nil?: false,
        description: "The Lake item's id, as lake_changes or lake_list gives it."

      argument :chain, :uuid,
        description:
          "Your person's chain you keep it for, as chains_mine gives it; leave it out to keep it loose."

      argument :reason, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description: @reason_input

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :keep}
    end

    action :agent_keep_and_place, :map do
      argument :source, :uuid,
        allow_nil?: false,
        description: "The Lake item's id, as lake_changes or lake_list gives it."

      argument :chain, :uuid,
        allow_nil?: false,
        description:
          "Your person's chain you keep it for and place it on, as chains_mine gives it."

      argument :reason, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description: @reason_input

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :keep_and_place}
    end

    action :agent_place, :map do
      argument :keep, :uuid,
        allow_nil?: false,
        description: "The keep's id, as keeps_keep or keeps_mine gives it."

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :place}
    end

    action :my_keeps, :map do
      argument :state, :atom,
        constraints: [one_of: [:kept, :approved, :removed]],
        description:
          "Only the keeps your person left in this review state: kept, approved or removed."

      argument :limit, :integer,
        constraints: [min: 1, max: 50],
        description: "Keeps a page, 1 to 50; 50 when left out."

      argument :after, :string,
        constraints: [max_length: 2048],
        description: "The previous page's pagination.next_cursor, for more."

      run {Chainagent.Research.AgentRead, read: :my_keeps}
    end
  end

  policies do
    # A keep is its owner's alone: they and the agents they paired read it.
    policy action_type(:read) do
      authorize_if expr(owner_id == ^actor(:human_account_id))
    end

    policy action([:agent_keep, :agent_keep_and_place, :agent_place, :my_keeps]) do
      authorize_if actor_attribute_equals(:role, :agent)
    end

    # An agent keeps for its person; the person or the agent places.
    policy action(:keep) do
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action(:place) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    # Steering is the person's own.
    policy action([:review, :remove, :move]) do
      authorize_if actor_attribute_equals(:role, :human)
    end

    policy action_type([:create, :update]) do
      authorize_if expr(owner_id == ^actor(:human_account_id))
    end
  end

  pub_sub do
    module Phoenix.PubSub
    name Chainagent.PubSub
    prefix "research"
    broadcast_type :broadcast
    publish_all :create, ["keeps", :owner_id], transform: &%{id: &1.data.id}
    publish_all :update, ["keeps", :owner_id], transform: &%{id: &1.data.id}
  end

  @doc "The topic each change to a keep of the account `owner_id` is told on."
  def topic(owner_id), do: "research:keeps:#{owner_id}"
end
