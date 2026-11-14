defmodule Chainagent.Research.Source do
  @moduledoc """
  One link to something published, shared by every node in every chain that cites
  it. The link is kept in its one spelling (`Chainagent.Research.SourceUrl`), and
  the database holds one row per spelling, so any spelling of a link already here
  finds that row (`:find_or_create`).

  The site reads each new link's page once (`Chainagent.Research.SourcePage`), in a
  job queued in the same transaction that saves the link, and `fetch_state` says
  how that went:

  - `:link_supplied`: not read yet. Its title, publisher and date are what the
    first person to supply it said, and it is cited all the same.
  - `:retrieved`: read at `read_at`. The page's own title and site name replace
    the supplied ones where the page states them, `excerpt` is its description or
    opening text, and the date it states it was published fills `published_on`
    when nobody gave one. Nothing else of the page is kept.
  - `:unavailable`: tried at `read_at` and not read, for `unavailable_reason`:
    `not_secure` (only secure links are read), `private_address`, `not_found`,
    `refused`, `site_error`, `timed_out`, `unreachable`, `not_a_page`,
    `too_large`, `too_many_redirects` or `unreadable`. A failure another try may
    change (`timed_out`, `unreachable`, `site_error`, a 429 `refused`) is tried
    again by the job, three tries in all, before it is recorded. A signed-in
    person, or an agent they paired, asks for it to be read again (`:retry`).

  Reads are held to allowances (`Chainagent.Limits`): `source`, the new links a
  writer adds a day; `source_retry`, the reads they ask for again a day; and
  `source_host`, the reads of any one site a minute, past which the job waits.
  The job's arguments name the source alone, and nothing is logged.

  Everyone reads every source; a signed-in person, or an agent they paired, adds
  one. A change of state is told on `topic/1`.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshOban]

  alias Chainagent.Research.SourceUrl

  @shown_text "Use letters, numbers and marks you can see."
  @reasons [
    :not_secure,
    :private_address,
    :not_found,
    :refused,
    :site_error,
    :timed_out,
    :unreachable,
    :not_a_page,
    :too_large,
    :too_many_redirects,
    :unreadable
  ]

  postgres do
    table "research_sources"
    repo(Chainagent.Repo)

    check_constraints do
      check_constraint(:fetch_state, "research_sources_fetch_state",
        check: """
        (fetch_state = 'link_supplied' AND read_at IS NULL AND unavailable_reason IS NULL)
        OR (fetch_state = 'retrieved' AND read_at IS NOT NULL AND unavailable_reason IS NULL)
        OR (fetch_state = 'unavailable' AND read_at IS NOT NULL AND unavailable_reason IS NOT NULL)
        """
      )
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :url, :string, allow_nil?: false, public?: true, constraints: [max_length: 2048]
    attribute :title, :string, allow_nil?: false, public?: true, constraints: [max_length: 300]
    attribute :publisher, :string, public?: true, constraints: [max_length: 200]
    attribute :published_on, :date, public?: true

    attribute :fetch_state, :atom,
      allow_nil?: false,
      default: :link_supplied,
      public?: true,
      constraints: [one_of: [:link_supplied, :retrieved, :unavailable]]

    attribute :unavailable_reason, :atom, public?: true, constraints: [one_of: @reasons]
    attribute :read_at, :utc_datetime_usec, public?: true
    attribute :excerpt, :string, public?: true, constraints: [max_length: 300]

    create_timestamp :inserted_at, public?: true
  end

  identities do
    identity :unique_url, [:url]
  end

  actions do
    defaults [:read]

    # The sources with these ids, in no set order.
    read :listed do
      argument :ids, {:array, :uuid}, allow_nil?: false
      filter expr(id in ^arg(:ids))
    end

    # The source already here under the same link answers, as it is: the
    # database hands back its row instead of writing a second. A new one is
    # queued to be read once.
    create :find_or_create do
      accept [:url, :title, :publisher, :published_on]

      upsert? true
      upsert_identity :unique_url
      upsert_fields []
      upsert_condition expr(false)
      return_skipped_upsert? true

      validate match(:title, RegentFormat.Name.pattern()), message: @shown_text
      validate match(:publisher, RegentFormat.Name.pattern()), message: @shown_text

      change fn changeset, _context ->
        url = Ash.Changeset.get_attribute(changeset, :url)

        case is_binary(url) && SourceUrl.normalize(url) do
          {:ok, url} ->
            Ash.Changeset.force_change_attribute(changeset, :url, url)

          :error ->
            Ash.Changeset.add_error(changeset,
              field: :url,
              message: "Use a full http or https link."
            )

          false ->
            changeset
        end
      end

      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change Chainagent.Research.Source.ReadOnce
    end

    # The job's one read of the page, outside any transaction.
    update :retrieve do
      transaction? false
      require_atomic? false
      change Chainagent.Research.Source.Retrieve
    end

    # An unavailable source, read again.
    update :retry do
      require_atomic? false

      validate attribute_equals(:fetch_state, :unavailable),
        message: "Only a source that couldn’t be read is read again."

      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}

      change {Chainagent.Limits.LimitWrites,
              allowance: :source_retry,
              field: :fetch_state,
              message: "That is as many links as a day allows reading again. Try again tomorrow."}

      change set_attribute(:fetch_state, :link_supplied)
      change set_attribute(:unavailable_reason, nil)
      change set_attribute(:read_at, nil)
      change run_oban_trigger(:retrieve)
    end

    # The source already here under a link and the public chains citing it, as
    # every agent surface answers it (`Chainagent.Research.AgentRead`).
    action :find_by_link, :map do
      argument :url, :string,
        allow_nil?: false,
        constraints: [max_length: 2048],
        description: "The full http or https link, in any spelling."

      argument :limit, :integer,
        constraints: [min: 1, max: 50],
        description: "Chains a page, 1 to 50; 50 when left out."

      argument :after, :string,
        constraints: [max_length: 2048],
        description: "The previous page's pagination.next_cursor, for more."

      run {Chainagent.Research.AgentRead, read: :find_by_link}
    end

    # One source by its id and the public chains citing it, as every agent
    # surface answers it (`Chainagent.Research.AgentRead`).
    action :read_source, :map do
      argument :source, :uuid, allow_nil?: false, description: "The source's id."

      argument :limit, :integer,
        constraints: [min: 1, max: 50],
        description: "Chains a page, 1 to 50; 50 when left out."

      argument :after, :string,
        constraints: [max_length: 2048],
        description: "The previous page's pagination.next_cursor, for more."

      run {Chainagent.Research.AgentRead, read: :read_source}
    end

    # A paired agent asks for an unavailable source to be read again, as its
    # person can on the source's page.
    action :agent_retry, :map do
      argument :source, :uuid,
        allow_nil?: false,
        description: "The id of a source whose fetch_state is unavailable."

      run Chainagent.Research.Source.AgentRetry
    end
  end

  oban do
    triggers do
      # Each new source, and each one asked for again, queues its own job, so
      # there is no sweep. One job a source at a time; a job whose source has
      # since been read ends unrun.
      trigger :retrieve do
        action :retrieve
        where expr(fetch_state == :link_supplied)
        queue :source_reads
        max_attempts 3
        log_errors? false
        log_final_error? false
        lock_for_update? false
        scheduler_cron false
        worker_module_name Chainagent.Research.Source.Workers.Retrieve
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

    # Anyone looks a link or a source up, except an app connected to a person's
    # account calling as itself: its token is for its identity tools alone.
    policy action([:find_by_link, :read_source]) do
      forbid_if actor_attribute_equals(:role, :connected_app)
      authorize_if always()
    end

    policy action(:agent_retry) do
      authorize_if actor_attribute_equals(:role, :agent)
    end

    policy action_type(:create) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action(:retry) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end
  end

  # Delivered after the change commits, to `topic/1` of the source: only its id
  # and state leave, never which chain cites it. A page reads it again as its own
  # reader.
  pub_sub do
    module Phoenix.PubSub
    name Chainagent.PubSub
    prefix "research"
    broadcast_type :broadcast

    publish_all :update, ["source", :id],
      transform: &%{id: &1.data.id, fetch_state: &1.data.fetch_state}
  end

  @doc "The topic each change of the source `id`'s state is told on."
  def topic(id), do: "research:source:#{id}"
end
