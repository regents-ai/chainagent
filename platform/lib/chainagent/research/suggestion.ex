defmodule Chainagent.Research.Suggestion do
  @moduledoc """
  Something put to a chain for its owner to decide on, one of three kinds:

  - **evidence**: a new evidence node, with its `title`, one source (`source`),
    an optional `event_on`, `comment` and `first_hand`, and optionally where it
    belongs: a link from it to `to_node` with `relation`;
  - **source**: a further source for the evidence node `node`, with the source's
    own `title` and `first_hand`;
  - **link**: a link from `from_node` to `to_node` with `relation`.

  Every suggestion carries one line of `reason`, who sent it (`suggested_by`, and
  `via_agent` when an agent sent it for them) and the chain's revision it was
  made against (`chain_revision`). Anyone signed in, or any paired agent, may
  suggest to a public chain; the owner and their paired agents to their own
  private one too. Each writer is held to `suggestion` a day and
  `suggestion_chain` a day on one chain (`Chainagent.Limits`).

  A suggestion never changes the chain by itself. It is `open` until the owner,
  or an agent they paired, answers it once:

  - `:accept` applies it through the chain's own changes (`Apply`), in the same
    transaction as its new state and as one normal revision, credited to the
    person who sent it. The owner may first adjust an evidence suggestion's
    title, date and placement. A change the chain's rules refuse writes nothing,
    the suggestion stays open, and the refusal is answered
    (`Chainagent.Research.Refused`): a node it names that has since been removed
    is `target_removed`, and what the chain already has is `already_in_chain`.
  - `:dismiss` closes it unapplied, with an optional short `answer`.

  The person who sent it may withdraw it while it is open, which removes it. An
  answer to one no longer open is refused (`Chainagent.Research.StillOpen`).

  `already_here` says the chain already cites its source, under the link's one
  spelling; it may still be sent and accepted. `target_removed` says a node it
  names is gone, so it can only be dismissed.

  Only the chain's owner and their paired agents read a chain's suggestions; the
  person who sent one reads their own while the chain is public. Each change is
  told to the pages open on the chain (`Chainagent.Research.Chain.topic/1`).
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias Chainagent.Limits.LimitWrites
  alias Chainagent.Research.{AgentChange, AgentRead, StillOpen}
  alias Chainagent.Research.Suggestion.{Apply, Sent}

  @shown_text "Use letters, numbers and marks you can see."
  @relations [:led_to, :supports, :contradicts, :related]

  # The words every agent tool gives the inputs it shares.
  @chain_input "The chain's id, as chains_list or chains_get gives it."
  @suggestion_input "The suggestion's id, as chains_suggestions gives it."
  @reason_input "Why it belongs in the chain, one line of up to 300 characters. The owner reads it before deciding."
  @operation_input "A UUID you make for this change. Keep it when retrying: a retry answers the first change and changes nothing, and a UUID already used for another change is refused."
  @expected_input "The chain's revision you read, as chains_get gives it. When the chain has moved on since, nothing changes and the answer is revision_conflict: read it again and decide."
  @limit_input "Suggestions a page, 1 to 50; 50 when left out."
  @after_input "The previous page's pagination.next_cursor, for more."
  @url_input "The source's full http or https link. Ask sources_find first: a link the chain already cites comes back marked already_here."
  @publisher_input "Who published it."
  @published_on_input "The day it was published (YYYY-MM-DD)."
  @first_hand_input "true when the source saw the event itself."
  @relation_input "led_to only for cause to effect, never from a later day to an earlier one; supports or contradicts for how one node bears on another; related for anything else."

  postgres do
    table "research_suggestions"
    repo(Chainagent.Repo)

    references do
      reference(:chain)
      reference(:source)
      # A node a suggestion names may be removed while it waits; the suggestion
      # keeps the id and says so (`target_removed`).
      reference(:node, ignore?: true)
      reference(:from_node, ignore?: true)
      reference(:to_node, ignore?: true)
    end

    check_constraints do
      check_constraint(:kind, "research_suggestions_kind",
        check: "kind IN ('evidence', 'source', 'link')"
      )

      check_constraint(:state, "research_suggestions_state",
        check: "state IN ('open', 'accepted', 'dismissed')"
      )
    end

    custom_indexes do
      index([:chain_id, :state])
      index([:suggested_by_id, :inserted_at])
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :kind, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:evidence, :source, :link]]

    attribute :title, :string, public?: true, constraints: [max_length: 300]
    attribute :comment, :string, public?: true, constraints: [max_length: 5000]
    attribute :event_on, :date, public?: true
    attribute :first_hand, :boolean, allow_nil?: false, default: false, public?: true
    attribute :relation, :atom, public?: true, constraints: [one_of: @relations]
    attribute :reason, :string, allow_nil?: false, public?: true, constraints: [max_length: 300]
    attribute :chain_revision, :integer, allow_nil?: false, public?: true

    attribute :state, :atom,
      allow_nil?: false,
      default: :open,
      public?: true,
      constraints: [one_of: [:open, :accepted, :dismissed]]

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

    belongs_to :source, Chainagent.Research.Source, public?: true

    belongs_to :node, Chainagent.Research.Node do
      public? true
      attribute_writable? true
    end

    belongs_to :from_node, Chainagent.Research.Node do
      public? true
      attribute_writable? true
    end

    belongs_to :to_node, Chainagent.Research.Node do
      public? true
      attribute_writable? true
    end

    belongs_to :suggested_by, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
    end

    belongs_to :via_agent, Chainagent.Agents.Agent, public?: true
    belongs_to :answered_by, Chainagent.Accounts.HumanAccount, attribute_type: :integer
    belongs_to :answered_via_agent, Chainagent.Agents.Agent, public?: true
  end

  calculations do
    # How others see the person who sent it (`Chainagent.Research.Person`).
    calculate :suggester, :map, {Chainagent.Research.Person, field: :suggested_by_id},
      public?: true

    calculate :already_here,
              :boolean,
              expr(
                not is_nil(source_id) and
                  exists(chain.nodes.citations, source_id == parent(source_id))
              ),
              public?: true

    calculate :target_removed,
              :boolean,
              expr(
                (not is_nil(node_id) and not exists(node, true)) or
                  (not is_nil(from_node_id) and not exists(from_node, true)) or
                  (not is_nil(to_node_id) and not exists(to_node, true))
              ),
              public?: true
  end

  actions do
    defaults [:read]

    # A chain's open suggestions, the oldest first, as the reader may see them.
    read :open_on_chain do
      argument :chain_id, :uuid, allow_nil?: false
      filter expr(chain_id == ^arg(:chain_id) and state == :open)
      prepare build(sort: [inserted_at: :asc, id: :asc])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    # The reader's own suggestions, the newest first.
    read :mine do
      filter expr(suggested_by_id == ^actor(:human_account_id))
      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    create :suggest do
      primary? true
      # Whether the chain is public, or the sender's own, is checked once the
      # suggestion is written; the allowance is spent before the transaction
      # (`LimitWrites`), so a suggestion refused that way still uses one.
      allow_post_action_authorization? true

      accept [
        :chain_id,
        :kind,
        :title,
        :comment,
        :event_on,
        :first_hand,
        :node_id,
        :from_node_id,
        :to_node_id,
        :relation,
        :reason
      ]

      argument :url, :string, constraints: [max_length: 2048]
      argument :publisher, :string, constraints: [max_length: 200]
      argument :published_on, :date

      validate present([:title, :url]), where: [attribute_in(:kind, [:evidence, :source])]
      validate present(:node_id), where: [attribute_equals(:kind, :source)]

      validate present([:from_node_id, :to_node_id, :relation]),
        where: [attribute_equals(:kind, :link)]

      validate absent([:node_id, :from_node_id]), where: [attribute_equals(:kind, :evidence)]

      validate absent([:from_node_id, :to_node_id, :relation, :event_on, :comment]),
        where: [attribute_equals(:kind, :source)]

      validate absent([:node_id, :title, :url, :event_on, :comment]),
        where: [attribute_equals(:kind, :link)]

      validate present(:relation),
        where: [attribute_equals(:kind, :evidence), present(:to_node_id)]

      validate present(:to_node_id),
        where: [attribute_equals(:kind, :evidence), present(:relation)]

      validate fn changeset, _context ->
        from = Ash.Changeset.get_attribute(changeset, :from_node_id)

        if from && from == Ash.Changeset.get_attribute(changeset, :to_node_id),
          do: {:error, field: :to_node_id, message: "Link two different nodes."},
          else: :ok
      end

      validate match(:title, RegentFormat.Name.pattern()), message: @shown_text
      validate match(:comment, RegentFormat.Text.pattern()), message: @shown_text
      validate match(:reason, RegentFormat.Name.pattern()), message: @shown_text

      change set_attribute(:suggested_by_id, actor(:human_account_id))
      change set_attribute(:via_agent_id, actor(:acting_agent_id))

      change {LimitWrites,
              allowance: :suggestion,
              chain_allowance: :suggestion_chain,
              field: :reason,
              message: "That’s today’s limit. Try again tomorrow."}

      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change Sent
    end

    # The owner takes it into the chain, adjusting an evidence suggestion's title,
    # date and placement first if they like.
    update :accept do
      accept [:title, :event_on, :to_node_id, :relation]
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      require_atomic? false

      validate attribute_equals(:kind, :evidence),
        where: [changing(:title)],
        message: "Only evidence is adjusted."

      validate attribute_equals(:kind, :evidence),
        where: [changing(:event_on)],
        message: "Only evidence is adjusted."

      validate attribute_equals(:kind, :evidence),
        where: [changing(:to_node_id)],
        message: "Only evidence is adjusted."

      validate attribute_equals(:kind, :evidence),
        where: [changing(:relation)],
        message: "Only evidence is adjusted."

      validate present(:title), where: [attribute_equals(:kind, :evidence)]

      validate present(:relation),
        where: [attribute_equals(:kind, :evidence), present(:to_node_id)]

      validate present(:to_node_id),
        where: [attribute_equals(:kind, :evidence), present(:relation)]

      validate match(:title, RegentFormat.Name.pattern()), message: @shown_text
      validate StillOpen

      change set_attribute(:state, :accepted)
      change set_attribute(:answered_by_id, actor(:human_account_id))
      change set_attribute(:answered_via_agent_id, actor(:acting_agent_id))
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change Apply
    end

    update :dismiss do
      accept [:answer]
      require_atomic? false
      validate match(:answer, RegentFormat.Name.pattern()), message: @shown_text
      validate StillOpen
      change set_attribute(:state, :dismissed)
      change set_attribute(:answered_by_id, actor(:human_account_id))
      change set_attribute(:answered_via_agent_id, actor(:acting_agent_id))
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
    end

    # The person who sent it takes it back while it is open.
    destroy :withdraw do
      require_atomic? false
      validate StillOpen
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
    end

    # What every agent surface answers (`AgentRead`, `AgentChange`).
    action :chain_suggestions, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input
      argument :limit, :integer, constraints: [min: 1, max: 50], description: @limit_input
      argument :after, :string, constraints: [max_length: 2048], description: @after_input
      run {AgentRead, read: :chain_suggestions}
    end

    action :my_suggestions, :map do
      argument :limit, :integer, constraints: [min: 1, max: 50], description: @limit_input
      argument :after, :string, constraints: [max_length: 2048], description: @after_input
      run {AgentRead, read: :my_suggestions}
    end

    action :agent_suggest_evidence, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :title, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description:
          "What happened, one line of up to 300 characters; also the source's title when the source is new here."

      argument :url, :string,
        allow_nil?: false,
        constraints: [max_length: 2048],
        description: @url_input

      argument :publisher, :string, constraints: [max_length: 200], description: @publisher_input
      argument :published_on, :date, description: @published_on_input
      argument :first_hand, :boolean, description: @first_hand_input

      argument :event_on, :date,
        description:
          "The day it happened (YYYY-MM-DD), never the day you found it. Leave it out when nobody knows."

      argument :comment, :string,
        constraints: [max_length: 5000],
        description: "More about it, up to 5,000 characters."

      argument :place_node_id, :uuid,
        description:
          "The node it bears on, as chains_get gives it, for a link from the new node to it. Send with place_relation, or neither."

      argument :place_relation, :atom,
        constraints: [one_of: @relations],
        description: @relation_input

      argument :reason, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description: @reason_input

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :suggest_evidence}
    end

    action :agent_suggest_source, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :node, :uuid,
        allow_nil?: false,
        description: "The evidence node's id, as chains_get gives it."

      argument :url, :string,
        allow_nil?: false,
        constraints: [max_length: 2048],
        description: @url_input

      argument :title, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description: "The source's own title."

      argument :publisher, :string, constraints: [max_length: 200], description: @publisher_input
      argument :published_on, :date, description: @published_on_input
      argument :first_hand, :boolean, description: @first_hand_input

      argument :reason, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description: @reason_input

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :suggest_source}
    end

    action :agent_suggest_link, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :from_node_id, :uuid,
        allow_nil?: false,
        description: "The node the link starts at: for led_to, the cause."

      argument :to_node_id, :uuid,
        allow_nil?: false,
        description: "The node the link ends at: for led_to, the effect."

      argument :relation, :atom,
        allow_nil?: false,
        constraints: [one_of: @relations],
        description: @relation_input

      argument :reason, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description: @reason_input

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :suggest_link}
    end

    action :agent_accept_suggestion, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input
      argument :suggestion, :uuid, allow_nil?: false, description: @suggestion_input

      argument :title, :string,
        constraints: [max_length: 300],
        description: "Evidence only: a new title for the node, one line of up to 300 characters."

      argument :event_on, :date,
        description: "Evidence only: the day it happened (YYYY-MM-DD); null removes it."

      argument :place_node_id, :uuid,
        description:
          "Evidence only: the node the new node links to; null for no link. Send with place_relation."

      argument :place_relation, :atom,
        constraints: [one_of: @relations],
        description: "Evidence only: the relation of that link. " <> @relation_input

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :accept_suggestion}
    end

    action :agent_dismiss_suggestion, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input
      argument :suggestion, :uuid, allow_nil?: false, description: @suggestion_input

      argument :answer, :string,
        constraints: [max_length: 300],
        description: "Why not, one short line the person who sent it reads."

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :dismiss_suggestion}
    end

    action :agent_withdraw_suggestion, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input
      argument :suggestion, :uuid, allow_nil?: false, description: @suggestion_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :withdraw_suggestion}
    end
  end

  policies do
    # Each reads and writes under the rules below, as the agent.
    policy action([
             :chain_suggestions,
             :my_suggestions,
             :agent_suggest_evidence,
             :agent_suggest_source,
             :agent_suggest_link,
             :agent_accept_suggestion,
             :agent_dismiss_suggestion,
             :agent_withdraw_suggestion
           ]) do
      authorize_if actor_attribute_equals(:role, :agent)
    end

    policy [action_type(:read), actor_attribute_equals(:role, :agent)] do
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action_type(:read) do
      authorize_if expr(chain.owner_id == ^actor(:human_account_id))

      authorize_if expr(
                     suggested_by_id == ^actor(:human_account_id) and
                       chain.visibility == :public
                   )
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    # Checked against the row written, inside the suggestion's transaction.
    policy action(:suggest) do
      authorize_if expr(chain.visibility == :public)
      authorize_if expr(chain.owner_id == ^actor(:human_account_id))
    end

    policy action([:accept, :dismiss]) do
      authorize_if expr(chain.owner_id == ^actor(:human_account_id))
    end

    policy action(:withdraw) do
      authorize_if expr(suggested_by_id == ^actor(:human_account_id))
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
    publish_all :destroy, ["chain", :chain_id], transform: &%{id: &1.data.chain_id}
  end
end
