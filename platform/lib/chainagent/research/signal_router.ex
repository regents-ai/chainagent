defmodule Chainagent.Research.SignalRouter do
  @moduledoc """
  Routes any Lake or Daily Signal event (`source_id`) onto one of the owner's
  Cause & Effect Chains (`chain_id`) with an explicit stance (`:supports` for Agree,
  `:contradicts` for Disagree).

  Creates/reuses the `Keep`, places it onto the chain as an Evidence node at the
  chain's current revision, and triggers `:chain_disputed` threshold alert checks
  when the stance is `:contradicts`.
  """

  alias Chainagent.Research
  alias Chainagent.Research.AlertEvaluator

  @stances %{
    "agree" => :supports,
    "supports" => :supports,
    :agree => :supports,
    :supports => :supports,
    "disagree" => :contradicts,
    "contradicts" => :contradicts,
    :disagree => :contradicts,
    :contradicts => :contradicts
  }

  @doc """
  Routes `source_id` onto `chain_id` as `:supports` (Agree) or `:contradicts` (Disagree).
  """
  @spec route(map(), Ecto.UUID.t(), Ecto.UUID.t(), String.t() | atom(), keyword()) ::
          {:ok, %{chain: struct(), keep: struct(), bearing: :supports | :contradicts}}
          | {:error, atom() | term()}
  def route(actor, chain_id, source_id, stance, opts \\ []) do
    reason = Keyword.get(opts, :reason, "Routed from Daily Signals")

    with {:ok, bearing} <- parse_stance(stance),
         {:ok, chain} when not is_nil(chain) <- Research.get_chain(chain_id, actor: actor),
         {:ok, keep} <-
           Research.keep_item(
             %{
               source_id: source_id,
               chain_id: chain.id,
               bearing: bearing,
               reason: String.slice(reason, 0, 280)
             },
             actor: actor
           ),
         {:ok, placed} <- maybe_place(keep, chain, actor) do
      if bearing == :contradicts do
        _ = AlertEvaluator.evaluate_for_chain(chain.id)
      end

      {:ok, %{chain: chain, keep: placed, bearing: bearing}}
    else
      {:ok, nil} -> {:error, :chain_not_found}
      {:error, _} = err -> err
      other -> {:error, other}
    end
  end

  defp parse_stance(stance) do
    case Map.fetch(@stances, stance) do
      {:ok, bearing} -> {:ok, bearing}
      :error -> {:error, :invalid_stance}
    end
  end

  defp maybe_place(%{node_id: nil} = keep, chain, actor) do
    case Research.place_keep(keep, %{expected_revision: chain.revision}, actor: actor) do
      {:ok, placed} ->
        {:ok, placed}

      {:error, _conflict} ->
        # Retry once against the refreshed revision in case of concurrent edit.
        with {:ok, fresh} when not is_nil(fresh) <- Research.get_chain(chain.id, actor: actor) do
          Research.place_keep(keep, %{expected_revision: fresh.revision}, actor: actor)
        end
    end
  end

  defp maybe_place(keep, _chain, _actor), do: {:ok, keep}
end
