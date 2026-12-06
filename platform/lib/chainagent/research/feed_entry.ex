defmodule Chainagent.Research.FeedEntry do
  @moduledoc """
  One entry in the chronological Feed (`research_feed_entries`): a public chain
  published (`:chain`), a move on a public chain (`:move`), a published Take
  (`:take`, never individual strategy runs or trade receipts), or a public data
  feed added (`:data_feed`).

  Entries hold only foreign keys to their live records (plus a Move's change
  label and before/after counts) and never duplicate private content. Read
  policies check the live visibility of each pointed record so making a chain
  private, archiving a Take or making a data feed private removes its entries
  immediately for every visitor, signed-in person and agent.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Chainagent.Research.ActivityAgent
  alias Chainagent.Research.FeedEntry.{ActorPerson, FilterFollowing}

  postgres do
    table "research_feed_entries"
    repo(Chainagent.Repo)

    references do
      reference(:actor, on_delete: :nilify)
      reference(:chain, on_delete: :delete)
      reference(:revision, on_delete: :delete)
      reference(:take, on_delete: :delete)
      reference(:user_feed, on_delete: :delete)
      reference(:stream, on_delete: :delete)
      reference(:source, on_delete: :nilify)
    end

    check_constraints do
      check_constraint(:kind, "research_feed_entries_target",
        check: """
        (kind = 'chain' AND chain_id IS NOT NULL)
        OR (kind = 'move' AND chain_id IS NOT NULL AND revision_id IS NOT NULL)
        OR (kind = 'take' AND take_id IS NOT NULL)
        OR (kind = 'data_feed' AND (user_feed_id IS NOT NULL OR stream_id IS NOT NULL))
        """
      )
    end

    custom_indexes do
      index([:inserted_at, :id])
      index([:actor_id, :inserted_at])
      index([:chain_id, :inserted_at])
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :kind, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:chain, :move, :take, :data_feed]]

    attribute :summary, :string, public?: true, constraints: [max_length: 300]
    attribute :before_supporting, :integer, public?: true
    attribute :before_disputing, :integer, public?: true
    attribute :after_supporting, :integer, public?: true
    attribute :after_disputing, :integer, public?: true

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :actor, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      public? true
      attribute_public? true
      attribute_writable? true
    end

    belongs_to :chain, Chainagent.Research.Chain do
      public? true
      attribute_public? true
      attribute_writable? true
    end

    belongs_to :revision, Chainagent.Research.Revision do
      public? true
      attribute_public? true
      attribute_writable? true
    end

    belongs_to :take, Chainagent.Autotake.Take do
      public? true
      attribute_public? true
      attribute_writable? true
    end

    belongs_to :user_feed, Chainagent.Research.UserFeed do
      public? true
      attribute_public? true
      attribute_writable? true
    end

    belongs_to :stream, Chainagent.Research.Stream do
      public? true
      attribute_public? true
      attribute_writable? true
    end

    belongs_to :source, Chainagent.Research.Source do
      public? true
      attribute_public? true
      attribute_writable? true
    end
  end

  calculations do
    calculate :actor_person, :map, ActorPerson, public?: true
  end

  actions do
    defaults [:read]

    read :stream do
      argument :scope, :atom, default: :everyone, constraints: [one_of: [:everyone, :following]]
      argument :kind, :atom, constraints: [one_of: [:chain, :move, :take, :data_feed]]

      filter expr(is_nil(^arg(:kind)) or kind == ^arg(:kind))
      prepare FilterFollowing
      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 24, max_page_size: 50
    end

    create :record do
      accept [
        :kind,
        :actor_id,
        :chain_id,
        :revision_id,
        :take_id,
        :user_feed_id,
        :stream_id,
        :source_id,
        :summary,
        :before_supporting,
        :before_disputing,
        :after_supporting,
        :after_disputing
      ]
    end

    action :read_activity, :map do
      allow_nil? false

      constraints fields: [
                    entries: [type: {:array, :map}, allow_nil?: false],
                    pagination: [type: :map, allow_nil?: false]
                  ]

      argument :kind, :atom,
        constraints: [one_of: [:chain, :move, :take, :data_feed]],
        description: "Only entries of one kind: chain, move, take or data_feed."

      argument :limit, :integer,
        constraints: [min: 1, max: 50],
        description: "Entries a page, 1 to 50; 24 when left out."

      argument :after, :string,
        constraints: [max_length: 2048],
        description: "The previous page's pagination.next_cursor, for older entries."

      run {ActivityAgent, op: :activity}
    end

    action :read_following_activity, :map do
      argument :kind, :atom,
        constraints: [one_of: [:chain, :move, :take, :data_feed]],
        description: "Only entries of one kind: chain, move, take or data_feed."

      argument :limit, :integer,
        constraints: [min: 1, max: 50],
        description: "Entries a page, 1 to 50; 24 when left out."

      argument :after, :string,
        constraints: [max_length: 2048],
        description: "The previous page's pagination.next_cursor, for older entries."

      run {ActivityAgent, op: :following}
    end
  end

  policies do
    bypass actor_attribute_equals(:role, :system) do
      authorize_if always()
    end

    policy action(:read_activity) do
      forbid_if actor_attribute_equals(:role, :connected_app)
      authorize_if always()
    end

    policy action(:read_following_activity) do
      authorize_if actor_attribute_equals(:role, :agent)
    end

    policy action_type(:read) do
      authorize_if expr(
                     (kind in [:chain, :move] and chain.visibility == :public) or
                       (kind == :take and take.status == :published) or
                       (kind == :data_feed and
                          (not is_nil(stream_id) or user_feed.visibility == :public))
                   )
    end
  end
end
