defmodule Chainagent.Research.PushSubscription do
  @moduledoc """
  Supertake-style outbound push subscription (`research_push_subscriptions`) for
  SMS text messages, Telegram bots, and signed HTTPS agent webhooks.

  Supports both anonymous homepage signups (`owner_id` nil) and signed-in human or
  paired-agent subscriptions (`owner_id` set). Raw destinations, signing secrets,
  verification codes, and unsubscribe tokens are stored as `sensitive?: true`; only
  masked labels (`destination_masked`) appear in UI or API listings.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "research_push_subscriptions"
    repo(Chainagent.Repo)

    references do
      reference(:owner, on_delete: :delete)
    end

    custom_indexes do
      index([:owner_id, :status])
      index([:status, :cadence])
      index([:destination_hash])
      index([:unsubscribe_token], unique: true)
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :channel, :atom,
      allow_nil?: false,
      default: :sms,
      public?: true,
      constraints: [one_of: [:sms, :telegram, :webhook]]

    attribute :destination, :string,
      allow_nil?: false,
      sensitive?: true,
      constraints: [min_length: 3, max_length: 2048]

    attribute :destination_masked, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 2, max_length: 160]

    attribute :destination_hash, :string,
      allow_nil?: false,
      sensitive?: true,
      constraints: [min_length: 16, max_length: 128]

    attribute :signing_secret, :string,
      sensitive?: true,
      constraints: [max_length: 128]

    attribute :cadence, :atom,
      allow_nil?: false,
      default: :breaking,
      public?: true,
      constraints: [one_of: [:breaking, :every_2h, :daily]]

    attribute :topics, {:array, :string},
      allow_nil?: false,
      default: [],
      public?: true

    attribute :status, :atom,
      allow_nil?: false,
      default: :pending,
      public?: true,
      constraints: [one_of: [:pending, :active, :paused, :unsubscribed]]

    attribute :verify_code, :string,
      sensitive?: true,
      constraints: [max_length: 16]

    attribute :unsubscribe_token, :string,
      allow_nil?: false,
      sensitive?: true,
      constraints: [min_length: 16, max_length: 128]

    attribute :sent_count, :integer, allow_nil?: false, default: 0, public?: true
    attribute :last_sent_at, :utc_datetime_usec, public?: true
    attribute :verified_at, :utc_datetime_usec, public?: true

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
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
      filter expr(owner_id == ^actor(:human_account_id) and status != :unsubscribed)
      prepare build(sort: [inserted_at: :desc, id: :desc], limit: 25)
    end

    read :active do
      filter expr(status == :active)
      prepare build(sort: [inserted_at: :asc], limit: 500)
    end

    read :by_unsubscribe_token do
      argument :token, :string, allow_nil?: false
      get? true
      filter expr(unsubscribe_token == ^arg(:token))
    end

    read :by_destination_hash do
      argument :hash, :string, allow_nil?: false
      get? true
      filter expr(destination_hash == ^arg(:hash))
    end

    create :subscribe do
      primary? true

      accept [
        :owner_id,
        :channel,
        :destination,
        :signing_secret,
        :cadence,
        :topics,
        :status
      ]

      change fn changeset, context ->
        owner_id =
          Ash.Changeset.get_attribute(changeset, :owner_id) ||
            case context.actor do
              %{human_account_id: id} when is_integer(id) -> id
              _ -> nil
            end

        channel = Ash.Changeset.get_attribute(changeset, :channel) || :sms
        raw_dest = Ash.Changeset.get_attribute(changeset, :destination) || ""
        topics = normalize_topics(Ash.Changeset.get_attribute(changeset, :topics))
        token = generate_token()

        case normalize_and_validate(channel, raw_dest) do
          {:ok, clean} ->
            status =
              if channel == :webhook,
                do: :active,
                else: Ash.Changeset.get_attribute(changeset, :status) || :pending

            code = if status == :pending, do: generate_code(), else: nil
            verified_at = if status == :active, do: DateTime.utc_now(), else: nil

            Ash.Changeset.force_change_attributes(changeset, %{
              owner_id: owner_id,
              destination: clean,
              destination_masked: mask_destination(channel, clean),
              destination_hash: hash_destination(channel, clean),
              topics: topics,
              status: status,
              verify_code: code,
              unsubscribe_token: token,
              verified_at: verified_at
            })

          {:error, message} ->
            Ash.Changeset.add_error(changeset, field: :destination, message: message)
        end
      end
    end

    update :reactivate do
      accept [:owner_id, :cadence, :topics, :signing_secret, :status]
      require_atomic? false

      change fn changeset, _context ->
        topics = normalize_topics(Ash.Changeset.get_attribute(changeset, :topics))
        channel = changeset.data.channel
        status = Ash.Changeset.get_attribute(changeset, :status) || changeset.data.status

        attrs =
          %{topics: topics, status: status}
          |> maybe_put_verify_code(channel, status)

        Ash.Changeset.force_change_attributes(changeset, attrs)
      end
    end

    update :verify do
      accept []
      require_atomic? false

      change fn changeset, _context ->
        Ash.Changeset.force_change_attributes(changeset, %{
          status: :active,
          verify_code: nil,
          verified_at: DateTime.utc_now()
        })
      end
    end

    update :set_status do
      accept [:status]
      require_atomic? false
    end

    update :record_sent do
      accept [:last_sent_at]
      require_atomic? false

      change fn changeset, _context ->
        now = Ash.Changeset.get_attribute(changeset, :last_sent_at) || DateTime.utc_now()

        Ash.Changeset.force_change_attributes(changeset, %{
          last_sent_at: now,
          sent_count: (changeset.data.sent_count || 0) + 1
        })
      end
    end

    destroy :remove do
      primary? true
    end
  end

  policies do
    bypass AshOban.Checks.AshObanInteraction do
      authorize_if always()
    end

    bypass actor_attribute_equals(:role, :system) do
      authorize_if always()
    end

    policy action([:subscribe, :mine, :read, :set_status, :remove]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action([:mine, :read, :set_status, :remove]) do
      authorize_if expr(owner_id == ^actor(:human_account_id))
    end
  end

  @doc "Normalizes and validates a destination string for `:sms`, `:telegram`, or `:webhook`."
  @spec normalize_and_validate(:sms | :telegram | :webhook, String.t()) ::
          {:ok, String.t()} | {:error, String.t()}
  def normalize_and_validate(:sms, raw) when is_binary(raw) do
    trimmed = String.trim(raw)
    stripped = String.replace(trimmed, ~r/[\s\-\(\)\.]/, "")

    normalized =
      cond do
        String.starts_with?(stripped, "+") -> stripped
        Regex.match?(~r/^\d{10}$/, stripped) -> "+1" <> stripped
        Regex.match?(~r/^1\d{10}$/, stripped) -> "+" <> stripped
        true -> stripped
      end

    if Regex.match?(~r/^\+[1-9]\d{7,14}$/, normalized) do
      {:ok, normalized}
    else
      {:error, "Enter a valid mobile number in E.164 format (for example +14155550199)."}
    end
  end

  def normalize_and_validate(:telegram, raw) when is_binary(raw) do
    trimmed = String.trim(raw)

    cond do
      Regex.match?(~r/^-?\d{5,20}$/, trimmed) ->
        {:ok, trimmed}

      Regex.match?(~r/^@[A-Za-z0-9_]{4,32}$/, trimmed) ->
        {:ok, trimmed}

      Regex.match?(~r/^[A-Za-z0-9_]{4,32}$/, trimmed) ->
        {:ok, "@" <> trimmed}

      true ->
        {:error, "Enter a Telegram chat ID (digits) or @username."}
    end
  end

  def normalize_and_validate(:webhook, raw) when is_binary(raw) do
    trimmed = String.trim(raw)

    if String.starts_with?(trimmed, "https://") and RegentHttp.Public.valid_url?(trimmed) do
      {:ok, trimmed}
    else
      {:error, "Webhook URL must be a public https:// endpoint."}
    end
  end

  def normalize_and_validate(_, _),
    do: {:error, "Enter a valid destination for the selected push channel."}

  @doc "Computes the stable SHA-256 lookup hash for `{channel, normalized_destination}`."
  @spec hash_destination(:sms | :telegram | :webhook, String.t()) :: String.t()
  def hash_destination(channel, clean) do
    :crypto.hash(:sha256, "#{channel}:#{String.downcase(clean)}")
    |> Base.encode16(case: :lower)
  end

  @doc "Builds a display-safe masked destination label."
  @spec mask_destination(:sms | :telegram | :webhook, String.t()) :: String.t()
  def mask_destination(:sms, clean) do
    last4 = String.slice(clean, -4, 4)
    prefix = String.slice(clean, 0, min(2, String.length(clean)))
    "#{prefix} ••• ••• #{last4}"
  end

  def mask_destination(:telegram, "@" <> handle) do
    "@" <> String.slice(handle, 0, 2) <> "•••" <> String.slice(handle, -2, 2)
  end

  def mask_destination(:telegram, chat_id) do
    "chat •••" <> String.slice(chat_id, -4, 4)
  end

  def mask_destination(:webhook, url) do
    case URI.parse(url) do
      %URI{host: host} when is_binary(host) and host != "" -> "https://#{host}/…"
      _ -> "https://webhook/…"
    end
  end

  @doc "Normalizes topic tags to uppercase deduped list."
  @spec normalize_topics(term()) :: [String.t()]
  def normalize_topics(topics) when is_list(topics) do
    topics
    |> Enum.map(fn t -> t |> to_string() |> String.trim() |> String.upcase() end)
    |> Enum.reject(&(&1 in ["", "ALL"]))
    |> Enum.uniq()
    |> Enum.take(12)
  end

  def normalize_topics(str) when is_binary(str) do
    str |> String.split([",", " "], trim: true) |> normalize_topics()
  end

  def normalize_topics(_), do: []

  defp maybe_put_verify_code(attrs, :webhook, _status) do
    Map.merge(attrs, %{status: :active, verify_code: nil, verified_at: DateTime.utc_now()})
  end

  defp maybe_put_verify_code(attrs, _channel, :pending) do
    Map.put(attrs, :verify_code, generate_code())
  end

  defp maybe_put_verify_code(attrs, _channel, _status), do: attrs

  defp generate_code do
    (:rand.uniform(900_000) + 99_999) |> Integer.to_string()
  end

  defp generate_token do
    :crypto.strong_rand_bytes(24) |> Base.url_encode64(padding: false)
  end
end
