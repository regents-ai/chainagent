defmodule Chainagent.Repo.Migrations.JevLabelAnswers do
  @moduledoc """
  What every one of Jev's answers cost, in one place.

  Each answer Jev was billed for about a Lake item, labelled or not, becomes a
  row of `research_label_answers`, read by the admins alone. The cost each
  labelled item kept (`label_cost`) moves there, one row per labelled item, and
  the column is removed with its place in the label check.

  Down puts the column back, refills it from each labelled item's latest
  labelled answer, puts the earlier label check back and removes the table; the
  answers that gave no label go with it.

  Each direction gives up after waiting five seconds for a table's lock rather
  than queueing every read behind it.

  Generated with `mix ash.codegen jev_label_answers`; the moved costs, the
  refill, the order of the down steps and the lock wait written by hand.
  """

  use Ecto.Migration

  def up do
    execute("SET LOCAL lock_timeout = '5s'")

    create table(:research_label_answers, primary_key: false) do
      add(:id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true)
      add(:model, :text, null: false)
      add(:version, :bigint, null: false)
      add(:cost_usd, :decimal, null: false)
      add(:outcome, :text, null: false)

      add(:answered_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
      )

      add(
        :source_id,
        references(:research_sources,
          column: :id,
          name: "research_label_answers_source_id_fkey",
          type: :uuid,
          prefix: "chainagent_app"
        ), null: false)
    end

    create index(:research_label_answers, [:answered_at])

    execute("""
    INSERT INTO #{prefix()}.research_label_answers
      (source_id, model, version, cost_usd, outcome, answered_at)
    SELECT id, label_model, label_version, label_cost, 'labelled', labelled_at
    FROM #{prefix()}.research_sources
    WHERE label IS NOT NULL
    """)

    drop_if_exists(constraint(:research_sources, :research_sources_label))

    alter table(:research_sources) do
      remove(:label_cost)
    end

    create constraint(:research_sources, :research_sources_label,
             check: """
               (label IS NULL AND label_reason IS NULL AND label_version IS NULL
                 AND label_basis IS NULL AND label_model IS NULL AND labelled_at IS NULL)
             OR (label IS NOT NULL AND label_reason IS NOT NULL AND label_version IS NOT NULL
                 AND label_basis IS NOT NULL AND label_model IS NOT NULL
                 AND labelled_at IS NOT NULL AND label_asked_at IS NOT NULL)

             """
           )
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")

    drop_if_exists(constraint(:research_sources, :research_sources_label))

    alter table(:research_sources) do
      add(:label_cost, :decimal)
    end

    execute("""
    UPDATE #{prefix()}.research_sources AS source
    SET label_cost = answer.cost_usd
    FROM (
      SELECT DISTINCT ON (source_id) source_id, cost_usd
      FROM #{prefix()}.research_label_answers
      WHERE outcome = 'labelled'
      ORDER BY source_id, answered_at DESC
    ) AS answer
    WHERE source.id = answer.source_id AND source.label IS NOT NULL
    """)

    create constraint(:research_sources, :research_sources_label,
             check: """
               (label IS NULL AND label_reason IS NULL AND label_version IS NULL
                 AND label_basis IS NULL AND label_model IS NULL AND label_cost IS NULL
                 AND labelled_at IS NULL)
             OR (label IS NOT NULL AND label_reason IS NOT NULL AND label_version IS NOT NULL
                 AND label_basis IS NOT NULL AND label_model IS NOT NULL AND label_cost IS NOT NULL
                 AND labelled_at IS NOT NULL AND label_asked_at IS NOT NULL)

             """
           )

    drop_if_exists(index(:research_label_answers, [:answered_at]))

    drop(constraint(:research_label_answers, "research_label_answers_source_id_fkey"))

    drop(table(:research_label_answers))
  end
end
