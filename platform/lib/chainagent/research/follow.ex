defmodule Chainagent.Research.Follow do
  @moduledoc """
  One person following another person or a public chain (`research_follows`),
  powering the Feed's "Following" tab. Enforces one follow per `(follower,
  subject)` in the database and never allows self-follows or following a private
  chain.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Chainagent.Research.{ActivityAgent, Chain}
  alias Chainagent.Research.Changes.ReturnExisting

  @operation_input "A UUID you make for this change. Keep it when retrying: a retry answers the first change and changes nothing, and a UUID already used for another change is refused."

  postgres do
    table "research_follows"
    repo(Chainagent.Repo)

    references do
      reference(:follower, on_delete: :delete)
      reference(:subject_person, on_delete: :delete)
      reference(:subject_chain, on_delete: :delete)
    end

    check_constraints do
      check_constraint(:subject_kind, "research_follows_subject",
        check: """
        (subject_kind = 'person' AND subject_person_id IS NOT NULL AND subject_chain_id IS NULL AND subject_person_id <> follower_id)
        OR (subject_kind = 'chain' AND subject_chain_id IS NOT NULL AND subject_person_id IS NULL)
        """
      )
    end

    custom_indexes do
      index([:follower_id, :subject_person_id],
        unique: true,
        where: "subject_kind = 'person'",
        name: "research_follows_unique_person"
      )

      index([:follower_id, :subject_chain_id],
        unique: true,
        where: "subject_kind = 'chain'",
        name: "research_follows_unique_chain"
      )

      index([:follower_id, :inserted_at])
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :subject_kind, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:person, :chain]]

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :follower, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      allow_nil? false
      attribute_public? true
    end

    belongs_to :subject_person, Chainagent.Accounts.HumanAccount do
      attribute_type :integer
      public? true
      attribute_public? true
      attribute_writable? true
    end

    belongs_to :subject_chain, Chainagent.Research.Chain do
      public? true
      attribute_public? true
      attribute_writable? true
    end
  end

  actions do
    defaults [:read]

    read :mine do
      filter expr(follower_id == ^actor(:human_account_id))
      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    read :mine_all do
      filter expr(follower_id == ^actor(:human_account_id))
      prepare build(sort: [inserted_at: :desc, id: :desc])
    end

    create :follow_person do
      accept [:subject_person_id]
      require_attributes [:subject_person_id]

      change set_attribute(:follower_id, actor(:human_account_id))
      change set_attribute(:subject_kind, :person)
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}

      change fn changeset, _context ->
        follower_id = Ash.Changeset.get_attribute(changeset, :follower_id)
        target_id = Ash.Changeset.get_attribute(changeset, :subject_person_id)

        if follower_id && target_id && follower_id == target_id do
          Ash.Changeset.add_error(changeset,
            field: :subject_person_id,
            message: "You cannot follow yourself."
          )
        else
          changeset
        end
      end

      change {ReturnExisting, fields: [:follower_id, :subject_person_id]}
    end

    create :follow_chain do
      accept [:subject_chain_id]
      require_attributes [:subject_chain_id]

      change set_attribute(:follower_id, actor(:human_account_id))
      change set_attribute(:subject_kind, :chain)
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}

      change before_action(fn changeset, _context ->
               chain_id = Ash.Changeset.get_attribute(changeset, :subject_chain_id)

               case Ash.get(Chain, chain_id) do
                 {:ok, %Chain{visibility: :public}} ->
                   changeset

                 _other ->
                   Ash.Changeset.add_error(changeset,
                     field: :subject_chain_id,
                     message: "Only public chains can be followed."
                   )
               end
             end)

      change {ReturnExisting, fields: [:follower_id, :subject_chain_id]}
    end

    destroy :unfollow do
      primary? true
      require_atomic? false
      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
    end

    # Agent parity generic actions (`Chainagent.Research.ActivityAgent`).
    action :my_follows, :map do
      argument :limit, :integer,
        constraints: [min: 1, max: 50],
        description: "Follows a page, 1 to 50; 50 when left out."

      argument :after, :string,
        constraints: [max_length: 2048],
        description: "The previous page's pagination.next_cursor, for more."

      run {ActivityAgent, op: :my_follows}
    end

    action :agent_follow, :map do
      argument :kind, :atom,
        allow_nil?: false,
        constraints: [one_of: [:person, :chain]],
        description: "person or chain."

      argument :person_id, :integer,
        description: "The account id of the person to follow when kind is person."

      argument :chain_id, :uuid,
        description: "The public chain's id to follow when kind is chain."

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input

      run {ActivityAgent, op: :follow}
    end

    action :agent_unfollow, :map do
      argument :follow, :uuid,
        allow_nil?: false,
        description: "The follow's id, as follows_mine or follows_add gives it."

      argument :operation_id, :uuid, allow_nil?: false, description: @operation_input

      run {ActivityAgent, op: :unfollow}
    end
  end

  policies do
    bypass actor_attribute_equals(:role, :system) do
      authorize_if always()
    end

    policy action([:my_follows, :agent_follow, :agent_unfollow]) do
      authorize_if actor_attribute_equals(:role, :agent)
    end

    policy action_type([:read, :create, :destroy]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end

    policy action_type([:read, :destroy]) do
      authorize_if expr(follower_id == ^actor(:human_account_id))
    end
  end
end
