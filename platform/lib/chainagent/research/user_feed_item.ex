defmodule Chainagent.Research.UserFeedItem do
  @moduledoc """
  An entry pulled from a person's `Chainagent.Research.UserFeed`. Always scoped
  strictly to its owner so private feed entries never enter the Public Lake.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "research_user_feed_items"
    repo(Chainagent.Repo)

    references do
      reference(:user_feed, on_delete: :delete, index?: true)
    end

    custom_indexes do
      index([:owner_id, :inserted_at])
      index([:user_feed_id, :published_at])
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :url, :string, allow_nil?: false, public?: true, constraints: [max_length: 2048]
    attribute :title, :string, allow_nil?: false, public?: true, constraints: [max_length: 300]
    attribute :summary, :string, public?: true, constraints: [max_length: 1_000]
    attribute :publisher, :string, public?: true, constraints: [max_length: 200]
    attribute :published_at, :utc_datetime_usec, public?: true
    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :user_feed, Chainagent.Research.UserFeed, allow_nil?: false, public?: true

    belongs_to :owner, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
    end
  end

  identities do
    identity :unique_feed_url, [:user_feed_id, :url]
  end

  actions do
    defaults [:read]

    read :mine do
      filter expr(owner_id == ^actor(:human_account_id))
      prepare build(sort: [published_at: :desc_nils_last, inserted_at: :desc], limit: 120)
    end

    create :record do
      accept [:user_feed_id, :owner_id, :url, :title, :summary, :publisher, :published_at]
      upsert? true
      upsert_identity :unique_feed_url
      upsert_fields [:title, :summary, :publisher, :published_at]
    end
  end

  policies do
    bypass AshOban.Checks.AshObanInteraction do
      authorize_if always()
    end

    bypass actor_attribute_equals(:role, :system) do
      authorize_if always()
    end

    policy action([:read, :mine]) do
      authorize_if expr(owner_id == ^actor(:human_account_id))
    end
  end
end
