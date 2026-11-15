defmodule Chainagent.Repo.Migrations.KeepsAndLakeChanges do
  @moduledoc """
  Kept items, the agents' change stream and the Lake's one rule.

  Adds `research_keeps` (`Chainagent.Research.Keep`): an owner, a Lake item, the
  owner's chain it was kept for (none when loose, and removed with its chain),
  a private one-line reason, the agent that kept it, a review state (kept,
  approved or removed) and the node it was placed as (emptied when that node is
  removed). One keep a person, item and chain, a loose one counted as one chain.

  Adds `research_lake_changes` (`Chainagent.Research.LakeChange`), the change
  stream: an ordered position, the kind (arrived, labelled or steered), the item
  and, for a steered entry alone (as a check holds), the keep, removed with it.

  Each source gains `brought_at`, when a Stream, a person or an agent first
  brought it to the Lake; the sources a Stream brought before this are brought
  when they arrived. A source only ever cited has none. Each agent gains
  `synced_at`, its latest read of the change stream.

  Indexes serve a person's keeps by when they were kept (Yours), each keep's
  item and chain, and each entry's item and keep.

  Down drops both tables and the two columns; every source, chain and agent
  stays.

  Each direction gives up after waiting five seconds for a table's lock rather
  than queueing every read behind it.

  Generated with `mix ash.codegen keeps_and_lake_changes`; the backfill of
  `brought_at` and the lock wait written by hand.
  """

  use Ecto.Migration

  def up do
    execute("SET LOCAL lock_timeout = '5s'")

    alter table(:agents) do
      add(:synced_at, :utc_datetime_usec)
    end

    create table(:research_keeps, primary_key: false) do
      add(:id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true)
      add(:reason, :text, null: false)
      add(:state, :text, null: false, default: "kept")

      add(:inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
      )

      add(:updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
      )

      add(
        :owner_id,
        references(:platform_human_users,
          column: :id,
          name: "research_keeps_owner_id_fkey",
          type: :bigint,
          prefix: "regent_names"
        ),
        null: false
      )

      add(
        :source_id,
        references(:research_sources,
          column: :id,
          name: "research_keeps_source_id_fkey",
          type: :uuid,
          prefix: "chainagent_app"
        ),
        null: false
      )

      add(
        :chain_id,
        references(:research_chains,
          column: :id,
          name: "research_keeps_chain_id_fkey",
          type: :uuid,
          prefix: "chainagent_app",
          on_delete: :delete_all
        )
      )
    end

    create unique_index(:research_keeps, [:owner_id, :source_id, :chain_id],
             name: "research_keeps_unique_keep_index",
             nulls_distinct: false
           )

    alter table(:research_keeps) do
      add(
        :node_id,
        references(:research_nodes,
          column: :id,
          name: "research_keeps_node_id_fkey",
          type: :uuid,
          prefix: "chainagent_app",
          on_delete: :nilify_all
        )
      )

      add(
        :kept_by_agent_id,
        references(:agents,
          column: :id,
          name: "research_keeps_kept_by_agent_id_fkey",
          type: :uuid,
          prefix: "chainagent_app"
        )
      )
    end

    create index(:research_keeps, [:source_id])

    create index(:research_keeps, [:chain_id])

    create index(:research_keeps, [:owner_id, :inserted_at])

    create table(:research_lake_changes, primary_key: false) do
      add(:position, :bigserial, null: false, primary_key: true)
      add(:kind, :text, null: false)

      add(:inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
      )

      add(
        :source_id,
        references(:research_sources,
          column: :id,
          name: "research_lake_changes_source_id_fkey",
          type: :uuid,
          prefix: "chainagent_app"
        ),
        null: false
      )

      add(
        :keep_id,
        references(:research_keeps,
          column: :id,
          name: "research_lake_changes_keep_id_fkey",
          type: :uuid,
          prefix: "chainagent_app",
          on_delete: :delete_all
        )
      )
    end

    create index(:research_lake_changes, [:source_id])

    create index(:research_lake_changes, [:keep_id])

    create constraint(:research_lake_changes, :research_lake_changes_keep,
             check: """
               (kind = 'steered') = (keep_id IS NOT NULL)
             """
           )

    alter table(:research_sources) do
      add(:brought_at, :utc_datetime_usec)
    end

    execute(
      "UPDATE #{prefix()}.research_sources SET brought_at = inserted_at WHERE stream_id IS NOT NULL"
    )
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")

    alter table(:research_sources) do
      remove(:brought_at)
    end

    drop_if_exists(constraint(:research_lake_changes, :research_lake_changes_keep))

    drop_if_exists(index(:research_lake_changes, [:keep_id]))

    drop_if_exists(index(:research_lake_changes, [:source_id]))

    drop(constraint(:research_lake_changes, "research_lake_changes_keep_id_fkey"))

    drop(constraint(:research_lake_changes, "research_lake_changes_source_id_fkey"))

    drop(table(:research_lake_changes))

    drop_if_exists(index(:research_keeps, [:owner_id, :inserted_at]))

    drop_if_exists(index(:research_keeps, [:chain_id]))

    drop_if_exists(index(:research_keeps, [:source_id]))

    drop(constraint(:research_keeps, "research_keeps_kept_by_agent_id_fkey"))

    drop(constraint(:research_keeps, "research_keeps_node_id_fkey"))

    drop(constraint(:research_keeps, "research_keeps_chain_id_fkey"))

    drop(constraint(:research_keeps, "research_keeps_source_id_fkey"))

    drop(constraint(:research_keeps, "research_keeps_owner_id_fkey"))

    alter table(:research_keeps) do
      remove(:kept_by_agent_id)
      remove(:node_id)
    end

    drop_if_exists(
      unique_index(:research_keeps, [:owner_id, :source_id, :chain_id],
        name: "research_keeps_unique_keep_index"
      )
    )

    drop(table(:research_keeps))

    alter table(:agents) do
      remove(:synced_at)
    end
  end
end
