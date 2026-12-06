defmodule Chainagent.Research.Stream do
  @moduledoc """
  A feed the site collects into the Lake: a name and the address of an RSS, Atom
  or JSON Feed. A site admin adds, pauses, resumes and removes one
  (`RegentAgents.Checks.Admin`); anyone reads them, so the Lake can say where each
  item came from.

  Every minute AshOban's sweep queues each active Stream that is due, never read
  or last read at least `collect_every_minutes` ago (`config :chainagent,
  :streams`), for one job of its own (`:collect`, queue `stream_reads`). The job
  reads the feed outside any transaction (`Chainagent.Research.StreamFeed`) and
  saves each of its first `entries_per_run` entries as a Source
  (`Chainagent.Research.Source` `:collect`), unless one is already kept under its
  link: the Stream that first brings a link stays its origin. A Stream records
  when it was last read (`checked_at`), when that last worked (`collected_at`)
  and, while the last read failed, why (`failure`, a reason
  `Chainagent.Research.Source` lists, or `not_a_feed`). A failing Stream waits for
  its next turn and holds up no other; a job that fails outright records
  `unreadable` (`:collect_failed`). Removing a Stream keeps its items, with no
  origin.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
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
    table "research_streams"
    repo(Chainagent.Repo)
  end

  attributes do
    uuid_primary_key :id

    attribute :name, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 80]

    attribute :url, :string, allow_nil?: false, public?: true, constraints: [max_length: 2048]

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

    create_timestamp :inserted_at, public?: true
  end

  identities do
    identity :unique_url, [:url], message: "That feed is already a Stream."
  end

  relationships do
    has_many :sources, Chainagent.Research.Source
  end

  aggregates do
    count :item_count, :sources, public?: true
  end

  actions do
    defaults [:read]

    # Every Stream, by name.
    read :by_name do
      prepare build(sort: [name: :asc, id: :asc])
    end

    create :add do
      accept [:name, :url, :kind]
      validate match(:name, RegentFormat.Name.pattern()), message: @shown_text
      change Chainagent.Research.Stream.FeedUrl

      change after_action(fn _changeset, stream, _context ->
               with :ok <- Chainagent.Research.FeedEntry.Record.stream_added(stream),
                    do: {:ok, stream}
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

    # The job's one read of the feed, outside any transaction.
    update :collect do
      accept []
      transaction? false
      require_atomic? false
      change Chainagent.Research.Stream.Collect
    end

    # A job that failed outright: the Stream waits for its next turn.
    update :collect_failed do
      accept []
      argument :error, :term
      change set_attribute(:checked_at, &DateTime.utc_now/0)
      change set_attribute(:failure, :unreadable)
    end
  end

  oban do
    triggers do
      # Each due Stream is its own job, so one slow or failing feed holds up no
      # other. One try: the next turn is the next try.
      trigger :collect do
        action :collect

        where expr(
                state == :active and (is_nil(checked_at) or checked_at <= ago(^@every, :minute))
              )

        scheduler_cron "* * * * *"
        queue :stream_reads
        max_attempts 1
        on_error :collect_failed
        # A job that gives up logs one safe line (RegentHttp.UnexpectedFailure), not raw text.
        log_errors? false
        log_final_error? false
        lock_for_update? false
        worker_module_name Chainagent.Research.Stream.Workers.Collect
        scheduler_module_name Chainagent.Research.Stream.Schedulers.Collect
      end
    end
  end

  policies do
    bypass AshOban.Checks.AshObanInteraction do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action([:add, :pause, :resume, :remove]) do
      authorize_if RegentAgents.Checks.Admin
    end
  end
end
