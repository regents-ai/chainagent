defmodule Chainagent.Autotake.Portfolio do
  @moduledoc """
  Virtual paper portfolio (long-only, cash-bounded) associated with a Take and
  optional Strategy. Stores cash, holdings, daily valuations, and summary P/L
  computed deterministically by `Chainagent.Autotake.Engine`.
  """

  use Ash.Resource,
    domain: Chainagent.Autotake,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "autotake_portfolios"
    repo(Chainagent.Repo)

    custom_indexes do
      index([:take_id])
      index([:strategy_id])
      index([:human_account_id, :inserted_at])
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :mode, :atom,
      allow_nil?: false,
      default: :paper,
      public?: true,
      constraints: [one_of: [:paper, :sandbox]]

    attribute :starting_cash_usd, :decimal,
      allow_nil?: false,
      default: Decimal.new("100000"),
      public?: true

    attribute :cash_usd, :decimal,
      allow_nil?: false,
      default: Decimal.new("100000"),
      public?: true

    attribute :equity_usd, :decimal,
      allow_nil?: false,
      default: Decimal.new("100000"),
      public?: true

    attribute :holdings, :map, allow_nil?: false, default: %{}, public?: true
    attribute :valuations, {:array, :map}, allow_nil?: false, default: [], public?: true

    attribute :total_return_pct, :decimal,
      allow_nil?: false,
      default: Decimal.new("0"),
      public?: true

    attribute :max_drawdown_pct, :decimal,
      allow_nil?: false,
      default: Decimal.new("0"),
      public?: true

    attribute :benchmark_return_pct, :decimal,
      allow_nil?: false,
      default: Decimal.new("0"),
      public?: true

    attribute :last_execution_id, :string, public?: true, constraints: [max_length: 128]
    attribute :last_update_at, :utc_datetime_usec, public?: true

    timestamps(public?: true)
  end

  relationships do
    belongs_to :human_account, Chainagent.Accounts.HumanAccount do
      allow_nil? false
      attribute_type :integer
    end

    belongs_to :take, Chainagent.Autotake.Take, public?: true
    belongs_to :strategy, Chainagent.Autotake.Strategy, public?: true
    has_many :trade_receipts, Chainagent.Autotake.TradeReceipt, public?: true
  end

  actions do
    defaults [:read]

    read :for_take do
      argument :take_id, :uuid, allow_nil?: false
      filter expr(take_id == ^arg(:take_id))
      prepare build(sort: [inserted_at: :desc])
    end

    create :create do
      primary? true
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      accept [:take_id, :strategy_id, :mode, :starting_cash_usd]

      change set_attribute(:human_account_id, actor(:human_account_id))

      change before_action(fn changeset, context ->
               starting =
                 Ash.Changeset.get_attribute(changeset, :starting_cash_usd) ||
                   Decimal.new("100000")

               changeset
               |> verify_take_ownership(context.actor)
               |> Ash.Changeset.force_change_attribute(:cash_usd, starting)
               |> Ash.Changeset.force_change_attribute(:equity_usd, starting)
               |> Ash.Changeset.force_change_attribute(:last_update_at, DateTime.utc_now())
             end)
    end

    update :apply_simulation do
      require_atomic? false

      accept [
        :strategy_id,
        :cash_usd,
        :equity_usd,
        :holdings,
        :valuations,
        :total_return_pct,
        :max_drawdown_pct,
        :benchmark_return_pct,
        :last_execution_id,
        :last_update_at
      ]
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

    policy action(:create) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action(:apply_simulation) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action(:apply_simulation) do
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
