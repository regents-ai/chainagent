defmodule Chainagent.Research.Chain.Spine do
  @moduledoc "Each chain's spine, `Chainagent.Research.Graph.spine/2`."

  use Ash.Resource.Calculation

  alias Chainagent.Research.Graph

  @impl true
  def load(_query, _opts, _context),
    do: [nodes: [:event_on, :inserted_at], links: [:relation, :from_node_id, :to_node_id]]

  @impl true
  def calculate(chains, _opts, _context),
    do: Enum.map(chains, &Graph.spine(&1.nodes, &1.links))
end
