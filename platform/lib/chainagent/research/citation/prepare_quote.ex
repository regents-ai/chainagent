defmodule Chainagent.Research.Citation.PrepareQuote do
  @moduledoc """
  Normalizes an optional citation `:quote` attribute before save: blank or
  whitespace-only values become `nil` (keeping unquoted citations neutral),
  while non-empty quotes start in `quote_status: :pending` to be checked against
  the source page asynchronously on `:source_reads`.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    case Ash.Changeset.get_attribute(changeset, :quote) do
      quote when is_binary(quote) ->
        case String.trim(quote) do
          "" ->
            Ash.Changeset.force_change_attributes(changeset, %{
              quote: nil,
              quote_status: nil,
              quote_checked_at: nil
            })

          trimmed ->
            Ash.Changeset.force_change_attributes(changeset, %{
              quote: trimmed,
              quote_status: :pending,
              quote_checked_at: nil
            })
        end

      _other ->
        changeset
    end
  end
end
