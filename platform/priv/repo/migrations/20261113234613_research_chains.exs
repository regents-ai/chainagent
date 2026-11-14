defmodule Chainagent.Repo.Migrations.ResearchChains do
  @moduledoc """
  Chains and what they are built from (`Chainagent.Research`): sources, chains,
  their nodes, the citations and links between them, and each chain's revisions.
  Only new tables; nothing existing changes.

  Generated with `mix ash.codegen research_chains`, then put in the order the
  tables refer to each other: a link's ends match a node's id and chain together,
  so the nodes and that pair's unique index come before the links.
  """

  use Ecto.Migration

  def up do
    create table(:research_sources, primary_key: false) do
      add(:id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true)
      add(:url, :text, null: false)
      add(:title, :text, null: false)
      add(:publisher, :text)
      add(:published_on, :date)
      add(:fetch_state, :text, null: false, default: "link_supplied")

      add(:inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
      )
    end

    create unique_index(:research_sources, [:url], name: "research_sources_unique_url_index")

    create constraint(:research_sources, :research_sources_fetch_state,
             check: """
               fetch_state = 'link_supplied'
             """
           )

    create table(:research_chains, primary_key: false) do
      add(:id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true)
      add(:title, :text, null: false)
      add(:claim, :text, null: false)
      add(:description, :text)
      add(:mode, :text, null: false, default: "reporting")
      add(:visibility, :text, null: false, default: "private")
      add(:revision, :bigint, null: false, default: 0)
      add(:published_at, :utc_datetime_usec)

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
          name: "research_chains_owner_id_fkey",
          type: :bigint,
          prefix: "regent_names"
        ),
        null: false
      )
    end

    create constraint(:research_chains, :research_chains_revision_not_negative,
             check: """
               revision >= 0
             """
           )

    create constraint(:research_chains, :research_chains_published_when_public,
             check: """
               (visibility = 'public') = (published_at IS NOT NULL)
             """
           )

    create index(:research_chains, [:owner_id, :updated_at])

    create index(:research_chains, [:published_at], where: "visibility = 'public'")

    create table(:research_nodes, primary_key: false) do
      add(:id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true)
      add(:kind, :text, null: false)
      add(:title, :text)
      add(:comment, :text)
      add(:event_on, :date)
      add(:referenced_revision, :bigint)

      add(:inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
      )

      add(:updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
      )

      add(
        :chain_id,
        references(:research_chains,
          column: :id,
          name: "research_nodes_chain_id_fkey",
          type: :uuid,
          prefix: "chainagent_app"
        ),
        null: false
      )

      add(
        :referenced_chain_id,
        references(:research_chains,
          column: :id,
          name: "research_nodes_referenced_chain_id_fkey",
          type: :uuid,
          prefix: "chainagent_app"
        )
      )

      add(
        :added_by_id,
        references(:platform_human_users,
          column: :id,
          name: "research_nodes_added_by_id_fkey",
          type: :bigint,
          prefix: "regent_names"
        ),
        null: false
      )

      add(
        :via_agent_id,
        references(:agents,
          column: :id,
          name: "research_nodes_via_agent_id_fkey",
          type: :uuid,
          prefix: "chainagent_app"
        )
      )
    end

    create index(:research_nodes, [:chain_id])

    create index(:research_nodes, [:referenced_chain_id])

    create constraint(:research_nodes, :research_nodes_kind,
             check: """
               kind IN ('evidence', 'point', 'chain')
             """
           )

    create constraint(:research_nodes, :research_nodes_titled,
             check: """
               kind = 'chain' OR title IS NOT NULL
             """
           )

    create constraint(:research_nodes, :research_nodes_reference,
             check: """
               (kind = 'chain') = (referenced_chain_id IS NOT NULL) AND (kind = 'chain') = (referenced_revision IS NOT NULL)
             """
           )

    create constraint(:research_nodes, :research_nodes_not_self_reference,
             check: """
               referenced_chain_id <> chain_id
             """
           )

    create index(:research_nodes, [:id, :chain_id], unique: true)

    create table(:research_citations, primary_key: false) do
      add(:id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true)
      add(:first_hand, :boolean, null: false, default: false)

      add(:inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
      )

      add(
        :node_id,
        references(:research_nodes,
          column: :id,
          name: "research_citations_node_id_fkey",
          type: :uuid,
          prefix: "chainagent_app",
          on_delete: :delete_all
        ),
        null: false
      )

      add(
        :source_id,
        references(:research_sources,
          column: :id,
          name: "research_citations_source_id_fkey",
          type: :uuid,
          prefix: "chainagent_app"
        ),
        null: false
      )
    end

    create unique_index(:research_citations, [:node_id, :source_id],
             name: "research_citations_unique_citation_index"
           )

    alter table(:research_citations) do
      add(
        :added_by_id,
        references(:platform_human_users,
          column: :id,
          name: "research_citations_added_by_id_fkey",
          type: :bigint,
          prefix: "regent_names"
        ),
        null: false
      )

      add(
        :via_agent_id,
        references(:agents,
          column: :id,
          name: "research_citations_via_agent_id_fkey",
          type: :uuid,
          prefix: "chainagent_app"
        )
      )
    end

    create index(:research_citations, [:source_id])

    create table(:research_links, primary_key: false) do
      add(:id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true)
      add(:relation, :text, null: false)

      add(:inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
      )

      add(
        :chain_id,
        references(:research_chains,
          column: :id,
          name: "research_links_chain_id_fkey",
          type: :uuid,
          prefix: "chainagent_app"
        ),
        null: false
      )

      add(
        :from_node_id,
        references(:research_nodes,
          column: :id,
          with: [chain_id: :chain_id],
          match: :full,
          name: "research_links_from_node_id_fkey",
          type: :uuid,
          prefix: "chainagent_app",
          on_delete: :delete_all
        ),
        null: false
      )

      add(
        :to_node_id,
        references(:research_nodes,
          column: :id,
          with: [chain_id: :chain_id],
          match: :full,
          name: "research_links_to_node_id_fkey",
          type: :uuid,
          prefix: "chainagent_app",
          on_delete: :delete_all
        ),
        null: false
      )
    end

    create unique_index(:research_links, [:from_node_id, :to_node_id, :relation],
             name: "research_links_unique_link_index"
           )

    create index(:research_links, [:chain_id])

    create index(:research_links, [:to_node_id])

    create constraint(:research_links, :research_links_not_to_itself,
             check: """
               from_node_id <> to_node_id
             """
           )

    create constraint(:research_links, :research_links_relation,
             check: """
               relation IN ('led_to', 'supports', 'contradicts', 'related')
             """
           )

    create table(:research_revisions, primary_key: false) do
      add(:id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true)
      add(:number, :bigint, null: false)
      add(:reason, :text)
      add(:snapshot, :map, null: false)

      add(:inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
      )

      add(
        :chain_id,
        references(:research_chains,
          column: :id,
          name: "research_revisions_chain_id_fkey",
          type: :uuid,
          prefix: "chainagent_app"
        ),
        null: false
      )
    end

    create unique_index(:research_revisions, [:chain_id, :number],
             name: "research_revisions_number_index"
           )

    alter table(:research_revisions) do
      add(
        :changed_by_id,
        references(:platform_human_users,
          column: :id,
          name: "research_revisions_changed_by_id_fkey",
          type: :bigint,
          prefix: "regent_names"
        ),
        null: false
      )

      add(
        :via_agent_id,
        references(:agents,
          column: :id,
          name: "research_revisions_via_agent_id_fkey",
          type: :uuid,
          prefix: "chainagent_app"
        )
      )
    end
  end

  def down do
    drop(table(:research_revisions))
    drop(table(:research_links))
    drop(table(:research_citations))
    drop(table(:research_nodes))
    drop(table(:research_chains))
    drop(table(:research_sources))
  end
end
