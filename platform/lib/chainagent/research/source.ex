defmodule Chainagent.Research.Source do
  @moduledoc """
  One link to something published, shared by every node in every chain that cites
  it. The link is kept in its one spelling (`Chainagent.Research.SourceUrl`), and
  the database holds one row per spelling, so any spelling of a link already here
  finds that row (`:find_or_create`).

  The site has not retrieved any source: `fetch_state` says only that the link was
  supplied. Its title, publisher and date are what the first person to supply it
  said.

  Everyone reads every source; a signed-in person, or an agent they paired, adds
  one.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Chainagent.Research.SourceUrl

  @shown_text "Use letters, numbers and marks you can see."

  postgres do
    table "research_sources"
    repo(Chainagent.Repo)

    check_constraints do
      check_constraint(:fetch_state, "research_sources_fetch_state",
        check: "fetch_state = 'link_supplied'"
      )
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :url, :string, allow_nil?: false, public?: true, constraints: [max_length: 2048]
    attribute :title, :string, allow_nil?: false, public?: true, constraints: [max_length: 300]
    attribute :publisher, :string, public?: true, constraints: [max_length: 200]
    attribute :published_on, :date, public?: true

    attribute :fetch_state, :atom,
      allow_nil?: false,
      default: :link_supplied,
      public?: true,
      constraints: [one_of: [:link_supplied]]

    create_timestamp :inserted_at, public?: true
  end

  identities do
    identity :unique_url, [:url]
  end

  actions do
    defaults [:read]

    # The sources with these ids, in no set order.
    read :listed do
      argument :ids, {:array, :uuid}, allow_nil?: false
      filter expr(id in ^arg(:ids))
    end

    # The source already here under the same link answers, as it is: the
    # database hands back its row instead of writing a second.
    create :find_or_create do
      accept [:url, :title, :publisher, :published_on]

      upsert? true
      upsert_identity :unique_url
      upsert_fields []
      upsert_condition expr(false)
      return_skipped_upsert? true

      validate match(:title, RegentFormat.Name.pattern()), message: @shown_text
      validate match(:publisher, RegentFormat.Name.pattern()), message: @shown_text

      change fn changeset, _context ->
        url = Ash.Changeset.get_attribute(changeset, :url)

        case is_binary(url) && SourceUrl.normalize(url) do
          {:ok, url} ->
            Ash.Changeset.force_change_attribute(changeset, :url, url)

          :error ->
            Ash.Changeset.add_error(changeset,
              field: :url,
              message: "Use a full http or https link."
            )

          false ->
            changeset
        end
      end

      change {RegentAgents.RequirePairing, repo: Chainagent.Repo}
    end

    # The source already here under a link and the public chains citing it, as
    # every agent surface answers it (`Chainagent.Research.AgentRead`).
    action :find_by_link, :map do
      argument :url, :string,
        allow_nil?: false,
        constraints: [max_length: 2048],
        description: "The full http or https link, in any spelling."

      argument :limit, :integer,
        constraints: [min: 1, max: 50],
        description: "Chains a page, 1 to 50; 50 when left out."

      argument :after, :string,
        constraints: [max_length: 2048],
        description: "The previous page's pagination.next_cursor, for more."

      run {Chainagent.Research.AgentRead, read: :find_by_link}
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if always()
    end

    # Anyone looks a link up, except an app connected to a person's account
    # calling as itself: its token is for its identity tools alone.
    policy action(:find_by_link) do
      forbid_if actor_attribute_equals(:role, :connected_app)
      authorize_if always()
    end

    policy action_type(:create) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Chainagent.Repo}
    end
  end
end
