defmodule Chainagent.Research.AlertDelivery do
  @moduledoc """
  Immutable delivery log for triggered threshold alerts (`research_alert_deliveries`),
  with an AshOban trigger (`:deliver_webhook` on queue `:outside_calls`) that dispatches
  optional HTTPS webhooks with SSRF protection and HMAC-SHA256 signing.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban]

  alias Chainagent.Actors.System
  alias Chainagent.Research
  alias Chainagent.Research.AlertDelivery.DeliverWebhook

  postgres do
    table "research_alert_deliveries"
    repo(Chainagent.Repo)

    references do
      reference(:rule, on_delete: :delete)
      reference(:owner, on_delete: :delete)
    end

    custom_indexes do
      index([:owner_id, :inserted_at])
      index([:rule_id, :inserted_at])
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :event_type, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 64]

    attribute :headline, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 300]

    attribute :payload, :map, allow_nil?: false, default: %{}, sensitive?: true

    attribute :webhook_url, :string,
      sensitive?: true,
      constraints: [max_length: 2048]

    attribute :delivery_status, :atom,
      allow_nil?: false,
      default: :in_app,
      public?: true,
      constraints: [one_of: [:in_app, :pending, :sent, :failed]]

    attribute :http_status, :integer, public?: true
    attribute :error_message, :string, public?: true, constraints: [max_length: 300]
    attribute :delivered_at, :utc_datetime_usec, public?: true

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :rule, Chainagent.Research.AlertRule do
      allow_nil? false
      public? true
      attribute_public? true
      attribute_writable? true
    end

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
      prepare build(sort: [inserted_at: :desc, id: :desc], limit: 25)
    end

    create :record do
      primary? true

      accept [
        :rule_id,
        :owner_id,
        :event_type,
        :headline,
        :payload,
        :webhook_url,
        :delivery_status
      ]

      change run_oban_trigger(:deliver_webhook),
        where: [attribute_equals(:delivery_status, :pending)]
    end

    update :deliver_webhook do
      accept []
      transaction? false
      require_atomic? false
      change DeliverWebhook
    end

    update :delivery_failed do
      accept []
      argument :error, :term
      require_atomic? false

      change fn changeset, _context ->
        err = Ash.Changeset.get_argument(changeset, :error)
        msg = err |> inspect() |> String.slice(0, 280)

        case Research.get_alert_rule(changeset.data.rule_id, actor: %System{}) do
          {:ok, rule} when not is_nil(rule) ->
            _ =
              Research.record_alert_delivery_status(rule, %{last_delivery_status: :failed},
                actor: %System{}
              )

          _ ->
            :ok
        end

        Ash.Changeset.force_change_attributes(changeset, %{
          delivery_status: :failed,
          error_message: msg
        })
      end
    end
  end

  oban do
    triggers do
      trigger :deliver_webhook do
        action :deliver_webhook
        where expr(delivery_status == :pending and not is_nil(webhook_url))
        scheduler_cron false
        queue :outside_calls
        max_attempts 3
        on_error :delivery_failed
        log_errors? false
        log_final_error? false
        lock_for_update? false
        worker_module_name Chainagent.Research.AlertDelivery.Workers.DeliverWebhook
      end
    end
  end

  policies do
    bypass AshOban.Checks.AshObanInteraction do
      authorize_if always()
    end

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
