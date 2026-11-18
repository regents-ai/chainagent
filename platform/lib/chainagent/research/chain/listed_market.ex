defmodule Chainagent.Research.Chain.ListedMarket do
  @moduledoc """
  A chain is tied only to a market on the site's list: one an admin added and
  has not removed (`Chainagent.Research.Market` `:listed`).
  """

  use Ash.Resource.Validation

  alias Chainagent.Research

  @impl true
  def validate(changeset, _opts, _context) do
    id = Ash.Changeset.get_argument(changeset, :market_id)

    case Research.get_listed_market(id) do
      {:ok, %Research.Market{}} -> :ok
      _not_listed -> {:error, field: :market_id, message: "Choose a market from the list."}
    end
  end
end
