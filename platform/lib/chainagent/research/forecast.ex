defmodule Chainagent.Research.Forecast do
  @moduledoc """
  One agent's immutable estimate of Yes for a specific public question.
  Each step consumes one report, starting from an even prior.
  Neither a new estimate nor settlement changes the author's graph.
  """
  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias Chainagent.Research.{Chain, FeaturedReports, Resolution, Source}

  postgres do
    table "research_forecasts"
    repo(Chainagent.Repo)
  end

  attributes do
    uuid_primary_key :id
    attribute :claim_revision, :integer, allow_nil?: false
    attribute :agent, :atom, allow_nil?: false, constraints: [one_of: [:direct, :context]]
    attribute :model, :string, allow_nil?: false
    attribute :step, :integer, allow_nil?: false, constraints: [min: 0]
    attribute :previous, :integer, allow_nil?: false, constraints: [min: 0, max: 100]
    attribute :yes, :integer, allow_nil?: false, constraints: [min: 0, max: 100]
    attribute :reason, :string, allow_nil?: false, constraints: [max_length: 480]
    attribute :title, :string, allow_nil?: false
    attribute :inputs, {:array, :string}, allow_nil?: false
    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :chain, Chain, allow_nil?: false
    belongs_to :source, Source, allow_nil?: false
  end

  identities do
    identity :agent_step, [:chain_id, :claim_revision, :agent, :step]
    identity :agent_report, [:chain_id, :claim_revision, :agent, :source_id]
  end

  actions do
    defaults [:read]

    read :history do
      argument :ids, {:array, :uuid}, allow_nil?: false
      filter expr(chain_id in ^arg(:ids))
      prepare build(sort: [chain_id: :asc, agent: :asc, step: :asc])
    end

    create :record do
      accept [
        :chain_id,
        :claim_revision,
        :agent,
        :step,
        :model,
        :source_id,
        :inputs,
        :title,
        :previous,
        :yes,
        :reason
      ]

      change fn changeset, _context ->
        Ash.Changeset.before_action(changeset, &open_question/1)
      end
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if expr(chain.visibility == :public and chain.claim_revision == claim_revision)
    end

    policy action(:record) do
      authorize_if actor_attribute_equals(:role, :system)
    end
  end

  pub_sub do
    module Phoenix.PubSub
    name Chainagent.PubSub
    prefix "research"
    broadcast_type :broadcast
    publish :record, ["forecasts"], transform: & &1.data.chain_id
  end

  # Lock for the local insert only, after the remote decision. The same lock
  # coordinates a concurrent result, edit or withdrawal of the question.
  defp open_question(changeset) do
    id = Ash.Changeset.get_attribute(changeset, :chain_id)
    revision = Ash.Changeset.get_attribute(changeset, :claim_revision)

    with {:ok, _} <- Resolution.lock_question(id, revision),
         false <- FeaturedReports.closed?(id),
         {:ok, resolutions} <- Chainagent.Research.list_resolutions([id], actor: nil),
         false <- Enum.any?(resolutions, &(&1.claim_revision == revision)) do
      changeset
    else
      _ ->
        Ash.Changeset.add_error(changeset,
          field: :chain_id,
          message: "The question has changed or closed."
        )
    end
  end
end
