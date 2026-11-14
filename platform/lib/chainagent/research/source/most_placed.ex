defmodule Chainagent.Research.Source.MostPlaced do
  @moduledoc """
  The Feed's order for a slice (`Chainagent.Research.Source` `:feed`): the items
  the most public chains placed in it first, then the most recently placed, each
  with those numbers and the ids of the chains that placed it loaded.
  """

  use Ash.Resource.Preparation

  @impl true
  def prepare(query, _opts, _context) do
    slice = %{
      since: Ash.Query.get_argument(query, :since),
      until: Ash.Query.get_argument(query, :until)
    }

    query
    |> Ash.Query.load(placements: slice, last_placed_at: slice, placing_chain_ids: slice)
    |> Ash.Query.sort(
      placements: {slice, :desc},
      last_placed_at: {slice, :desc},
      id: :desc
    )
  end
end
