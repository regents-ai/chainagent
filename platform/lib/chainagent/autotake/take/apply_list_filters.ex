defmodule Chainagent.Autotake.Take.ApplyListFilters do
  @moduledoc """
  Applies optional SQL category, substring search, and row limit arguments to
  `Chainagent.Autotake.Take` read queries so filtering and limits execute in
  PostgreSQL rather than truncating in memory.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  @impl true
  def prepare(query, _opts, _context) do
    query
    |> filter_category(trim_blank(Ash.Query.get_argument(query, :category)))
    |> filter_search(trim_blank(Ash.Query.get_argument(query, :q)))
    |> apply_limit(Ash.Query.get_argument(query, :limit))
  end

  defp filter_category(query, nil), do: query

  defp filter_category(query, category) do
    needle = String.downcase(category)
    Ash.Query.filter(query, fragment("lower(?)", category) == ^needle)
  end

  defp filter_search(query, nil), do: query

  defp filter_search(query, text) do
    needle = Ash.CiString.new(text)

    Ash.Query.filter(
      query,
      contains(title, ^needle) or
        contains(description, ^needle) or
        (not is_nil(forecast_value) and contains(forecast_value, ^needle)) or
        (not is_nil(author_display_name) and contains(author_display_name, ^needle))
    )
  end

  # Keep an explicit query-level limit when a caller already set one (e.g. FeedLive).
  defp apply_limit(%{limit: existing} = query, _limit) when is_integer(existing), do: query
  defp apply_limit(query, limit) when is_integer(limit), do: Ash.Query.limit(query, limit)
  defp apply_limit(query, _limit), do: Ash.Query.limit(query, 50)

  defp trim_blank(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp trim_blank(_value), do: nil
end
