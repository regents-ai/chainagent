defmodule Chainagent.Research.Keep.OwnChain do
  @moduledoc """
  A keep's chain is one of its owner's own, read as the actor, or none (loose);
  any other is refused (`Chainagent.Research.Refused` `not_chain_owner`).
  """

  use Ash.Resource.Validation

  alias Chainagent.Research.{Chain, Refused}

  @impl true
  def validate(changeset, _opts, context) do
    case Ash.Changeset.get_attribute(changeset, :chain_id) do
      nil ->
        :ok

      chain_id ->
        case Ash.get(Chain, chain_id, actor: context.actor, not_found_error?: false) do
          {:ok, %Chain{owner_id: owner}} when owner == context.actor.human_account_id ->
            :ok

          {:ok, _not_theirs} ->
            {:error, Refused.exception(code: :not_chain_owner, ids: [chain_id])}

          {:error, error} ->
            {:error, error}
        end
    end
  end
end
