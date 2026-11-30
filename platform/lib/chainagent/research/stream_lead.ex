defmodule Chainagent.Research.StreamLead do
  @moduledoc """
  A candidate site discovered from Lake activity (publicly brought links,
  approved keeps, or `:signal`-labelled items) that is not yet watched by any
  `Chainagent.Research.Stream` and is not an aggregator.

  One row per canonical `site` (`Chainagent.Research.Stream.Discover.site_key/1`).
  Admins review open leads on `/admin/streams`, promote them into a `Stream` via
  auto-discovery, or skip them so they never resurface. Leads carry only public
  sample links and aggregate sighting counts, never who kept or cited an item.
  """

  use Ash.Resource,
    domain: Chainagent.Research,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "research_stream_leads"
    repo(Chainagent.Repo)

    references do
      reference(:stream, on_delete: :nilify)
      reference(:source, on_delete: :nilify)
    end

    custom_indexes do
      index([:status, :sightings, :updated_at])
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :site, :string, allow_nil?: false, public?: true, constraints: [max_length: 200]

    attribute :sample_url, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 2048]

    attribute :sample_title, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 300]

    attribute :status, :atom,
      allow_nil?: false,
      default: :open,
      public?: true,
      constraints: [one_of: [:open, :saved, :skipped]]

    attribute :sightings, :integer,
      allow_nil?: false,
      default: 1,
      public?: true,
      constraints: [min: 1]

    attribute :note, :string, public?: true, constraints: [max_length: 300]
    attribute :resolved_at, :utc_datetime_usec, public?: true

    timestamps(public?: true)
  end

  identities do
    identity :unique_site, [:site]
  end

  relationships do
    belongs_to :stream, Chainagent.Research.Stream, public?: true, attribute_public?: true
    belongs_to :source, Chainagent.Research.Source, public?: true, attribute_public?: true
  end

  actions do
    defaults [:read]

    read :open do
      filter expr(status == :open)
      prepare build(sort: [sightings: :desc, updated_at: :desc, id: :desc])
    end

    create :note_site do
      accept [:site, :sample_url, :sample_title, :source_id]
      upsert? true
      upsert_identity :unique_site
      upsert_fields []
      upsert_condition expr(false)
      return_skipped_upsert? true
    end

    update :bump do
      accept [:sample_url, :sample_title, :source_id]
      validate attribute_equals(:status, :open)
      change atomic_update(:sightings, expr(sightings + 1))
    end

    update :mark_saved do
      accept [:stream_id, :note]
      change set_attribute(:status, :saved)
      change set_attribute(:resolved_at, &DateTime.utc_now/0)
    end

    update :skip do
      accept [:note]
      change set_attribute(:status, :skipped)
      change set_attribute(:resolved_at, &DateTime.utc_now/0)
    end

    update :reopen do
      accept []
      change set_attribute(:status, :open)
      change set_attribute(:note, nil)
      change set_attribute(:resolved_at, nil)
    end
  end

  policies do
    policy action([:note_site, :bump]) do
      authorize_if actor_attribute_equals(:role, :system)
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:role, :system)
      authorize_if RegentAgents.Checks.Admin
    end

    policy action([:mark_saved, :skip, :reopen]) do
      authorize_if RegentAgents.Checks.Admin
    end
  end
end
