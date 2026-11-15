defmodule Chainagent.Research.LakeChange do
  @moduledoc """
  The change stream a paired agent sweeps: one entry for each thing that
  happened that its agent may act on, in the order the changes committed.

  - `:arrived`: an item came into the Lake, brought by a Stream, a person or an
    agent (`Chainagent.Research.Source` `:collect`, `:mark_brought`), or cited
    by a public chain when nothing had brought it (`Enter`). An item that leaves
    the Lake and comes back, or is brought after a public chain cited it,
    arrives again: read it by its id;
  - `:labelled`: Jev labelled an item (`:label`);
  - `:steered`: a person approved, moved, removed or restored one of their keeps,
    or put one back where it was (`Chainagent.Research.Keep`).

  Each entry is written in the transaction of the change it records (`Note`),
  which first takes the stream's lock and holds it until it commits, so
  `position` is handed out in commit order: an agent that has read up to an
  entry never later finds one before it. Each entry's place in the stream is its
  cursor, so an agent resumes exactly where it left off.

  An item entry is read only while its item is in the Lake (`Source` `in_lake`),
  and a keep entry only by the keep's owner and the agents they paired. Each
  names its item or keep; the reader reads them as they stand now.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "research_lake_changes"
    repo(Chainagent.Repo)

    references do
      reference(:source, index?: true)
      # A keep's entries go with it.
      reference(:keep, on_delete: :delete, index?: true)
    end

    check_constraints do
      check_constraint(:keep_id, "research_lake_changes_keep",
        check: "(kind = 'steered') = (keep_id IS NOT NULL)"
      )
    end
  end

  attributes do
    integer_primary_key :position

    attribute :kind, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:arrived, :labelled, :steered]]

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :source, Chainagent.Research.Source, allow_nil?: false, public?: true
    belongs_to :keep, Chainagent.Research.Keep, public?: true
  end

  actions do
    # The entries after a cursor, oldest first.
    read :sweep do
      prepare build(sort: [position: :asc], load: [:source, :keep])
      pagination keyset?: true, required?: true, default_limit: 50, max_page_size: 50
    end

    # One entry, written by `Note` in the transaction of what it records.
    create :note do
      accept [:kind, :source_id, :keep_id]
    end

    # The stream as every agent surface answers it (`Chainagent.Research.AgentRead`).
    action :changes, :map do
      argument :limit, :integer,
        constraints: [min: 1, max: 50],
        description: "Entries a page, 1 to 50; 50 when left out."

      argument :after, :string,
        constraints: [max_length: 2048],
        description:
          "The previous page's pagination.next_cursor, to resume where you left off; none for the start of the stream."

      run {Chainagent.Research.AgentRead, read: :changes}
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if expr(kind in [:arrived, :labelled] and source.in_lake)
      authorize_if expr(kind == :steered and keep.owner_id == ^actor(:human_account_id))
    end

    policy action(:note) do
      authorize_if actor_attribute_equals(:role, :system)
    end

    policy action(:changes) do
      authorize_if actor_attribute_equals(:role, :agent)
    end
  end

  @lock_key 7_210_461_337

  @doc """
  Takes the stream's lock until the transaction it is called in commits, so the
  entry written next is the last to commit.
  """
  def lock do
    Chainagent.Repo.query!("SELECT pg_advisory_xact_lock($1)", [@lock_key])
    :ok
  end
end
