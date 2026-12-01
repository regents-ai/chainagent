defmodule Chainagent.Repo.Migrations.BuzzMultiReferences do
  @moduledoc """
  Adds optional thread subject plus multi-Take and multi-Chain UUID reference arrays
  to `autotake_buzz_posts` so one Board/Buzz post can link to multiple Takes and Chains.

  Each direction sets a 5-second lock timeout so migrations never queue reads.
  Generated with `mix ash.codegen buzz_multi_references`; lock timeout added by hand.
  """

  use Ecto.Migration

  def up do
    execute("SET LOCAL lock_timeout = '5s'")

    alter table(:autotake_buzz_posts) do
      add(:subject, :text)
      add(:referenced_take_ids, {:array, :uuid}, null: false, default: [])
      add(:referenced_chain_ids, {:array, :uuid}, null: false, default: [])
    end

    create index(:autotake_buzz_posts, [:referenced_take_ids], using: "GIN")

    create index(:autotake_buzz_posts, [:referenced_chain_ids], using: "GIN")
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")

    drop_if_exists(index(:autotake_buzz_posts, [:referenced_chain_ids]))

    drop_if_exists(index(:autotake_buzz_posts, [:referenced_take_ids]))

    alter table(:autotake_buzz_posts) do
      remove(:referenced_chain_ids)
      remove(:referenced_take_ids)
      remove(:subject)
    end
  end
end
