defmodule Chainagent.Research.Citation.VerifyForSource do
  @moduledoc """
  Verifies every pending quoted citation pointing at a source right after
  `Chainagent.Research.Source.Retrieve` reads the page in memory, avoiding a
  second network fetch for freshly cited sources.
  """

  alias Chainagent.Actors.System
  alias Chainagent.Research.{Citation, QuoteMatch}

  @system %System{}

  @doc "Checks all pending quotes on `source_id` against `plain_text` (or marks `:unbacked` if `nil`)."
  @spec verify(Ecto.UUID.t(), String.t() | nil) :: :ok
  def verify(source_id, plain_text) do
    Citation
    |> Ash.Query.for_read(:pending_quotes_for_source, %{source_id: source_id}, actor: @system)
    |> Ash.read(actor: @system)
    |> case do
      {:ok, citations} ->
        Enum.each(citations, &record(&1, plain_text))
        :ok

      {:error, _error} ->
        :ok
    end
  end

  defp record(citation, nil), do: update(citation, :unbacked)

  defp record(citation, plain_text) do
    status = if QuoteMatch.match?(citation.quote, plain_text), do: :verified, else: :unbacked
    update(citation, status)
  end

  defp update(citation, status) do
    citation
    |> Ash.Changeset.for_update(:record_quote_check, %{quote_status: status}, actor: @system)
    |> Ash.update(actor: @system)
  end
end
