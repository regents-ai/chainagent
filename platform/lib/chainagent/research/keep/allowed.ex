defmodule Chainagent.Research.Keep.Allowed do
  @moduledoc """
  Lets a change to a keep go ahead only from the `placements:` given, read from
  the keep as it is stored (`Chainagent.Research.Keep` `placement`), after the
  action has locked its row; any other is refused
  (`Chainagent.Research.Refused`): `keep_removed`, `keep_loose` or
  `keep_placed`. Placing needs a keep waiting to be placed; moving one the
  person removed is refused.
  """

  use Ash.Resource.Validation

  alias Chainagent.Research.Refused

  @refusals %{removed: :keep_removed, loose: :keep_loose, on: :keep_placed}

  @impl true
  def init(opts), do: {:ok, Keyword.fetch!(opts, :placements)}

  @impl true
  def validate(%{data: keep}, placements, _context) do
    placement = Ash.calculate!(keep, :placement, reuse_values?: true)

    if placement in placements,
      do: :ok,
      else: {:error, Refused.exception(code: Map.fetch!(@refusals, placement), ids: [keep.id])}
  end
end
