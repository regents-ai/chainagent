defmodule Chainagent.Research.Stream.Collect do
  @moduledoc """
  The job's one read of a Stream (`Chainagent.Research.StreamFeed` for `:feed` /
  `:github_releases`, or `Chainagent.Research.Stream.Listing` for `:web_page`),
  before the Stream is written and outside any transaction.

  Supports conditional GET (`If-None-Match` / `If-Modified-Since`) so HTTP 304
  replies skip parsing and database writes altogether, plus SHA-256 `content_hash`
  skipping when a non-empty feed returns the exact same entries as last time.

  Each new entry whose link has no Source yet is saved as one, as the system
  (`Chainagent.Research.Source` `:collect`), in a short transaction of its own.
  HTTP 403/429 responses (`:refused`) are treated as a non-punitive skip for the
  current sweep (recording `last_status: :skipped_rate_limit` without bumping
  `consecutive_failures`). Other failures preserve stored validators so recovery
  resumes cleanly.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Chainagent.Actors.System
  alias Chainagent.Research
  alias Chainagent.Research.{Source, StreamFeed}
  alias Chainagent.Research.Stream.Listing

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      stream = changeset.data
      now = DateTime.utc_now()
      validators = [if_none_match: stream.etag, if_modified_since: stream.last_modified]

      stream
      |> fetch_stream(validators)
      |> apply_result(changeset, stream, now)
    end)
  end

  @doc "SHA-256 hash of a feed's entries (`url`, `title`, `published_at` in order)."
  @spec entries_hash([map()]) :: String.t()
  def entries_hash(entries) when is_list(entries) do
    payload =
      Enum.map_join(entries, "\n", fn entry ->
        published =
          case entry[:published_at] do
            %DateTime{} = dt -> DateTime.to_iso8601(dt)
            _ -> ""
          end

        "#{entry.url}\t#{entry.title}\t#{published}"
      end)

    :sha256 |> :crypto.hash(payload) |> Base.encode16(case: :lower)
  end

  defp fetch_stream(%{kind: :web_page, url: url}, validators),
    do: Listing.fetch(url, entries_per_run(), validators)

  defp fetch_stream(%{url: url}, validators),
    do: StreamFeed.fetch(url, entries_per_run(), validators)

  defp apply_result({:not_modified, validators}, changeset, stream, now) do
    Ash.Changeset.force_change_attributes(changeset, %{
      checked_at: now,
      collected_at: now,
      failure: nil,
      last_status: :not_modified,
      consecutive_failures: 0,
      etag: validators.etag || stream.etag,
      last_modified: validators.last_modified || stream.last_modified
    })
  end

  defp apply_result({:ok, feed}, changeset, stream, now) do
    hash = if feed.entries != [], do: entries_hash(feed.entries), else: nil

    if not is_nil(hash) and stream.content_hash == hash do
      Ash.Changeset.force_change_attributes(changeset, %{
        checked_at: now,
        collected_at: now,
        failure: nil,
        last_status: :unchanged,
        consecutive_failures: 0,
        etag: feed.etag || stream.etag,
        last_modified: feed.last_modified || stream.last_modified
      })
    else
      save(stream, feed)

      Ash.Changeset.force_change_attributes(changeset, %{
        checked_at: now,
        collected_at: now,
        failure: nil,
        last_status: :ok,
        consecutive_failures: 0,
        etag: feed.etag || stream.etag,
        last_modified: feed.last_modified || stream.last_modified,
        content_hash: hash || stream.content_hash
      })
    end
  end

  # 403 / 429: skip this sweep without incrementing consecutive_failures.
  defp apply_result({_failed, :refused}, changeset, _stream, now) do
    Ash.Changeset.force_change_attributes(changeset, %{
      checked_at: now,
      failure: :refused,
      last_status: :skipped_rate_limit
    })
  end

  defp apply_result({_failed, reason}, changeset, stream, now) do
    Ash.Changeset.force_change_attributes(changeset, %{
      checked_at: now,
      failure: reason,
      last_status: :error,
      consecutive_failures: (stream.consecutive_failures || 0) + 1
    })
  end

  defp save(stream, %{publisher: publisher, entries: entries}) do
    kept = kept(Enum.map(entries, & &1.url))

    for entry <- entries, not MapSet.member?(kept, entry.url) do
      entry
      |> Map.merge(%{publisher: publisher, stream_id: stream.id})
      |> Research.collect_source(actor: %System{})
    end
  end

  defp kept([]), do: MapSet.new()

  defp kept(urls) do
    Source
    |> Ash.Query.filter(url in ^urls)
    |> Ash.Query.select([:url])
    |> Ash.read!(actor: %System{})
    |> MapSet.new(& &1.url)
  end

  defp entries_per_run,
    do: :chainagent |> Application.fetch_env!(:streams) |> Keyword.fetch!(:entries_per_run)
end
