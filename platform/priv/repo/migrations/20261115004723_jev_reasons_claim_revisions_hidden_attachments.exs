defmodule Chainagent.Repo.Migrations.JevReasonsClaimRevisionsHiddenAttachments do
  @moduledoc """
  Jev's reason, the claim an attachment answers, and hidden attachments.

  Each source gains `label_reason`, `label_version` and `label_basis`, and its
  label check now asks for all three with every label. A label given before
  this had no reason, so each is cleared (with when it was asked) and the item
  waits to be asked again.

  Each chain gains `claim_revision`, the revision its claim sentence was last
  set at: an existing chain's is its revision now. Each attachment gains the
  `claim_revision` it answers, an existing one its target's, so none starts on
  an earlier claim, and `hidden`, false for every existing one.

  Down removes the five columns and puts the earlier label check back; a label
  cleared on the way up stays cleared.

  Each direction gives up after waiting five seconds for a table's lock rather
  than queueing every read behind it.

  Generated with `mix ash.codegen jev_reasons_claim_revisions_hidden_attachments`;
  the backfills, the cleared labels and the lock wait written by hand.
  """

  use Ecto.Migration

  def up do
    execute("SET LOCAL lock_timeout = '5s'")

    alter table(:research_chains) do
      add(:claim_revision, :bigint, null: false, default: 0)
    end

    execute("UPDATE #{prefix()}.research_chains SET claim_revision = revision")

    alter table(:research_attachments) do
      add(:claim_revision, :bigint)
      add(:hidden, :boolean, null: false, default: false)
    end

    execute("""
    UPDATE #{prefix()}.research_attachments AS attachment
    SET claim_revision = chain.claim_revision
    FROM #{prefix()}.research_chains AS chain
    WHERE chain.id = attachment.target_chain_id
    """)

    alter table(:research_attachments) do
      modify(:claim_revision, :bigint, null: false)
    end

    alter table(:research_sources) do
      add(:label_reason, :text)
      add(:label_version, :bigint)
      add(:label_basis, :text)
    end

    execute("""
    UPDATE #{prefix()}.research_sources
    SET label = NULL, label_model = NULL, labelled_at = NULL, label_asked_at = NULL
    WHERE label IS NOT NULL
    """)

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
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")

    drop_if_exists(constraint(:research_sources, :research_sources_label))

    create constraint(:research_sources, :research_sources_label,
             check: """
               (label IS NULL AND label_model IS NULL AND labelled_at IS NULL)
             OR (label IS NOT NULL AND label_model IS NOT NULL AND labelled_at IS NOT NULL
                 AND label_asked_at IS NOT NULL)

             """
           )

    alter table(:research_sources) do
      remove(:label_basis)
      remove(:label_version)
      remove(:label_reason)
    end

    alter table(:research_chains) do
      remove(:claim_revision)
    end

    alter table(:research_attachments) do
      remove(:hidden)
      remove(:claim_revision)
    end
  end
end
