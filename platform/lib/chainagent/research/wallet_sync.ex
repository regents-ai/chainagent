defmodule Chainagent.Research.WalletSync do
  @moduledoc """
  Syncs an account's verified Privy wallets into `Chainagent.Research.WatchlistItem`
  using keyless, read-only public venue APIs:
  - Hyperliquid perpetual positions and spot balances (`Chainagent.Research.Hyperliquid.user_positions/1`)
  - Polymarket open positions (`Chainagent.Research.Polymarket.user_positions/1`)

  Never signs transactions, never stores private keys, and degrades cleanly if a
  venue is unreachable or a wallet has no open positions.
  """

  alias Chainagent.Actors.System
  alias Chainagent.Research
  alias Chainagent.Research.{Hyperliquid, Polymarket}

  @wallet_re ~r/\A0x[a-fA-F0-9]{40}\z/

  @doc """
  Reads all verified wallet addresses from `account` (or explicit `wallets` list)
  and upserts discovered Hyperliquid and Polymarket positions into the owner's
  watchlist.
  """
  @spec sync_account(map(), keyword()) :: {:ok, map()}
  def sync_account(account, opts \\ []) do
    owner_id = owner_id_of(account)
    wallets = wallets_of(account, opts)

    discovered =
      wallets
      |> Enum.flat_map(&discover_for_wallet/1)
      |> Enum.uniq_by(&{&1.symbol, &1.kind})

    saved =
      for item <- discovered,
          {:ok, row} <- [
            Research.sync_watchlist_item(
              %{
                owner_id: owner_id,
                symbol: item.symbol,
                kind: item.kind,
                source: :wallet_sync,
                wallet_address: item.wallet_address,
                note: item.note
              },
              actor: %System{}
            )
          ] do
        row
      end

    {:ok,
     %{
       wallets_checked: length(wallets),
       discovered_count: length(discovered),
       synced_count: length(saved),
       symbols: Enum.map(saved, & &1.symbol)
     }}
  end

  defp discover_for_wallet(wallet) do
    hl =
      case Hyperliquid.user_positions(wallet) do
        {:ok, list} -> list
        _ -> []
      end

    pm =
      case Polymarket.user_positions(wallet) do
        {:ok, list} -> list
        _ -> []
      end

    hl ++ pm
  end

  defp owner_id_of(%{human_account_id: id}) when is_integer(id), do: id
  defp owner_id_of(%{id: id}) when is_integer(id), do: id

  defp wallets_of(account, opts) do
    extra = Keyword.get(opts, :wallets, [])
    primary = Map.get(account, :wallet_address)
    linked = Map.get(account, :wallet_addresses) || []

    ([primary] ++ linked ++ extra)
    |> Enum.filter(&(is_binary(&1) and Regex.match?(@wallet_re, String.trim(&1))))
    |> Enum.map(&String.trim/1)
    |> Enum.uniq_by(&String.downcase/1)
  end
end
