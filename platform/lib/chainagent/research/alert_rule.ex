defmodule Chainagent.Research.AlertRule do
  @moduledoc """
  An owner-scoped threshold alert and optional HTTPS webhook rule
  (`research_alert_rules`).

  Supports four trigger kinds:
  - `:price_above`: Hyperliquid perp USD price or Polymarket probability (%) >= `threshold`
  - `:price_below`: Hyperliquid perp USD price or Polymarket probability (%) <= `threshold`
  - `:chain_disputed`: disputing signals/attachments on `chain_id` >= `threshold`
  - `:watchlist_signal`: new Lake item matching `symbol` (or any watched ticker) with Jev
    `signal_score >= threshold` and `suspect_combo == false`

  Webhook URLs are validated strictly through `RegentHttp.Public.uri/1` (HTTPS only,
  public hosts only, no credentials or fragments) so user rules can never probe internal
  networks.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  postgres do
    table "research_alert_rules"
    repo(Chainagent.Repo)

    references do
      reference(:owner, on_delete: :delete)
      reference(:chain, on_delete: :delete)
      reference(:market, on_delete: :nilify)
    end

    custom_indexes do
      index([:owner_id, :inserted_at])
      index([:enabled, :kind])
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :name, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 120, trim?: true]

    attribute :kind, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:price_above, :price_below, :chain_disputed, :watchlist_signal]]

    attribute :venue, :atom,
      allow_nil?: false,
      default: :hyperliquid,
      public?: true,
      constraints: [one_of: [:hyperliquid, :polymarket, :chain, :lake]]

    attribute :symbol, :string,
      public?: true,
      constraints: [max_length: 120, trim?: true]

    attribute :threshold, :decimal,
      allow_nil?: false,
      public?: true,
      constraints: [min: 0, precision: 16, scale: 4]

    attribute :webhook_url, :string,
      sensitive?: true,
      public?: true,
      constraints: [max_length: 2048, trim?: true]

    attribute :signing_secret, :string,
      sensitive?: true,
      constraints: [max_length: 128, trim?: true]

    attribute :enabled, :boolean, allow_nil?: false, default: true, public?: true

    attribute :cooldown_minutes, :integer,
      allow_nil?: false,
      default: 60,
      public?: true,
      constraints: [min: 5, max: 10_080]

    attribute :last_triggered_at, :utc_datetime_usec, public?: true

    attribute :last_value, :decimal,
      public?: true,
      constraints: [precision: 16, scale: 4]

    attribute :trigger_count, :integer, allow_nil?: false, default: 0, public?: true

    attribute :last_delivery_status, :atom,
      public?: true,
      constraints: [one_of: [:in_app, :pending, :sent, :failed]]

    timestamps(public?: true)
  end

  relationships do
    belongs_to :owner, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
      attribute_public? true
    end

    belongs_to :chain, Chainagent.Research.Chain do
      public? true
      attribute_public? true
      attribute_writable? true
    end

    belongs_to :market, Chainagent.Research.Market do
      public? true
      attribute_public? true
      attribute_writable? true
    end

    has_many :deliveries, Chainagent.Research.AlertDelivery do
      destination_attribute :rule_id
      sort inserted_at: :desc
    end
  end

  actions do
    defaults [:read]

    read :mine do
      filter expr(owner_id == ^actor(:human_account_id))
      prepare build(sort: [inserted_at: :desc, id: :desc])
    end

    read :active do
      filter expr(enabled == true)
      prepare build(sort: [inserted_at: :asc])
    end

    create :create do
      primary? true

      accept [
        :name,
        :kind,
        :venue,
        :symbol,
        :chain_id,
        :market_id,
        :threshold,
        :webhook_url,
        :signing_secret,
        :enabled,
        :cooldown_minutes
      ]

      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change set_attribute(:owner_id, actor(:human_account_id))
      change &__MODULE__.validate_rule/2
    end

    update :toggle do
      accept [:enabled]
      require_atomic? false
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
    end

    update :record_trigger do
      accept [:last_triggered_at, :last_value, :last_delivery_status]
      require_atomic? false

      change fn changeset, _context ->
        current = changeset.data.trigger_count || 0
        Ash.Changeset.force_change_attribute(changeset, :trigger_count, current + 1)
      end
    end

    update :record_delivery_status do
      accept [:last_delivery_status]
    end

    destroy :remove do
      primary? true
      require_atomic? false
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
    end
  end

  pub_sub do
    module Phoenix.PubSub
    name Chainagent.PubSub
    prefix "research"
    broadcast_type :broadcast
    transform fn %{data: rule} -> %{id: rule.id} end

    publish :create, ["alerts", :owner_id]
    publish :toggle, ["alerts", :owner_id]
    publish :record_trigger, ["alerts", :owner_id]
    publish :record_delivery_status, ["alerts", :owner_id]
    publish :remove, ["alerts", :owner_id]
  end

  policies do
    bypass actor_attribute_equals(:role, :system) do
      authorize_if always()
    end

    policy action_type([:read, :create, :update, :destroy]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action_type([:read, :update, :destroy]) do
      authorize_if expr(owner_id == ^actor(:human_account_id))
    end
  end

  @doc "PubSub topic for an owner's alert rules and deliveries."
  @spec topic(integer()) :: String.t()
  def topic(owner_id), do: "research:alerts:#{owner_id}"

  @doc false
  def validate_rule(changeset, _context) do
    changeset
    |> normalize_target()
    |> validate_webhook_url()
  end

  defp normalize_target(changeset) do
    changeset
    |> normalize_symbol_attr()
    |> require_target()
  end

  defp normalize_symbol_attr(changeset) do
    venue = Ash.Changeset.get_attribute(changeset, :venue)

    case Ash.Changeset.get_attribute(changeset, :symbol) do
      sym when is_binary(sym) ->
        cleaned = sym |> String.trim() |> String.replace(~r/^\$/, "")

        normalized =
          if venue == :polymarket, do: String.downcase(cleaned), else: String.upcase(cleaned)

        Ash.Changeset.force_change_attribute(
          changeset,
          :symbol,
          if(normalized == "", do: nil, else: normalized)
        )

      _ ->
        changeset
    end
  end

  defp require_target(changeset) do
    kind = Ash.Changeset.get_attribute(changeset, :kind)
    symbol = Ash.Changeset.get_attribute(changeset, :symbol)
    chain_id = Ash.Changeset.get_attribute(changeset, :chain_id)
    market_id = Ash.Changeset.get_attribute(changeset, :market_id)

    cond do
      kind in [:price_above, :price_below] and is_nil(symbol) and is_nil(market_id) ->
        Ash.Changeset.add_error(changeset,
          field: :symbol,
          message: "Name a Hyperliquid ticker (e.g. ETH) or Polymarket slug."
        )

      kind == :chain_disputed and is_nil(chain_id) ->
        Ash.Changeset.add_error(changeset,
          field: :chain_id,
          message: "Choose a Cause & Effect Chain to monitor for disputing signals."
        )

      true ->
        changeset
    end
  end

  defp validate_webhook_url(changeset) do
    case Ash.Changeset.get_attribute(changeset, :webhook_url) do
      nil ->
        changeset

      "" ->
        Ash.Changeset.force_change_attribute(changeset, :webhook_url, nil)

      url ->
        if RegentHttp.Public.valid_url?(url) do
          changeset
        else
          Ash.Changeset.add_error(changeset,
            field: :webhook_url,
            message:
              "Webhook URL must be a public https:// address with no private IP or credentials."
          )
        end
    end
  end
end
