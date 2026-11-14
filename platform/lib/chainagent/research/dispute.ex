defmodule Chainagent.Research.Dispute do
  @moduledoc """
  A source put against one node or one link of a public chain (`node` or
  `link`, never both): the source (`source`) and one line of `reason` saying
  what it contradicts. It disputes what the chain says, never the person who
  wrote it.

  Every dispute records who sent it (`disputed_by`, and `via_agent` when an
  agent sent it for them) and the chain's revision it was made against
  (`chain_revision`). Anyone signed in, or any paired agent, may dispute a public
  chain. Each writer is held to `dispute` a day and `dispute_chain` a day on one
  chain (`Chainagent.Limits`).

  A dispute never changes the chain by itself. It is `open` until it is settled
  once:

  - `:accept`, by the owner or an agent they paired, adds the dispute's source
    to the chain as an evidence node with a `contradicts` link to the disputed
    node, or to the disputed link's `to` node (`Apply`), in the same transaction
    as its new state and as one normal revision, credited to the person who sent
    it. The owner may give the new node its title and date. A change the chain's
    rules refuse writes nothing, the dispute stays open, and the refusal is
    answered (`Chainagent.Research.Refused`).
  - `:reply`, by the owner or an agent they paired, answers it with one line and
    optionally one evidence node of the chain that answers it (`answer_node`);
    it is then `answered`.
  - `:withdraw`, by the person who sent it, takes it back; it is then
    `withdrawn`.

  An answer to one no longer open is refused (`Chainagent.Research.StillOpen`).
  A dispute whose node or link has since been removed says so
  (`target_removed`): it is no longer open, nobody answers or withdraws it, and
  it stays readable.

  A chain's disputes are read with the chain: by anyone while it is public, by
  its owner and their paired agents while it is private. Each change is told to
  the pages open on the chain (`Chainagent.Research.Chain.topic/1`).
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias Chainagent.Limits.LimitWrites
  alias Chainagent.Research.{AgentChange, AgentRead, StillOpen}
  alias Chainagent.Research.Dispute.{Answered, Apply, Present, Raised}

  @shown_text "Use letters, numbers and marks you can see."

  # The words every agent tool gives the inputs it shares.
  @chain_input "The chain's id, as chains_list or chains_get gives it."
  @dispute_input "The dispute's id, as chains_disputes gives it."
  @reason_input "What the source contradicts, one line of up to 300 characters. The owner reads it before answering."
  @url_input "The source's full http or https link: what shows the node or link is wrong."
  @title_input "The source's own title."
  @publisher_input "Who published it."
  @published_on_input "The day it was published (YYYY-MM-DD)."
  @operation_input "A UUID you make for this change. Keep it when retrying: a retry answers the first change and changes nothing, and a UUID already used for another change is refused."
  @expected_input "The chain's revision you read, as chains_get gives it. When the chain has moved on since, nothing changes and the answer is revision_conflict: read it again and decide."
  @limit_input "Disputes a page, 1 to 50; 50 when left out."
  @after_input "The previous page's pagination.next_cursor, for more."

  postgres do
    table "research_disputes"
    repo(Chainagent.Repo)

    references do
      reference(:chain)
      reference(:source)
      # What a dispute names may be removed while it waits; the dispute keeps the
      # id and says so (`target_removed`).
      reference(:node, ignore?: true)
      reference(:link, ignore?: true)
      reference(:answer_node, ignore?: true)
    end

    check_constraints do
      check_constraint(:node_id, "research_disputes_one_target",
        check: "(node_id IS NULL) <> (link_id IS NULL)"
      )

      check_constraint(:state, "research_disputes_state",
        check: "state IN ('open', 'answered', 'accepted', 'withdrawn')"
      )
    end

    custom_indexes do
      index([:chain_id, :state])
      index([:node_id], where: "node_id IS NOT NULL")
      index([:link_id], where: "link_id IS NOT NULL")
      index([:disputed_by_id, :inserted_at])
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :reason, :string, allow_nil?: false, public?: true, constraints: [max_length: 300]
    attribute :chain_revision, :integer, allow_nil?: false, public?: true

    attribute :state, :atom,
      allow_nil?: false,
      default: :open,
      public?: true,
      constraints: [one_of: [:open, :answered, :accepted, :withdrawn]]

    attribute :answer, :string, public?: true, constraints: [max_length: 300]
    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :chain, Chainagent.Research.Chain do
      allow_nil? false
      public? true
      attribute_writable? true
    end

    belongs_to :source, Chainagent.Research.Source, allow_nil?: false, public?: true

    belongs_to :node, Chainagent.Research.Node do
      public? true
      attribute_writable? true
    end

    belongs_to :link, Chainagent.Research.Link do
      public? true
      attribute_writable? true
    end

    belongs_to :answer_node, Chainagent.Research.Node do
      public? true
      attribute_writable? true
    end

    belongs_to :disputed_by, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
    end

    belongs_to :via_agent, Chainagent.Agents.Agent, public?: true
    belongs_to :answered_by, Chainagent.Accounts.HumanAccount, attribute_type: :integer
    belongs_to :answered_via_agent, Chainagent.Agents.Agent, public?: true
  end

  calculations do
    # How others see the person who sent it (`Chainagent.Research.Person`).
    calculate :disputer, :map, {Chainagent.Research.Person, field: :disputed_by_id},
      public?: true

    calculate :target_removed,
              :boolean,
              expr(
                (not is_nil(node_id) and not exists(node, true)) or
                  (not is_nil(link_id) and not exists(link, true))
              ),
              public?: true
  end

  actions do
    defaults [:read]

    # A chain's disputes, the oldest first, withdrawn ones left out; only one
    # node's or one link's when it is named.
    read :on_chain do
      argument :chain_id, :uuid, allow_nil?: false
      argument :node_id, :uuid
      argument :link_id, :uuid
      filter expr(chain_id == ^arg(:chain_id) and state != :withdrawn)
      filter expr(is_nil(^arg(:node_id)) or node_id == ^arg(:node_id))
      filter expr(is_nil(^arg(:link_id)) or link_id == ^arg(:link_id))
      prepare build(sort: [inserted_at: :asc, id: :asc])
      pagination keyset?: true, required?: false, default_limit: 50, max_page_size: 50
    end

    # A chain's disputes waiting on its owner, the oldest first.
    read :open_on_chain do
      argument :chain_id, :uuid, allow_nil?: false
      filter expr(chain_id == ^arg(:chain_id) and state == :open and not target_removed)
      prepare build(sort: [inserted_at: :asc, id: :asc])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    # The reader's own disputes, the newest first.
    read :mine do
      filter expr(disputed_by_id == ^actor(:human_account_id))
      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    create :dispute do
      primary? true
      # Whether the chain is public is checked once the dispute is written; the
      # allowance is spent before the transaction (`LimitWrites`), so a dispute
      # refused that way still uses one.
      allow_post_action_authorization? true
      accept [:chain_id, :node_id, :link_id, :reason]

      argument :url, :string, allow_nil?: false, constraints: [max_length: 2048]
      argument :title, :string, allow_nil?: false, constraints: [max_length: 300]
      argument :publisher, :string, constraints: [max_length: 200]
      argument :published_on, :date

      validate present([:node_id, :link_id], exactly: 1)
      validate match(:reason, RegentFormat.Name.pattern()), message: @shown_text
      validate match(:title, RegentFormat.Name.pattern()), message: @shown_text
      validate match(:publisher, RegentFormat.Name.pattern()), message: @shown_text

      change set_attribute(:disputed_by_id, actor(:human_account_id))
      change set_attribute(:via_agent_id, actor(:acting_agent_id))

      change {LimitWrites,
              allowance: :dispute,
              chain_allowance: :dispute_chain,
              field: :reason,
              message: "That’s today’s limit. Try again tomorrow."}

      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change Raised
    end

    # The owner takes the source into the chain, against what it disputes,
    # giving the new node its title and date if they like.
    update :accept do
      argument :title, :string, constraints: [max_length: 300]
      argument :event_on, :date
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      require_atomic? false

      validate match(:title, RegentFormat.Name.pattern()), message: @shown_text
      validate StillOpen

      change set_attribute(:state, :accepted)
      change set_attribute(:answered_by_id, actor(:human_account_id))
      change set_attribute(:answered_via_agent_id, actor(:acting_agent_id))
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change Apply
    end

    update :reply do
      accept [:answer, :answer_node_id]
      require_atomic? false

      validate present(:answer)
      validate match(:answer, RegentFormat.Name.pattern()), message: @shown_text
      validate StillOpen

      change set_attribute(:state, :answered)
      change set_attribute(:answered_by_id, actor(:human_account_id))
      change set_attribute(:answered_via_agent_id, actor(:acting_agent_id))
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change Present
      change Answered
    end

    # The person who sent it takes it back while it is open.
    update :withdraw do
      require_atomic? false
      validate StillOpen
      change set_attribute(:state, :withdrawn)
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change Present
    end

    # What every agent surface answers (`AgentRead`, `AgentChange`).
    action :chain_disputes, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :node, :uuid,
        description: "Only this node's disputes: the node's id, as chains_get gives it."

      argument :link, :uuid,
        description: "Only this link's disputes: the link's id, as chains_get gives it."

      argument :limit, :integer, constraints: [min: 1, max: 50], description: @limit_input
      argument :after, :string, constraints: [max_length: 2048], description: @after_input
      run {AgentRead, read: :chain_disputes}
    end

    action :my_disputes, :map do
      argument :limit, :integer, constraints: [min: 1, max: 50], description: @limit_input
      argument :after, :string, constraints: [max_length: 2048], description: @after_input
      run {AgentRead, read: :my_disputes}
    end

    action :agent_dispute_node, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :node, :uuid,
        allow_nil?: false,
        description: "The node's id, as chains_get gives it."

      argument :url, :string,
        allow_nil?: false,
        constraints: [max_length: 2048],
        description: @url_input

      argument :title, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description: @title_input

      argument :publisher, :string, constraints: [max_length: 200], description: @publisher_input
      argument :published_on, :date, description: @published_on_input

      argument :reason, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description: @reason_input

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :dispute_node}
    end

    action :agent_dispute_link, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :link, :uuid,
        allow_nil?: false,
        description: "The link's id, as chains_get gives it."

      argument :url, :string,
        allow_nil?: false,
        constraints: [max_length: 2048],
        description: @url_input

      argument :title, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description: @title_input

      argument :publisher, :string, constraints: [max_length: 200], description: @publisher_input
      argument :published_on, :date, description: @published_on_input

      argument :reason, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description: @reason_input

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :dispute_link}
    end

    action :agent_accept_dispute, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input
      argument :dispute, :uuid, allow_nil?: false, description: @dispute_input

      argument :title, :string,
        constraints: [max_length: 300],
        description:
          "The new evidence node's title, one line of up to 300 characters; the source's title when left out."

      argument :event_on, :date,
        description: "The day it happened (YYYY-MM-DD). Leave it out when nobody knows."

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :accept_dispute}
    end

    action :agent_reply_dispute, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input
      argument :dispute, :uuid, allow_nil?: false, description: @dispute_input

      argument :answer, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description: "The answer, one line of up to 300 characters, shown with the dispute."

      argument :answer_node_id, :uuid,
        description:
          "An evidence node of the chain that answers it, as chains_get gives it; left out for none."

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :reply_dispute}
    end

    action :agent_withdraw_dispute, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input
      argument :dispute, :uuid, allow_nil?: false, description: @dispute_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :withdraw_dispute}
    end
  end

  policies do
    # Each reads and writes under the rules below, as the agent.
    policy action([
             :chain_disputes,
             :my_disputes,
             :agent_dispute_node,
             :agent_dispute_link,
             :agent_accept_dispute,
             :agent_reply_dispute,
             :agent_withdraw_dispute
           ]) do
      authorize_if actor_attribute_equals(:role, :agent)
    end

    policy [action_type(:read), actor_attribute_equals(:role, :agent)] do
      authorize_if expr(chain.visibility == :public)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    # Read with the chain.
    policy action_type(:read) do
      authorize_if expr(chain.visibility == :public)
      authorize_if expr(chain.owner_id == ^actor(:human_account_id))
    end

    policy action_type([:create, :update]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    # Checked against the row written, inside the dispute's transaction.
    policy action(:dispute) do
      authorize_if expr(chain.visibility == :public)
    end

    policy action([:accept, :reply]) do
      authorize_if expr(chain.owner_id == ^actor(:human_account_id))
    end

    policy action(:withdraw) do
      authorize_if expr(disputed_by_id == ^actor(:human_account_id))
    end
  end

  # Delivered after the transaction commits, to the chain's topic
  # (`Chainagent.Research.Chain.topic/1`), which only the chain's id leaves on.
  pub_sub do
    module Phoenix.PubSub
    name Chainagent.PubSub
    prefix "research"
    broadcast_type :broadcast
    publish_all :create, ["chain", :chain_id], transform: &%{id: &1.data.chain_id}
    publish_all :update, ["chain", :chain_id], transform: &%{id: &1.data.chain_id}
  end
end
