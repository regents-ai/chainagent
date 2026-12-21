defmodule Chainagent.Research.Node do
  @moduledoc """
  One node of a chain, of one of four kinds:

  - **evidence**: something that happened, with a title and at least one source,
    each through a `Chainagent.Research.Citation`. Another report of the same
    event is another citation on the same node, not another node.
  - **point**: a statement the author makes, with a title and no source.
  - **chain**: a reference to another chain, pinned at the revision that chain was
    at when the reference was added. References never form a loop
    (`PinReference`), and a reference grants nothing: the referenced chain is read
    under its own rules.
  - **series**: a market from the site's list (`market`) followed from a start
    day (`event_on`, today when left out), with a title and its `rise`: which
    way a rise in the market's price reads for the chain's claim (`supports` or
    `disputes`). It starts no later than today, on a day the market already had
    a price (`SeriesStart`), and its market never changes. Its `reading` is
    worked out from the stored prices whenever it is read
    (`Chainagent.Research.Series`), and its only links are `bears_on` links to
    points (`Chainagent.Research.Link.CheckEnds`).

  `event_on` is the date the node is drawn on, only when someone gave one; it is
  never taken from when the node was added. `importance` is how much the author
  says the node matters, 1 to 5, 3 when they say nothing; the picture draws a
  more important node larger. `inserted_at` is when the site learned
  of the node, `added_by` the owner it was added for and `via_agent` the paired
  agent that added it, nil when the owner did. A change of `event_on` that would
  make a `led_to` link point backward is refused (`KeepLedToForward`).

  A chain's owner adds a Series of a market a lookup found
  (`Chainagent.Research.Lookup`) in one step (`:add_found_series`,
  `Chainagent.Research.Node.FoundSeries`), listing the market first when the
  site does not list it yet.

  Each add, edit and removal is one change to the chain (`Chainagent.Research`):
  it names the chain's `expected_revision` and records one revision. Removing a
  node removes its citations and its links with it. A node a keep placed takes
  that keep with it when the person removes it, and leaves it waiting to be
  placed again when their agent does (`KeepOff`).
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  require Ash.Query

  alias Chainagent.Research.AgentChange
  alias Chainagent.Research.Chain.ListedMarket
  alias Chainagent.Research.Changes.{RecordRevision, TakeTurn}
  alias Chainagent.Research.Node.{KeepLedToForward, KeepOff, PinReference, Reading, SeriesStart}

  @shown_text "Use letters, numbers and marks you can see."
  @choose_market "Choose a market from the list."
  @choose_rise "Choose Supports or Disputes."
  @only_series_market "Only a Series has a market."
  @only_series_rise "Only a Series has a rise."

  # The words every agent tool gives the inputs it shares.
  @chain_input "The chain's id, as chains_list, chains_mine or chains_create gives it."
  @node_input "The node's id, as chains_get gives it."
  @title_input "What happened or what you say, one line of up to 300 characters."
  @comment_input "More about the node, up to 5,000 characters."
  @event_on_input "The day it happened (YYYY-MM-DD), never the day you found it. Leave it out when nobody knows."
  @importance_input "How much the node matters, 1 to 5: 3 is neutral and the default. The picture draws a more important node larger."
  @new_importance_input "How much the node matters, 1 to 5, 3 neutral; left as it is when left out."
  @expected_input "The chain's revision you read, as chains_get gives it. When the chain has moved on since, nothing changes and the answer is revision_conflict: read it again and decide."
  @reason_input "Why you made the change, up to 500 characters, kept with the chain's history."
  @operation_input "A UUID you make for this change. Keep it when retrying: a retry answers the first change and changes nothing, and a UUID already used for another change is refused."
  @rise_input "supports or disputes: which way a rise in the market's price reads for the chain's claim."

  postgres do
    table "research_nodes"
    repo(Chainagent.Repo)

    references do
      reference(:chain, index?: true)
      reference(:referenced_chain, index?: true)
    end

    check_constraints do
      check_constraint(:kind, "research_nodes_kind",
        check: "kind IN ('evidence', 'point', 'chain', 'series')"
      )

      check_constraint(:rise, "research_nodes_rise",
        check: "rise IS NULL OR rise IN ('supports', 'disputes')"
      )

      check_constraint(:market_id, "research_nodes_series",
        check:
          "(kind = 'series') = (market_id IS NOT NULL) AND (kind = 'series') = (rise IS NOT NULL) AND (kind <> 'series' OR event_on IS NOT NULL)"
      )

      check_constraint(:importance, "research_nodes_importance",
        check: "importance BETWEEN 1 AND 5"
      )

      check_constraint(:title, "research_nodes_titled",
        check: "kind = 'chain' OR title IS NOT NULL"
      )

      check_constraint(:referenced_chain_id, "research_nodes_reference",
        check:
          "(kind = 'chain') = (referenced_chain_id IS NOT NULL) AND (kind = 'chain') = (referenced_revision IS NOT NULL)"
      )

      check_constraint(:referenced_chain_id, "research_nodes_not_self_reference",
        check: "referenced_chain_id <> chain_id"
      )
    end

    custom_indexes do
      # The pair a link's ends match, so both ends of a link are in its chain.
      index([:id, :chain_id], unique: true)
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :kind, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:evidence, :point, :chain, :series]]

    attribute :title, :string, public?: true, constraints: [max_length: 300]
    attribute :comment, :string, public?: true, constraints: [max_length: 5000]
    attribute :event_on, :date, public?: true

    attribute :importance, :integer,
      allow_nil?: false,
      public?: true,
      default: 3,
      constraints: [min: 1, max: 5],
      description: "How much the author says the node matters, 1 to 5; 3 is neutral."

    attribute :rise, :atom,
      public?: true,
      constraints: [one_of: [:supports, :disputes]],
      description: "A Series' rise: which way a rise in its market's price reads for the claim."

    attribute :referenced_revision, :integer, public?: true

    attribute :chart_slice, :map,
      public?: true,
      description:
        "Optional clipped candlestick chart slice (symbol, timeframe, date range, move %, compact OHLC)."

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :chain, Chainagent.Research.Chain do
      allow_nil? false
      public? true
      attribute_writable? true
    end

    belongs_to :referenced_chain, Chainagent.Research.Chain do
      public? true
      attribute_writable? true
    end

    # A Series' market, which never changes. Nothing reads nodes by it: no index.
    belongs_to :market, Chainagent.Research.Market, public?: true, attribute_public?: true

    belongs_to :added_by, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
    end

    belongs_to :via_agent, Chainagent.Agents.Agent, public?: true

    # In the order they were added, as a revision's snapshot lists them.
    has_many :citations, Chainagent.Research.Citation do
      public? true
      sort inserted_at: :asc, id: :asc
    end

    # The keep it was placed from, read under the keep's own rules: its owner's.
    has_one :keep, Chainagent.Research.Keep, destination_attribute: :node_id
  end

  calculations do
    # A Series' reading at `at`, now when left out; nil for any other kind.
    calculate :reading, :map, Reading do
      public? true
      argument :at, :utc_datetime_usec, allow_nil?: false, default: &DateTime.utc_now/0
    end
  end

  actions do
    defaults [:read]

    create :add do
      primary? true

      accept [
        :chain_id,
        :kind,
        :title,
        :comment,
        :event_on,
        :importance,
        :referenced_chain_id,
        :market_id,
        :rise,
        :chart_slice
      ]

      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      argument :reason, :string, constraints: [max_length: 500]

      # An evidence node's sources, each found or added (`Chainagent.Research.Source`).
      argument :sources, {:array, :map},
        constraints: [
          min_length: 1,
          max_length: 20,
          items: [
            fields: [
              url: [type: :string, allow_nil?: false],
              title: [type: :string, allow_nil?: false],
              publisher: [type: :string],
              published_on: [type: :date],
              first_hand: [type: :boolean],
              quote: [type: :string]
            ]
          ]
        ]

      validate present(:title), where: [attribute_does_not_equal(:kind, :chain)]
      validate present(:sources), where: [attribute_equals(:kind, :evidence)]
      validate absent(:sources), where: [attribute_does_not_equal(:kind, :evidence)]
      validate present(:referenced_chain_id), where: [attribute_equals(:kind, :chain)]
      validate absent(:referenced_chain_id), where: [attribute_does_not_equal(:kind, :chain)]

      validate present(:market_id),
        message: @choose_market,
        where: [attribute_equals(:kind, :series)]

      validate present(:rise), message: @choose_rise, where: [attribute_equals(:kind, :series)]

      validate absent(:market_id),
        message: @only_series_market,
        where: [attribute_does_not_equal(:kind, :series)]

      validate absent(:rise),
        message: @only_series_rise,
        where: [attribute_does_not_equal(:kind, :series)]

      validate ListedMarket, where: [attribute_equals(:kind, :series), present(:market_id)]
      validate match(:title, RegentFormat.Name.pattern()), message: @shown_text
      validate match(:comment, RegentFormat.Text.pattern()), message: @shown_text
      validate match(:reason, RegentFormat.Text.pattern()), message: @shown_text

      # A Series starts today when nobody gave its start.
      change set_attribute(:event_on, &Date.utc_today/0),
        where: [attribute_equals(:kind, :series), absent(:event_on)]

      validate SeriesStart, where: [attribute_equals(:kind, :series)], only_when_valid?: true

      change set_attribute(:added_by_id, actor(:human_account_id))
      change set_attribute(:via_agent_id, actor(:acting_agent_id))
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change TakeTurn
      change PinReference, where: [attribute_equals(:kind, :chain)]

      change manage_relationship(:sources, :citations,
               type: :create,
               on_no_match: {:create, :for_new_node}
             )

      change RecordRevision
    end

    update :edit do
      primary? true
      accept [:title, :comment, :event_on, :importance, :rise]
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      argument :reason, :string, constraints: [max_length: 500]
      require_atomic? false

      validate present(:title), where: [attribute_does_not_equal(:kind, :chain)]
      validate present(:rise), message: @choose_rise, where: [attribute_equals(:kind, :series)]

      validate absent(:rise),
        message: @only_series_rise,
        where: [attribute_does_not_equal(:kind, :series)]

      validate present(:event_on),
        message: "Choose a start day.",
        where: [attribute_equals(:kind, :series)]

      validate SeriesStart,
        where: [attribute_equals(:kind, :series), changing(:event_on)],
        only_when_valid?: true

      validate match(:title, RegentFormat.Name.pattern()),
        message: @shown_text,
        where: changing(:title)

      validate match(:comment, RegentFormat.Text.pattern()),
        message: @shown_text,
        where: changing(:comment)

      validate match(:reason, RegentFormat.Text.pattern()), message: @shown_text

      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change TakeTurn
      change KeepLedToForward, where: [changing(:event_on)]
      change RecordRevision
    end

    destroy :remove do
      primary? true
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      argument :reason, :string, constraints: [max_length: 500]
      require_atomic? false
      validate match(:reason, RegentFormat.Text.pattern()), message: @shown_text
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change KeepOff
      change TakeTurn
      change RecordRevision
    end

    # An agent's changes, as every agent surface answers them (`AgentChange`).
    action :agent_add_evidence, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :title, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description: @title_input

      argument :comment, :string, constraints: [max_length: 5000], description: @comment_input
      argument :event_on, :date, description: @event_on_input

      argument :importance, :integer,
        constraints: [min: 1, max: 5],
        description: @importance_input

      argument :sources, {:array, :map},
        allow_nil?: false,
        constraints: [
          min_length: 1,
          max_length: 20,
          items: [
            fields: [
              url: [
                type: :string,
                allow_nil?: false,
                description: "The full http or https link."
              ],
              title: [
                type: :string,
                allow_nil?: false,
                description: "The source's own title."
              ],
              publisher: [type: :string, description: "Who published it."],
              published_on: [type: :date, description: "The day it was published (YYYY-MM-DD)."],
              first_hand: [
                type: :boolean,
                description: "true when the source saw the event itself."
              ],
              quote: [
                type: :string,
                description:
                  "Exact passage from the source page that backs this node, up to 1,000 characters."
              ]
            ]
          ]
        ],
        description:
          "The reports of this one event, 1 to 20. Another report of the same event belongs on the same node (chains_add_source), never on a new one."

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :add_evidence}
    end

    action :agent_add_point, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :title, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description: "The point you make, one line of up to 300 characters."

      argument :comment, :string, constraints: [max_length: 5000], description: @comment_input
      argument :event_on, :date, description: @event_on_input

      argument :importance, :integer,
        constraints: [min: 1, max: 5],
        description: @importance_input

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :add_point}
    end

    action :agent_add_reference, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :referenced_chain_id, :uuid,
        allow_nil?: false,
        description:
          "The id of the chain this one builds on, pinned at its revision now. It must be one you can read."

      argument :comment, :string, constraints: [max_length: 5000], description: @comment_input
      argument :event_on, :date, description: @event_on_input

      argument :importance, :integer,
        constraints: [min: 1, max: 5],
        description: @importance_input

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :add_reference}
    end

    action :agent_add_series, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input

      argument :market, :uuid,
        allow_nil?: false,
        description: "The market's id, as markets_list gives it."

      argument :title, :string,
        allow_nil?: false,
        constraints: [max_length: 300],
        description: "What the Series follows, one line of up to 300 characters."

      argument :comment, :string, constraints: [max_length: 5000], description: @comment_input

      argument :event_on, :date,
        description:
          "The day the Series starts (YYYY-MM-DD): no later than today, on a day the market already had a price. Today when left out. Its reading is the move in the market's price since the end of that day."

      argument :rise, :atom,
        allow_nil?: false,
        constraints: [one_of: [:supports, :disputes]],
        description: @rise_input

      argument :importance, :integer,
        constraints: [min: 1, max: 5],
        description: @importance_input

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :add_series}
    end

    action :agent_add_found_series, :map do
      argument :chain, :uuid,
        allow_nil?: false,
        description: "Your person's chain, as chains_mine gives it."

      argument :slug, :string,
        allow_nil?: false,
        constraints: [max_length: 200],
        description: "The market's slug at Polymarket, as chains_look_up gives it."

      argument :outcome, :string,
        allow_nil?: false,
        constraints: [max_length: 100],
        description: "The outcome whose price the Series follows, as chains_look_up gives it."

      argument :rise, :atom,
        allow_nil?: false,
        constraints: [one_of: [:supports, :disputes]],
        description: @rise_input

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :add_found_series}
    end

    action :agent_edit_node, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input
      argument :node, :uuid, allow_nil?: false, description: @node_input

      argument :title, :string,
        constraints: [max_length: 300],
        description: "A new title, one line of up to 300 characters; left as it is when left out."

      argument :comment, :string,
        constraints: [max_length: 5000],
        description: "A new comment, up to 5,000 characters; null removes it."

      argument :event_on, :date,
        description:
          "The day it happened (YYYY-MM-DD), never the day you found it; null removes it. A Series' start: never null, no later than today, on a day its market had a price."

      argument :importance, :integer,
        constraints: [min: 1, max: 5],
        description: @new_importance_input

      argument :rise, :atom,
        constraints: [one_of: [:supports, :disputes]],
        description: "A Series' new rise, " <> @rise_input <> " Left as it is when left out."

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :edit_node}
    end

    action :agent_remove_node, :map do
      argument :chain, :uuid, allow_nil?: false, description: @chain_input
      argument :node, :uuid, allow_nil?: false, description: @node_input

      argument :expected_revision, :integer,
        allow_nil?: false,
        constraints: [min: 0],
        description: @expected_input

      argument :reason, :string, constraints: [max_length: 500], description: @reason_input
      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input
      run {AgentChange, change: :remove_node}
    end

    # A Series of a market a lookup found, listed first when the site does not
    # list it yet (`Chainagent.Research.Node.FoundSeries`).
    action :add_found_series, :struct do
      constraints instance_of: __MODULE__
      argument :chain_id, :uuid, allow_nil?: false
      argument :slug, :string, allow_nil?: false, constraints: [max_length: 200]
      argument :outcome, :string, allow_nil?: false, constraints: [max_length: 100]
      argument :rise, :atom, allow_nil?: false, constraints: [one_of: [:supports, :disputes]]
      argument :expected_revision, :integer, allow_nil?: false, constraints: [min: 0]
      run Chainagent.Research.Node.FoundSeries
    end
  end

  policies do
    # Each reads and writes the chain under the rules below, as the agent.
    policy action([
             :agent_add_evidence,
             :agent_add_point,
             :agent_add_reference,
             :agent_add_series,
             :agent_add_found_series,
             :agent_edit_node,
             :agent_remove_node
           ]) do
      authorize_if actor_attribute_equals(:role, :agent)
    end

    policy [action_type(:read), actor_attribute_equals(:role, :agent)] do
      authorize_if expr(chain.visibility == :public)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action_type(:read) do
      authorize_if expr(chain.visibility == :public)
      authorize_if expr(chain.owner_id == ^actor(:human_account_id))
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    # On an add, checked against the row written, inside the add's transaction.
    policy action_type([:create, :update, :destroy]) do
      authorize_if expr(chain.owner_id == ^actor(:human_account_id))
    end

    # A found Series is the chain owner's, in person or through an agent they
    # paired, checked before any market is listed or read; each step it takes is
    # checked again under its own rules.
    policy action(:add_found_series) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action(:add_found_series) do
      authorize_if Chainagent.Research.Chain.Owned
    end
  end

  @doc """
  A chain's nodes that cite the source `source_id`, oldest first: loaded as a
  chain's `nodes`, they are the ones a page names beside it.
  """
  def citing(source_id) do
    __MODULE__
    |> Ash.Query.filter(exists(citations, source_id == ^source_id))
    |> Ash.Query.sort(inserted_at: :asc, id: :asc)
  end
end
