defmodule Chainagent.Research.UserFeed.Collect do
  @moduledoc """
  Pulls a `Chainagent.Research.UserFeed` outside any database transaction using
  `Chainagent.Research.StreamFeed` (`:feed` / `:github_releases`) or
  `Chainagent.Research.Stream.Listing` (`:web_page`) with conditional GET and
  SHA-256 entry deduplication.

  Pulled entries are recorded only as `Chainagent.Research.UserFeedItem` rows
  owned by `user_feed.owner_id`, keeping private feeds isolated from the Public
  Lake.
  """

  use Ash.Resource.Change

  alias Chainagent.Actors.System
  alias Chainagent.Research
  alias Chainagent.Research.Stream.{Collect, Listing}
  alias Chainagent.Research.StreamFeed

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      feed = changeset.data
      now = DateTime.utc_now()
      validators = [if_none_match: feed.etag, if_modified_since: feed.last_modified]

      feed
      |> fetch_feed(validators)
      |> apply_result(changeset, feed, now)
    end)
  end

  defp fetch_feed(%{kind: :web_page, url: url}, validators),
    do: Listing.fetch(url, entries_per_run(), validators)

  defp fetch_feed(%{url: url}, validators),
    do: StreamFeed.fetch(url, entries_per_run(), validators)

  defp apply_result({:not_modified, validators}, changeset, feed, now) do
    Ash.Changeset.force_change_attributes(changeset, %{
      checked_at: now,
      collected_at: now,
      failure: nil,
      last_status: :not_modified,
      consecutive_failures: 0,
      etag: validators.etag || feed.etag,
      last_modified: validators.last_modified || feed.last_modified
    })
  end

  defp apply_result({:ok, fetched}, changeset, feed, now) do
    hash = if fetched.entries != [], do: Collect.entries_hash(fetched.entries), else: nil

    if not is_nil(hash) and feed.content_hash == hash do
      Ash.Changeset.force_change_attributes(changeset, %{
        checked_at: now,
        collected_at: now,
        failure: nil,
        last_status: :unchanged,
        consecutive_failures: 0,
        etag: fetched.etag || feed.etag,
        last_modified: fetched.last_modified || feed.last_modified
      })
    else
      save_items(feed, fetched)

      Ash.Changeset.force_change_attributes(changeset, %{
        checked_at: now,
        collected_at: now,
        failure: nil,
        last_status: :ok,
        consecutive_failures: 0,
        etag: fetched.etag || feed.etag,
        last_modified: fetched.last_modified || feed.last_modified,
        content_hash: hash || feed.content_hash
      })
    end
  end

  defp apply_result({_failed, :refused}, changeset, _feed, now) do
    Ash.Changeset.force_change_attributes(changeset, %{
      checked_at: now,
      failure: :refused,
      last_status: :skipped_rate_limit
    })
  end

  defp apply_result({_failed, reason}, changeset, feed, now) do
    Ash.Changeset.force_change_attributes(changeset, %{
      checked_at: now,
      failure: reason,
      last_status: :error,
      consecutive_failures: (feed.consecutive_failures || 0) + 1
    })
  end

  defp save_items(feed, %{publisher: publisher, entries: entries}) do
    for entry <- entries do
      entry
      |> Map.take([:url, :title, :summary, :published_at])
      |> Map.merge(%{
        user_feed_id: feed.id,
        owner_id: feed.owner_id,
        publisher: publisher || feed.name
      })
      |> Research.record_user_feed_item(actor: %System{})
    end
  end

  defp entries_per_run,
    do: :chainagent |> Application.fetch_env!(:streams) |> Keyword.fetch!(:entries_per_run)
end
