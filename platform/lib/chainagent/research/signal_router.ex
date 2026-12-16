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

  @doc """
  Routes an item by URL (such as a pulled `UserFeedItem`) onto `chain_id` as
  `:supports` (Agree) or `:contradicts` (Disagree).

  Creates or reuses the normalized `Source` via `:find_or_create` without
  marking it `brought_at`, so items from private feeds never enter the Public
  Lake unless explicitly cited on a public chain.
  """
  @spec route_url(map(), Ecto.UUID.t(), map(), String.t() | atom(), keyword()) ::
          {:ok, %{chain: struct(), keep: struct(), bearing: :supports | :contradicts}}
          | {:error, atom() | term()}
  def route_url(actor, chain_id, item, stance, opts \\ []) do
    source_attrs = %{
      url: Map.get(item, :url),
      title: sanitize_label(Map.get(item, :title), "Feed item", 300),
      publisher: sanitize_label(Map.get(item, :publisher), nil, 200),
      published_on: published_date(Map.get(item, :published_at))
    }

    with {:ok, source} <- Research.find_or_create_source(source_attrs, actor: actor) do
      route(
        actor,
        chain_id,
        source.id,
        stance,
        Keyword.put_new(opts, :reason, "Routed from Deck")
      )
    end
  end

  defp sanitize_label(value, fallback, limit) when is_binary(value) do
    cleaned =
      value
      |> String.replace(~r/[\x00-\x1F\x7F]+/, " ")
      |> String.trim()
      |> String.slice(0, limit)

    cond do
      cleaned == "" -> fallback
      Regex.match?(RegentFormat.Name.pattern(), cleaned) -> cleaned
      true -> fallback
    end
  end

  defp sanitize_label(_other, fallback, _limit), do: fallback

  defp published_date(%DateTime{} = dt), do: DateTime.to_date(dt)
  defp published_date(%Date{} = date), do: date
  defp published_date(_other), do: nil

  defp parse_stance(stance) do
    case Map.fetch(@stances, stance) do
      {:ok, bearing} -> {:ok, bearing}
      :error -> {:error, :invalid_stance}
    end
  end

  defp maybe_place(keep, chain, actor, attempts_left \\ 3)

  defp maybe_place(%{node_id: nil} = keep, chain, actor, attempts_left) when attempts_left > 0 do
    case Research.place_keep(keep, %{expected_revision: chain.revision}, actor: actor) do
      {:ok, placed} ->
        {:ok, placed}

      {:error, _conflict} when attempts_left > 1 ->
        with {:ok, fresh} when not is_nil(fresh) <- Research.get_chain(chain.id, actor: actor) do
          maybe_place(keep, fresh, actor, attempts_left - 1)
        end

      {:error, _} = err ->
        err
    end
  end

  defp maybe_place(keep, _chain, _actor, _attempts_left), do: {:ok, keep}
end
