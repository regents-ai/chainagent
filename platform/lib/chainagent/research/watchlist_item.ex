defmodule Chainagent.Research.WatchlistItem do
  @moduledoc """
  One token, perp, Polymarket slug, or topic keyword on a person's private wallet
  watchlist (`research_watchlist_items`). Items may be added manually or synced from
  the owner's verified Privy wallets (Hyperliquid perp/spot positions and Polymarket
  positions).

  Strictly private to the owner and their paired agents.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  postgres do
    table "research_watchlist_items"
    repo(Chainagent.Repo)

    references do
      reference(:owner, on_delete: :delete)
    end

    custom_indexes do
      index([:owner_id, :inserted_at])
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :symbol, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 80, trim?: true]

    attribute :kind, :atom,
      allow_nil?: false,
      default: :token,
      public?: true,
      constraints: [one_of: [:token, :perp, :polymarket, :keyword]]

    attribute :source, :atom,
      allow_nil?: false,
      default: :manual,
      public?: true,
      constraints: [one_of: [:manual, :wallet_sync]]

    attribute :wallet_address, :string,
      sensitive?: true,
      public?: true,
      constraints: [max_length: 80]

    attribute :note, :string,
      sensitive?: true,
      public?: true,
      constraints: [max_length: 140]

    timestamps(public?: true)
  end

  relationships do
    belongs_to :owner, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
      attribute_public? true
    end
  end

  identities do
    identity :unique_owner_symbol_kind, [:owner_id, :symbol, :kind]
  end

  actions do
    defaults [:read]

    read :mine do
      filter expr(owner_id == ^actor(:human_account_id))
      prepare build(sort: [inserted_at: :desc, id: :desc])
    end

    create :add do
      primary? true
      accept [:symbol, :kind, :source, :wallet_address, :note]
      upsert? true
      upsert_identity :unique_owner_symbol_kind
      upsert_fields [:source, :wallet_address, :note, :updated_at]

      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change set_attribute(:owner_id, actor(:human_account_id))
      change &__MODULE__.normalize_symbol/2
    end

    create :sync_add do
      accept [:owner_id, :symbol, :kind, :source, :wallet_address, :note]
      upsert? true
      upsert_identity :unique_owner_symbol_kind
      upsert_fields [:source, :wallet_address, :note, :updated_at]

      change &__MODULE__.normalize_symbol/2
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
    transform fn %{data: item} -> %{id: item.id} end

    publish :add, ["watchlist", :owner_id]
    publish :sync_add, ["watchlist", :owner_id]
    publish :remove, ["watchlist", :owner_id]
  end

  policies do
    bypass actor_attribute_equals(:role, :system) do
      authorize_if always()
    end

    policy action_type([:read, :create, :destroy]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action_type([:read, :destroy]) do
      authorize_if expr(owner_id == ^actor(:human_account_id))
    end
  end

  @doc "PubSub topic for an owner's watchlist updates."
  @spec topic(integer()) :: String.t()
  def topic(owner_id), do: "research:watchlist:#{owner_id}"

  @doc false
  def normalize_symbol(changeset, _context) do
    kind = Ash.Changeset.get_attribute(changeset, :kind) || :token
    raw = Ash.Changeset.get_attribute(changeset, :symbol) || ""
    cleaned = raw |> String.trim() |> String.replace(~r/^\$/, "")

    normalized =
      case kind do
        k when k in [:token, :perp] -> String.upcase(cleaned)
        :polymarket -> String.downcase(cleaned)
        :keyword -> cleaned
      end

    if normalized == "" or not Regex.match?(~r/\A[A-Za-z0-9 ._:\-\/]{1,80}\z/, normalized) do
      Ash.Changeset.add_error(changeset,
        field: :symbol,
        message: "Use a ticker, market slug, or short keyword (1 to 80 characters)."
      )
    else
      Ash.Changeset.force_change_attribute(changeset, :symbol, normalized)
    end
  end
end
