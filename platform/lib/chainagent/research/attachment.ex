defmodule Chainagent.Research.Attachment do
  @moduledoc """
  One chain attached to another: the attached chain (`attached_chain`) put
  beside a target chain (`target_chain`), with the attacher's `stance` on the
  target's claim: `supports`, `disputes` or `none`.

  Only the attached chain's owner, in person or through an agent they paired,
  attaches it, changes its stance or detaches it. The target may be anyone's,
  the attacher's own included; its owner is not asked. Attaching needs both
  chains public, the attached chain to have a node, and two different chains
  (`Rules`). The database holds one attachment for each pair, so attaching
  again answers the one already there
  (`Chainagent.Research.Changes.ReturnExisting`).

  An attachment is seen, by everyone alike, only while both chains are public;
  making either private hides it and publishing it again brings it back. Nothing
  is removed when a chain goes private. Attaching changes nothing on either
  chain: no node, link or revision.

  It records the target's claim revision it answers (`claim_revision`, the
  target's `claim_revision`): the one current when it was attached, or when its
  author last chose a stance or confirmed it (`:set_stance`, `:confirm`). Once
  the target's claim sentence changes, it answers an earlier claim
  (`earlier_claim`) until its author confirms it or chooses a stance again.

  The target chain's owner, in person or through an agent they paired, may hide
  it from their chain's default view (`:hide`, `hidden`) and show it again
  (`:unhide`). A hidden one is still listed, by everyone alike, with its stance;
  the attached chain and its author's rights are untouched. Only an attachment
  answering the claim as it stands and not hidden counts beside the claim
  (`counted`, `Chainagent.Research.Chain` `supporting_count`).

  It records who attached it (`attached_by`, and `via_agent` when an agent did
  it for them) and when. Each person is held to `attachment` a day, and
  `attachment_chain` a day on one target (`Chainagent.Limits`). Each change is
  told to the pages open on both chains (`Chainagent.Research.Chain.topic/1`).
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias Chainagent.Limits.LimitWrites
  alias Chainagent.Research.{AgentChange, AgentRead}
  alias Chainagent.Research.Attachment.Rules
  alias Chainagent.Research.Changes.ReturnExisting

  @stances [:supports, :disputes, :none]

  # The words every agent tool gives the inputs it shares.
  @own_chain_input "Your person's chain, as chains_mine gives it."
  @attachment_input "The attachment's id, as chains_attach or chains_attached_to gives it."
  @stance_input "supports when your person's chain argues for the other chain's claim, disputes when it argues against it, none when it does neither."
  @target_chain_input "Your person's chain the other chain is attached to, as chains_mine gives it."
  @operation_input "A UUID you make for this change. Keep it when retrying: a retry answers the first change and changes nothing, and a UUID already used for another change is refused."
  @limit_input "Attachments a page, 1 to 50; 50 when left out."
  @after_input "The previous page's pagination.next_cursor, for more."

  postgres do
    table "research_attachments"
    repo(Chainagent.Repo)

    references do
      reference(:attached_chain)
      reference(:target_chain, index?: true)
    end

    check_constraints do
      check_constraint(:target_chain_id, "research_attachments_not_to_itself",
        check: "attached_chain_id <> target_chain_id"
      )

      check_constraint(:stance, "research_attachments_stance",
        check: "stance IN ('supports', 'disputes', 'none')"
      )
    end

    custom_indexes do
      index([:attached_by_id, :inserted_at])
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :stance, :atom,
      allow_nil?: false,
      default: :none,
      public?: true,
      constraints: [one_of: @stances]

    attribute :claim_revision, :integer, allow_nil?: false, public?: true
    attribute :hidden, :boolean, allow_nil?: false, default: false, public?: true

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :attached_chain, Chainagent.Research.Chain do
      allow_nil? false
      public? true
      attribute_writable? true
    end

    belongs_to :target_chain, Chainagent.Research.Chain do
      allow_nil? false
      public? true
      attribute_writable? true
    end

    belongs_to :attached_by, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
    end

    belongs_to :via_agent, Chainagent.Agents.Agent, public?: true
  end

  identities do
    identity :pair, [:attached_chain_id, :target_chain_id]
  end

  calculations do
    # It answers a claim the target has since changed.
    calculate :earlier_claim,
              :boolean,
              expr(claim_revision < target_chain.claim_revision),
              public?: true

    # It counts beside the target's claim.
    calculate :counted, :boolean, expr(not hidden and not earlier_claim)
  end

  actions do
    defaults [:read]

    # The attachments to a chain, newest first; with `stance`, only those.
    read :on_target do
      argument :target_chain_id, :uuid, allow_nil?: false
      argument :stance, :atom, constraints: [one_of: @stances]

      filter expr(
               target_chain_id == ^arg(:target_chain_id) and
                 (is_nil(^arg(:stance)) or stance == ^arg(:stance))
             )

      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    # The chains a chain is attached to, newest first.
    read :from_chain do
      argument :attached_chain_id, :uuid, allow_nil?: false
      filter expr(attached_chain_id == ^arg(:attached_chain_id))
      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    # The reader's own attachments, newest first; with `target_chain_id`, only
    # those to that chain.
    read :mine do
      argument :target_chain_id, :uuid

      filter expr(
               attached_by_id == ^actor(:human_account_id) and
                 (is_nil(^arg(:target_chain_id)) or target_chain_id == ^arg(:target_chain_id))
             )

      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    create :attach do
      primary? true
      accept [:attached_chain_id, :target_chain_id, :stance]
      # Whether the attached chain is the attacher's is checked once the attachment
      # is written; the allowance is spent before the transaction (`LimitWrites`),
      # so an attach refused that way still uses one.
      allow_post_action_authorization? true
      # Two identical attaches at once both land on the one row; the skipped
      # upsert hands back the existing row so ReturnExisting marks it duplicate.
      upsert? true
      upsert_identity :pair
      upsert_fields []
      upsert_condition expr(false)
      return_skipped_upsert? true

      change set_attribute(:attached_by_id, actor(:human_account_id))
      change set_attribute(:via_agent_id, actor(:acting_agent_id))

      change {LimitWrites,
              allowance: :attachment,
              chain_allowance: :attachment_chain,
              chain_field: :target_chain_id,
              field: :attached_chain_id,
              message: "That’s today’s limit. Try again tomorrow."}

      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change {ReturnExisting, fields: [:attached_chain_id, :target_chain_id]}
      change Rules
    end

    # A stance chosen now answers the target's claim as it stands now.
    update :set_stance do
      primary? true
      accept [:stance]
      require_atomic? false
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change atomic_update(:claim_revision, expr(target_chain.claim_revision))
    end

    # The stance kept, against the target's claim as it stands now.
    update :confirm do
      accept []
      require_atomic? false
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change atomic_update(:claim_revision, expr(target_chain.claim_revision))
    end

    # Written as the statement's own value, so a copy read before another change
    # still hides or shows it.
    update :hide do
      accept []
      require_atomic? false
      change atomic_update(:hidden, expr(true))
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
    end

    update :unhide do
      accept []
      require_atomic? false
      change atomic_update(:hidden, expr(false))
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
    end

    destroy :detach do
      primary? true
      require_atomic? false
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
    end

    # What every agent surface answers (`AgentRead`, `AgentChange`).
    action :chain_attachments, :map do
      argument :chain, :uuid,
        allow_nil?: false,
        description: "The chain's id, as chains_list or chains_get gives it."

      argument :stance, :atom,
        constraints: [one_of: @stances],
        description: "supports, disputes or none, for only those; every stance when left out."

      argument :limit, :integer, constraints: [min: 1, max: 50], description: @limit_input
      argument :after, :string, constraints: [max_length: 2048], description: @after_input
      run {AgentRead, read: :chain_attachments}
    end

    action :chain_attached_to, :map do
      argument :chain, :uuid,
        allow_nil?: false,
        description: "The chain's id, as chains_list or chains_get gives it."

      argument :limit, :integer, constraints: [min: 1, max: 50], description: @limit_input
      argument :after, :string, constraints: [max_length: 2048], description: @after_input
      run {AgentRead, read: :chain_attached_to}
    end

    action :my_attachments, :map do
      argument :limit, :integer, constraints: [min: 1, max: 50], description: @limit_input
      argument :after, :string, constraints: [max_length: 2048], description: @after_input
      run {AgentRead, read: :my_attachments}
    end

    action :agent_attach, :map do
      argument :chain, :uuid,
        allow_nil?: false,
        description:
          "Your person's public chain to attach, with at least one node, as chains_mine gives it."

      argument :target, :uuid,
        allow_nil?: false,
        description:
          "The public chain to attach it to, anyone's, as chains_list or chains_get gives it."

      argument :stance, :atom,
        constraints: [one_of: @stances],
        default: :none,
        description: @stance_input <> " none when left out."

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :attach}
    end

    action :agent_set_stance, :map do
      argument :chain, :uuid, allow_nil?: false, description: @own_chain_input
      argument :attachment, :uuid, allow_nil?: false, description: @attachment_input

      argument :stance, :atom,
        allow_nil?: false,
        constraints: [one_of: @stances],
        description: @stance_input

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :set_stance}
    end

    action :agent_detach, :map do
      argument :chain, :uuid, allow_nil?: false, description: @own_chain_input
      argument :attachment, :uuid, allow_nil?: false, description: @attachment_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :detach}
    end

    action :agent_confirm_stance, :map do
      argument :chain, :uuid, allow_nil?: false, description: @own_chain_input
      argument :attachment, :uuid, allow_nil?: false, description: @attachment_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :confirm_stance}
    end

    action :agent_hide_attachment, :map do
      argument :chain, :uuid, allow_nil?: false, description: @target_chain_input

      argument :attachment, :uuid,
        allow_nil?: false,
        description: "The attachment's id, as chains_attachments gives it."

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :hide_attachment}
    end

    action :agent_unhide_attachment, :map do
      argument :chain, :uuid, allow_nil?: false, description: @target_chain_input

      argument :attachment, :uuid,
        allow_nil?: false,
        description: "The attachment's id, as chains_attachments gives it."

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :unhide_attachment}
    end
  end

  policies do
    # Anyone reads a chain's attachments, except an app connected to a person's
    # account calling as itself: its token is for its identity tools alone.
    policy action([:chain_attachments, :chain_attached_to]) do
      forbid_if actor_attribute_equals(:role, :connected_app)
      authorize_if always()
    end

    # Each reads and writes under the rules below, as the agent.
    policy action([
             :my_attachments,
             :agent_attach,
             :agent_set_stance,
             :agent_detach,
             :agent_confirm_stance,
             :agent_hide_attachment,
             :agent_unhide_attachment
           ]) do
      authorize_if actor_attribute_equals(:role, :agent)
    end

    # Seen only while both chains are public, by everyone alike.
    policy action_type(:read) do
      authorize_if expr(
                     attached_chain.visibility == :public and
                       target_chain.visibility == :public
                   )
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    # The attached chain's owner attaches it, changes or confirms its stance and
    # detaches it.
    policy action([:attach, :set_stance, :confirm, :detach]) do
      authorize_if expr(attached_chain.owner_id == ^actor(:human_account_id))
    end

    # The target chain's owner hides it from their chain's default view, or
    # shows it again.
    policy action([:hide, :unhide]) do
      authorize_if expr(target_chain.owner_id == ^actor(:human_account_id))
    end
  end

  # Delivered after the transaction commits, to both chains' topics
  # (`Chainagent.Research.Chain.topic/1`), which only the chain's id leaves on.
  pub_sub do
    module Phoenix.PubSub
    name Chainagent.PubSub
    prefix "research"
    broadcast_type :broadcast
    publish_all :create, ["chain", :target_chain_id], transform: &%{id: &1.data.target_chain_id}
    publish_all :update, ["chain", :target_chain_id], transform: &%{id: &1.data.target_chain_id}
    publish_all :destroy, ["chain", :target_chain_id], transform: &%{id: &1.data.target_chain_id}

    publish_all :create, ["chain", :attached_chain_id],
      transform: &%{id: &1.data.attached_chain_id}

    publish_all :update, ["chain", :attached_chain_id],
      transform: &%{id: &1.data.attached_chain_id}

    publish_all :destroy, ["chain", :attached_chain_id],
      transform: &%{id: &1.data.attached_chain_id}
  end
end
