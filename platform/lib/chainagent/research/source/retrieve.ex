defmodule Chainagent.Research.Source.Retrieve do
  @moduledoc """
  The job's one read of a source's page (`Chainagent.Research.SourcePage`), before
  the source is written and outside any transaction, recorded as `:retrieved` or
  `:unavailable`.

  The site reading is held to the `source_host` allowance (`Chainagent.Limits`):
  past it, the job waits out the rest of the minute and tries then. A failure
  another try may change fails the attempt (`Chainagent.Research.Source.ReadAgain`),
  so the job tries again with backoff; when its last attempt fails, the job
  records the source unavailable (`Chainagent.Research.Source.ReadFailed`).

  Each outcome is a move the source's lifecycle declares
  (`Chainagent.Research.Source` `state_machine`).
  """

  use Ash.Resource.Change

  alias AshOban.Errors.SnoozeJob
  alias Chainagent.Limits
  alias Chainagent.Research.Citation.VerifyForSource
  alias Chainagent.Research.Source.ReadAgain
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

    {published_on, date_source} =
      if is_nil(source.published_on) do
        {page.published_on, page.date_source}
      else
        {source.published_on, source.date_source}
      end

    changeset
    |> AshStateMachine.transition_state(:retrieved)
    |> Ash.Changeset.force_change_attributes(%{
      read_at: DateTime.utc_now(),
      title: page.title || source.title,
      publisher: page.publisher || source.publisher,
      excerpt: page.excerpt,
      published_on: published_on,
      date_source: date_source
    })
    |> Ash.Changeset.after_action(fn _changeset, updated ->
      VerifyForSource.verify(updated.id, page.plain_text)
      {:ok, updated}
    end)
  end

  defp record(changeset, {:again, reason}),
    do: Ash.Changeset.add_error(changeset, ReadAgain.exception(reason: reason))

  defp record(changeset, {:unavailable, reason}) do
    changeset
    |> AshStateMachine.transition_state(:unavailable)
    |> Ash.Changeset.force_change_attributes(%{
      unavailable_reason: reason,
      read_at: DateTime.utc_now()
    })
    |> Ash.Changeset.after_action(fn _changeset, updated ->
      VerifyForSource.verify(updated.id, nil)
      {:ok, updated}
    end)
  end
end
