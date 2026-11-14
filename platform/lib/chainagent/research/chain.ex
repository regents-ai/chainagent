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

  Publishing makes it public, which needs every point held up and every
  referenced chain public (`PublishRules`). Unpublishing returns it to private,
  always; a chain referring to it then finds it unavailable. `published_at` is
  when it was made public, and nil while it is private.

  Each accepted change is told to the pages open on the chain once it commits
  (`topic/1`); nothing durable depends on it.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias Chainagent.Research.Chain.{CurrentRevision, Owner, Planes, PublishRules, Spine}
  alias Chainagent.Research.Changes.RecordRevision

  @shown_text "Use letters, numbers and marks you can see."

  postgres do
    table "research_chains"
    repo(Chainagent.Repo)

    check_constraints do
      check_constraint(:revision, "research_chains_revision_not_negative", check: "revision >= 0")

      check_constraint(:published_at, "research_chains_published_when_public",
        check: "(visibility = 'public') = (published_at IS NOT NULL)"
      )
    end

    custom_indexes do
      index([:owner_id, :updated_at])
      index([:published_at], where: "visibility = 'public'")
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

    attribute :revision, :integer, allow_nil?: false, default: 0, public?: true
    attribute :published_at, :utc_datetime_usec, public?: true
    timestamps(public?: true)
  end

  relationships do
    belongs_to :owner, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
    end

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
  end

  actions do
    defaults [:read]

    # One chain with everything drawn of it: its nodes, each with its sources and
    # any chain it refers to, its links, and the node ids on their dated planes
    # and along its spine. Every node, source and referenced chain is read under
    # its own rules, so a reference to a chain the reader may not see has none.
    read :display do
      get? true
      argument :id, :uuid, allow_nil?: false
      filter expr(id == ^arg(:id))

      prepare build(
                load: [:planes, :spine, :links, nodes: [:referenced_chain, citations: :source]]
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

    # Public chains with a node citing the source, most recently published first.
    read :citing_source do
      argument :source_id, :uuid, allow_nil?: false

      filter expr(
               visibility == :public and exists(nodes.citations, source_id == ^arg(:source_id))
             )

      prepare build(sort: [published_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    create :create do
      primary? true
      accept [:title, :claim, :description, :mode]
      validate match(:title, RegentFormat.Name.pattern()), message: @shown_text
      validate match(:claim, RegentFormat.Name.pattern()), message: @shown_text
      validate match(:description, RegentFormat.Text.pattern()), message: @shown_text
      change set_attribute(:owner_id, actor(:human_account_id))
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change RecordRevision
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
      change set_attribute(:visibility, :public)

      change atomic_update(
               :published_at,
               expr(if is_nil(published_at), do: now(), else: published_at)
             )

      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change PublishRules
      change RecordRevision
    end

    update :unpublish do
      accept []
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      argument :reason, :string, constraints: [max_length: 500]
      require_atomic? false
      validate match(:reason, RegentFormat.Text.pattern()), message: @shown_text
      validate CurrentRevision
      change atomic_update(:revision, expr(revision + 1))
      change set_attribute(:visibility, :private)
      change set_attribute(:published_at, nil)
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change RecordRevision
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
  end

  policies do
    # An agent reads a private chain only while it is paired with the owner.
    policy [action_type(:read), actor_attribute_equals(:role, :agent)] do
      authorize_if expr(visibility == :public)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action_type(:read) do
      authorize_if expr(visibility == :public)
      authorize_if expr(owner_id == ^actor(:human_account_id))
    end

    policy action_type([:create, :update]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action_type(:update) do
      authorize_if expr(owner_id == ^actor(:human_account_id))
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
  end

  @doc "The topic every accepted change to the chain `id` is told on."
  def topic(id), do: "research:chain:#{id}"
end
