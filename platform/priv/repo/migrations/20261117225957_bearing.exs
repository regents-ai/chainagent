defmodule Chainagent.Repo.Migrations.Bearing do
  @moduledoc """
  A keep for a chain carries its bearing on the chain's claim (`supports`,
  `contradicts` or `neither`), and a loose keep none; the database holds that
  pairing.

  Every keep already kept for a chain is given `neither`: nobody judged how it
  bears on the claim, so it is said to bear neither way until its agent or its
  person says otherwise. Loose keeps stay without one. No row is removed and no
  other field changes.

  A chain's keeps of one bearing, newest first, are found by an index on chain,
  bearing and when kept.

  Down removes the check, the index and the column, and the bearings with it.

  Each direction gives up after waiting five seconds for the table's lock rather
  than queueing every read behind it.

  Generated with `mix ash.codegen bearing`; the fill and the lock wait written by
  hand.
  """

  use Ecto.Migration

  def up do
    execute("SET LOCAL lock_timeout = '5s'")

    alter table(:research_keeps) do
      add(:bearing, :text)
    end

    execute("""
    UPDATE #{prefix()}.research_keeps
    SET bearing = 'neither'
    WHERE chain_id IS NOT NULL
    """)

    create constraint(:research_keeps, :research_keeps_bearing_for_chain,
             check: """
               (chain_id IS NULL) = (bearing IS NULL)
             """
           )

    create index(:research_keeps, [:chain_id, :bearing, :inserted_at])
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")

    drop_if_exists(index(:research_keeps, [:chain_id, :bearing, :inserted_at]))

    drop_if_exists(constraint(:research_keeps, :research_keeps_bearing_for_chain))

    alter table(:research_keeps) do
      remove(:bearing)
    end
  end
end
