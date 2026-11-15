defmodule Chainagent.Research.Source do
  @moduledoc """
  One link to something published, shared by every node in every chain that cites
  it. The link is kept in its one spelling (`Chainagent.Research.SourceUrl`), and
  the database holds one row per spelling, so any spelling of a link already here
  finds that row (`:find_or_create`).

  A source is a link a person or agent cites (`:find_or_create`), brings to the
  Lake (`:bring`, `Chainagent.Research.Source.Bring`), or an entry of a feed the
  site collects (`:collect`, from `Chainagent.Research.Stream`), with the feed's
  title, `summary` (the entry's text, up to 1,000 characters), `published_at`,
  publisher and the Stream that first brought it (`stream_id`).

  The Lake is public, and a source is in it (`in_lake`, the one rule every page
  and agent read keeps, through the read policy below) only while a Stream or a
  person or agent brought it (`brought_at`, when it first was) or a public chain
  cites it. A link cited only on private chains, or kept only in a person's
  keeps (`Chainagent.Research.Keep`), is read by nobody but the person whose
  chain cites it or who kept it, and the agents they paired.

  The site reads a link's page once (`Chainagent.Research.SourcePage`), in a job
  queued in the transaction that saves it when a person or agent first cites or
  saves it (`Chainagent.Research.Source.ReadOnce`); an item a Stream brings waits
  unread until then. `fetch_state` says how that went:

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

  Jev labels each new item once, in a job queued with it, while the server has a
  Jev key (`:label`, `Chainagent.Research.LakeLabels`): `label` is `:hype`,
  `:fact` or `:signal`, with `label_model` and `labelled_at`; with no key, or past
  the day's questions until the next day, an item has none. `label_asked_at` is
  when its question was taken, the day's count.

  `:lake` reads the items that arrived in a slice of time, newest first,
  optionally of one label or Stream; `:feed` the items placed on public chains in
  a slice, the most placed first (`placements`). `public_chain_count` counts the
  public chains citing an item; a private chain is never counted.

  A signed-in person, or an agent they paired, adds or brings one, and the system
  saves a Stream's. Each item brought into the Lake and each new label is
  recorded for the agents' change stream in the same transaction
  (`Chainagent.Research.LakeChange`). A change of state is told on `topic/1`,
  and each new label also on `lake_topic/0`.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshOban]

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

    references do
      # Removing a Stream keeps its items, with no origin.
      reference(:stream, on_delete: :nilify)
    end

    check_constraints do
      check_constraint(:fetch_state, "research_sources_fetch_state",
        check: """
        (fetch_state = 'link_supplied' AND read_at IS NULL AND unavailable_reason IS NULL)
        OR (fetch_state = 'retrieved' AND read_at IS NOT NULL AND unavailable_reason IS NULL)
        OR (fetch_state = 'unavailable' AND read_at IS NOT NULL AND unavailable_reason IS NOT NULL)
        """
      )

      # A label comes with its model and its time, and only for an item asked.
      check_constraint(:label, "research_sources_label",
        check: """
        (label IS NULL AND label_model IS NULL AND labelled_at IS NULL)
        OR (label IS NOT NULL AND label_model IS NOT NULL AND labelled_at IS NOT NULL
            AND label_asked_at IS NOT NULL)
        """
      )
    end

    custom_indexes do
      # The Lake's slices, all items or one label's or one Stream's, newest
      # first; the day's questions to Jev.
      index([:inserted_at])
      index([:label, :inserted_at])
      index([:stream_id, :inserted_at])
      index([:label_asked_at])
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
    attribute :summary, :string, public?: true, constraints: [max_length: 1_000]
    attribute :published_at, :utc_datetime_usec, public?: true

    attribute :label, :atom, public?: true, constraints: [one_of: [:hype, :fact, :signal]]
    attribute :label_model, :string, public?: true, constraints: [max_length: 200]
    attribute :labelled_at, :utc_datetime_usec, public?: true
    attribute :label_asked_at, :utc_datetime_usec

    # When a Stream, a person or an agent first brought it to the Lake; nil for a
    # link only ever cited.
    attribute :brought_at, :utc_datetime_usec, public?: true

    create_timestamp :inserted_at, public?: true
  end

  identities do
    identity :unique_url, [:url]
  end

  relationships do
    belongs_to :stream, Chainagent.Research.Stream, public?: true, attribute_public?: true
    has_many :citations, Chainagent.Research.Citation
    has_many :keeps, Chainagent.Research.Keep
  end

  aggregates do
    count :public_chain_count, [:citations, :node, :chain] do
      public? true
      uniq? true
      field :id
      filter expr(visibility == :public)
    end
  end

  calculations do
    # The Lake's one rule: an item is in the public Lake while a Stream, a person
    # or an agent brought it, or a public chain cites it.
    calculate :in_lake,
              :boolean,
              expr(
                not is_nil(brought_at) or
                  exists(citations, node.chain.visibility == :public)
              ),
              public?: true

    # The public chains that placed the item in the slice from `since` to `until`
    # (`Chainagent.Research.Citation` `inserted_at`), each counted once, and when
    # the last of them did; a private chain is never counted.
    calculate :placements,
              :integer,
              expr(
                count(citations,
                  field: :chain_id,
                  uniq?: true,
                  query: [
                    filter:
                      expr(
                        inserted_at >= ^arg(:since) and inserted_at < ^arg(:until) and
                          node.chain.visibility == :public
                      )
                  ]
                )
              ) do
      argument :since, :utc_datetime_usec, allow_nil?: false
      argument :until, :utc_datetime_usec, allow_nil?: false
    end

    calculate :last_placed_at,
              :utc_datetime_usec,
              expr(
                max(citations,
                  field: :inserted_at,
                  query: [
                    filter:
                      expr(
                        inserted_at >= ^arg(:since) and inserted_at < ^arg(:until) and
                          node.chain.visibility == :public
                      )
                  ]
                )
              ) do
      argument :since, :utc_datetime_usec, allow_nil?: false
      argument :until, :utc_datetime_usec, allow_nil?: false
    end

    calculate :placing_chain_ids,
              {:array, :uuid},
              expr(
                list(citations,
                  field: :chain_id,
                  uniq?: true,
                  query: [
                    filter:
                      expr(
                        inserted_at >= ^arg(:since) and inserted_at < ^arg(:until) and
                          node.chain.visibility == :public
                      )
                  ]
                )
              ) do
      argument :since, :utc_datetime_usec, allow_nil?: false
      argument :until, :utc_datetime_usec, allow_nil?: false
    end
  end

  actions do
    defaults [:read]

    # The sources with these ids, in no set order.
    read :listed do
      argument :ids, {:array, :uuid}, allow_nil?: false
      filter expr(id in ^arg(:ids))
    end

    # The items that arrived from `since` to `until`, newest first, of one label
    # or one Stream when given.
    read :lake do
      argument :since, :utc_datetime_usec, allow_nil?: false
      argument :until, :utc_datetime_usec, allow_nil?: false
      argument :label, :atom, constraints: [one_of: [:hype, :fact, :signal]]
      argument :stream_id, :uuid

      filter expr(inserted_at >= ^arg(:since) and inserted_at < ^arg(:until))
      filter expr(is_nil(^arg(:label)) or label == ^arg(:label))
      filter expr(is_nil(^arg(:stream_id)) or stream_id == ^arg(:stream_id))

      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    # The items placed on public chains from `since` to `until`, the most placed
    # first, then the most recently placed.
    read :feed do
      argument :since, :utc_datetime_usec, allow_nil?: false
      argument :until, :utc_datetime_usec, allow_nil?: false

      filter expr(
               exists(
                 citations,
                 inserted_at >= ^arg(:since) and inserted_at < ^arg(:until) and
                   node.chain.visibility == :public
               )
             )

      prepare Chainagent.Research.Source.MostPlaced
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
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

      change Chainagent.Research.Source.NormalizeUrl
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change Chainagent.Research.Source.ReadOnce
      change Chainagent.Research.Source.QueueLabel
    end

    # A Stream's entry, saved as the system (`Chainagent.Research.Stream.Collect`).
    # A link already in the Lake is left as it is, so the first Stream or person
    # to bring it stays its origin; one only ever cited is brought now, by this
    # Stream. The page is not read until someone cites it.
    create :collect do
      accept [:url, :title, :publisher, :summary, :published_at, :stream_id]

      upsert? true
      upsert_identity :unique_url
      upsert_fields [:brought_at, :stream_id]
      upsert_condition expr(is_nil(brought_at))
      return_skipped_upsert? true

      validate match(:title, RegentFormat.Name.pattern()), message: @shown_text
      validate match(:publisher, RegentFormat.Name.pattern()), message: @shown_text

      change Chainagent.Research.Source.NormalizeUrl

      change fn changeset, _context ->
        case Ash.Changeset.get_attribute(changeset, :published_at) do
          %DateTime{} = at ->
            Ash.Changeset.force_change_attribute(changeset, :published_on, DateTime.to_date(at))

          nil ->
            changeset
        end
      end

      change set_attribute(:brought_at, &DateTime.utc_now/0)
      change Chainagent.Research.Source.QueueLabel
      change {Chainagent.Research.LakeChange.Note, kind: :arrived}
    end

    # A link already here but not yet brought, brought to the Lake now
    # (`Chainagent.Research.Source.Bring`, its one caller).
    update :mark_brought do
      accept []
      require_atomic? false
      change set_attribute(:brought_at, &DateTime.utc_now/0)
      change {Chainagent.Research.LakeChange.Note, kind: :arrived}
    end

    # The job's one question to Jev, before the label's own transaction.
    update :label do
      accept []
      require_atomic? false
      change Chainagent.Research.Source.AskJev
      change {Chainagent.Research.LakeChange.Note, kind: :labelled}
    end

    # The day's question taken for the item, in a short transaction of its own.
    update :take_question do
      accept []
      require_atomic? false
      change Chainagent.Research.Source.TakeQuestion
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

    # The Lake's slice, as every agent surface answers it
    # (`Chainagent.Research.AgentRead`).
    action :read_lake, :map do
      argument :slice, :atom,
        constraints: [one_of: [:hour, :day]],
        description: "hour or day, in UTC; hour when left out."

      argument :at, :utc_datetime,
        description:
          "A moment in the slice, as an ISO 8601 date-time; now when left out. Send the previous slice's starts_at less a second to step back."

      argument :label, :atom,
        constraints: [one_of: [:hype, :fact, :signal]],
        description: "Only the items Jev labelled so: hype, fact or signal."

      argument :stream, :uuid,
        description: "Only the items this Stream brought, by the id an item's stream gives."

      argument :limit, :integer,
        constraints: [min: 1, max: 50],
        description: "Items a page, 1 to 50; 50 when left out."

      argument :after, :string,
        constraints: [max_length: 2048],
        description: "The previous page's pagination.next_cursor, for more."

      run {Chainagent.Research.AgentRead, read: :lake}
    end

    # The Feed's slice, as every agent surface answers it
    # (`Chainagent.Research.AgentRead`).
    action :read_feed, :map do
      argument :slice, :atom,
        constraints: [one_of: [:hour, :day, :week]],
        description: "hour, day or week (from Monday), in UTC; day when left out."

      argument :at, :utc_datetime,
        description:
          "A moment in the slice, as an ISO 8601 date-time; now when left out. Send the previous slice's starts_at less a second to step back."

      argument :limit, :integer,
        constraints: [min: 1, max: 50],
        description: "Items a page, 1 to 50; 50 when left out."

      argument :after, :string,
        constraints: [max_length: 2048],
        description: "The previous page's pagination.next_cursor, for more."

      run {Chainagent.Research.AgentRead, read: :feed}
    end

    # A link brought to the Lake by a person or an agent they paired, which
    # publishes it: found or added, then marked brought.
    action :bring, :struct do
      constraints instance_of: __MODULE__

      argument :url, :string, allow_nil?: false, constraints: [max_length: 2048]
      argument :title, :string, constraints: [max_length: 300]

      run Chainagent.Research.Source.Bring
    end

    # A paired agent brings a link to the Lake, as its person can on the Lake page.
    action :agent_bring, :map do
      argument :url, :string,
        allow_nil?: false,
        constraints: [max_length: 2048],
        description: "The full http or https link, in any spelling. It becomes public."

      argument :title, :string,
        constraints: [max_length: 300],
        description:
          "The page's own title, up to 300 characters; the link stands for it until the site reads the page."

      run Chainagent.Research.Source.AgentBring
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

      # Each new item queues its own job, so there is no sweep, and an item is
      # asked once: a job that has run is never queued again. Past the day's
      # questions the job waits until the next day.
      trigger :label do
        action :label
        where expr(is_nil(label))
        # A model call, so it waits in the Lake's own model queue, never with notes.
        queue :lake_labels
        max_attempts 3
        trigger_once? true
        # A job that gives up logs one safe line (RegentHttp.UnexpectedFailure), not raw text.
        log_errors? false
        log_final_error? false
        lock_for_update? false
        scheduler_cron false
        worker_module_name Chainagent.Research.Source.Workers.Label
      end
    end
  end

  policies do
    bypass AshOban.Checks.AshObanInteraction do
      authorize_if always()
    end

    # The Lake's rule (`in_lake`): anyone reads an item in the Lake; one outside
    # it only the person whose chain cites it or who kept it, and their agents.
    policy action_type(:read) do
      authorize_if actor_attribute_equals(:role, :system)
      authorize_if expr(in_lake)
      authorize_if expr(exists(citations, node.chain.owner_id == ^actor(:human_account_id)))
      authorize_if expr(exists(keeps, owner_id == ^actor(:human_account_id)))
    end

    # Anyone looks a link or a source up, except an app connected to a person's
    # account calling as itself: its token is for its identity tools alone.
    policy action([:find_by_link, :read_source, :read_lake, :read_feed]) do
      forbid_if actor_attribute_equals(:role, :connected_app)
      authorize_if always()
    end

    policy action([:agent_retry, :agent_bring]) do
      authorize_if actor_attribute_equals(:role, :agent)
    end

    policy action([:find_or_create, :bring, :mark_brought]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action([:collect, :take_question]) do
      authorize_if actor_attribute_equals(:role, :system)
    end

    policy action(:retry) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end
  end

  # Delivered after the change commits, to `topic/1` of the source: only its id,
  # state and label leave, never which chain cites it. A page reads it again as
  # its own reader. A new label is also told to every open Lake and Feed page.
  pub_sub do
    module Phoenix.PubSub
    name Chainagent.PubSub
    prefix "research"
    broadcast_type :broadcast

    publish :retrieve, ["source", :id], transform: &state/1
    publish :retry, ["source", :id], transform: &state/1
    publish :label, ["source", :id], transform: &state/1

    publish :label, ["lake"], transform: &%{id: &1.data.id, label: &1.data.label}
  end

  @doc "The topic each change of the source `id`'s state is told on."
  def topic(id), do: "research:source:#{id}"

  @doc "The topic every item's new label is told on."
  def lake_topic, do: "research:lake"

  @doc false
  def state(%{data: source}),
    do: %{id: source.id, fetch_state: source.fetch_state, label: source.label}
end
