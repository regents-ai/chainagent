defmodule Chainagent.Research.Stream.Collect do
  @moduledoc """
  The job's one read of a Stream's feed (`Chainagent.Research.StreamFeed`), before
  the Stream is written and outside any transaction.

  Each entry whose link has no Source yet is saved as one, as the system
  (`Chainagent.Research.Source` `:collect`), in a short transaction of its own:
  the links already kept are found first in one read, and a link someone saved in
  the meantime stays theirs, since the save then skips it. An entry the Source
  refuses is left out and the others are kept. Then the Stream records the read:
  `checked_at` and `collected_at` with no failure, or `checked_at` and why it
  failed, its items as they were.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Chainagent.Actors.System
  alias Chainagent.Research
  alias Chainagent.Research.{Source, StreamFeed}

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      stream = changeset.data
      now = DateTime.utc_now()

      case StreamFeed.read(stream.url, entries_per_run()) do
        {:ok, feed} ->
          save(stream, feed)

          Ash.Changeset.force_change_attributes(changeset, %{
            checked_at: now,
            collected_at: now,
            failure: nil
          })

        {_failed, reason} ->
          Ash.Changeset.force_change_attributes(changeset, %{checked_at: now, failure: reason})
      end
    end)
  end

  defp save(stream, %{publisher: publisher, entries: entries}) do
    kept = kept(Enum.map(entries, & &1.url))

    for entry <- entries, not MapSet.member?(kept, entry.url) do
      entry
      |> Map.merge(%{publisher: publisher, stream_id: stream.id})
      |> Research.collect_source(actor: %System{})
    end
  end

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
