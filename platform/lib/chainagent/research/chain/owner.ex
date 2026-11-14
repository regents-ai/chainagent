defmodule Chainagent.Research.Chain.Owner do
  @moduledoc """
  Who owns each chain, as `%{name, wallet, ens_name, squares, picture}`: the name
  they chose, else `nil` and they show by their wallet under its ENS name when it
  has one, and their picture (`Chainagent.PublicIdentity.of_accounts/1`). Read by
  the site, since their account is private and only these leave it.
  """

  use Ash.Resource.Calculation

  alias Chainagent.PublicIdentity

  @impl true
  def load(_query, _opts, _context), do: [:owner_id]

  @impl true
  def calculate(chains, _opts, _context),
    do: chains |> Enum.map(& &1.owner_id) |> PublicIdentity.of_accounts()
end
