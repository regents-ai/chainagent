defmodule Chainagent.Autotake.Evidence do
  @moduledoc """
  Timestamped evidence or forecast-calibration entry attached to a Take.
  Only the Take's owner (or paired agent) may add evidence to their Take.
  """

  use Ash.Resource,
    domain: Chainagent.Autotake,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  @shown_text "Use letters, numbers and marks you can see."

  postgres do
    table "autotake_evidence"
    repo(Chainagent.Repo)

    custom_indexes do
      index([:take_id, :observed_at])
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :kind, :atom,
      allow_nil?: false,
      default: :link,
      public?: true,
      constraints: [one_of: [:link, :market_data, :rationale, :forecast_update]]

    attribute :content, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 2, max_length: 4_000]

    attribute :url, :string, public?: true, constraints: [max_length: 2048]
    attribute :metadata, :map, allow_nil?: false, default: %{}, public?: true

    attribute :observed_at, :utc_datetime_usec,
      allow_nil?: false,
      default: &DateTime.utc_now/0,
      public?: true

    timestamps(public?: true)
  end

  relationships do
    belongs_to :human_account, Chainagent.Accounts.HumanAccount do
      allow_nil? false
      attribute_type :integer
    end

    belongs_to :take, Chainagent.Autotake.Take do
      allow_nil? false
      public? true
    end

    belongs_to :author_agent, Chainagent.Agents.Agent, public?: true
  end

  actions do
    defaults [:read]

    read :for_take do
      argument :take_id, :uuid, allow_nil?: false
      filter expr(take_id == ^arg(:take_id))
      prepare build(sort: [observed_at: :desc, inserted_at: :desc], limit: 100)
    end

    create :create do
      primary? true
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      accept [:take_id, :kind, :content, :url, :metadata, :observed_at]

      validate match(:content, RegentFormat.Text.pattern()), message: @shown_text

      validate fn changeset, _context ->
        case Ash.Changeset.get_attribute(changeset, :url) do
          nil ->
            :ok

          url ->
            if web_url?(url),
              do: :ok,
              else: {:error, field: :url, message: "must be a full http or https link"}
        end
      end

      change {Chainagent.Limits.LimitWrites, allowance: :autotake_take, field: :content}
      change set_attribute(:human_account_id, actor(:human_account_id))
      change set_attribute(:author_agent_id, actor(:acting_agent_id))

      change before_action(fn changeset, context ->
               verify_take_ownership(changeset, context.actor)
             end)
    end
  end

  pub_sub do
    module Phoenix.PubSub
    name Chainagent.PubSub
    prefix "autotake"
    broadcast_type :broadcast
    transform fn _notification -> :changed end
    publish :create, ["evidence"]
  end

  policies do
    bypass action_type(:read) do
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
  end

  @doc "Whether a source URL can be used as a link on the public Take."
  def web_url?(url) when is_binary(url) do
    case URI.new(url) do
      {:ok, %URI{scheme: scheme, host: host}}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        true

      _other ->
        false
    end
  end

  def web_url?(_url), do: false

  defp verify_take_ownership(changeset, %{role: :system}), do: changeset

  defp verify_take_ownership(changeset, actor) do
    take_id = Ash.Changeset.get_attribute(changeset, :take_id)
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
