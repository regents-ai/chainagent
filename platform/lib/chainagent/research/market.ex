defmodule Chainagent.Research.Market do
  @moduledoc """
  A prediction market whose price a chain may be tied to: one named `outcome`
  of one market at a `venue`, its price the probability the venue gives that
  outcome, kept as a percentage (`unit` `:percent`, 0 to 100). The venues are a
  closed list, Polymarket alone (`Chainagent.Research.Polymarket`).

  A site admin adds one from a link or a slug (`:add`,
  `Chainagent.Research.Market.Add`), which looks the market up at its venue and
  keeps its question (`name`), its own address (`url`), the outcome and its
  token, and when it ends; and pauses, resumes and removes it. A chain's owner
  lists one the same way for a Series on their chain (`:bring`), five a day
  (`market_bring`, `Chainagent.Limits`), and may read a market's prices once
  before the sweep first does (`:collect`). Anyone reads the markets, their
  prices and the chains tied to them that are public.

  `state` moves as `state_machine` declares: `:active` is read, `:paused` waits,
  `:ended` once its venue closed it, and `:removed` once an admin removed it.
  An ended or removed market is never read again; its prices stay, and so do
  the chains tied to it and the Lake items its moves made. A removed market
  leaves the list a chain is tied from, and its link may be added again, as a
  new market.

  Every minute AshOban's sweep queues each active market last read at least
  `collect_every_minutes` ago (`config :chainagent, :markets`), never read
  included, for one job of its own (`:collect`, queue `market_reads`). The job
  reads outside any transaction (`Chainagent.Research.Market.Collect`) the
  prices since the last hour kept, the first time `history_days` back, and
  keeps one price for each hour (`Chainagent.Research.MarketPrice`). A market
  records when it was last read (`checked_at`), when that last worked
  (`collected_at`) and, while the last read failed, why (`failure`); a failed
  read keeps no price. A job that fails outright records `unreadable`
  (`:collect_failed`).

  A price that moved by at least its venue's `large_move_points` percentage
  points within 24 hours adds one Lake item that day (`Chainagent.Research.Market.Move`).
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban, AshStateMachine]

  alias Chainagent.Research.AgentRead

  @every Application.compile_env!(:chainagent, [:markets, :collect_every_minutes])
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
    :unreadable
  ]

  postgres do
    table "research_markets"
    repo(Chainagent.Repo)

    identity_wheres_to_sql(listed: "state <> 'removed'")
  end

  # A market's only moves. `:collect` ends one its venue closed.
  state_machine do
    state_attribute :state
    initial_states [:active]
    default_initial_state :active

    transitions do
      transition :pause, from: :active, to: :paused
      transition :resume, from: :paused, to: :active
      transition :collect, from: :active, to: :ended
      transition :remove, from: [:active, :paused, :ended], to: :removed
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :venue, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:polymarket, :hyperliquid]]

    # The venue's own name for the market, and its question.
    attribute :slug, :string, allow_nil?: false, public?: true, constraints: [max_length: 200]
    attribute :name, :string, allow_nil?: false, public?: true, constraints: [max_length: 300]
    attribute :url, :string, allow_nil?: false, public?: true, constraints: [max_length: 2048]
    attribute :outcome, :string, allow_nil?: false, public?: true, constraints: [max_length: 100]
    # The venue's id for the outcome's price.
    attribute :token, :string, allow_nil?: false, constraints: [max_length: 200]

    attribute :unit, :atom,
      allow_nil?: false,
      default: :percent,
      public?: true,
      constraints: [one_of: [:percent, :usd]]

    attribute :ends_at, :utc_datetime_usec, public?: true

    attribute :state, :atom,
      allow_nil?: false,
      default: :active,
      public?: true,
      constraints: [one_of: [:active, :paused, :ended, :removed]]

    attribute :checked_at, :utc_datetime_usec, public?: true
    attribute :collected_at, :utc_datetime_usec, public?: true
    attribute :failure, :atom, public?: true, constraints: [one_of: @failures]

    create_timestamp :inserted_at, public?: true
  end

  identities do
    # One listed market a venue's market; a removed one may be added again.
    # The admin's link names it, so the link holds the refusal.
    identity :listed, [:venue, :slug],
      where: expr(state != :removed),
      field_names: [:link],
      message: "That market is already listed."
  end

  relationships do
    has_many :prices, Chainagent.Research.MarketPrice do
      public? true
      sort hour: :asc
    end

    has_many :chains, Chainagent.Research.Chain
    has_many :moves, Chainagent.Research.Source
  end

  aggregates do
    first :latest_price, :prices, :price do
      sort hour: :desc
      public? true
    end

    first :latest_hour, :prices, :hour do
      sort hour: :desc
      public? true
    end

    first :first_hour, :prices, :hour do
      sort hour: :asc
      public? true
    end

    count :public_chain_count, :chains do
      filter expr(visibility == :public)
      public? true
    end
  end

  actions do
    defaults [:read]

    # The markets a chain may be tied to, by name: every one not removed.
    read :listed do
      filter expr(state != :removed)
      prepare build(sort: [name: :asc, id: :asc], load: [:latest_price, :latest_hour])
    end

    create :add do
      accept []
      argument :link, :string, allow_nil?: false, constraints: [max_length: 2048]
      argument :outcome, :string, default: "Yes", constraints: [max_length: 100]
      change Chainagent.Research.Market.Add
    end

    # A chain's owner lists a market to follow on that chain
    # (`Chainagent.Research.Node.FoundSeries`), as an admin adds one.
    create :bring do
      accept []
      argument :chain_id, :uuid, allow_nil?: false
      argument :link, :string, allow_nil?: false, constraints: [max_length: 2048]
      argument :outcome, :string, allow_nil?: false, constraints: [max_length: 100]

      change {Chainagent.Limits.LimitWrites,
              allowance: :market_bring,
              field: :link,
              message: "That’s today’s limit. Try again tomorrow."}

      change Chainagent.Research.Market.Add
    end

    update :pause do
      accept []
      change transition_state(:paused), always_atomic?: true
    end

    update :resume do
      accept []
      change transition_state(:active), always_atomic?: true
    end

    update :remove do
      accept []
      change transition_state(:removed), always_atomic?: true
    end

    # The job's one read of the prices, outside any transaction.
    update :collect do
      accept []
      transaction? false
      require_atomic? false
      change Chainagent.Research.Market.Collect
    end

    # A job that failed outright: the market waits for its next turn.
    update :collect_failed do
      accept []
      argument :error, :term
      change set_attribute(:checked_at, &DateTime.utc_now/0)
      change set_attribute(:failure, :unreadable)
    end

    # What every agent surface answers (`AgentRead`).
    action :read_markets, :map do
      run {AgentRead, read: :markets}
    end

    action :read_market, :map do
      argument :market, :uuid,
        allow_nil?: false,
        description: "The market's id, as markets_list gives it."

      argument :from, :date,
        description:
          "The first UTC day of prices, such as 2026-11-01; 29 days before to when left out."

      argument :to, :date,
        description:
          "The last UTC day of prices, such as 2026-11-30; today when left out. At most 90 days from from."

      run {AgentRead, read: :market}
    end
  end

  oban do
    triggers do
      # Each due market is its own job, so one slow or failing read holds up no
      # other. One try: the next turn is the next try.
      trigger :collect do
        action :collect

        where expr(
                state == :active and (is_nil(checked_at) or checked_at <= ago(^@every, :minute))
              )

        scheduler_cron "* * * * *"
        queue :market_reads
        max_attempts 1
        on_error :collect_failed
        # A job that gives up logs one safe line (RegentHttp.UnexpectedFailure), not raw text.
        log_errors? false
        log_final_error? false
        lock_for_update? false
        worker_module_name Chainagent.Research.Market.Workers.Collect
        scheduler_module_name Chainagent.Research.Market.Schedulers.Collect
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

    # Anyone reads the markets, except an app connected to a person's account
    # calling as itself: its token is for its identity tools alone.
    policy action([:read_markets, :read_market]) do
      forbid_if actor_attribute_equals(:role, :connected_app)
      authorize_if always()
    end

    policy action([:add, :pause, :resume, :remove]) do
      authorize_if RegentAgents.Checks.Admin
    end

    # A chain's owner, in person or through an agent they paired, lists a market
    # for that chain, and reads a market's prices the first time without waiting
    # for the sweep, once: only a market never read yet.
    policy action([:bring, :collect]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action(:bring) do
      authorize_if Chainagent.Research.Chain.Owned
    end

    policy action(:collect) do
      authorize_if expr(is_nil(checked_at))
    end
  end

  @doc "How far a price must move within 24 hours, in percentage points, at `venue`."
  @spec large_move_points(atom()) :: Decimal.t()
  def large_move_points(venue) do
    :chainagent
    |> Application.fetch_env!(:markets)
    |> Keyword.fetch!(:large_move_points)
    |> Keyword.fetch!(venue)
    |> Decimal.new()
  end

  @doc "The venue's name, as every page and item shows it."
  @spec venue_name(atom()) :: String.t()
  def venue_name(:polymarket), do: "Polymarket"
  def venue_name(:hyperliquid), do: "Hyperliquid"

  @doc "A market's state, as every page shows it."
  @spec state_name(atom()) :: String.t()
  def state_name(:active), do: "Active"
  def state_name(:paused), do: "Paused"
  def state_name(:ended), do: "Ended"
  def state_name(:removed), do: "Removed"
end
