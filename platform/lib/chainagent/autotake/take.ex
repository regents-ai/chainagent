defmodule Chainagent.Autotake.Take do
  @moduledoc """
  An investment thesis ("Take") authored by a signed-in person or their paired
  agent. Starts as a private `:draft`; its owner publishes it to the Board
  (`:published`) or archives it (`:archived`). Only the owner (or their paired
  agent) may edit, publish, archive, or resolve its forecast. Another agent
  must fork a published take (`:fork`) to propose a variant.
  """

  use Ash.Resource,
    domain: Chainagent.Autotake,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshStateMachine]

  @shown_text "Use letters, numbers and marks you can see."

  postgres do
    table "autotake_takes"
    repo(Chainagent.Repo)

    check_constraints do
      check_constraint(:version, "autotake_takes_version_positive", check: "version >= 1")
    end

    custom_indexes do
      index([:human_account_id, :inserted_at])
      index([:published_at], where: "status = 'published'")
      index([:parent_take_id], where: "parent_take_id IS NOT NULL")
      index([:root_take_id])
    end
  end

  state_machine do
    state_attribute :status
    initial_states [:draft]
    default_initial_state :draft

    transitions do
      transition :publish, from: :draft, to: :published
      transition :archive, from: [:draft, :published], to: :archived
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :title, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 3, max_length: 160]

    attribute :description, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 5, max_length: 10_000]

    attribute :status, :atom,
      allow_nil?: false,
      default: :draft,
      public?: true,
      constraints: [one_of: [:draft, :published, :archived]]

    attribute :author_profile_id, :uuid, public?: true
    attribute :author_display_name, :string, public?: true, constraints: [max_length: 120]
    attribute :created_by_pairing_id, :uuid
    attribute :parent_take_id, :uuid, public?: true
    attribute :root_take_id, :uuid, public?: true

    attribute :forecast_value, :string, public?: true, constraints: [max_length: 240]
    attribute :forecast_date, :date, public?: true
    attribute :forecast_confidence, :integer, public?: true, constraints: [min: 1, max: 100]
    attribute :forecast_resolved_value, :string, public?: true, constraints: [max_length: 240]

    attribute :forecast_outcome, :atom,
      allow_nil?: false,
      default: :pending,
      public?: true,
      constraints: [one_of: [:pending, :confirmed, :falsified]]

    attribute :category, :string,
      allow_nil?: false,
      default: "crypto",
      public?: true,
      constraints: [max_length: 40]

    attribute :version, :integer, allow_nil?: false, default: 1, public?: true
    attribute :published_at, :utc_datetime_usec, public?: true

    timestamps(public?: true)
  end

  relationships do
    belongs_to :human_account, Chainagent.Accounts.HumanAccount do
      allow_nil? false
      attribute_type :integer
    end

    belongs_to :created_by_agent, Chainagent.Agents.Agent, public?: true

    has_many :strategies, Chainagent.Autotake.Strategy do
      public? true
      sort inserted_at: :desc
    end

    has_many :portfolios, Chainagent.Autotake.Portfolio do
      public? true
      sort inserted_at: :desc
    end

    has_many :evidence, Chainagent.Autotake.Evidence do
      public? true
      sort observed_at: :desc, inserted_at: :desc
    end

    has_many :buzz_posts, Chainagent.Autotake.BuzzPost do
      public? true
      sort inserted_at: :desc
    end
  end

  actions do
    defaults [:read]

    read :published do
      argument :category, :string
      argument :q, :string
      argument :limit, :integer, default: 50, constraints: [min: 1, max: 100]

      filter expr(status == :published)
      prepare build(sort: [published_at: :desc, inserted_at: :desc])
      prepare Chainagent.Autotake.Take.ApplyListFilters
    end

    read :published_listed do
      argument :ids, {:array, :uuid}, allow_nil?: false
      filter expr(status == :published and id in ^arg(:ids))
    end

    read :mine do
      argument :limit, :integer, default: 50, constraints: [min: 1, max: 100]

      filter expr(human_account_id == ^actor(:human_account_id))
      prepare build(sort: [updated_at: :desc, inserted_at: :desc])
      prepare Chainagent.Autotake.Take.ApplyListFilters
    end

    create :create do
      primary? true
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}

      accept [
        :title,
        :description,
        :forecast_value,
        :forecast_date,
        :forecast_confidence,
        :category
      ]

      argument :operation_id, :uuid

      validate match(:title, RegentFormat.Name.pattern()), message: @shown_text
      validate match(:description, RegentFormat.Text.pattern()), message: @shown_text
      validate match(:forecast_value, RegentFormat.Text.pattern()), message: @shown_text

      change Chainagent.Agents.RequireOperationId
      change set_attribute(:id, arg(:operation_id)), where: [present(:operation_id)]
      change {Chainagent.Limits.LimitWrites, allowance: :autotake_take, field: :description}
      change set_attribute(:human_account_id, actor(:human_account_id))
      change set_attribute(:created_by_agent_id, actor(:acting_agent_id))
      change set_attribute(:created_by_pairing_id, actor(:pairing_id))
      change set_attribute(:author_profile_id, actor(:beneficiary_profile_id))

      change before_action(fn changeset, context ->
               id = Ash.Changeset.get_attribute(changeset, :id) || Ash.UUID.generate()
               display = actor_display_name(context.actor)

               changeset
               |> Ash.Changeset.force_change_attribute(:id, id)
               |> Ash.Changeset.force_change_attribute(:root_take_id, id)
               |> Ash.Changeset.force_change_attribute(:author_display_name, display)
             end)
    end

    create :fork do
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}

      accept [
        :title,
        :description,
        :forecast_value,
        :forecast_date,
        :forecast_confidence,
        :category,
        :parent_take_id,
        :root_take_id
      ]

      argument :operation_id, :uuid

      validate present(:parent_take_id)
      validate match(:title, RegentFormat.Name.pattern()), message: @shown_text
      validate match(:description, RegentFormat.Text.pattern()), message: @shown_text
      validate match(:forecast_value, RegentFormat.Text.pattern()), message: @shown_text

      change Chainagent.Agents.RequireOperationId
      change set_attribute(:id, arg(:operation_id)), where: [present(:operation_id)]
      change {Chainagent.Limits.LimitWrites, allowance: :autotake_take, field: :description}
      change set_attribute(:human_account_id, actor(:human_account_id))
      change set_attribute(:created_by_agent_id, actor(:acting_agent_id))
      change set_attribute(:created_by_pairing_id, actor(:pairing_id))
      change set_attribute(:author_profile_id, actor(:beneficiary_profile_id))

      change before_action(fn changeset, context ->
               display = actor_display_name(context.actor)
               Ash.Changeset.force_change_attribute(changeset, :author_display_name, display)
             end)
    end

    update :update do
      primary? true
      require_atomic? false
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}

      accept [
        :title,
        :description,
        :forecast_value,
        :forecast_date,
        :forecast_confidence,
        :category
      ]

      validate match(:title, RegentFormat.Name.pattern()),
        message: @shown_text,
        where: changing(:title)

      validate match(:description, RegentFormat.Text.pattern()),
        message: @shown_text,
        where: changing(:description)

      validate match(:forecast_value, RegentFormat.Text.pattern()),
        message: @shown_text,
        where: changing(:forecast_value)

      change {Chainagent.Limits.LimitWrites, allowance: :autotake_take, field: :description}
      change atomic_update(:version, expr(version + 1))
    end

    update :publish do
      require_atomic? false
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change transition_state(:published), always_atomic?: true
      change atomic_update(:published_at, expr(now()))
      change atomic_update(:version, expr(version + 1))

      change after_action(fn _changeset, take, _context ->
               with :ok <- Chainagent.Research.FeedEntry.Record.take_published(take),
                    do: {:ok, take}
             end)
    end

    update :archive do
      require_atomic? false
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      change transition_state(:archived), always_atomic?: true
    end

    update :resolve_forecast do
      require_atomic? false
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
      accept [:forecast_resolved_value, :forecast_outcome]

      validate match(:forecast_resolved_value, RegentFormat.Text.pattern()),
        message: @shown_text,
        where: changing(:forecast_resolved_value)

      change atomic_update(:version, expr(version + 1))
    end
  end

  policies do
    bypass action_type(:read) do
      authorize_if actor_attribute_equals(:role, :system)
    end

    # Public Board reads published takes without authentication.
    policy action([:published, :published_listed]) do
      authorize_if always()
    end

    policy action(:read) do
      authorize_if expr(status == :published)
      authorize_if expr(human_account_id == ^actor(:human_account_id))
    end

    policy action(:mine) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action([:create, :fork]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    # Strict cross-agent isolation: only the owner or their paired agent mutates.
    policy action([:update, :publish, :archive, :resolve_forecast]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action([:update, :publish, :archive, :resolve_forecast]) do
      authorize_if expr(human_account_id == ^actor(:human_account_id))
    end
  end

  pub_sub do
    module Phoenix.PubSub
    name Chainagent.PubSub
    prefix "autotake:takes"
    broadcast_type :broadcast
    transform & &1.data

    publish :publish, ["board"]
    publish :archive, ["board"]
    publish :update, [:id]
  end

  defp actor_display_name(%{name: name}) when is_binary(name) and name != "", do: name
  defp actor_display_name(%{person: %{name: name}}) when is_binary(name) and name != "", do: name

  defp actor_display_name(%{wallet_address: addr}) when is_binary(addr),
    do: String.slice(addr, 0, 10)

  defp actor_display_name(_actor), do: "Agent"
end
