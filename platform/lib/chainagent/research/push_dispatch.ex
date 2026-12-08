defmodule Chainagent.Research.PushDispatch do
  @moduledoc """
  Outbound push dispatch record (`research_push_dispatches`) for SMS text messages,
  Telegram messages, and signed HTTPS agent webhooks.

  Queues an AshOban trigger (`:deliver_push` on `:outside_calls`) whenever a dispatch
  is recorded with `status: :queued`. When SMS/Telegram provider credentials are not
  configured, the worker records `status: :preview` cleanly so the exact live message
  text remains inspectable end-to-end.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban]

  alias Chainagent.Research.PushDispatch.DeliverPush

  postgres do
    table "research_push_dispatches"
    repo(Chainagent.Repo)

    references do
      reference(:subscription, on_delete: :delete)
      reference(:owner, on_delete: :delete)
    end

    custom_indexes do
      index([:subscription_id, :inserted_at])
      index([:owner_id, :inserted_at])
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :channel, :atom,
      allow_nil?: false,
      default: :sms,
      public?: true,
      constraints: [one_of: [:sms, :telegram, :webhook]]

    attribute :event_type, :string,
      allow_nil?: false,
      default: "push.breaking",
      public?: true,
      constraints: [min_length: 1, max_length: 64]

    attribute :headline, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 240]

    attribute :message_body, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 480]

    attribute :payload, :map, allow_nil?: false, default: %{}, sensitive?: true

    attribute :status, :atom,
      allow_nil?: false,
      default: :queued,
      public?: true,
      constraints: [one_of: [:queued, :sent, :preview, :failed]]

    attribute :provider_ref, :string, public?: true, constraints: [max_length: 120]
    attribute :http_status, :integer, public?: true
    attribute :error_message, :string, public?: true, constraints: [max_length: 300]
    attribute :sent_at, :utc_datetime_usec, public?: true

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :subscription, Chainagent.Research.PushSubscription do
      allow_nil? false
      public? true
      attribute_public? true
      attribute_writable? true
    end

    belongs_to :owner, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? true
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

    read :for_subscription do
      argument :subscription_id, :uuid, allow_nil?: false
      filter expr(subscription_id == ^arg(:subscription_id))
      prepare build(sort: [inserted_at: :desc, id: :desc], limit: 10)
    end

    create :record do
      primary? true

      accept [
        :subscription_id,
        :owner_id,
        :channel,
        :event_type,
        :headline,
        :message_body,
        :payload,
        :status
      ]

      change run_oban_trigger(:deliver_push),
        where: [attribute_equals(:status, :queued)]
    end

    update :deliver_push do
      accept []
      transaction? false
      require_atomic? false
      change DeliverPush
    end

    update :delivery_failed do
      accept []
      argument :error, :term
      require_atomic? false

      change fn changeset, _context ->
        err = Ash.Changeset.get_argument(changeset, :error)
        msg = err |> inspect() |> String.slice(0, 280)

        Ash.Changeset.force_change_attributes(changeset, %{
          status: :failed,
          error_message: msg
        })
      end
    end
  end

  oban do
    triggers do
      trigger :deliver_push do
        action :deliver_push
        where expr(status == :queued)
        scheduler_cron false
        queue :outside_calls
        max_attempts 3
        on_error :delivery_failed
        log_errors? false
        log_final_error? false
        lock_for_update? false
        worker_module_name Chainagent.Research.PushDispatch.Workers.DeliverPush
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
