defmodule Chainagent.Autotake.Strategy do
  @moduledoc """
  A systematic strategy attached to a Take's paper portfolio, defined by the
  Autotake V2 Strategy DSL (`buy_and_hold`, `dca`, `periodic_rebalance`,
  `threshold_rebalance`, `momentum`, `volatility_target`, `event_driven`).
  No raw API keys or credentials are ever stored in this resource.
  """

  use Ash.Resource,
    domain: Chainagent.Autotake,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  @strategy_types [
    :buy_and_hold,
    :dca,
    :periodic_rebalance,
    :threshold_rebalance,
    :momentum,
    :volatility_target,
    :event_driven
  ]

  postgres do
    table "autotake_strategies"
    repo(Chainagent.Repo)

    custom_indexes do
      index([:take_id])
      index([:human_account_id, :inserted_at])
      index([:schedule_enabled, :last_run_at])
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :name, :string,
      allow_nil?: false,
      default: "Systematic strategy",
      public?: true,
      constraints: [min_length: 2, max_length: 120]

    attribute :strategy_type, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: @strategy_types]

    attribute :universe, {:array, :string},
      allow_nil?: false,
      default: [],
      public?: true,
      constraints: [max_length: 10, items: [max_length: 32]]

    attribute :params, :map, allow_nil?: false, default: %{}, public?: true
    attribute :rebalance, :map, allow_nil?: false, default: %{}, public?: true
    attribute :fees, :decimal, allow_nil?: false, default: Decimal.new("0.001"), public?: true

    attribute :slippage, :decimal,
      allow_nil?: false,
      default: Decimal.new("0.0005"),
      public?: true

    attribute :risk_limits, :map, allow_nil?: false, default: %{}, public?: true
    attribute :schedule_enabled, :boolean, allow_nil?: false, default: false, public?: true
    attribute :dsl_version, :integer, allow_nil?: false, default: 1, public?: true
    attribute :last_run_at, :utc_datetime_usec, public?: true
    attribute :last_execution_hash, :string, public?: true, constraints: [max_length: 128]

    timestamps(public?: true)
  end

  relationships do
    belongs_to :human_account, Chainagent.Accounts.HumanAccount do
      allow_nil? false
      attribute_type :integer
    end

    belongs_to :take, Chainagent.Autotake.Take, public?: true
  end

  actions do
    defaults [:read]

    read :for_take do
      argument :take_id, :uuid, allow_nil?: false
      filter expr(take_id == ^arg(:take_id))
      prepare build(sort: [inserted_at: :desc])
    end

    read :scheduled do
      filter expr(schedule_enabled == true)
      prepare build(sort: [last_run_at: :asc_nils_first], limit: 50)
    end

    create :create do
      primary? true
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}

      accept [
        :take_id,
        :name,
        :strategy_type,
        :universe,
        :params,
        :rebalance,
        :fees,
        :slippage,
        :risk_limits,
        :schedule_enabled
      ]

      argument :operation_id, :uuid

      validate match(:name, RegentFormat.Name.pattern()),
        message: "Use letters, numbers and marks you can see."

      change Chainagent.Agents.RequireOperationId
      change set_attribute(:id, arg(:operation_id)), where: [present(:operation_id)]
      change {Chainagent.Limits.LimitWrites, allowance: :autotake_strategy, field: :name}
      change set_attribute(:human_account_id, actor(:human_account_id))

      change before_action(fn changeset, context ->
               verify_take_ownership(changeset, context.actor)
             end)
    end

    update :record_run do
      require_atomic? false
      accept [:last_run_at, :last_execution_hash]
    end
  end

  policies do
    bypass action_type([:read, :update]) do
      authorize_if actor_attribute_equals(:role, :system)
    end

    policy action([:read, :for_take]) do
      authorize_if expr(take.status == :published)
      authorize_if expr(human_account_id == ^actor(:human_account_id))
    end

    policy action(:scheduled) do
      authorize_if actor_attribute_equals(:role, :system)
    end

    policy action(:create) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action(:record_run) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action(:record_run) do
      authorize_if expr(human_account_id == ^actor(:human_account_id))
    end
  end

  defp verify_take_ownership(changeset, %{role: :system}), do: changeset

  defp verify_take_ownership(changeset, actor) do
    case Ash.Changeset.get_attribute(changeset, :take_id) do
      nil ->
        changeset

      take_id ->
        owner_id = Map.get(actor, :human_account_id)

        case Chainagent.Autotake.get_take(take_id, actor: actor) do
          {:ok, %{human_account_id: ^owner_id}} ->
            changeset

          _other ->
            Ash.Changeset.add_error(changeset,
              field: :take_id,
              message: "must reference a take owned by this account"
            )
        end
    end
  end
end
