defmodule Chainagent.Research.SweepRun do
  @moduledoc """
  One durable, checkpointed market-research sweep (`research_sweep_runs`), modeled
  after proactive news-agent sweeps: each run tracks its phase (`:gather`, `:score`,
  `:rank`, `:done`), a checkpoint map of completed feeds and venues so a restart or
  retry never duplicates work, and counts of gathered events, Polymarket movers,
  Hyperliquid movers, and triggered alerts.

  Anyone may read the latest completed sweep summary so `/feed` shows freshness;
  only the system writes runs.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "research_sweep_runs"
    repo(Chainagent.Repo)

    custom_indexes do
      index([:started_at])
      index([:status, :started_at])
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :status, :atom,
      allow_nil?: false,
      default: :running,
      public?: true,
      constraints: [one_of: [:running, :completed, :failed, :stalled]]

    attribute :trigger, :atom,
      allow_nil?: false,
      default: :cron,
      public?: true,
      constraints: [one_of: [:cron, :manual]]

    attribute :phase, :atom,
      allow_nil?: false,
      default: :gather,
      public?: true,
      constraints: [one_of: [:gather, :score, :rank, :done]]

    attribute :checkpoint, :map, allow_nil?: false, default: %{}

    attribute :sources_checked, :integer, allow_nil?: false, default: 0, public?: true
    attribute :items_gathered, :integer, allow_nil?: false, default: 0, public?: true
    attribute :items_scored, :integer, allow_nil?: false, default: 0, public?: true
    attribute :polymarket_movers, :integer, allow_nil?: false, default: 0, public?: true
    attribute :hyperliquid_movers, :integer, allow_nil?: false, default: 0, public?: true
    attribute :alerts_triggered, :integer, allow_nil?: false, default: 0, public?: true

    attribute :summary, :string, public?: true, constraints: [max_length: 500]
    attribute :error_message, :string, constraints: [max_length: 500]

    attribute :started_at, :utc_datetime_usec, allow_nil?: false, public?: true
    attribute :finished_at, :utc_datetime_usec, public?: true

    timestamps(public?: true)
  end

  actions do
    defaults [:read]

    read :latest do
      get? true
      filter expr(status == :completed)
      prepare build(sort: [finished_at: :desc, id: :desc], limit: 1)
    end

    read :recent do
      prepare build(sort: [started_at: :desc, id: :desc], limit: 10)
    end

    create :start do
      primary? true
      accept [:trigger, :checkpoint]
      change set_attribute(:status, :running)
      change set_attribute(:phase, :gather)
      change set_attribute(:started_at, &DateTime.utc_now/0)
    end

    update :checkpoint_progress do
      accept [
        :phase,
        :checkpoint,
        :sources_checked,
        :items_gathered,
        :items_scored,
        :polymarket_movers,
        :hyperliquid_movers,
        :alerts_triggered
      ]
    end

    update :complete do
      accept [
        :checkpoint,
        :sources_checked,
        :items_gathered,
        :items_scored,
        :polymarket_movers,
        :hyperliquid_movers,
        :alerts_triggered,
        :summary
      ]

      change set_attribute(:status, :completed)
      change set_attribute(:phase, :done)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
    end

    update :fail do
      accept [:error_message, :checkpoint]
      change set_attribute(:status, :failed)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
    end
  end

  policies do
    bypass actor_attribute_equals(:role, :system) do
      authorize_if always()
    end

    policy action([:read, :latest, :recent]) do
      authorize_if always()
    end
  end
end
