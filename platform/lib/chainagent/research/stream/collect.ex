defmodule Chainagent.Research.Stream.Collect do
  @moduledoc """
  The job's one read of a Stream (`Chainagent.Research.FeedCollector`), before
  the Stream is written and outside any transaction.

  Each new entry whose link has no Source yet is saved as one, as the system
  (`Chainagent.Research.Source` `:collect`), in a short transaction of its own.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Chainagent.Actors.System
  alias Chainagent.Research
  alias Chainagent.Research.{FeedCollector, Source}

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      stream = changeset.data
      now = DateTime.utc_now()
      validators = [if_none_match: stream.etag, if_modified_since: stream.last_modified]

      stream
      |> FeedCollector.fetch(validators)
      |> FeedCollector.apply_result(changeset, stream, now, &save/2)
    end)
  end

  @doc "SHA-256 hash of a feed's entries (`url`, `title`, `published_at` in order)."
  @spec entries_hash([map()]) :: String.t()
  def entries_hash(entries), do: FeedCollector.entries_hash(entries)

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
    actor = %System{}

    Source
    |> Ash.Query.for_read(:read, %{}, actor: actor)
    |> Ash.Query.filter(url in ^urls)
    |> Ash.Query.select([:url])
    |> Ash.read!(actor: actor)
    |> MapSet.new(& &1.url)
  end
end
