defmodule Chainagent.Research.Chain do
  @moduledoc """
  A chain: the one sentence it argues for (its claim), its title, an optional
  description, a mode (reporting, thesis or prediction) and who owns it. It holds
  nodes (`Chainagent.Research.Node`) and the links between them
  (`Chainagent.Research.Link`).

  A new chain is private and at revision 0. Each accepted change to it or to its
  content moves `revision` on by one and records a `Chainagent.Research.Revision`
  in the same transaction. A change to the chain's own fields (`:edit`,
  `:publish`, `:unpublish`) checks and moves the revision in its own `UPDATE`
  (`CurrentRevision`); a change to its content does so through `:advance`
  (`Chainagent.Research.Changes.TakeTurn`).

  Its visibility has two states and two moves, declared in `state_machine`:
  `:publish` takes a private chain public, and `:unpublish` takes a public one
  back to private. Any other move is refused in the chain's own `UPDATE`, so a
  second publish of a public chain changes nothing and records nothing
  (`Chainagent.Research.Refused` `already_public`, `already_private`).
  Publishing needs every point held up and every referenced chain public
  (`PublishRules`). Unpublishing always succeeds on a public chain; a chain
  referring to it then finds it unavailable. `published_at` is when it was last
  made public, and nil while it is private.

  A chain may be tied to one market from the site's list (`market_id`,
  `Chainagent.Research.Market`), whose price then runs beside its timeline:
  `:tie` ties it, or ties it to another, and `:untie` unties it, each a change
  of the chain that moves its revision. The tie is read with the chain, so it
  is public on a public chain and private on a private one.

  `claim_revision` is the revision its claim sentence was last set at: a change
  of the claim moves it, and no other edit does, so an attachment answering an
  earlier claim shows as one (`Chainagent.Research.Attachment`).

  Each accepted change is told to the pages open on the chain once it commits
  (`topic/1`), and each new chain and change also to its owner's own pages
  (`owner_topic/1`); nothing durable depends on it.

  Its owner, in person or through an agent they paired, looks up possible items
  for it from some words (`:look_up`, `Chainagent.Research.Lookup`): dated
  events on the web and markets to follow. A lookup changes nothing.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshStateMachine]

  alias Chainagent.Research.{AgentChange, AgentRead}
  alias Chainagent.Research.Chain.{CurrentRevision, Owner, Planes, PublishRules, Spine}
  alias Chainagent.Research.Changes.RecordRevision

  @shown_text "Use letters, numbers and marks you can see."

  # The words every agent tool gives the inputs it shares.
  @chain_input "The chain's id, as chains_list, chains_mine or chains_create gives it."
  @expected_input "The chain's revision you read, as chains_get gives it. When the chain has moved on since, nothing changes and the answer is revision_conflict: read it again and decide."
  @reason_input "Why you made the change, up to 500 characters, kept with the chain's history."
  @operation_input "A UUID you make for this change. Keep it when retrying: a retry answers the first change and changes nothing, and a UUID already used for another change is refused."
  @limit_input "Chains a page, 1 to 50; 50 when left out."
  @after_input "The previous page's pagination.next_cursor, for more."

  postgres do
    table "research_chains"
    repo(Chainagent.Repo)

    check_constraints do
      check_constraint(:revision, "research_chains_revision_not_negative", check: "revision >= 0")

      check_constraint(:published_at, "research_chains_published_when_public",
        check: "(visibility = 'public') = (published_at IS NOT NULL)"
      )

      check_constraint(:public_good, "research_chains_public_good_stays_public",
        check: "NOT public_good OR visibility = 'public'"
      )
    end

    custom_indexes do
      index([:owner_id, :updated_at])
      index([:published_at], where: "visibility = 'public'")
      # The public chains tied to a market, newest published first.
      index([:market_id, :published_at], where: "visibility = 'public'")
    end
  end

  # The only moves its visibility makes. Each is checked against the stored
  # state inside the chain's `UPDATE` (`always_atomic?`), never the caller's copy.
  state_machine do
    state_attribute :visibility
    initial_states [:private, :public]
    default_initial_state :private

    transitions do
      transition :publish, from: :private, to: :public
      transition :unpublish, from: :public, to: :private
      transition :mark_public_good, from: [:private, :public], to: :public
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :title, :string, allow_nil?: false, public?: true, constraints: [max_length: 200]
    # One sentence on one line: what the chain sets out to show.
    attribute :claim, :string, allow_nil?: false, public?: true, constraints: [max_length: 300]
    attribute :description, :string, public?: true, constraints: [max_length: 5000]

    attribute :mode, :atom,
      allow_nil?: false,
      default: :reporting,
      public?: true,
      constraints: [one_of: [:reporting, :thesis, :prediction]]

    attribute :visibility, :atom,
      allow_nil?: false,
      default: :private,
      public?: true,
      constraints: [one_of: [:private, :public]]

    attribute :public_good, :boolean,
      allow_nil?: false,
      default: false,
      public?: true

    attribute :revision, :integer, allow_nil?: false, default: 0, public?: true
    # The revision its claim sentence was last set at: the one an attachment
    # answers (`Chainagent.Research.Attachment` `claim_revision`).
    attribute :claim_revision, :integer, allow_nil?: false, default: 0, public?: true
    attribute :published_at, :utc_datetime_usec, public?: true
    timestamps(public?: true)
  end

  relationships do
    belongs_to :owner, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
    end

    # The market whose price runs beside its timeline, if it is tied to one.
    belongs_to :market, Chainagent.Research.Market, public?: true, attribute_public?: true

    # Nodes and links in the order they were added, as a revision's snapshot lists them.
    has_many :nodes, Chainagent.Research.Node do
      public? true
      sort inserted_at: :asc, id: :asc
    end

    has_many :links, Chainagent.Research.Link do
      public? true
      sort inserted_at: :asc, id: :asc
    end

    has_many :revisions, Chainagent.Research.Revision

    # The chains attached to this one, and this one's attachments to others
    # (`Chainagent.Research.Attachment`).
    has_many :attachments, Chainagent.Research.Attachment do
      destination_attribute :target_chain_id
    end

    has_many :attached_to, Chainagent.Research.Attachment do
      destination_attribute :attached_chain_id
    end
  end

  calculations do
    # The node ids on their dated planes (`Chainagent.Research.Graph.planes/1`).
    calculate :planes, {:array, :map}, Planes, public?: true
    # The led_to paths to the final nodes (`Chainagent.Research.Graph.spine/2`).
    calculate :spine, {:array, {:array, :uuid}}, Spine, public?: true
    # How others see its owner (`Owner`).
    calculate :owner_person, :map, Owner, public?: true
  end

  # What a chain shows as a tile: the span of its dated nodes and how many
  # sources stand behind it, each source counted once.
  aggregates do
    min :first_on, :nodes, :event_on, public?: true
    max :last_on, :nodes, :event_on, public?: true
    count :source_count, [:nodes, :citations], field: :source_id, uniq?: true, public?: true

    # The chains attached to it with each stance, counted while both chains are
    # public, and only those answering its claim as it stands and not hidden
    # (`Chainagent.Research.Attachment` `counted`).
    count :supporting_count, :attachments do
      filter expr(stance == :supports and counted)
      public? true
    end

    count :disputing_count, :attachments do
      filter expr(stance == :disputes and counted)
      public? true
    end

    count :other_count, :attachments do
      filter expr(stance == :none and counted)
      public? true
    end
  end

  actions do
    defaults [:read]

    # One chain with everything drawn of it: its nodes, each with its sources, any
    # chain it refers to and a Series' market and reading now, its links, and the
    # node ids on their dated planes and along its spine. Every node, source and
    # referenced chain is read under its own rules, so a reference to a chain the
    # reader may not see has none.
    read :display do
      get? true
      argument :id, :uuid, allow_nil?: false
      filter expr(id == ^arg(:id))

      prepare build(
                load: [
                  :planes,
                  :spine,
                  :links,
                  nodes: [
                    :referenced_chain,
                    :reading,
                    market: [:latest_price, :latest_hour],
                    citations: :source
                  ]
                ]
              )
    end

    # An owner's chains the reader may see, most recently changed first.
    read :by_owner do
      argument :owner_id, :integer, allow_nil?: false
      filter expr(owner_id == ^arg(:owner_id))
      prepare build(sort: [updated_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    # Public chains, most recently published first.
    read :public do
      filter expr(visibility == :public)
      prepare build(sort: [published_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    # The reader's own chains they may attach to the chain `target_id`: public,
    # with a node, not that chain, and not attached to it already; most recently
    # changed first.
    read :attachable do
      argument :target_id, :uuid, allow_nil?: false

      filter expr(
               owner_id == ^actor(:human_account_id) and visibility == :public and
                 id != ^arg(:target_id) and exists(nodes, true) and
                 not exists(attached_to, target_chain_id == ^arg(:target_id))
             )

      prepare build(sort: [updated_at: :desc, id: :desc])
    end

    # Public chains with a node citing the source, most recently published first.
    read :citing_source do
      argument :source_id, :uuid, allow_nil?: false

      filter expr(
               visibility == :public and exists(nodes.citations, source_id == ^arg(:source_id))
             )

      prepare build(sort: [published_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    # Public chains with a node citing any source whose URL begins with `prefix`,
    # such as multiple daily snapshots of the same Polymarket market.
    read :citing_url_prefix do
      argument :prefix, :string, allow_nil?: false, constraints: [max_length: 2048]

      filter expr(
               visibility == :public and
                 exists(nodes.citations, contains(source.url, ^arg(:prefix)))
             )

      prepare build(sort: [published_at: :desc, id: :desc])
      pagination keyset?: true, required?: false, default_limit: 20, max_page_size: 50
    end

    # The public chains with these ids, most recently published first.
    read :public_listed do
      argument :ids, {:array, :uuid}, allow_nil?: false
      filter expr(visibility == :public and id in ^arg(:ids))
      prepare build(sort: [published_at: :desc, id: :desc])
    end

    # Private chains with a node citing the source, most recently changed first:
    # the read's policy keeps them to their owner and the agents they paired.
    read :private_citing_source do
      argument :source_id, :uuid, allow_nil?: false

      filter expr(
               visibility == :private and exists(nodes.citations, source_id == ^arg(:source_id))
             )

      prepare build(sort: [updated_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    create :create do
      primary? true
      accept [:title, :claim, :description, :mode, :public_good]
      validate match(:title, RegentFormat.Name.pattern()), message: @shown_text
      validate match(:claim, RegentFormat.Name.pattern()), message: @shown_text
      validate match(:description, RegentFormat.Text.pattern()), message: @shown_text

      validate fn changeset, context ->
        if Ash.Changeset.get_attribute(changeset, :public_good) == true and
             not site_admin?(context.actor) do
          {:error,
           field: :public_good,
           message: "Only site admins can create a permanent public-good chain."}
        else
          :ok
        end
      end

      change set_attribute(:owner_id, actor(:human_account_id))

      change fn changeset, _context ->
        if Ash.Changeset.get_attribute(changeset, :public_good) == true do
          changeset
          |> Ash.Changeset.force_change_attribute(:visibility, :public)
          |> Ash.Changeset.force_change_attribute(:published_at, DateTime.utc_now())
        else
          changeset
        end
      end

      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change RecordRevision

      change after_action(fn _changeset, chain, _context ->
               if chain.visibility == :public do
                 with :ok <- Chainagent.Research.FeedEntry.Record.chain_published(chain),
                      do: {:ok, chain}
               else
                 {:ok, chain}
               end
             end)
    end

    update :edit do
      primary? true
      accept [:title, :claim, :description, :mode]
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      argument :reason, :string, constraints: [max_length: 500]
      require_atomic? false

      validate match(:title, RegentFormat.Name.pattern()),
        message: @shown_text,
        where: changing(:title)

      validate match(:claim, RegentFormat.Name.pattern()),
        message: @shown_text,
        where: changing(:claim)

      validate match(:description, RegentFormat.Text.pattern()),
        message: @shown_text,
        where: changing(:description)

      validate match(:reason, RegentFormat.Text.pattern()), message: @shown_text
      validate CurrentRevision
      change atomic_update(:revision, expr(revision + 1))
      # Only a new claim sentence moves the revision attachments answer.
      change atomic_update(:claim_revision, expr(revision + 1)), where: changing(:claim)
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change RecordRevision
    end

    # The rules are checked after the chain's row is written, while it is locked,
    # so the content they read cannot change before the publish commits.
    update :publish do
      accept []
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      argument :reason, :string, constraints: [max_length: 500]
      require_atomic? false
      validate match(:reason, RegentFormat.Text.pattern()), message: @shown_text
      validate CurrentRevision
      change atomic_update(:revision, expr(revision + 1))
      change transition_state(:public), always_atomic?: true
      change atomic_update(:published_at, expr(now()))

      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change PublishRules
      change RecordRevision
      change {Chainagent.Research.LakeChange.Enter, from: :chain}

      change after_action(fn _changeset, chain, _context ->
               with :ok <- Chainagent.Research.FeedEntry.Record.chain_published(chain),
                    do: {:ok, chain}
             end)
    end

    update :unpublish do
      accept []
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      argument :reason, :string, constraints: [max_length: 500]
      require_atomic? false
      validate match(:reason, RegentFormat.Text.pattern()), message: @shown_text

      validate fn changeset, _context ->
        if public_good?(changeset.data) do
          {:error,
           Chainagent.Research.Refused.exception(
             code: :public_good_locked,
             ids: [changeset.data.id]
           )}
        else
          :ok
        end
      end

      validate CurrentRevision
      change atomic_update(:revision, expr(revision + 1))
      change transition_state(:private), always_atomic?: true
      change set_attribute(:published_at, nil)
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change RecordRevision
    end

    # One-way lock turning a site chain into a permanent public good (auto-publishes if draft).
    update :mark_public_good do
      accept []
      require_atomic? false

      validate fn _changeset, context ->
        if site_admin?(context.actor),
          do: :ok,
          else: {:error, field: :public_good, message: "Only site admins can lock a public good."}
      end

      change transition_state(:public), always_atomic?: true
      change set_attribute(:public_good, true)

      change fn changeset, _context ->
        if is_nil(changeset.data.published_at) do
          Ash.Changeset.force_change_attribute(changeset, :published_at, DateTime.utc_now())
        else
          changeset
        end
      end
    end

    # Ties the chain to a market from the site's list, or to another in place of
    # the one it is tied to.
    update :tie do
      accept []
      argument :market_id, :uuid, allow_nil?: false
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      argument :reason, :string, constraints: [max_length: 500]
      require_atomic? false
      validate match(:reason, RegentFormat.Text.pattern()), message: @shown_text
      validate CurrentRevision
      validate Chainagent.Research.Chain.ListedMarket
      change atomic_update(:revision, expr(revision + 1))
      change set_attribute(:market_id, arg(:market_id))
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change RecordRevision
    end

    update :untie do
      accept []
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      argument :reason, :string, constraints: [max_length: 500]
      require_atomic? false
      validate match(:reason, RegentFormat.Text.pattern()), message: @shown_text
      validate present(:market_id), message: "This chain has no market."
      validate CurrentRevision
      change atomic_update(:revision, expr(revision + 1))
      change set_attribute(:market_id, nil)
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change RecordRevision
    end

    # The public chains tied to the market, most recently published first.
    read :tied_to_market do
      argument :market_id, :uuid, allow_nil?: false
      filter expr(visibility == :public and market_id == ^arg(:market_id))
      prepare build(sort: [published_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 20, max_page_size: 50
    end

    # Moves the revision on for a change to the chain's content, which records the
    # revision itself once its own rows are written
    # (`Chainagent.Research.Changes.TakeTurn`). Not for any other caller.
    update :advance do
      accept []
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      validate CurrentRevision
      change atomic_update(:revision, expr(revision + 1))
    end

    # What every agent surface answers (`AgentRead`, `AgentChange`).
    action :public_chains, :map do
      allow_nil? false

      constraints fields: [
                    chains: [type: {:array, :map}, allow_nil?: false],
                    pagination: [type: :map, allow_nil?: false]
                  ]

      argument :limit, :integer, constraints: [min: 1, max: 50], description: @limit_input
      argument :after, :string, constraints: [max_length: 2048], description: @after_input
      run {AgentRead, read: :public_chains}
    end

    action :my_chains, :map do
      argument :limit, :integer, constraints: [min: 1, max: 50], description: @limit_input
      argument :after, :string, constraints: [max_length: 2048], description: @after_input
      run {AgentRead, read: :my_chains}
    end

    action :read_chain, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input
      run {AgentRead, read: :read_chain}
    end

    action :agent_create, :map do
      argument :title, :string,
        allow_nil?: false,
        constraints: [max_length: 200],
        description: "The chain's title, up to 200 characters."

      argument :claim, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description:
          "The one sentence the chain sets out to show, on one line, up to 300 characters."

      argument :description, :string,
        constraints: [max_length: 5000],
        description: "More about the chain, up to 5,000 characters."

      argument :mode, :atom,
        constraints: [one_of: [:reporting, :thesis, :prediction]],
        description:
          "reporting for what happened, thesis for an argument, prediction for what will happen; reporting when left out."

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :create}
    end

    action :agent_edit, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :title, :string,
        constraints: [max_length: 200],
        description: "A new title, up to 200 characters; left as it is when left out."

      argument :claim, :string,
        constraints: [max_length: 300],
        description: "A new claim, one line of up to 300 characters; left as it is when left out."

      argument :description, :string,
        constraints: [max_length: 5000],
        description: "A new description, up to 5,000 characters; null removes it."

      argument :mode, :atom,
        constraints: [one_of: [:reporting, :thesis, :prediction]],
        description: "reporting, thesis or prediction; left as it is when left out."

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :edit}
    end

    action :agent_tie_market, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :market, :uuid,
        allow_nil?: false,
        description:
          "The market's id, as markets_list gives it. A chain tied to another market is tied to this one instead."

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :tie_market}
    end

    action :agent_untie_market, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :untie_market}
    end

    action :agent_publish, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :publish}
    end

    action :agent_unpublish, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :unpublish}
    end

    action :agent_look_up, :map do
      argument :chain, :uuid,
        allow_nil?: false,
        description: "Your person's chain to look for, as chains_mine gives it."

      argument :words, :string,
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 300, trim?: true],
        description:
          "What to look for, a few words of up to 300 characters, such as the chain's claim or an event on it."

      validate match(:words, RegentFormat.Name.pattern()), message: @shown_text
      run {AgentRead, read: :look_up}
    end

    # The possible items some words find for one of the owner's chains
    # (`Chainagent.Research.Lookup`).
    action :look_up, :map do
      argument :chain_id, :uuid, allow_nil?: false

      argument :words, :string,
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 300, trim?: true]

      validate match(:words, RegentFormat.Name.pattern()), message: @shown_text
      run Chainagent.Research.Lookup
    end
  end

  policies do
    # Anyone reads the public chains, except an app connected to a person's
    # account calling as itself: its token is for its identity tools alone.
    policy action(:public_chains) do
      forbid_if actor_attribute_equals(:role, :connected_app)
      authorize_if always()
    end

    # An agent's own reads and changes; each reads and writes the chain under the
    # rules below, as the agent.
    policy action([
             :my_chains,
             :read_chain,
             :agent_create,
             :agent_edit,
             :agent_tie_market,
             :agent_untie_market,
             :agent_publish,
             :agent_unpublish,
             :agent_look_up
           ]) do
      authorize_if actor_attribute_equals(:role, :agent)
    end

    # An agent reads a private chain only while it is paired with the owner.
    policy [action_type(:read), actor_attribute_equals(:role, :agent)] do
      authorize_if expr(visibility == :public)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action_type(:read) do
      authorize_if expr(visibility == :public)
      authorize_if expr(owner_id == ^actor(:human_account_id))
    end

    bypass action(:mark_public_good) do
      authorize_if actor_attribute_equals(:role, :system)
      authorize_if actor_attribute_equals(:admin?, true)
      authorize_if RegentAgents.Checks.Admin
      forbid_if always()
    end

    policy action_type([:create, :update]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action_type(:update) do
      authorize_if expr(owner_id == ^actor(:human_account_id))
    end

    # A lookup is the chain owner's, in person or through an agent they paired.
    policy action(:look_up) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action(:look_up) do
      authorize_if Chainagent.Research.Chain.Owned
    end
  end

  # Delivered after the transaction commits, to `topic/1` of the chain: every
  # accepted change moves the chain's revision through one of its updates (a change
  # to its content through `:advance`), and only the id and the new revision leave.
  # A page reads the chain again as its own reader.
  pub_sub do
    module Phoenix.PubSub
    name Chainagent.PubSub
    prefix "research"
    broadcast_type :broadcast
    publish_all :update, ["chain", :id], transform: &%{id: &1.data.id, revision: &1.data.revision}

    publish :create, ["public_chains"],
      filter: &(&1.data.visibility == :public),
      transform: fn _notification -> :changed end

    publish :publish, ["public_chains"], transform: fn _notification -> :changed end
    publish :unpublish, ["public_chains"], transform: fn _notification -> :changed end
    publish :mark_public_good, ["public_chains"], transform: fn _notification -> :changed end

    # A newly public citation can be the first item in either the Lake or Feed.
    publish :publish, ["arrivals"], transform: fn _ -> :placement end

    publish :advance, ["arrivals"],
      filter: &(&1.data.visibility == :public),
      transform: fn _ -> :placement end

    # Each new chain and each accepted change, told to its owner's own pages.
    publish_all :create, ["chains", :owner_id], transform: &%{id: &1.data.id}
    publish_all :update, ["chains", :owner_id], transform: &%{id: &1.data.id}
  end

  @doc "Whether a chain is a site-created public good that must always stay public."
  def public_good?(%__MODULE__{public_good: true}), do: true
  def public_good?(%{public_good: true}), do: true

  def public_good?(%{id: id}) when is_binary(id),
    do: Chainagent.Research.FeaturedReports.topic(id) != nil

  def public_good?(id) when is_binary(id),
    do: Chainagent.Research.FeaturedReports.topic(id) != nil

  def public_good?(_), do: false

  defp site_admin?(%{role: role}) when role in [:admin, :system], do: true
  defp site_admin?(%{admin?: true}), do: true
  defp site_admin?(_), do: false

  @doc "The topic every accepted change to the chain `id` is told on."
  def topic(id), do: "research:chain:#{id}"

  @doc "The topic each new chain of the person `owner_id`, and each change to one, is told on."
  def owner_topic(owner_id), do: "research:chains:#{owner_id}"
end
