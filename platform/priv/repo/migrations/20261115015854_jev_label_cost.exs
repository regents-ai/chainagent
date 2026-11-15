defmodule Chainagent.Repo.Migrations.JevLabelCost do
  @moduledoc """
  What each of Jev's answers cost.

  Each source gains `label_cost`, in US dollars, and its label check now asks
  for it with every label. A label given before this has no cost, so each is
  cleared (with when it was asked) and the item waits to be asked again.

  Down removes the column and puts the earlier label check back; a label
  cleared on the way up stays cleared.

  Each direction gives up after waiting five seconds for the table's lock rather
  than queueing every read behind it.

  Generated with `mix ash.codegen jev_label_cost`; the cleared labels and the
  lock wait written by hand.
  """

  use Ecto.Migration

  def up do
    execute("SET LOCAL lock_timeout = '5s'")

    alter table(:research_sources) do
      add(:label_cost, :decimal)
    end

    execute("""
    UPDATE #{prefix()}.research_sources
    SET label = NULL, label_reason = NULL, label_version = NULL, label_basis = NULL,
        label_model = NULL, labelled_at = NULL, label_asked_at = NULL
    WHERE label IS NOT NULL
    """)

    drop_if_exists(constraint(:research_sources, :research_sources_label))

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
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")

    drop_if_exists(constraint(:research_sources, :research_sources_label))

    create constraint(:research_sources, :research_sources_label,
             check: """
               (label IS NULL AND label_reason IS NULL AND label_version IS NULL
                 AND label_basis IS NULL AND label_model IS NULL AND labelled_at IS NULL)
             OR (label IS NOT NULL AND label_reason IS NOT NULL AND label_version IS NOT NULL
                 AND label_basis IS NOT NULL AND label_model IS NOT NULL
                 AND labelled_at IS NOT NULL AND label_asked_at IS NOT NULL)

             """
           )

    alter table(:research_sources) do
      remove(:label_cost)
    end
  end
end
