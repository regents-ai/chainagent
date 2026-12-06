defmodule Chainagent.Autotake.Runner do
  @moduledoc """
  Orchestrates deterministic strategy execution against paper portfolios,
  enforcing take ownership, fail-closed market freshness, and idempotent
  immutable `TradeReceipt` persistence.
  """

  require Ash.Query

  alias Chainagent.Agents.Operation
  alias Chainagent.Autotake
  alias Chainagent.Autotake.{DSL, Engine, MarketFeed, Portfolio, Strategy, Take, TradeReceipt}

  @doc """
  Parses `dsl_input`, persists the `Strategy` (if new), finds or creates the
  associated paper `Portfolio`, runs deterministic simulation, stores immutable
  `TradeReceipt`s idempotently, and returns the execution summary.
  """
  @spec create_and_run_strategy(map() | String.t(), term(), keyword()) ::
          {:ok,
           %{
             strategy: Strategy.t(),
             portfolio: Portfolio.t(),
             execution_id: String.t(),
             summary: map(),
             receipts: [Chainagent.Autotake.TradeReceipt.t()],
             replayed?: boolean()
           }}
          | {:error, atom(), term()}
  def create_and_run_strategy(dsl_input, actor, opts \\ []) do
    take_id = Keyword.get(opts, :take_id)
    operation_id = Keyword.get(opts, :operation_id)

    with {:ok, dsl} <- DSL.parse(dsl_input),
         :ok <- verify_take_owner(take_id, actor),
         {:ok, series} <- MarketFeed.fetch_universe_series(dsl.universe, opts),
         {:ok, strategy} <- create_or_reuse_strategy(dsl, take_id, operation_id, actor),
         {:ok, run_result} <-
           run_in_transaction(strategy, take_id, actor, series, opts) do
      {:ok, Map.put(run_result, :strategy, strategy)}
    end
  end

  @doc "Replays or executes an existing `Strategy` against `Portfolio` idempotently."
  @spec execute_strategy(Strategy.t(), Portfolio.t(), term(), keyword()) ::
          {:ok, map()} | {:error, atom(), term()}
  def execute_strategy(%Strategy{} = strategy, %Portfolio{} = portfolio, actor, opts \\ []) do
    with {:ok, series} <- MarketFeed.fetch_universe_series(strategy.universe, opts) do
      execute_locked_portfolio(strategy, portfolio, actor, series)
    end
  end

  # Serializes portfolio creation and simulation persistence under a row lock on
  # the owning Take (or existing Portfolio) so concurrent runs never create
  # duplicate portfolios or interleave receipts with portfolio updates.
  defp run_in_transaction(strategy, take_id, actor, series, opts) do
    [Take, Portfolio, Strategy, TradeReceipt]
    |> Ash.transact(fn -> do_run_in_transaction(strategy, take_id, actor, series, opts) end)
    |> unwrap_tx()
  end

  defp do_run_in_transaction(strategy, take_id, actor, series, opts) do
    with :ok <- lock_take(take_id, actor),
         {:ok, portfolio} <- find_or_create_portfolio(take_id, strategy.id, actor, opts),
         {:ok, run_result} <- execute_strategy_with_series(strategy, portfolio, actor, series) do
      run_result
    end
  end

  defp execute_locked_portfolio(strategy, portfolio, actor, series) do
    [Portfolio, Strategy, TradeReceipt]
    |> Ash.transact(fn -> do_execute_locked_portfolio(strategy, portfolio, actor, series) end)
    |> unwrap_tx()
  end

  defp do_execute_locked_portfolio(strategy, portfolio, actor, series) do
    with {:ok, locked} <- lock_portfolio(portfolio, actor),
         {:ok, run_result} <- execute_strategy_with_series(strategy, locked, actor, series) do
      run_result
    end
  end

  defp unwrap_tx({:ok, result}), do: {:ok, result}

  defp unwrap_tx({:error, %Ash.Error.Unknown{errors: [%{error: {:runner, code, detail}} | _]}}),
    do: {:error, code, detail}

  defp unwrap_tx({:error, error}), do: {:error, :portfolio_failed, error}

  defp lock_take(nil, _actor), do: :ok

  defp lock_take(take_id, actor) do
    query =
      Take
      |> Ash.Query.for_read(:read, %{}, actor: actor)
      |> Ash.Query.filter(id == ^take_id)
      |> Ash.Query.lock(:for_update)

    case Ash.read_one(query) do
      {:ok, %Take{}} -> :ok
      _other -> {:error, {:runner, :take_not_found, "No take with that id was found."}}
    end
  end

  defp lock_portfolio(portfolio, actor) do
    query =
      Portfolio
      |> Ash.Query.for_read(:read, %{}, actor: actor)
      |> Ash.Query.filter(id == ^portfolio.id)
      |> Ash.Query.lock(:for_update)

    case Ash.read_one(query) do
      {:ok, %Portfolio{} = locked} -> {:ok, locked}
      {:ok, nil} -> {:ok, portfolio}
      {:error, error} -> {:error, error}
    end
  end

  defp execute_strategy_with_series(
         %Strategy{} = strategy,
         %Portfolio{} = portfolio,
         actor,
         series
       ) do
    dsl = %{
      name: strategy.name,
      strategy_type: strategy.strategy_type,
      universe: strategy.universe,
      params: strategy.params,
      rebalance: strategy.rebalance,
      fees: strategy.fees,
      slippage: strategy.slippage,
      risk_limits: strategy.risk_limits,
      schedule_enabled: strategy.schedule_enabled
    }

    sim =
      Engine.simulate(dsl, series,
        starting_cash_usd: Decimal.to_float(portfolio.starting_cash_usd),
        strategy_id: strategy.id,
        signer_identity: signer_identity(actor)
      )

    existing =
      case Autotake.list_execution_receipts(portfolio.id, sim.execution_id, actor: actor) do
        {:ok, list} -> list
        _other -> []
      end

    replayed? =
      portfolio.last_execution_id == sim.execution_id and
        length(existing) == length(sim.receipts)

    now = DateTime.utc_now()

    with {:ok, receipts} <-
           maybe_persist_receipts(replayed?, existing, sim, portfolio, strategy, actor),
         {:ok, updated_portfolio} <-
           Autotake.apply_simulation(
             portfolio,
             %{
               strategy_id: strategy.id,
               cash_usd: sim.cash_usd,
               equity_usd: sim.equity_usd,
               holdings: sim.holdings,
               valuations: sim.valuations,
               total_return_pct: sim.total_return_pct,
               max_drawdown_pct: sim.max_drawdown_pct,
               benchmark_return_pct: sim.benchmark_return_pct,
               last_execution_id: sim.execution_id,
               last_update_at: now
             },
             actor: actor
           ),
         {:ok, _updated_strategy} <-
           Autotake.record_strategy_run(
             strategy,
             %{last_run_at: now, last_execution_hash: sim.execution_id},
             actor: actor
           ) do
      {:ok,
       %{
         portfolio: updated_portfolio,
         execution_id: sim.execution_id,
         replayed?: replayed?,
         receipts: receipts,
         summary: %{
           execution_id: sim.execution_id,
           strategy_type: strategy.strategy_type,
           universe: strategy.universe,
           starting_cash_usd: Decimal.to_float(sim.starting_cash_usd),
           equity_usd: Decimal.to_float(sim.equity_usd),
           cash_usd: Decimal.to_float(sim.cash_usd),
           total_return_pct: Decimal.to_float(sim.total_return_pct),
           benchmark_return_pct: Decimal.to_float(sim.benchmark_return_pct),
           max_drawdown_pct: Decimal.to_float(sim.max_drawdown_pct),
           trade_count: length(receipts),
           replayed: replayed?,
           mode: updated_portfolio.mode
         }
       }}
    else
      {:error, reason} -> {:error, {:runner, :persist_failed, reason}}
    end
  end

  defp maybe_persist_receipts(true, existing, _sim, _portfolio, _strategy, _actor),
    do: {:ok, existing}

  defp maybe_persist_receipts(false, _existing, sim, portfolio, strategy, actor),
    do: persist_receipts(sim.receipts, portfolio, strategy, sim.execution_id, actor)

  defp verify_take_owner(nil, _actor), do: :ok

  defp verify_take_owner(take_id, actor) do
    case Autotake.get_take(take_id, actor: actor) do
      {:ok, %Take{human_account_id: owner_id}} ->
        if owner_id == Map.get(actor, :human_account_id) do
          :ok
        else
          {:error, :not_take_owner,
           "Only the take's owner or their paired agent may attach a strategy."}
        end

      {:ok, nil} ->
        {:error, :take_not_found, "No take with that id was found."}

      {:error, _err} ->
        {:error, :take_not_found, "No take with that id was found."}
    end
  end

  defp create_or_reuse_strategy(dsl, take_id, operation_id, actor) do
    case earlier_strategy(operation_id, actor) do
      %Strategy{} = existing ->
        {:ok, existing}

      nil ->
        attrs =
          dsl
          |> Map.put(:take_id, take_id)
          |> maybe_put_operation_id(operation_id)

        case Autotake.create_strategy(attrs, actor: actor) do
          {:ok, strategy} -> {:ok, strategy}
          {:error, error} -> reconcile_strategy_conflict(error, operation_id, actor)
        end
    end
  end

  defp reconcile_strategy_conflict(error, operation_id, actor) do
    with true <- Operation.pk_conflict?(error),
         %Strategy{} = existing <- earlier_strategy(operation_id, actor) do
      {:ok, existing}
    else
      _other -> {:error, :invalid_strategy, error}
    end
  end

  defp earlier_strategy(nil, _actor), do: nil

  defp earlier_strategy(operation_id, actor) do
    case Autotake.get_strategy(operation_id, actor: actor) do
      {:ok, %Strategy{human_account_id: owner_id} = existing} ->
        if owner_id == Map.get(actor, :human_account_id), do: existing, else: nil

      _other ->
        nil
    end
  end

  defp find_or_create_portfolio(take_id, strategy_id, actor, opts) do
    starting_cash = Keyword.get(opts, :starting_cash_usd, Decimal.new("100000"))

    existing =
      if is_binary(take_id) do
        case Autotake.list_take_portfolios(take_id, actor: actor) do
          {:ok, [first | _]} -> first
          _other -> nil
        end
      else
        nil
      end

    case existing do
      %Portfolio{} = found ->
        {:ok, found}

      nil ->
        case Autotake.create_portfolio(
               %{
                 take_id: take_id,
                 strategy_id: strategy_id,
                 mode: :paper,
                 starting_cash_usd: starting_cash
               },
               actor: actor
             ) do
          {:ok, portfolio} -> {:ok, portfolio}
          {:error, error} -> {:error, {:runner, :portfolio_failed, error}}
        end
    end
  end

  defp persist_receipts([], _portfolio, _strategy, _execution_id, _actor), do: {:ok, []}

  defp persist_receipts(receipts, portfolio, strategy, execution_id, actor) do
    rows =
      Enum.map(receipts, fn item ->
        %{
          portfolio_id: portfolio.id,
          strategy_id: strategy.id,
          take_id: portfolio.take_id,
          human_account_id: portfolio.human_account_id,
          execution_id: execution_id,
          sequence: item.sequence,
          executed_at: item.executed_at,
          action: item.action,
          asset: item.asset,
          quantity: item.quantity,
          price: item.price,
          fee: item.fee,
          slippage_bps: item.slippage_bps,
          price_timestamp: item.price_timestamp,
          data_source: item.data_source,
          content_hash: item.content_hash,
          agent_signature: item.agent_signature
        }
      end)

    case Ash.bulk_create(rows, Chainagent.Autotake.TradeReceipt, :record,
           actor: actor,
           return_records?: true,
           return_errors?: true,
           stop_on_error?: true
         ) do
      %Ash.BulkResult{status: :success, records: records} ->
        {:ok, List.wrap(records)}

      %Ash.BulkResult{errors: errors} ->
        {:error, errors}
    end
  end

  defp maybe_put_operation_id(attrs, nil), do: attrs
  defp maybe_put_operation_id(attrs, op_id), do: Map.put(attrs, :operation_id, op_id)

  defp signer_identity(%{wallet_address: addr}) when is_binary(addr), do: addr
  defp signer_identity(%{human_account_id: id}) when is_integer(id), do: "human:#{id}"
  defp signer_identity(_actor), do: "system"
end
