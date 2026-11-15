defmodule Chainagent.Research.Source.MostPlaced do
  @moduledoc """
  The Feed's order for a slice (`Chainagent.Research.Source` `:feed`): the items
  the most people placed on public chains in it first, each person counted once;
  then the most recent placement; then the item's id, so the order never shifts
  between pages. Each item has those numbers, the number of public chains that
  placed it and their ids loaded.
  """

  use Ash.Resource.Preparation

  @impl true
  def prepare(query, _opts, _context) do
    slice = %{
      since: Ash.Query.get_argument(query, :since),
      until: Ash.Query.get_argument(query, :until)
    }

    query
    |> Ash.Query.load(
      people_count: slice,
      chain_count: slice,
      last_placed_at: slice,
      placing_chain_ids: slice
    )
    |> Ash.Query.sort(
      people_count: {slice, :desc},
      last_placed_at: {slice, :desc},
      id: :desc
    )
  end
end
