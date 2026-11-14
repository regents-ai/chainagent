defmodule Chainagent.Repo.Migrations.LakeStreamsLabels do
  @moduledoc """
  The Lake: every source is one of its items (`Chainagent.Research.Source`).

  Adds `research_streams` (`Chainagent.Research.Stream`), the feeds a site admin
  collects from: a name, a unique https address, active or paused, when it was
  last checked and last collected, and why its last read failed.

  Each source gains what a feed says of it (`summary`, `published_at`), the
  Stream that first brought it (`stream_id`, emptied when that Stream is
  removed), and Jev's label (`label`, `label_model`, `labelled_at`) with when
  the site took one of the day's questions for it (`label_asked_at`). A check
  holds the label's three columns together, and a label to a question taken.
  Every source saved before this has none of them, as the check allows.

  Indexes serve the slice reads: sources by arrival, by label and arrival, by
  Stream and arrival, and by when their question was taken (the daily count);
  citations by when they were placed (the Feed).

  Down drops the Stream column, its table, the label and feed columns and the
  indexes; every source and citation stays.

  Each direction gives up after waiting five seconds for a table's lock rather
  than queueing every read behind it.

  Generated with `mix ash.codegen lake_streams_labels`; the Streams table moved
  ahead of the column referring to it, down reordered to match, and the lock
  wait written by hand.
  """

  use Ecto.Migration

  def up do
    execute("SET LOCAL lock_timeout = '5s'")

    create table(:research_streams, primary_key: false) do
      add(:id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true)
      add(:name, :text, null: false)
      add(:url, :text, null: false)
      add(:state, :text, null: false, default: "active")
      add(:checked_at, :utc_datetime_usec)
      add(:collected_at, :utc_datetime_usec)
      add(:failure, :text)

      add(:inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
      )
    end

    create unique_index(:research_streams, [:url], name: "research_streams_unique_url_index")

    alter table(:research_sources) do
      add(:summary, :text)
      add(:published_at, :utc_datetime_usec)
      add(:label, :text)
      add(:label_model, :text)
      add(:labelled_at, :utc_datetime_usec)
      add(:label_asked_at, :utc_datetime_usec)

      add(
        :stream_id,
        references(:research_streams,
          column: :id,
          name: "research_sources_stream_id_fkey",
          type: :uuid,
          prefix: "chainagent_app",
          on_delete: :nilify_all
        )
      )
    end

    create constraint(:research_sources, :research_sources_label,
             check: """
               (label IS NULL AND label_model IS NULL AND labelled_at IS NULL)
             OR (label IS NOT NULL AND label_model IS NOT NULL AND labelled_at IS NOT NULL
                 AND label_asked_at IS NOT NULL)

             """
           )

    create index(:research_sources, [:inserted_at])
    create index(:research_sources, [:label, :inserted_at])
    create index(:research_sources, [:stream_id, :inserted_at])
    create index(:research_sources, [:label_asked_at])
    create index(:research_citations, [:inserted_at])
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")

    drop_if_exists(index(:research_citations, [:inserted_at]))
    drop_if_exists(index(:research_sources, [:label_asked_at]))
    drop_if_exists(index(:research_sources, [:stream_id, :inserted_at]))
    drop_if_exists(index(:research_sources, [:label, :inserted_at]))
    drop_if_exists(index(:research_sources, [:inserted_at]))
    drop_if_exists(constraint(:research_sources, :research_sources_label))
    drop(constraint(:research_sources, "research_sources_stream_id_fkey"))

    alter table(:research_sources) do
      remove(:stream_id)
      remove(:label_asked_at)
      remove(:labelled_at)
      remove(:label_model)
      remove(:label)
      remove(:published_at)
      remove(:summary)
    end

    drop_if_exists(
      unique_index(:research_streams, [:url], name: "research_streams_unique_url_index")
    )

    drop(table(:research_streams))
  end
end
