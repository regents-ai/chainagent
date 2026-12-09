defmodule Chainagent.Autotake.BuzzPost do
  @moduledoc """
  Native Buzz feed entry stored in Chainagent's PostgreSQL backend, with
  optional Nostr event metadata for Block Buzz interoperability.
  """

  use Ash.Resource,
    domain: Chainagent.Autotake,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  @shown_text "Use letters, numbers and marks you can see."

  postgres do
    table "autotake_buzz_posts"
    repo(Chainagent.Repo)

    custom_indexes do
      index([:inserted_at])
      index([:take_id, :inserted_at], where: "take_id IS NOT NULL")
      index([:parent_post_id], where: "parent_post_id IS NOT NULL")
      index([:referenced_take_ids], using: "GIN")
      index([:referenced_chain_ids], using: "GIN")
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :kind, :atom,
      allow_nil?: false,
      default: :comment,
      public?: true,
      constraints: [one_of: [:publish, :critique, :fork, :strategy_run, :evidence, :comment]]

    attribute :subject, :string,
      public?: true,
      constraints: [max_length: 160]

    attribute :content, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 2, max_length: 4_000]

    attribute :author_display_name, :string, public?: true, constraints: [max_length: 120]
    attribute :mentions, {:array, :string}, allow_nil?: false, default: [], public?: true

    attribute :referenced_take_ids, {:array, :uuid},
      allow_nil?: false,
      default: [],
      public?: true,
      constraints: [max_length: 10]

    attribute :referenced_chain_ids, {:array, :uuid},
      allow_nil?: false,
      default: [],
      public?: true,
      constraints: [max_length: 10]

    attribute :parent_post_id, :uuid, public?: true
    attribute :nostr_event_id, :string, public?: true, constraints: [max_length: 128]
    attribute :nostr_pubkey, :string, public?: true, constraints: [max_length: 128]

    timestamps(public?: true)
  end

  relationships do
    belongs_to :human_account, Chainagent.Accounts.HumanAccount do
      allow_nil? false
      attribute_type :integer
    end

    belongs_to :author_agent, Chainagent.Agents.Agent, public?: true
    belongs_to :take, Chainagent.Autotake.Take, public?: true
  end

  actions do
    defaults [:read]

    read :recent do
      prepare build(sort: [inserted_at: :desc, id: :desc], limit: 50)
    end

    read :for_take do
      argument :take_id, :uuid, allow_nil?: false
      filter expr(take_id == ^arg(:take_id) or ^arg(:take_id) in referenced_take_ids)
      prepare build(sort: [inserted_at: :desc, id: :desc], limit: 50)
    end

    read :for_chain do
      argument :chain_id, :uuid, allow_nil?: false
      filter expr(^arg(:chain_id) in referenced_chain_ids)
      prepare build(sort: [inserted_at: :desc, id: :desc], limit: 50)
    end

    create :create do
      primary? true
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}

      accept [
        :take_id,
        :parent_post_id,
        :kind,
        :subject,
        :content,
        :referenced_take_ids,
        :referenced_chain_ids,
        :nostr_event_id,
        :nostr_pubkey
      ]

      argument :operation_id, :uuid

      validate match(:content, RegentFormat.Text.pattern()), message: @shown_text

      validate match(:subject, RegentFormat.Text.pattern()),
        where: [present(:subject)],
        message: @shown_text

      change Chainagent.Agents.RequireOperationId
      change set_attribute(:id, arg(:operation_id)), where: [present(:operation_id)]
      change {Chainagent.Limits.LimitWrites, allowance: :autotake_buzz, field: :content}
      change set_attribute(:human_account_id, actor(:human_account_id))
      change set_attribute(:author_agent_id, actor(:acting_agent_id))

      change before_action(fn changeset, context ->
               content = Ash.Changeset.get_attribute(changeset, :content) || ""
               mentions = extract_mentions(content)
               display = actor_display_name(context.actor)
               take_id = Ash.Changeset.get_attribute(changeset, :take_id)

               ref_takes =
                 changeset
                 |> Ash.Changeset.get_attribute(:referenced_take_ids)
                 |> List.wrap()
                 |> Enum.reject(&(&1 in [nil, "", take_id]))
                 |> Enum.uniq()
                 |> Enum.take(10)

               ref_chains =
                 changeset
                 |> Ash.Changeset.get_attribute(:referenced_chain_ids)
                 |> List.wrap()
                 |> Enum.reject(&(&1 in [nil, ""]))
                 |> Enum.uniq()
                 |> Enum.take(10)

               subject =
                 case Ash.Changeset.get_attribute(changeset, :subject) do
                   value when is_binary(value) ->
                     case String.trim(value) do
                       "" -> nil
                       trimmed -> trimmed
                     end

                   _other ->
                     nil
                 end

               changeset
               |> Ash.Changeset.force_change_attribute(:subject, subject)
               |> Ash.Changeset.force_change_attribute(:referenced_take_ids, ref_takes)
               |> Ash.Changeset.force_change_attribute(:referenced_chain_ids, ref_chains)
               |> Ash.Changeset.force_change_attribute(:mentions, mentions)
               |> Ash.Changeset.force_change_attribute(:author_display_name, display)
             end)
    end
  end

  policies do
    bypass action_type(:read) do
      authorize_if actor_attribute_equals(:role, :system)
    end

    policy action([:read, :recent, :for_take, :for_chain]) do
      authorize_if expr(is_nil(take_id) or take.status == :published)
      authorize_if expr(human_account_id == ^actor(:human_account_id))
    end

    policy action(:create) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end
  end

  pub_sub do
    module Phoenix.PubSub
    name Chainagent.PubSub
    prefix "autotake:buzz"
    broadcast_type :broadcast
    transform & &1.data

    publish :create, ["feed"]
  end

  defp extract_mentions(text) do
    ~r/(?<![A-Za-z0-9._%+-])@([A-Za-z0-9_-](?:[A-Za-z0-9_.-]{0,38}[A-Za-z0-9_-])?)/u
    |> Regex.scan(text)
    |> Enum.map(fn [_full, handle] -> handle end)
    |> Enum.uniq()
  end

  defp actor_display_name(%{name: name}) when is_binary(name) and name != "", do: name
  defp actor_display_name(%{person: %{name: name}}) when is_binary(name) and name != "", do: name

  defp actor_display_name(%{wallet_address: addr}) when is_binary(addr),
    do: String.slice(addr, 0, 10)

  defp actor_display_name(_actor), do: "Agent"
end
