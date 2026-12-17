defmodule Chainagent.Research.PrivateInput do
  @moduledoc """
  One person's reading of a public question. These inputs are never citations,
  chain revisions or Lake items. A stream points to an existing feed.
  """
  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Chainagent.Research

  postgres do
    table "research_private_inputs"
    repo(Chainagent.Repo)

    references do
      reference(:owner, on_delete: :delete)
      reference(:chain, on_delete: :delete)
      reference(:feed, on_delete: :nilify)
    end

    custom_indexes do
      index([:owner_id, :chain_id])
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :note, :string,
      allow_nil?: false,
      sensitive?: true,
      constraints: [min_length: 1, max_length: 800]

    attribute :kind, :atom, allow_nil?: false, constraints: [one_of: [:fact, :judgment, :stream]]
    attribute :side, :atom, allow_nil?: false, constraints: [one_of: [:yes, :no]]
    attribute :weight, :integer, allow_nil?: false, constraints: [min: 1, max: 5]
    timestamps()
  end

  relationships do
    belongs_to :owner, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
    end

    belongs_to :chain, Chainagent.Research.Chain, allow_nil?: false
    belongs_to :feed, Chainagent.Research.UserFeed
  end

  actions do
    defaults [:read]

    read :mine do
      argument :chain_id, :uuid, allow_nil?: false
      filter expr(owner_id == ^actor(:human_account_id) and chain_id == ^arg(:chain_id))
      prepare build(sort: [inserted_at: :asc, id: :asc])
    end

    create :add do
      accept [:chain_id, :feed_id, :kind, :note, :side, :weight]
      change set_attribute(:owner_id, actor(:human_account_id))

      validate fn changeset, %{actor: actor} ->
        chain_id = Ash.Changeset.get_attribute(changeset, :chain_id)
        feed_id = Ash.Changeset.get_attribute(changeset, :feed_id)
        kind = Ash.Changeset.get_attribute(changeset, :kind)

        case Research.get_chain(chain_id, actor: nil) do
          {:ok, %{visibility: :public}} -> check_feed(kind, feed_id, actor)
          _ -> {:error, field: :chain_id, message: "Choose a public question."}
        end
      end
    end

    update :edit do
      accept [:note, :side, :weight]
    end

    destroy :remove do
    end
  end

  policies do
    policy always() do
      authorize_if actor_attribute_equals(:role, :human)
    end

    policy action([:read, :mine, :edit, :remove]) do
      authorize_if expr(owner_id == ^actor(:human_account_id))
    end
  end

  defp check_feed(:stream, feed_id, actor) when is_binary(feed_id) do
    case Research.get_user_feed(feed_id, actor: actor) do
      {:ok, %Research.UserFeed{}} -> :ok
      _ -> {:error, field: :feed_id, message: "Choose one of your feeds."}
    end
  end

  defp check_feed(kind, nil, _actor) when kind in [:fact, :judgment], do: :ok
  defp check_feed(_, _, _), do: {:error, field: :feed_id, message: "Choose an input."}
end
