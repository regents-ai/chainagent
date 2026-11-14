defmodule Chainagent.Research.Person do
  @moduledoc """
  How others see the person an account `field` names, as
  `Chainagent.Research.Chain.Owner` shows an owner
  (`Chainagent.PublicIdentity.of_accounts/1`); nil when the field is empty.
  """

  use Ash.Resource.Calculation

  alias Chainagent.PublicIdentity

  @impl true
  def init(opts) do
    if is_atom(opts[:field]), do: {:ok, opts}, else: {:error, "Person takes :field"}
  end

  @impl true
  def load(_query, opts, _context), do: [opts[:field]]

  @impl true
  def calculate(records, opts, _context) do
    ids = Enum.map(records, &Map.fetch!(&1, opts[:field]))
    named = ids |> Enum.reject(&is_nil/1) |> Enum.uniq()
    people = Map.new(Enum.zip(named, PublicIdentity.of_accounts(named)))
    Enum.map(ids, &Map.get(people, &1))
  end
end
