defmodule Chainagent.Research.Chain.Owned do
  @moduledoc """
  Holds when the actor owns the chain an action names in its `chain_id`
  argument, read as the actor: for an action done for a chain whose own subject
  is not that chain (a lookup, a market listed for it, a Series added from a
  find). A chain the actor cannot read, or someone else's, does not hold.
  """

  use Ash.Policy.SimpleCheck

  alias Chainagent.Research.Chain

  @impl true
  def describe(_opts), do: "the actor owns the chain named by chain_id"

  @impl true
  def match?(%{human_account_id: owner} = actor, %{subject: subject}, _opts)
      when not is_nil(owner) do
    case Ash.get(Chain, Ash.Subject.get_argument(subject, :chain_id),
           actor: actor,
           not_found_error?: false
         ) do
      {:ok, %Chain{owner_id: ^owner}} -> true
      _other -> false
    end
  end

  def match?(_actor, _context, _opts), do: false
end
