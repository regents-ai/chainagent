defmodule Chainagent.Research.Source.Retrieve do
  @moduledoc """
  The job's one read of a source's page (`Chainagent.Research.SourcePage`), before
  the source is written and outside any transaction, recorded as `:retrieved` or
  `:unavailable`.

  The site reading is held to the `source_host` allowance (`Chainagent.Limits`):
  past it, the job waits out the rest of the minute and tries then. A failure
  another try may change fails the attempt, so the job tries again with backoff;
  on its last attempt the failure is recorded instead, so every source ends read
  or unavailable.
  """

  use Ash.Resource.Change

  alias AshOban.Errors.SnoozeJob
  alias Chainagent.Limits
  alias Chainagent.Research.SourcePage

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      source = changeset.data

      case Limits.spend_until(:source_host, URI.parse(source.url).host) do
        :ok ->
          record(changeset, SourcePage.read(source.url))

        {:limited, seconds} ->
          Ash.Changeset.add_error(changeset, SnoozeJob.exception(snooze_for: seconds))
      end
    end)
  end

  defp record(changeset, {:ok, page}) do
    source = changeset.data

    Ash.Changeset.force_change_attributes(changeset, %{
      fetch_state: :retrieved,
      read_at: DateTime.utc_now(),
      title: page.title || source.title,
      publisher: page.publisher || source.publisher,
      excerpt: page.excerpt,
      published_on: source.published_on || page.published_on
    })
  end

  defp record(changeset, {:again, reason}) do
    %Oban.Job{attempt: attempt, max_attempts: max_attempts} = changeset.context.ash_oban.job

    if attempt < max_attempts,
      do: Ash.Changeset.add_error(changeset, "The page could not be read: #{reason}"),
      else: record(changeset, {:unavailable, reason})
  end

  defp record(changeset, {:unavailable, reason}) do
    Ash.Changeset.force_change_attributes(changeset, %{
      fetch_state: :unavailable,
      unavailable_reason: reason,
      read_at: DateTime.utc_now()
    })
  end
end
