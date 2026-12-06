defmodule Chainagent.Autotake.BoardSnapshot do
  @moduledoc """
  Short-TTL, PubSub-invalidated ETS read-through cache for public Board and Feed
  Autotake snapshots so concurrent viewers share a single SQL read during
  high-activity bursts.

  Only started when the Phoenix endpoint serves traffic (`serving?`), so isolated
  ExUnit SQL Sandbox tests bypass the table and always query their own sandbox
  transaction directly.
  """

  use GenServer

  @table __MODULE__
  @ttl_ms 3_000

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc """
  Fetches a public snapshot under `key` when the cache process is running,
  otherwise invokes `loader.()` directly.
  """
  @spec fetch(atom(), (-> {:ok, term()} | {:error, term()})) :: {:ok, term()} | {:error, term()}
  def fetch(key, loader) when is_atom(key) and is_function(loader, 0) do
    if Process.whereis(__MODULE__) do
      now = System.monotonic_time(:millisecond)

      case :ets.lookup(@table, key) do
        [{^key, expires_at, value}] when expires_at > now ->
          {:ok, value}

        _miss ->
          refresh(key, loader)
      end
    else
      loader.()
    end
  rescue
    ArgumentError -> loader.()
  end

  @doc "Evicts `key` from the ETS snapshot table."
  @spec invalidate(atom()) :: :ok
  def invalidate(key) when is_atom(key) do
    if Process.whereis(__MODULE__), do: GenServer.cast(__MODULE__, {:invalidate, key})
    :ok
  end

  defp refresh(key, loader) do
    with {:ok, value} <- loader.() do
      GenServer.cast(
        __MODULE__,
        {:put, key, value, System.monotonic_time(:millisecond) + @ttl_ms}
      )

      {:ok, value}
    end
  end

  @impl true
  def init(nil) do
    :ets.new(@table, [:named_table, :protected, read_concurrency: true])
    Phoenix.PubSub.subscribe(Chainagent.PubSub, "autotake:takes:board")
    Phoenix.PubSub.subscribe(Chainagent.PubSub, "autotake:buzz:feed")
    {:ok, nil}
  end

  @impl true
  def handle_cast({:put, key, value, expires_at}, state) do
    :ets.insert(@table, {key, expires_at, value})
    {:noreply, state}
  end

  def handle_cast({:invalidate, key}, state) do
    :ets.delete(@table, key)
    {:noreply, state}
  end

  @impl true
  def handle_info(_pubsub_msg, state) do
    :ets.delete_all_objects(@table)
    {:noreply, state}
  end
end
