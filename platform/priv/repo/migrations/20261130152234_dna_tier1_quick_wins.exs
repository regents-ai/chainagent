defmodule Chainagent.Repo.Migrations.DnaTier1QuickWins do
  @moduledoc """
  Phase 1 Tier 1 quick wins from `pi-durable-news-agent`:

  - `research_stream_leads`: candidate unwatched domains discovered from Lake
    activity, one row per canonical site, with atomic sighting counts and admin
    resolution state (`open`, `saved`, `skipped`).
  - `research_streams`: stream kind (`feed`, `github_releases`, `web_page`),
    conditional GET validators (`etag`, `last_modified`), `content_hash` for
    unchanged-feed skipping, `last_status`, and `consecutive_failures`.
  - `research_sources`: publish-date provenance (`date_source`), GitHub semver
    release head fields (`release_key`, `release_version` + partial index), and
    3-axis Hype / Fact / Signal scores (`hype_score`, `fact_score`,
    `signal_score`, `suspect_combo` + check constraint preserving legacy v1 rows).

  Each direction sets a 5-second lock timeout so migrations never queue reads.
  Generated with `mix ash.codegen dna_tier1_quick_wins`; lock timeout added by hand.
  """

  use Ecto.Migration

  def up do
    execute("SET LOCAL lock_timeout = '5s'")
    create table(:research_stream_leads, primary_key: false) do
      add(:id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true)
      add(:site, :text, null: false)
      add(:sample_url, :text, null: false)
      add(:sample_title, :text, null: false)
      add(:status, :text, null: false, default: "open")
      add(:sightings, :bigint, null: false, default: 1)
      add(:note, :text)
      add(:resolved_at, :utc_datetime_usec)

      add(:inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
      )

      add(:updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
      )

      add(
        :stream_id,
        references(:research_streams,
          column: :id,
          name: "research_stream_leads_stream_id_fkey",
          type: :uuid,
          prefix: "chainagent_app",
          on_delete: :nilify_all
        )
      )
    end

    create unique_index(:research_stream_leads, [:site],
             name: "research_stream_leads_unique_site_index"
           )

    alter table(:research_stream_leads) do
      add(
        :source_id,
        references(:research_sources,
          column: :id,
          name: "research_stream_leads_source_id_fkey",
          type: :uuid,
          prefix: "chainagent_app",
          on_delete: :nilify_all
        )
      )
    end

    create index(:research_stream_leads, [:status, :sightings, :updated_at])

    alter table(:research_streams) do
      add(:kind, :text, null: false, default: "feed")
      add(:etag, :text)
      add(:last_modified, :text)
      add(:content_hash, :text)
      add(:last_status, :text)
      add(:consecutive_failures, :bigint, null: false, default: 0)
    end

    alter table(:research_sources) do
      add(:date_source, :text)
      add(:release_key, :text)
      add(:release_version, :text)
      add(:hype_score, :bigint)
      add(:fact_score, :bigint)
      add(:signal_score, :bigint)
      add(:suspect_combo, :boolean, null: false, default: false)
    end

    create constraint(:research_sources, :research_sources_hfs_scores,
             check: """
               (hype_score IS NULL AND fact_score IS NULL AND signal_score IS NULL AND suspect_combo = false)
             OR (label IS NOT NULL AND hype_score BETWEEN 0 AND 100
                 AND fact_score BETWEEN 0 AND 100 AND signal_score BETWEEN 0 AND 100)

             """
           )

    create index(:research_sources, [:release_key, :inserted_at],
             where: "release_key IS NOT NULL"
           )
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")
    drop_if_exists(index(:research_sources, [:release_key, :inserted_at]))

    drop_if_exists(constraint(:research_sources, :research_sources_hfs_scores))

    alter table(:research_sources) do
      remove(:suspect_combo)
      remove(:signal_score)
      remove(:fact_score)
      remove(:hype_score)
      remove(:release_version)
      remove(:release_key)
      remove(:date_source)
    end

    alter table(:research_streams) do
      remove(:consecutive_failures)
      remove(:last_status)
      remove(:content_hash)
      remove(:last_modified)
      remove(:etag)
      remove(:kind)
    end

    drop_if_exists(index(:research_stream_leads, [:status, :sightings, :updated_at]))

    drop(constraint(:research_stream_leads, "research_stream_leads_source_id_fkey"))

    drop(constraint(:research_stream_leads, "research_stream_leads_stream_id_fkey"))

    alter table(:research_stream_leads) do
      remove(:source_id)
    end

    drop_if_exists(
      unique_index(:research_stream_leads, [:site],
        name: "research_stream_leads_unique_site_index"
      )
    )

    drop(table(:research_stream_leads))
  end
end
