defmodule Chainagent.Repo.Migrations.Markets do
  @moduledoc """
  Markets: the prediction markets an admin lists (`research_markets`), each
  one's price an hour (`research_market_prices`, one row a market an hour), the
  market a chain is tied to (`research_chains.market_id`, at most one) and the
  market whose large move a Lake item notes (`research_sources.market_id`).

  A market is never deleted: removing one sets its state, so the same market
  may be listed again, and only one listed (not removed) market a venue and
  slug is allowed. Every existing chain and source starts with no market. No
  row is removed and no other field changes.

  A market's move items, newest first, and the public chains tied to it are
  found by their own indexes.

  Down removes the two tables, the two columns and their indexes, and the
  markets, prices and ties with them.

  Each direction gives up after waiting five seconds for a table's lock rather
  than queueing every read behind it.

  Generated with `mix ash.codegen markets`; the lock wait written by hand.
  """

  use Ecto.Migration

  def up do
    execute("SET LOCAL lock_timeout = '5s'")

    create table(:research_markets, primary_key: false) do
      add(:id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true)
      add(:venue, :text, null: false)
      add(:slug, :text, null: false)
      add(:name, :text, null: false)
      add(:url, :text, null: false)
      add(:outcome, :text, null: false)
      add(:token, :text, null: false)
      add(:unit, :text, null: false, default: "percent")
      add(:ends_at, :utc_datetime_usec)
      add(:state, :text, null: false, default: "active")
      add(:checked_at, :utc_datetime_usec)
      add(:collected_at, :utc_datetime_usec)
      add(:failure, :text)

      add(:inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
      )
    end

    create unique_index(:research_markets, [:venue, :slug],
             name: "research_markets_listed_index",
             where: "(state <> 'removed')"
           )

    alter table(:research_sources) do
      add(
        :market_id,
        references(:research_markets,
          column: :id,
          name: "research_sources_market_id_fkey",
          type: :uuid,
          prefix: "chainagent_app"
        )
      )
    end

    create index(:research_sources, [:market_id, :inserted_at], where: "market_id IS NOT NULL")

    alter table(:research_chains) do
      add(
        :market_id,
        references(:research_markets,
          column: :id,
          name: "research_chains_market_id_fkey",
          type: :uuid,
          prefix: "chainagent_app"
        )
      )
    end

    create index(:research_chains, [:market_id, :published_at], where: "visibility = 'public'")

    create table(:research_market_prices, primary_key: false) do
      add(:id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true)
      add(:hour, :utc_datetime, null: false)
      add(:price, :decimal, null: false, precision: 5, scale: 2)

      add(
        :market_id,
        references(:research_markets,
          column: :id,
          name: "research_market_prices_market_id_fkey",
          type: :uuid,
          prefix: "chainagent_app"
        ),
        null: false
      )
    end

    create unique_index(:research_market_prices, [:market_id, :hour],
             name: "research_market_prices_hourly_index"
           )
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")

    drop(constraint(:research_market_prices, "research_market_prices_market_id_fkey"))

    drop_if_exists(
      unique_index(:research_market_prices, [:market_id, :hour],
        name: "research_market_prices_hourly_index"
      )
    )

    drop(table(:research_market_prices))

    drop_if_exists(index(:research_chains, [:market_id, :published_at]))

    drop(constraint(:research_chains, "research_chains_market_id_fkey"))

    alter table(:research_chains) do
      remove(:market_id)
    end

    drop_if_exists(index(:research_sources, [:market_id, :inserted_at]))

    drop(constraint(:research_sources, "research_sources_market_id_fkey"))

    alter table(:research_sources) do
      remove(:market_id)
    end

    drop_if_exists(
      unique_index(:research_markets, [:venue, :slug], name: "research_markets_listed_index")
    )

    drop(table(:research_markets))
  end
end
