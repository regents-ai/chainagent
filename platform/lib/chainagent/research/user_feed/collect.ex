defmodule Chainagent.Research.UserFeed.Collect do
  @moduledoc """
  Pulls a `Chainagent.Research.UserFeed` outside any database transaction using
  `Chainagent.Research.FeedCollector` with conditional GET and SHA-256 entry
  deduplication.

  Pulled entries are bulk-recorded only as `Chainagent.Research.UserFeedItem`
  rows owned by `user_feed.owner_id`, keeping private feeds isolated from the
  Public Lake.
  """

  use Ash.Resource.Change

  alias Chainagent.Actors.System
  alias Chainagent.Research.{FeedCollector, UserFeedItem}

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      feed = changeset.data
      now = DateTime.utc_now()
      validators = [if_none_match: feed.etag, if_modified_since: feed.last_modified]

      feed
      |> FeedCollector.fetch(validators)
      |> FeedCollector.apply_result(changeset, feed, now, &save_items/2)
    end)
  end

  defp save_items(_feed, %{entries: []}), do: :ok

  defp save_items(feed, %{publisher: publisher, entries: entries}) do
    rows =
      Enum.map(entries, fn entry ->
        entry
        |> Map.take([:url, :title, :summary, :published_at])
        |> Map.merge(%{
          user_feed_id: feed.id,
          owner_id: feed.owner_id,
          publisher: publisher || feed.name
        })
      end)

    Ash.bulk_create(rows, UserFeedItem, :record,
      actor: %System{},
      return_errors?: true
    )

    :ok
  end
end
