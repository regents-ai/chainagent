defmodule Chainagent.Research.LibraryNode do
  @moduledoc """
  A reusable node archived into a person's personal Node Library
  (`research_library_nodes`). Archiving a node from a Cause & Effect Chain saves
  a copy here so it can be brought back onto the same chain or reused on another
  chain later.

  Library nodes are strictly private to their owner.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  @shown_text "Use letters, numbers and marks you can see."

  postgres do
    table "research_library_nodes"
    repo(Chainagent.Repo)

    check_constraints do
      check_constraint(:kind, "research_library_nodes_kind",
        check: "kind IN ('point', 'evidence')"
      )

      check_constraint(:importance, "research_library_nodes_importance",
        check: "importance BETWEEN 1 AND 5"
      )
    end

    custom_indexes do
      index([:owner_id, :inserted_at])
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :title, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 300]

    attribute :comment, :string,
      public?: true,
      constraints: [max_length: 5000]

    attribute :kind, :atom,
      allow_nil?: false,
      default: :point,
      public?: true,
      constraints: [one_of: [:point, :evidence]]

    attribute :importance, :integer,
      allow_nil?: false,
      default: 3,
      public?: true,
      constraints: [min: 1, max: 5]

    attribute :category, :string,
      allow_nil?: false,
      default: "archived",
      public?: true,
      constraints: [min_length: 1, max_length: 40]

    attribute :source_chain_title, :string,
      public?: true,
      constraints: [max_length: 200]

    attribute :event_on, :date, public?: true

    timestamps(public?: true)
  end

  relationships do
    belongs_to :owner, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
    end
  end

  actions do
    defaults [:read]

    read :mine do
      filter expr(owner_id == ^actor(:human_account_id))
      prepare build(sort: [inserted_at: :desc, id: :desc])
    end

    create :save do
      primary? true

      accept [
        :title,
        :comment,
        :kind,
        :importance,
        :category,
        :source_chain_title,
        :event_on
      ]

      validate match(:title, RegentFormat.Name.pattern()), message: @shown_text
      validate match(:comment, RegentFormat.Text.pattern()), message: @shown_text
      validate match(:source_chain_title, RegentFormat.Text.pattern()), message: @shown_text
      change set_attribute(:owner_id, actor(:human_account_id))
    end

    destroy :remove do
      primary? true
    end
  end

  policies do
    bypass actor_attribute_equals(:role, :system) do
      authorize_if always()
    end

    policy action([:read, :mine]) do
      authorize_if expr(owner_id == ^actor(:human_account_id))
    end

    policy action(:save) do
      authorize_if actor_attribute_equals(:role, :human)
    end

    policy action(:remove) do
      authorize_if expr(owner_id == ^actor(:human_account_id))
    end
  end
end
