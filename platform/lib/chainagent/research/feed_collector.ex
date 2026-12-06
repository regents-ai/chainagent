defmodule Chainagent.Research.FeedCollector do
  @moduledoc """
  Shared conditional-GET fetch, SHA-256 entry deduplication, and changeset
  state transition logic for both site-wide Streams
  (`Chainagent.Research.Stream.Collect`) and personal data feeds
  (`Chainagent.Research.UserFeed.Collect`).
  """

  alias Chainagent.Research.Stream.Listing
  alias Chainagent.Research.StreamFeed

  @doc "Fetches entries from a feed or web listing using conditional GET validators."
  def fetch(%{kind: :web_page, url: url}, validators),
    do: Listing.fetch(url, entries_per_run(), validators)

  def fetch(%{url: url}, validators),
    do: StreamFeed.fetch(url, entries_per_run(), validators)

  @doc "SHA-256 hash of a feed's entries (`url`, `title`, `published_at` in order)."
  @spec entries_hash([map()]) :: String.t()
  def entries_hash(entries) when is_list(entries) do
    payload =
      Enum.map_join(entries, "\n", fn entry ->
        published =
          case entry[:published_at] do
            %DateTime{} = dt -> DateTime.to_iso8601(dt)
            _other -> ""
          end

        "#{entry.url}\t#{entry.title}\t#{published}"
      end)

    :sha256 |> :crypto.hash(payload) |> Base.encode16(case: :lower)
  end

  @doc """
  Applies a fetch result onto `changeset`, invoking `save_fn.(record, fetched)`
  only when new entries arrived with a changed content hash.
  """
  def apply_result({:not_modified, validators}, changeset, record, now, _save_fn) do
    Ash.Changeset.force_change_attributes(changeset, %{
      checked_at: now,
      collected_at: now,
      failure: nil,
      last_status: :not_modified,
      consecutive_failures: 0,
      etag: validators.etag || record.etag,
      last_modified: validators.last_modified || record.last_modified
    })
  end

  def apply_result({:ok, fetched}, changeset, record, now, save_fn) do
    hash = if fetched.entries != [], do: entries_hash(fetched.entries), else: nil

    if not is_nil(hash) and record.content_hash == hash do
      Ash.Changeset.force_change_attributes(changeset, %{
        checked_at: now,
        collected_at: now,
        failure: nil,
        last_status: :unchanged,
        consecutive_failures: 0,
        etag: fetched.etag || record.etag,
        last_modified: fetched.last_modified || record.last_modified
      })
    else
      save_fn.(record, fetched)

      Ash.Changeset.force_change_attributes(changeset, %{
        checked_at: now,
        collected_at: now,
        failure: nil,
        last_status: :ok,
        consecutive_failures: 0,
        etag: fetched.etag || record.etag,
        last_modified: fetched.last_modified || record.last_modified,
        content_hash: hash || record.content_hash
      })
    end
  end

  # 403 / 429: skip this sweep without incrementing consecutive_failures.
  def apply_result({_failed, :refused}, changeset, _record, now, _save_fn) do
    Ash.Changeset.force_change_attributes(changeset, %{
      checked_at: now,
      failure: :refused,
      last_status: :skipped_rate_limit
    })
  end

  def apply_result({_failed, reason}, changeset, record, now, _save_fn) do
    Ash.Changeset.force_change_attributes(changeset, %{
      checked_at: now,
      failure: reason,
      last_status: :error,
      consecutive_failures: (record.consecutive_failures || 0) + 1
    })
  end

  defp entries_per_run,
    do: :chainagent |> Application.fetch_env!(:streams) |> Keyword.fetch!(:entries_per_run)
end
