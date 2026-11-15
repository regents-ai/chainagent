defmodule Chainagent.Research.LabelAnswer do
  @moduledoc """
  One answer Jev was billed for about a Lake item (`Chainagent.Research.Source`
  `:label`): the item, when it answered, the model, the version of the question's
  wording, what OpenRouter charged in US dollars, and whether a label came of it
  (`:labelled`) or the answer used none of the choices (`:no_label`). A question
  that never reached Jev was not billed and leaves none.

  It is written in the label's own transaction (`Chainagent.Research.Source.AskJev`),
  so the item's label and the record of what it cost commit together. The admins'
  Streams page adds up a day's (`Chainagent.Research.Lake.jev_cost/2`); nobody
  else reads it, on any page or agent surface. The day's count against the daily
  number stays on the item (`Source` `label_asked_at`): it counts each question
  as it is taken, before Jev answers, so two jobs never both take the last one.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "research_label_answers"
    repo(Chainagent.Repo)

    custom_indexes do
      # The admins' day total.
      index([:answered_at])
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :model, :string, allow_nil?: false, constraints: [max_length: 200]
    attribute :version, :integer, allow_nil?: false, constraints: [min: 1]
    attribute :cost_usd, :decimal, allow_nil?: false, constraints: [min: 0]

    attribute :outcome, :atom,
      allow_nil?: false,
      constraints: [one_of: [:labelled, :no_label]]

    create_timestamp :answered_at
  end

  relationships do
    belongs_to :source, Chainagent.Research.Source, allow_nil?: false
  end

  actions do
    defaults [:read]

    create :record do
      accept [:source_id, :model, :version, :cost_usd, :outcome]
    end

    # The answers given from `since` to `until`.
    read :answered do
      argument :since, :utc_datetime_usec, allow_nil?: false
      argument :until, :utc_datetime_usec, allow_nil?: false
      filter expr(answered_at >= ^arg(:since) and answered_at < ^arg(:until))
    end
  end

  policies do
    policy action(:record) do
      authorize_if actor_attribute_equals(:role, :system)
    end

    policy action_type(:read) do
      authorize_if RegentAgents.Checks.Admin
    end
  end
end
