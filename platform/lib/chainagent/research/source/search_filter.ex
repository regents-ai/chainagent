defmodule Chainagent.Research.Source.SearchFilter do
  @moduledoc """
  Narrows a Lake or Feed read (`Chainagent.Research.Source` `:lake` and `:feed`)
  to items whose title, publisher, excerpt or summary holds the given words, in
  any case, backed by Postgres `pg_trgm` GIN indexes. Blank or nil queries leave
  the read unfiltered so non-search slices keep using the time-slice indexes.
  """

  use Ash.Resource.Preparation
  require Ash.Query

  @impl true
  def prepare(query, _opts, _context) do
    case query |> Ash.Query.get_argument(:q) |> normalize() do
      nil ->
        query

      needle ->
        Ash.Query.filter(
          query,
          contains(title, ^needle) or
            contains(publisher, ^needle) or
            contains(excerpt, ^needle) or
            contains(summary, ^needle)
        )
    end
  end

  defp normalize(nil), do: nil

  defp normalize(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> Ash.CiString.new(trimmed)
    end
  end

  defp normalize(%Ash.CiString{} = value), do: normalize(Ash.CiString.value(value))
end
