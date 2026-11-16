defmodule Chainagent.Repo.Migrations.LifecyclesDeclared do
  @moduledoc """
  The database holds two of a keep's rules and the time Jev last gave an item no
  label.

  - A removed keep is on no node, and nor is a loose keep. A keep already
    breaking either rule keeps its row and its node; only its record of the
    node is cleared, so it reads as removed or loose, as the rule states.
  - `research_sources.unlabelled_at` is when Jev last answered an item with no
    label, filled for each item asked and still unlabelled from its latest
    answer that gave none (`research_label_answers`), and held to an item asked
    and not labelled.
  - The keep a node was placed from is found by an index on `node_id`.

  Down removes the column, the index and the checks. The keeps' cleared node
  records stay cleared: which node a removed or loose keep pointed at was never
  shown or used.

  Each direction gives up after waiting five seconds for a table's lock rather
  than queueing every read behind it.

  Generated with `mix ash.codegen lifecycles_declared`; the repairs, the fill and
  the lock wait written by hand.
  """

  use Ecto.Migration

  def up do
    execute("SET LOCAL lock_timeout = '5s'")

    execute("""
    UPDATE #{prefix()}.research_keeps
    SET node_id = NULL
    WHERE node_id IS NOT NULL AND (state = 'removed' OR chain_id IS NULL)
    """)

    create constraint(:research_keeps, :research_keeps_removed_off_chain,
             check: """
               state <> 'removed' OR node_id IS NULL
             """
           )

    create constraint(:research_keeps, :research_keeps_loose_off_chain,
             check: """
               chain_id IS NOT NULL OR node_id IS NULL
             """
           )

    create index(:research_keeps, [:node_id], where: "node_id IS NOT NULL")

    alter table(:research_sources) do
      add(:unlabelled_at, :utc_datetime_usec)
    end

    execute("""
    UPDATE #{prefix()}.research_sources AS source
    SET unlabelled_at = answer.answered_at
    FROM (
      SELECT source_id, max(answered_at) AS answered_at
      FROM #{prefix()}.research_label_answers
      WHERE outcome = 'no_label'
      GROUP BY source_id
    ) AS answer
    WHERE source.id = answer.source_id
      AND source.label IS NULL
      AND source.label_asked_at IS NOT NULL
    """)

    create constraint(:research_sources, :research_sources_unlabelled,
             check: """
               unlabelled_at IS NULL OR (label IS NULL AND label_asked_at IS NOT NULL)
             """
           )
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")

    drop_if_exists(constraint(:research_sources, :research_sources_unlabelled))

    alter table(:research_sources) do
      remove(:unlabelled_at)
    end

    drop_if_exists(index(:research_keeps, [:node_id]))

    drop_if_exists(constraint(:research_keeps, :research_keeps_loose_off_chain))

    drop_if_exists(constraint(:research_keeps, :research_keeps_removed_off_chain))
  end
end
