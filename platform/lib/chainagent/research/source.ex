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
  publisher and the Stream that first brought it (`stream_id`); or a market's
  large move (`:market_move`, from `Chainagent.Research.Market.Move`), with the
  market it moved (`market_id`), written retrieved: its words are the prices the
  site read, and its link the market's own page here for that day.

  The Lake is public, and a source is in it (`in_lake`, the one rule every page
  and agent read keeps, through the read policy below) only while a Stream or a
  person or agent brought it (`brought_at`, when it first was) or a public chain
  cites it. A link cited only on private chains, or kept only in a person's
  keeps (`Chainagent.Research.Keep`), is read by nobody but the person whose
  chain cites it or who kept it, and the agents they paired.

  The site reads a link's page once (`Chainagent.Research.SourcePage`), in a job
  queued in the transaction that saves it when a person or agent first cites or
  saves it (`Chainagent.Research.Source.ReadOnce`); an item a Stream brings waits
  unread until then. `fetch_state` says how that went, and its moves are
  declared in `state_machine`: a read takes a link supplied to retrieved or
  unavailable, and asking again takes an unavailable one back to link supplied:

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
    change (`timed_out`, `unreachable`, `site_error`, a 429 `refused`) fails the
    try, and the job tries again, three tries in all; when the last one fails,
    for that or any other reason, the job records the source unavailable
    (`:read_failed`), so every source ends read or unavailable. A signed-in
    person, or an agent they paired, asks for it to be read again (`:retry`).

  Reads are held to allowances (`Chainagent.Limits`): `source`, the new links a
  writer adds a day; `source_retry`, the reads they ask for again a day; and
  `source_host`, the reads of any one site a minute, past which the job waits.
  The job's arguments name the source alone, and nothing is logged.

  Jev labels an item once it is in the Lake, while the server has a Jev key
  (`:label`, `Chainagent.Research.LakeLabels`), from a job its scheduler queues
  (`:awaiting_label`): `label` is `:hype`, `:fact` or `:signal`, with one
  `label_reason` from that label's short list, the question's `label_version`,
  what it was read from (`label_basis`: `:page`, `:feed` or `:supplied`),
  `label_model` and `labelled_at`. What each answer cost is kept apart, for the
  admins alone (`Chainagent.Research.LabelAnswer`). `askable` is the one rule
  for an item Jev may be asked about: in the Lake, with no label, and with words
  to read. With no key, or past the day's questions until the next day, an item
  waits; one Jev answered with no label (`unlabelled_at`, when it last did) is
  asked again on a later day. `label_asked_at` is when its question was last
  taken, the day's count.

  `label_state` is the one definition of where an item stands with Jev, loaded
  on every read: `:labelled`; `:unlabelled` once Jev answered with no label;
  `:waiting` for an item in the Lake not labelled yet, while it is asked, while
  Jev cannot be reached and while the day's questions are spent; `:private` for
  an item outside the Lake, which Jev is never asked about.

  `:lake` reads the items that arrived in a slice of time, newest first,
  optionally of one label or Stream; `:feed` the items placed on public chains in
  a slice, the ones the most people placed first (`people_count`), with the
  public chains that did (`chain_count`). `public_chain_count` counts the public
  chains citing an item; a private chain is never counted.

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
    extensions: [AshOban, AshStateMachine]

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

      # A label comes with its reason, the question's version, what it was made
      # from, its model and its time, and only for an item asked.
      # Only an item asked and not labelled is unlabelled.
      check_constraint(:unlabelled_at, "research_sources_unlabelled",
        check: "unlabelled_at IS NULL OR (label IS NULL AND label_asked_at IS NOT NULL)"
      )

      check_constraint(:label, "research_sources_label",
        check: """
        (label IS NULL AND label_reason IS NULL AND label_version IS NULL
            AND label_basis IS NULL AND label_model IS NULL AND labelled_at IS NULL)
        OR (label IS NOT NULL AND label_reason IS NOT NULL AND label_version IS NOT NULL
            AND label_basis IS NOT NULL AND label_model IS NOT NULL
            AND labelled_at IS NOT NULL AND label_asked_at IS NOT NULL)
        """
      )

      # 3-axis H/F/S scores (added in label version 2) are either all absent
      # (unlabelled or legacy v1 rows, with suspect_combo false) or all 0..100 on
      # a labelled row.
      check_constraint(:hype_score, "research_sources_hfs_scores",
        check: """
        (hype_score IS NULL AND fact_score IS NULL AND signal_score IS NULL AND suspect_combo = false)
        OR (label IS NOT NULL AND hype_score BETWEEN 0 AND 100
            AND fact_score BETWEEN 0 AND 100 AND signal_score BETWEEN 0 AND 100)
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
      # A market's large moves, newest first.
      index([:market_id, :inserted_at], where: "market_id IS NOT NULL")
      # GitHub package release heads by canonical release key.
      index([:release_key, :inserted_at], where: "release_key IS NOT NULL")

      # Search by words across title, publisher, excerpt and summary (`:lake`, `:feed`).
      # pg_trgm lives in public, beside ash_required, so its operator class is named there.
      index(["title public.gin_trgm_ops"],
        name: "research_sources_title_trgm_index",
        using: "GIN",
        concurrently: true
      )

      index(["publisher public.gin_trgm_ops"],
        name: "research_sources_publisher_trgm_index",
        using: "GIN",
        concurrently: true
      )

      index(["excerpt public.gin_trgm_ops"],
        name: "research_sources_excerpt_trgm_index",
        using: "GIN",
        concurrently: true
      )

      index(["summary public.gin_trgm_ops"],
        name: "research_sources_summary_trgm_index",
        using: "GIN",
        concurrently: true
      )
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :url, :string, allow_nil?: false, public?: true, constraints: [max_length: 2048]
    attribute :title, :string, allow_nil?: false, public?: true, constraints: [max_length: 300]
    attribute :publisher, :string, public?: true, constraints: [max_length: 200]
    attribute :published_on, :date, public?: true

    attribute :date_source, :atom,
      public?: true,
      constraints: [one_of: [:supplied, :feed, :meta, :jsonld, :time, :url, :unknown]]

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

    attribute :release_key, :string, public?: true, constraints: [max_length: 200]
    attribute :release_version, :string, public?: true, constraints: [max_length: 80]

    attribute :label, :atom, public?: true, constraints: [one_of: [:hype, :fact, :signal]]

    # Each label's reasons (`Chainagent.Research.LakeLabels`).
    attribute :label_reason, :atom,
      public?: true,
      constraints: [
        one_of: [
          :promotion,
          :repetition,
          :opinion,
          :event,
          :measurement,
          :official_record,
          :early_sign,
          :market_move,
          :stated_plan
        ]
      ]

    attribute :label_version, :integer, public?: true, constraints: [min: 1]
    attribute :label_basis, :atom, public?: true, constraints: [one_of: [:page, :feed, :supplied]]
    attribute :label_model, :string, public?: true, constraints: [max_length: 200]
    attribute :labelled_at, :utc_datetime_usec, public?: true
    attribute :label_asked_at, :utc_datetime_usec
    attribute :unlabelled_at, :utc_datetime_usec, public?: true

    # 3-axis Hype / Fact / Signal scores (0..100) and suspect-combo flag
    # (high hype + high signal without primary-source facts).
    attribute :hype_score, :integer, public?: true, constraints: [min: 0, max: 100]
    attribute :fact_score, :integer, public?: true, constraints: [min: 0, max: 100]
    attribute :signal_score, :integer, public?: true, constraints: [min: 0, max: 100]
    attribute :suspect_combo, :boolean, allow_nil?: false, default: false, public?: true

    # When a Stream, a person or an agent first brought it to the Lake; nil for a
    # link only ever cited.
    attribute :brought_at, :utc_datetime_usec, public?: true

    create_timestamp :inserted_at, public?: true
  end

  # A link read once (`fetch_state`): its only moves. A market's move starts
  # retrieved, as the site wrote it from the prices it read.
  state_machine do
    state_attribute :fetch_state
    initial_states [:link_supplied, :retrieved]
    default_initial_state :link_supplied

    transitions do
      transition :retrieve, from: :link_supplied, to: [:retrieved, :unavailable]
      transition :read_failed, from: :link_supplied, to: :unavailable
      transition :retry, from: :unavailable, to: :link_supplied

      transition :refresh_market_snapshot,
        from: [:link_supplied, :retrieved, :unavailable],
        to: :retrieved
    end
  end

  identities do
    identity :unique_url, [:url]
  end

  relationships do
    belongs_to :stream, Chainagent.Research.Stream, public?: true, attribute_public?: true
    belongs_to :market, Chainagent.Research.Market, public?: true, attribute_public?: true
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

    # Jev may be asked about it: in the Lake and not labelled, with words to
    # read. A link a person or agent cited or brought waits for the read that was
    # queued with it, so Jev reads its page (or what was supplied, if the page
    # couldn't be read); one a Stream brought is asked with its feed's words, as
    # its page is read only once someone cites it.
    calculate :askable,
              :boolean,
              expr(
                in_lake and is_nil(label) and
                  (fetch_state != :link_supplied or not is_nil(summary) or
                     not is_nil(stream_id))
              )

    # Where the item stands with Jev; never a fourth label.
    calculate :label_state,
              :atom,
              expr(
                cond do
                  not is_nil(label) -> :labelled
                  not is_nil(unlabelled_at) -> :unlabelled
                  in_lake -> :waiting
                  true -> :private
                end
              ),
              constraints: [one_of: [:labelled, :unlabelled, :waiting, :private]],
              public?: true

    # The Feed's numbers for the slice from `since` to `until`: the people who
    # placed the item on a public chain in it, each counted once however many
    # chains or agents they have; the public chains that did; when the last of
    # those placements counted; and those chains' ids. A placement counts when it
    # was made, or when its chain was published if that came later
    # (`Chainagent.Research.Citation` `counted_at`); a private chain never counts.
    calculate :people_count,
              :integer,
              expr(
                count(citations,
                  field: :owner_id,
                  uniq?: true,
                  query: [
                    filter:
                      expr(
                        node.chain.visibility == :public and counted_at >= ^arg(:since) and
                          counted_at < ^arg(:until)
                      )
                  ]
                )
              ) do
      argument :since, :utc_datetime_usec, allow_nil?: false
      argument :until, :utc_datetime_usec, allow_nil?: false
    end

    calculate :chain_count,
              :integer,
              expr(
                count(citations,
                  field: :chain_id,
                  uniq?: true,
                  query: [
                    filter:
                      expr(
                        node.chain.visibility == :public and counted_at >= ^arg(:since) and
                          counted_at < ^arg(:until)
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
                  field: :counted_at,
                  query: [
                    filter:
                      expr(
                        node.chain.visibility == :public and counted_at >= ^arg(:since) and
                          counted_at < ^arg(:until)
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
                        node.chain.visibility == :public and counted_at >= ^arg(:since) and
                          counted_at < ^arg(:until)
                      )
                  ]
                )
              ) do
      argument :since, :utc_datetime_usec, allow_nil?: false
      argument :until, :utc_datetime_usec, allow_nil?: false
    end
  end

  # Every read answers where each item stands with Jev.
  preparations do
    prepare build(load: [:label_state])
  end

  actions do
    defaults [:read]

    # The sources with these ids, in no set order.
    read :listed do
      argument :ids, {:array, :uuid}, allow_nil?: false
      filter expr(id in ^arg(:ids))
    end

    # The items that arrived from `since` to `until`, newest first, of one label,
    # one Stream or matching words when given.
    read :lake do
      argument :since, :utc_datetime_usec, allow_nil?: false
      argument :until, :utc_datetime_usec, allow_nil?: false
      argument :label, :atom, constraints: [one_of: [:hype, :fact, :signal]]
      argument :stream_id, :uuid
      argument :q, :string, constraints: [max_length: 100]

      filter expr(inserted_at >= ^arg(:since) and inserted_at < ^arg(:until))
      filter expr(is_nil(^arg(:label)) or label == ^arg(:label))
      filter expr(is_nil(^arg(:stream_id)) or stream_id == ^arg(:stream_id))

      prepare Chainagent.Research.Source.SearchFilter
      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    # The Lake's items of the days from `from` to `to`, each on the day it says
    # it was published, else the day it arrived; only items in the Lake, so an
    # owner's own private items never come with them. Newest first, a page at a
    # time, for the Lake beneath a chain's canvas.
    read :lake_days do
      argument :from, :date, allow_nil?: false
      argument :to, :date, allow_nil?: false

      filter expr(
               in_lake and
                 ((not is_nil(published_on) and published_on >= ^arg(:from) and
                     published_on <= ^arg(:to)) or
                    (is_nil(published_on) and type(inserted_at, :date) >= ^arg(:from) and
                       type(inserted_at, :date) <= ^arg(:to)))
             )

      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 300, max_page_size: 300
    end

    # The items placed on public chains from `since` to `until`, the ones the
    # most people placed first (`people_count`), then the most recently placed,
    # optionally narrowed to matching words.
    read :feed do
      argument :since, :utc_datetime_usec, allow_nil?: false
      argument :until, :utc_datetime_usec, allow_nil?: false
      argument :q, :string, constraints: [max_length: 100]

      filter expr(
               exists(
                 citations,
                 node.chain.visibility == :public and counted_at >= ^arg(:since) and
                   counted_at < ^arg(:until)
               )
             )

      prepare Chainagent.Research.Source.SearchFilter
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
      change Chainagent.Research.Source.SetRelease

      change fn changeset, _context ->
        if match?(%Date{}, Ash.Changeset.get_attribute(changeset, :published_on)) do
          Ash.Changeset.force_change_attribute(changeset, :date_source, :supplied)
        else
          changeset
        end
      end

      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change Chainagent.Research.Source.ReadOnce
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
      change Chainagent.Research.Source.SetRelease

      change fn changeset, _context ->
        case Ash.Changeset.get_attribute(changeset, :published_at) do
          %DateTime{} = at ->
            Ash.Changeset.force_change_attributes(changeset, %{
              published_on: DateTime.to_date(at),
              date_source: :feed
            })

          nil ->
            changeset
        end
      end

      change set_attribute(:brought_at, &DateTime.utc_now/0)
      change {Chainagent.Research.LakeChange.Note, kind: :arrived}
    end

    # A market's large move, saved as the system (`Chainagent.Research.Market.Move`):
    # in the Lake and retrieved at once, as its words are what the site read.
    create :market_move do
      accept [
        :url,
        :title,
        :publisher,
        :excerpt,
        :published_at,
        :published_on,
        :read_at,
        :market_id
      ]

      require_attributes [
        :publisher,
        :excerpt,
        :published_at,
        :published_on,
        :read_at,
        :market_id
      ]

      validate match(:title, RegentFormat.Name.pattern()), message: @shown_text
      change transition_state(:retrieved)
      change set_attribute(:date_source, :feed)
      change set_attribute(:brought_at, &DateTime.utc_now/0)
      change {Chainagent.Research.LakeChange.Note, kind: :arrived}
    end

    # The Lake items a market's moves made, newest first.
    read :market_moves do
      argument :market_id, :uuid, allow_nil?: false
      filter expr(market_id == ^arg(:market_id))
      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 20, max_page_size: 50
    end

    # A link already here but not yet brought, brought to the Lake now
    # (`Chainagent.Research.Source.Bring`, its one caller).
    # Locks the row and rechecks `brought_at`, so of two brings racing on an
    # already-cited source, only the first sets `brought_at` and writes an
    # `:arrived` entry; the second marks `:already_brought` metadata and changes nothing.
    update :mark_brought do
      accept []
      require_atomic? false
      change get_and_lock_for_update()

      change before_action(fn
               %{data: %{brought_at: %DateTime{}}} = changeset, _context ->
                 changeset
                 |> Ash.Changeset.set_result(
                   {:ok, Ash.Resource.put_metadata(changeset.data, :already_brought, true)}
                 )

               changeset, _context ->
                 Ash.Changeset.force_change_attribute(changeset, :brought_at, DateTime.utc_now())
             end)

      change {Chainagent.Research.LakeChange.Note, kind: :arrived}
    end

    # The job's one question to Jev, before the label's own transaction.
    update :label do
      accept []
      require_atomic? false
      change Chainagent.Research.Source.AskJev
      change {Chainagent.Research.LakeChange.Note, kind: :labelled}
    end

    # The items Jev may be asked about now (`askable`), not asked yet today;
    # none while the server has no Jev key. The label's scheduler reads it,
    # newest first.
    read :awaiting_label do
      filter expr(askable)
      prepare Chainagent.Research.Source.AskableToday
      pagination keyset?: true, required?: false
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

    # Refreshes a live market (e.g. Polymarket) source in place while its contract
    # is open, and records final settled odds once the venue closes it.
    update :refresh_market_snapshot do
      accept [:title, :summary, :excerpt, :read_at, :published_at, :market_id]
      require_atomic? false
      validate match(:title, RegentFormat.Name.pattern()), message: @shown_text
      change transition_state(:retrieved)
      change set_attribute(:unavailable_reason, nil)
    end

    # The job's last try at the page failed: recorded unavailable, for the
    # reason that try gave, else `unreadable` (`Chainagent.Research.Source.Retrieve`).
    update :read_failed do
      accept []
      argument :error, :term
      require_atomic? false
      change transition_state(:unavailable)
      change Chainagent.Research.Source.ReadFailed
    end

    # An unavailable source, read again.
    update :retry do
      require_atomic? false
      # Checked on the stored row, so two asks at once queue one read.
      change transition_state(:link_supplied), always_atomic?: true
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}

      change {Chainagent.Limits.LimitWrites,
              allowance: :source_retry,
              field: :fetch_state,
              message: "That is as many links as a day allows reading again. Try again tomorrow."}

      change set_attribute(:unavailable_reason, nil)
      change set_attribute(:read_at, nil)
      change run_oban_trigger(:retrieve)
    end

    # The source already here under a link and the public chains citing it, as
    # every agent surface answers it (`Chainagent.Research.AgentRead`).
    action :find_by_link, :map do
      allow_nil? false

      constraints fields: [
                    url: [type: :string, allow_nil?: false],
                    source: [type: :map, allow_nil?: true],
                    chains: [type: {:array, :map}, allow_nil?: false],
                    pagination: [type: :map, allow_nil?: false]
                  ]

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
      allow_nil? false

      constraints fields: [
                    source: [type: :map, allow_nil?: false],
                    chains: [type: {:array, :map}, allow_nil?: false],
                    pagination: [type: :map, allow_nil?: false]
                  ]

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
      allow_nil? false

      constraints fields: [
                    slice: [type: :map, allow_nil?: false],
                    counts: [type: :map, allow_nil?: false],
                    items: [type: {:array, :map}, allow_nil?: false],
                    pagination: [type: :map, allow_nil?: false]
                  ]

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

      argument :q, :string,
        constraints: [max_length: 100],
        description: "Words to match in each item's title, publisher, excerpt or summary."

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

      argument :q, :string,
        constraints: [max_length: 100],
        description: "Words to match in each item's title, publisher, excerpt or summary."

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
      # since been read ends unrun. When the last try fails, whatever failed,
      # the source is recorded unavailable (`:read_failed`).
      trigger :retrieve do
        action :retrieve
        where expr(fetch_state == :link_supplied)
        on_error :read_failed
        queue :source_reads
        max_attempts 3
        log_errors? false
        log_final_error? false
        lock_for_update? false
        scheduler_cron false
        worker_module_name Chainagent.Research.Source.Workers.Retrieve
      end

      # Every minute, the items in the Lake Jev may be asked about now
      # (`:awaiting_label`) are queued, newest first, a job an item at a time: one
      # that enters the Lake later, arrived while the server had no Jev key, or
      # had no label back, is queued then, at most once a day. Past the day's
      # questions the job waits until the next day.
      trigger :label do
        action :label
        read_action :awaiting_label
        worker_read_action :read
        where expr(askable)
        sort inserted_at: :desc
        record_limit 100
        # A model call, so it waits in the Lake's own model queue, never with notes.
        queue :lake_labels
        max_attempts 3
        # A job that gives up logs one safe line (RegentHttp.UnexpectedFailure), not raw text.
        log_errors? false
        log_final_error? false
        lock_for_update? false
        scheduler_cron "* * * * *"
        worker_module_name Chainagent.Research.Source.Workers.Label
        scheduler_module_name Chainagent.Research.Source.Schedulers.Label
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

    policy action([:collect, :market_move, :take_question, :refresh_market_snapshot]) do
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
    publish :read_failed, ["source", :id], transform: &state/1
    publish :retry, ["source", :id], transform: &state/1
    publish :label, ["source", :id], transform: &state/1
    publish :refresh_market_snapshot, ["source", :id], transform: &state/1

    publish :label, ["lake"], transform: &lake_label/1
    publish :collect, ["arrivals"], transform: fn _ -> :source end
    publish :mark_brought, ["arrivals"], transform: fn _ -> :source end
    publish :market_move, ["arrivals"], transform: fn _ -> :source end
  end

  @doc "The topic each change of the source `id`'s state is told on."
  def topic(id), do: "research:source:#{id}"

  @doc "The topic every item's new label is told on."
  def lake_topic, do: "research:lake"

  @doc false
  def lake_label(%{data: source}) do
    source
    |> Map.take([
      :id,
      :label,
      :label_reason,
      :hype_score,
      :fact_score,
      :signal_score,
      :suspect_combo
    ])
    |> Map.put(:label_state, Ash.calculate!(source, :label_state, reuse_values?: true))
  end

  @doc false
  def state(%{data: source}),
    do: %{id: source.id, fetch_state: source.fetch_state, label: source.label}
end
