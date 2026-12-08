defmodule Chainagent.Research.AgentHeartbeat do
  @moduledoc """
  Tracks each paired agent's 30-to-120-minute heartbeat loop (`research_agent_heartbeats`):
  its cursor, cadence, check-in count, signals seen, signals routed, and next due time.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "research_agent_heartbeats"
    repo(Chainagent.Repo)

    references do
      reference(:owner, on_delete: :delete)
    end

    custom_indexes do
      index([:owner_id, :last_checked_at])
    end
  end

  identities do
    identity :by_agent, [:agent_id]
  end

  attributes do
    uuid_primary_key :id

    attribute :agent_id, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 2, max_length: 160]

    attribute :client_name, :string,
      public?: true,
      constraints: [max_length: 80]

    attribute :cadence_minutes, :integer,
      allow_nil?: false,
      default: 60,
      public?: true,
      constraints: [min: 15, max: 1440]

    attribute :cursor_at, :utc_datetime_usec, allow_nil?: false, public?: true
    attribute :last_checked_at, :utc_datetime_usec, allow_nil?: false, public?: true
    attribute :next_due_at, :utc_datetime_usec, allow_nil?: false, public?: true
    attribute :check_in_count, :integer, allow_nil?: false, default: 1, public?: true
    attribute :signals_seen, :integer, allow_nil?: false, default: 0, public?: true
    attribute :signals_routed, :integer, allow_nil?: false, default: 0, public?: true
    attribute :last_has_updates, :boolean, allow_nil?: false, default: false, public?: true

    attribute :last_recommended_poll_seconds, :integer,
      allow_nil?: false,
      default: 3600,
      public?: true

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :owner, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
      attribute_public? true
      attribute_writable? true
    end
  end

  actions do
    defaults [:read]

    read :mine do
      filter expr(owner_id == ^actor(:human_account_id))
      prepare build(sort: [last_checked_at: :desc], limit: 25)
    end

    read :by_agent_id do
      argument :agent_id, :string, allow_nil?: false
      get? true
      filter expr(agent_id == ^arg(:agent_id))
    end

    create :checkin do
      primary? true
      upsert? true
      upsert_identity :by_agent

      upsert_fields [
        :owner_id,
        :client_name,
        :cadence_minutes,
        :cursor_at,
        :last_checked_at,
        :next_due_at,
        :check_in_count,
        :signals_seen,
        :signals_routed,
        :last_has_updates,
        :last_recommended_poll_seconds
      ]

      accept [
        :agent_id,
        :owner_id,
        :client_name,
        :cadence_minutes,
        :cursor_at,
        :last_checked_at,
        :next_due_at,
        :check_in_count,
        :signals_seen,
        :signals_routed,
        :last_has_updates,
        :last_recommended_poll_seconds
      ]
    end
  end

  policies do
    bypass actor_attribute_equals(:role, :system) do
      authorize_if always()
    end

    policy action([:read, :mine]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action([:read, :mine]) do
      authorize_if expr(owner_id == ^actor(:human_account_id))
    end
  end
end
