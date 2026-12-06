defmodule Chainagent.Research.FeedEntry.ActorPerson do
  @moduledoc """
  Public identity of the person who produced a Feed entry
  (`Chainagent.PublicIdentity.of_accounts/1`), or `nil` for site-wide Stream
  additions with no individual actor.
  """

  use Ash.Resource.Calculation

  alias Chainagent.PublicIdentity

  @impl true
  def load(_query, _opts, _context), do: [:actor_id]

  @impl true
  def calculate(entries, _opts, _context) do
    ids = entries |> Enum.map(& &1.actor_id) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    by_id =
      case ids do
        [] -> %{}
        list -> Enum.zip(list, PublicIdentity.of_accounts(list)) |> Map.new()
      end

    Enum.map(entries, fn entry -> entry.actor_id && Map.get(by_id, entry.actor_id) end)
  end
end
