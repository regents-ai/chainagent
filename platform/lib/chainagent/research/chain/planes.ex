defmodule Chainagent.Research.Chain.Planes do
  @moduledoc "Each chain's dated planes, `Chainagent.Research.Graph.planes/1`."

  use Ash.Resource.Calculation

  alias Chainagent.Research.Graph

  @impl true
  def load(_query, _opts, _context), do: [nodes: [:event_on, :inserted_at]]

  @impl true
  def calculate(chains, _opts, _context), do: Enum.map(chains, &Graph.planes(&1.nodes))
end
