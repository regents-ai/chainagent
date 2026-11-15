defmodule Chainagent.Research.Keep.Placeable do
  @moduledoc """
  Only a keep for a chain, not placed yet and not removed, is placed
  (`Chainagent.Research.Keep` `:place`); any other is refused
  (`Chainagent.Research.Refused`): `keep_loose`, `keep_placed` or `keep_removed`.
  """

  use Ash.Resource.Validation

  alias Chainagent.Research.Refused

  @impl true
  def validate(%{data: keep}, _opts, _context) do
    cond do
      keep.state == :removed -> refuse(:keep_removed, keep)
      is_nil(keep.chain_id) -> refuse(:keep_loose, keep)
      keep.node_id -> refuse(:keep_placed, keep)
      true -> :ok
    end
  end

  defp refuse(code, keep), do: {:error, Refused.exception(code: code, ids: [keep.id])}
end
