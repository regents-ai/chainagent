defmodule Chainagent.Repo.Migrations.SourceReads do
  @moduledoc """
  The site reads each source's page once (`Chainagent.Research.Source`): what came
  of it (`fetch_state` `retrieved` or `unavailable`, beside `link_supplied`), when
  (`read_at`), why not (`unavailable_reason`) and the page's `excerpt`. The one
  check on `fetch_state` now also holds the other two to it: neither while the
  link is only supplied, `read_at` once read, and both once unavailable.

  Only `research_sources` changes. Every row saved before this stays
  `link_supplied`, as it already is; queueing each for its one read is the step
  in docs/feature-map.md ("Sources"), run once after this migration.

  Down puts every source back to `link_supplied`, the only state before this,
  and drops the three columns; a title or publisher a read took from the page
  stays as the source's own.

  Each direction gives up after waiting five seconds for the table's lock rather
  than queueing every read behind it.

  Generated with `mix ash.codegen source_reads`; the lock wait and down's reset
  written by hand.
  """

  use Ecto.Migration

  def up do
    execute("SET LOCAL lock_timeout = '5s'")

    alter table(:research_sources) do
      add(:unavailable_reason, :text)
      add(:read_at, :utc_datetime_usec)
      add(:excerpt, :text)
    end

    drop_if_exists(constraint(:research_sources, :research_sources_fetch_state))

    create constraint(:research_sources, :research_sources_fetch_state,
             check: """
               (fetch_state = 'link_supplied' AND read_at IS NULL AND unavailable_reason IS NULL)
             OR (fetch_state = 'retrieved' AND read_at IS NOT NULL AND unavailable_reason IS NULL)
             OR (fetch_state = 'unavailable' AND read_at IS NOT NULL AND unavailable_reason IS NOT NULL)

             """
           )
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")

    drop_if_exists(constraint(:research_sources, :research_sources_fetch_state))

    execute("UPDATE #{prefix()}.research_sources SET fetch_state = 'link_supplied'")

    create constraint(:research_sources, :research_sources_fetch_state,
             check: """
               fetch_state = 'link_supplied'
             """
           )

    alter table(:research_sources) do
      remove(:excerpt)
      remove(:read_at)
      remove(:unavailable_reason)
    end
  end
end
