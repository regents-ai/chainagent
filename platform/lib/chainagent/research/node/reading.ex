defmodule Chainagent.Research.Node.Reading do
  @moduledoc """
  Each Series' reading at the argument `at` (`Chainagent.Research.Series.readings/2`),
  worked out from the stored prices and never saved; nil for any other kind.
  """

  use Ash.Resource.Calculation

  alias Chainagent.Research.Series

  @impl true
  def load(_query, _opts, _context), do: [:kind, :market_id, :event_on, :rise]

  @impl true
  def calculate(nodes, _opts, context) do
    readings =
      nodes |> Enum.filter(&(&1.kind == :series)) |> Series.readings(context.arguments.at)

    Enum.map(nodes, &readings[&1.id])
  end
end
