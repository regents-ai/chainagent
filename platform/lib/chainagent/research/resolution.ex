defmodule Chainagent.Research.Resolution do
  @moduledoc """
  The public result recorded by the question's owner. known_at is when the
  answer became public, which can precede the owner's entry by days.
  """
  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  require Ash.Query
  alias Chainagent.Research.{Chain, FeaturedReports, SourceUrl}

  postgres do
    table "research_resolutions"
    repo(Chainagent.Repo)
  end

  attributes do
    uuid_primary_key :id
    attribute :claim_revision, :integer, allow_nil?: false
    attribute :outcome, :atom, allow_nil?: false, constraints: [one_of: [:yes, :no, :void]]
    attribute :known_at, :utc_datetime_usec, allow_nil?: false
    attribute :url, :string, allow_nil?: false, constraints: [max_length: 2048]
    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :chain, Chain, allow_nil?: false
  end

  identities do
    identity :question, [:chain_id, :claim_revision]
  end

  actions do
    defaults [:read]

    read :results do
      argument :ids, {:array, :uuid}, allow_nil?: false
      filter expr(chain_id in ^arg(:ids))
    end

    create :resolve do
      accept [:chain_id, :claim_revision, :outcome, :url, :known_at]

      change fn changeset, %{actor: actor} ->
        Ash.Changeset.before_action(changeset, &settle(&1, actor))
      end
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if expr(chain.visibility == :public and chain.claim_revision == claim_revision)
    end

    policy action(:resolve) do
      authorize_if actor_attribute_equals(:role, :human)
    end
  end

  pub_sub do
    module Phoenix.PubSub
    name Chainagent.PubSub
    prefix "research"
    broadcast_type :broadcast
    publish :resolve, ["forecasts"], transform: & &1.data.chain_id
  end

  def lock_question(id, revision) do
    Chain
    |> Ash.Query.filter(id == ^id and claim_revision == ^revision and visibility == :public)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one(actor: nil)
    |> case do
      {:ok, %Chain{} = chain} -> {:ok, chain.owner_id}
      _ -> :error
    end
  end

  defp lock_resolvable_chain(id, revision) do
    Chain
    |> Ash.Query.filter(id == ^id and claim_revision == ^revision and visibility == :public)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one(actor: nil)
    |> case do
      {:ok, %Chain{} = chain} -> {:ok, chain}
      _ -> :error
    end
  end

  defp settle(changeset, actor) do
    with %{human_account_id: owner} <- actor,
         %{chain_id: id, claim_revision: revision, url: url, known_at: at} <- changeset.attributes,
         {:ok, "https://" <> _ = normalized} <- SourceUrl.normalize(url),
         false <- DateTime.after?(at, DateTime.utc_now()),
         {:ok, %Chain{owner_id: ^owner} = chain} <- lock_resolvable_chain(id, revision),
         true <- chain.mode == :prediction or id in FeaturedReports.ids() do
      Ash.Changeset.force_change_attribute(changeset, :url, normalized)
    else
      _ ->
        Ash.Changeset.add_error(changeset,
          field: :outcome,
          message: "Check the question, result time and public source."
        )
    end
  end
end
