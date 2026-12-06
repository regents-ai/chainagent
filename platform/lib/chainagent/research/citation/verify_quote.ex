defmodule Chainagent.Research.Citation.VerifyQuote do
  @moduledoc """
  Checks a pending citation quote against its source page outside any database
  transaction (`Chainagent.Research.Citation` `:verify_quote`, queued on
  `:source_reads`). Respects the `source_host` rate allowance and uses the pure
  `Chainagent.Research.QuoteMatch.match?/2` check, never persisting the page body.
  """

  use Ash.Resource.Change

  alias AshOban.Errors.SnoozeJob
  alias Chainagent.Actors.System
  alias Chainagent.Limits
  alias Chainagent.Research.{QuoteMatch, Source, SourcePage}
  alias Chainagent.Research.Source.ReadAgain

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      citation = changeset.data

      case Ash.get(Source, citation.source_id, actor: %System{}) do
        {:ok, %Source{url: url}} -> check_url(changeset, citation.quote, url)
        _other -> mark(changeset, :unbacked)
      end
    end)
  end

  defp check_url(changeset, quote_text, url) do
    case Limits.spend_until(:source_host, URI.parse(url).host) do
      :ok ->
        record(changeset, quote_text, SourcePage.read(url))

      {:limited, seconds} ->
        Ash.Changeset.add_error(changeset, SnoozeJob.exception(snooze_for: seconds))
    end
  end

  defp record(changeset, quote_text, {:ok, page}) do
    status = if QuoteMatch.match?(quote_text, page.plain_text), do: :verified, else: :unbacked
    mark(changeset, status)
  end

  defp record(changeset, _quote_text, {:again, reason}),
    do: Ash.Changeset.add_error(changeset, ReadAgain.exception(reason: reason))

  defp record(changeset, _quote_text, {:unavailable, _reason}),
    do: mark(changeset, :unbacked)

  defp mark(changeset, status) do
    Ash.Changeset.force_change_attributes(changeset, %{
      quote_status: status,
      quote_checked_at: DateTime.utc_now()
    })
  end
end
