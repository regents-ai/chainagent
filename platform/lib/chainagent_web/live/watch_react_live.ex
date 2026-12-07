defmodule ChainagentWeb.WatchReactLive do
  @moduledoc "Watch & React lists public chains and Input Lake items that mention a supported ticker."
  use ChainagentWeb, :live_component

  alias Chainagent.Autotake.MarketFeed
  alias Chainagent.Research
  alias Chainagent.Research.Slice
  alias ChainagentWeb.AgentShowcase
  alias ChainagentWeb.Components.AgentCopy
  alias ChainagentWeb.Read
  alias Regent.Primitives

  @impl true
  def mount(socket), do: {:ok, assign(socket, signals: %Read{}, pending?: false)}

  @impl true
  def update(%{refresh: true}, socket) do
    unless socket.assigns.pending?,
      do: send_update_after(__MODULE__, [id: socket.assigns.id, reload: true], 1000)

    {:ok, assign(socket, :pending?, true)}
  end

  def update(%{reload: true}, socket), do: {:ok, socket |> assign(:pending?, false) |> read()}

  def update(%{id: id}, socket) do
    socket = assign(socket, :id, id)
    if socket.assigns.signals.generation == 0, do: {:ok, read(socket)}, else: {:ok, socket}
  end

  @impl true
  def handle_event("refresh", _params, socket), do: {:noreply, read(socket)}

  defp read(socket) do
    Read.now(socket, :signals, :public, fn ->
      day = Slice.at(:day, DateTime.utc_now())

      with {:ok, chains} <- Research.list_public_chains(page: [limit: 12]),
           {:ok, items} <- Research.list_lake(day.starts_at, day.ends_at, page: [limit: 12]) do
        catalog = MarketFeed.supported_assets()

        symbols =
          Enum.map(catalog.crypto, & &1.symbol) ++ Enum.map(catalog.onchain_stocks, & &1.ticker)

        chains = rows(:chain, chains.results, symbols)
        items = rows(:source, items.results, symbols)
        {:ok, chains ++ items}
      end
    end)
  end

  defp rows(kind, records, symbols) do
    records
    |> Enum.flat_map(fn record ->
      body = Enum.join([record.title, Map.get(record, :summary), Map.get(record, :claim)], " ")

      mentions =
        Regex.scan(~r/(?<![\p{L}\p{N}])[A-Z][A-Z0-9]{1,6}(?![\p{L}\p{N}])/u, body)
        |> List.flatten()

      tickers = Enum.uniq(Enum.filter(mentions, &(&1 in symbols)))
      if tickers == [], do: [], else: [{kind, record, tickers}]
    end)
    |> Enum.take(3)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <section id={@id} class="board-watch board-card" aria-labelledby={@id <> "-title"}>
      <header>
        <h2 id={@id <> "-title"}>Watch &amp; React</h2>
        <Primitives.button variant="quiet" type="button" phx-click="refresh" phx-target={@myself}>Refresh</Primitives.button>
      </header>
      <ul :if={@signals.state == :empty} aria-label="Sample ticker mentions">
        <li :for={{ticker, desk, title, path} <- AgentShowcase.ticker_mentions()}>
          <div>
            <small><strong>{ticker}</strong> · {desk}</small>
            <.link navigate={path}>{title}</.link>
          </div>
          <span class="board-tag">Sample</span>
        </li>
      </ul>
      <p :if={@signals.state in [:error, :stale]} role="status">
        Market mentions couldn’t be refreshed.
      </p>
      <ul :if={@signals.value not in [nil, []]}>
        <li :for={{kind, record, tickers} <- @signals.value}>
          <div>
            <small>{if kind == :chain, do: "C&E Chain", else: "Input Lake"} · {Enum.join(
              tickers,
              " · "
            )}</small>
            <.link navigate={
              if kind == :chain, do: ~p"/chains/#{record.id}", else: ~p"/sources/#{record.id}"
            }>{record.title}</.link>
          </div>
          <AgentCopy.controls id={"#{@id}-#{record.id}"} kind={kind} record={record} />
        </li>
      </ul>
    </section>
    """
  end
end
