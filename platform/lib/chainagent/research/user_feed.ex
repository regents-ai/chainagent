defmodule Chainagent.Research.UserFeed do
  @moduledoc """
  A data feed in a person's Data Inventory (`research_user_feeds`): either a
  public feed selected from `Chainagent.Research.DataCatalog` (`visibility:
  :public`) or a private feed URL the person added (`visibility: :private`).

  Active feeds are swept on `:stream_reads` by AshOban and can also be pulled on
  demand by their owner. Pulled entries are stored in
  `Chainagent.Research.UserFeedItem`, strictly scoped to the feed owner so
  private data feeds never leak into the Public Lake.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshOban]

  @every Application.compile_env!(:chainagent, [:streams, :collect_every_minutes])
  @shown_text "Use letters, numbers and marks you can see."
  @failures [
    :not_secure,
    :private_address,
    :not_found,
    :refused,
    :site_error,
    :timed_out,
    :unreachable,
    :too_large,
    :too_many_redirects,
    :unreadable,
    :not_a_feed
  ]

  postgres do
    table "research_user_feeds"
    repo(Chainagent.Repo)

    custom_indexes do
      index([:owner_id, :visibility, :inserted_at])
      index([:state, :checked_at])
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :name, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 80]

    attribute :url, :string, allow_nil?: false, public?: true, constraints: [max_length: 2048]

    attribute :visibility, :atom,
      allow_nil?: false,
      default: :private,
      public?: true,
      constraints: [one_of: [:public, :private]]

    attribute :catalog_key, :string, public?: true, constraints: [max_length: 80]

    attribute :category, :string,
      allow_nil?: false,
      default: "private",
      public?: true,
      constraints: [min_length: 1, max_length: 40]

    attribute :kind, :atom,
      allow_nil?: false,
      default: :feed,
      public?: true,
      constraints: [one_of: [:feed, :github_releases, :web_page]]

    attribute :state, :atom,
      allow_nil?: false,
      default: :active,
      public?: true,
      constraints: [one_of: [:active, :paused]]

    attribute :include_keywords, :string,
      allow_nil?: false,
      default: "",
      public?: true,
      constraints: [max_length: 400, allow_empty?: true]

    attribute :exclude_keywords, :string,
      allow_nil?: false,
      default: "",
      public?: true,
      constraints: [max_length: 400, allow_empty?: true]

    attribute :highlight_keywords, :string,
      allow_nil?: false,
      default: "",
      public?: true,
      constraints: [max_length: 400, allow_empty?: true]

    attribute :pinned, :boolean, allow_nil?: false, default: false, public?: true

    attribute :position, :integer,
      allow_nil?: false,
      default: 0,
      public?: true,
      constraints: [min: 0]

    attribute :etag, :string, constraints: [max_length: 512]
    attribute :last_modified, :string, constraints: [max_length: 200]
    attribute :content_hash, :string, constraints: [max_length: 64]

    attribute :last_status, :atom,
      public?: true,
      constraints: [one_of: [:ok, :not_modified, :unchanged, :skipped_rate_limit, :error]]

    attribute :consecutive_failures, :integer,
      allow_nil?: false,
      default: 0,
      public?: true,
      constraints: [min: 0]

    attribute :checked_at, :utc_datetime_usec, public?: true
    attribute :collected_at, :utc_datetime_usec, public?: true
    attribute :failure, :atom, public?: true, constraints: [one_of: @failures]

    timestamps(public?: true)
  end

  relationships do
    belongs_to :owner, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
    end

    has_many :items, Chainagent.Research.UserFeedItem
  end

  aggregates do
    count :item_count, :items, public?: true
  end

  identities do
    identity :unique_owner_url, [:owner_id, :url],
      message: "That feed is already in your Data Inventory."
  end

  actions do
    defaults [:read]

    read :mine do
      filter expr(owner_id == ^actor(:human_account_id))

      prepare build(
                sort: [pinned: :desc, position: :asc, visibility: :desc, name: :asc, id: :asc]
              )
    end

    create :add do
      accept [
        :name,
        :url,
        :visibility,
        :catalog_key,
        :category,
        :kind,
        :include_keywords,
        :exclude_keywords,
        :highlight_keywords,
        :pinned,
        :position
      ]

      validate match(:name, RegentFormat.Name.pattern()), message: @shown_text
      change Chainagent.Research.Stream.FeedUrl
      change set_attribute(:owner_id, actor(:human_account_id))

      change fn changeset, _context ->
        normalize_shaping_keywords(changeset)
      end

      change after_action(fn _changeset, feed, _context ->
               with :ok <- Chainagent.Research.FeedEntry.Record.user_feed_published(feed),
                    do: {:ok, feed}
             end)
    end

    update :shape do
      accept [:include_keywords, :exclude_keywords, :highlight_keywords, :pinned, :position]
      require_atomic? false

      change fn changeset, _context ->
        normalize_shaping_keywords(changeset)
      end
    end

    update :set_visibility do
      accept [:visibility]
      require_attributes [:visibility]
      require_atomic? false

      change after_action(fn changeset, feed, _context ->
               became_public? =
                 changeset.data.visibility != :public and feed.visibility == :public

               if became_public? do
                 with :ok <- Chainagent.Research.FeedEntry.Record.user_feed_published(feed),
                      do: {:ok, feed}
               else
                 {:ok, feed}
               end
             end)
    end

    update :pause do
      accept []
      change set_attribute(:state, :paused)
    end

    update :resume do
      accept []
      change set_attribute(:state, :active)
    end

    destroy :remove do
      primary? true
    end

    update :collect do
      accept []
      transaction? false
      require_atomic? false
      change Chainagent.Research.UserFeed.Collect
    end

    update :collect_failed do
      accept []
      argument :error, :term
      change set_attribute(:checked_at, &DateTime.utc_now/0)
      change set_attribute(:failure, :unreadable)
    end
  end

  oban do
    triggers do
      trigger :collect do
        action :collect

        where expr(
                state == :active and (is_nil(checked_at) or checked_at <= ago(^@every, :minute))
              )

        scheduler_cron "* * * * *"
        queue :stream_reads
        max_attempts 1
        on_error :collect_failed
        log_errors? false
        log_final_error? false
        lock_for_update? false
        worker_module_name Chainagent.Research.UserFeed.Workers.Collect
        scheduler_module_name Chainagent.Research.UserFeed.Schedulers.Collect
      end
    end
  end

  pub_sub do
    module Phoenix.PubSub
    name Chainagent.PubSub
    prefix "research"
    broadcast_type :broadcast
    transform fn _notification -> :changed end
    publish :add, ["pulls", :owner_id]
    publish :pause, ["pulls", :owner_id]
    publish :resume, ["pulls", :owner_id]
    publish :shape, ["pulls", :owner_id]
    publish :collect, ["pulls", :owner_id]
    publish :remove, ["pulls", :owner_id]
  end

  policies do
    bypass AshOban.Checks.AshObanInteraction do
      authorize_if always()
    end

    bypass actor_attribute_equals(:role, :system) do
      authorize_if always()
    end

    policy action(:read) do
      authorize_if expr(visibility == :public)
      authorize_if expr(owner_id == ^actor(:human_account_id))
    end

    policy action(:mine) do
      authorize_if expr(owner_id == ^actor(:human_account_id))
    end

    policy action(:add) do
      authorize_if actor_attribute_equals(:role, :human)
    end

    policy action([:set_visibility, :shape, :pause, :resume, :remove, :collect]) do
      authorize_if expr(owner_id == ^actor(:human_account_id))
    end
  end

  defp normalize_shaping_keywords(changeset) do
    Enum.reduce([:include_keywords, :exclude_keywords, :highlight_keywords], changeset, fn field,
                                                                                           cs ->
      case Ash.Changeset.fetch_change(cs, field) do
        {:ok, value} ->
          Ash.Changeset.force_change_attribute(
            cs,
            field,
            Chainagent.Research.SignalFilter.normalize_keywords(value)
          )

        :error ->
          cs
      end
    end)
  end
end
