defmodule Chainagent.Research.Market.Collect do
  @moduledoc """
  The job's one read of a market (`Chainagent.Research.Polymarket`), before the
  market is written and outside any transaction: the market itself, for whether
  its venue closed it, then the outcome's prices from the last hour kept (read
  again, as it may have moved since), or `history_days` back the first time, to
  now.

  Only a read that worked keeps anything: each hour's price is written, one row
  an hour (`Chainagent.Research.MarketPrice` `:record`), a large move is noted
  (`Chainagent.Research.Market.Move`), and the market records `checked_at` and
  `collected_at` with no failure, and ends once its venue closed it. A read that
  failed writes no price and records `checked_at` and why.
  """

  use Ash.Resource.Change

  alias Chainagent.Actors.System
  alias Chainagent.Research
  alias Chainagent.Research.{Hyperliquid, Market, Polymarket}
  alias Chainagent.Research.Market.Move

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      market = Ash.load!(changeset.data, [:latest_hour], actor: %System{})
      now = DateTime.utc_now()

      case read(market, now) do
        {:ok, %{closed: closed, prices: prices}} ->
          save(market, prices)
          Move.note(market, now)
          _ = Chainagent.Research.AlertEvaluator.evaluate_all(now: now)

          changeset
          |> Ash.Changeset.force_change_attributes(%{
            checked_at: now,
            collected_at: now,
            failure: nil
          })
          |> ended(closed)

        {_failed, reason} ->
          Ash.Changeset.force_change_attributes(changeset, %{checked_at: now, failure: reason})
      end
    end)
  end

  defp read(%Market{venue: :hyperliquid} = market, now) do
    with {:ok, prices} <- Hyperliquid.candles(market.token, since(market, now), now),
         do: {:ok, %{closed: false, prices: prices}}
  end

  defp read(market, now) do
    with {:ok, found} <- Polymarket.market(market.slug),
         {:ok, prices} <- Polymarket.history(market.token, since(market, now), now),
         do: {:ok, %{closed: found.closed, prices: prices}}
  end

  defp since(%Market{latest_hour: %DateTime{} = hour}, _now), do: hour

  defp since(%Market{latest_hour: nil}, now),
    do: DateTime.add(now, -history_days(), :day) |> DateTime.truncate(:second)

  defp save(_market, []), do: :ok

  defp save(market, prices) do
    %Ash.BulkResult{status: :success} =
      prices
      |> Enum.map(&Map.put(&1, :market_id, market.id))
      |> Research.record_market_prices(
        actor: %System{},
        bulk_options: [return_errors?: true, stop_on_error?: true]
      )

    :ok
  end

  defp ended(changeset, true), do: AshStateMachine.transition_state(changeset, :ended)
  defp ended(changeset, false), do: changeset

  defp history_days,
    do: :chainagent |> Application.fetch_env!(:markets) |> Keyword.fetch!(:history_days)
end
