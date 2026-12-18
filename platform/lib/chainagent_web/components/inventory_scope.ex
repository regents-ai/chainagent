defmodule ChainagentWeb.Components.InventoryScope do
  @moduledoc "A Take's attributed evidence or arrivals in one selected collection."
  use ChainagentWeb, :html

  alias Chainagent.Autotake
  alias Chainagent.Autotake.Evidence
  alias Chainagent.Research
  alias Chainagent.Research.DataCatalog
  alias ChainagentWeb.Components.ChainParts
  alias ChainagentWeb.Read
  alias Regent.Icons

  def read(socket, "lake") do
    now = DateTime.utc_now()

    Read.now(socket, :arrivals, :public, fn ->
      with {:ok, page} <-
             Research.list_lake(DateTime.add(now, -72, :hour), now, %{},
               actor: nil,
               page: [limit: 50],
               load: [:stream]
             ) do
        {:ok, Enum.map(page.results, &arrival/1)}
      end
    end)
  end

  def read(socket, "pulls"), do: socket

  def read(socket, "riders") do
    socket =
      Read.now(socket, :scope_takes, :public, fn ->
        Autotake.list_published_takes(%{limit: 50}, actor: nil)
      end)

    choose(socket, socket.assigns.scope_take)
  end

  def choose(socket, id) do
    takes = socket.assigns.scope_takes.value || []

    case Enum.find(takes, List.first(takes), &(&1.id == id)) do
      nil ->
        socket |> assign(:scope_take, nil) |> Read.clear(:impacts)

      take ->
        socket
        |> assign(:scope_take, take.id)
        |> Read.now(:impacts, take.id, fn -> impacts(take.id) end)
    end
  end

  defp impacts(id) do
    with {:ok, evidence} <- Autotake.list_take_evidence(id, actor: nil) do
      {:ok, Enum.map(evidence, &impact/1)}
    end
  end

  defp impact(item) do
    meta = item.metadata
    direction = %{"supports" => 1, "contradicts" => -1}[meta["bearing"]]

    input =
      case DataCatalog.fetch(meta["catalog_key"]) do
        {:ok, feed} -> feed.key
        :error -> nil
      end

    %{
      id: item.id,
      title: item.content,
      at: item.observed_at,
      input: input,
      delta: input && direction,
      detail: "Take evidence",
      url: web_link(item.url)
    }
  end

  defp arrival(item) do
    stream = item.stream
    site = URI.parse(item.url).host
    {label, _} = ChainParts.label_mark(item.label)

    input =
      case DataCatalog.fetch_by_url(stream && stream.url) do
        {:ok, feed} -> feed.key
        :error -> nil
      end

    %{
      id: item.id,
      title: item.title,
      at: item.inserted_at,
      input: input,
      origin: if(site, do: String.replace_prefix(site, "www.", ""), else: "Public Lake"),
      group: label,
      publisher: item.publisher || (stream && stream.name) || site,
      detail: item.summary || item.excerpt,
      label: classification(item),
      url: ~p"/sources/#{item.id}"
    }
  end

  defp classification(%{label: nil}), do: nil

  defp classification(item) do
    {name, _} = ChainParts.label_mark(item.label)
    "Jev · #{name} · #{ChainParts.label_reason(item.label_reason)}"
  end

  defp pulled(item) do
    feed = item.user_feed

    %{
      id: item.id,
      title: item.title,
      at: item.inserted_at,
      input: feed.catalog_key,
      origin: feed.name,
      group: if(feed.visibility == :public, do: "Public", else: "Private"),
      publisher: feed.name,
      detail: item.summary,
      label: feed.visibility,
      url: web_link(item.url)
    }
  end

  defp web_link(url), do: if(Evidence.web_url?(url), do: url)

  defp records(%{scope_mode: "lake", arrivals: read}), do: read.value || []

  defp records(%{scope_mode: "pulls", items: read}) do
    (read.value || [])
    |> Enum.sort_by(& &1.inserted_at, {:desc, DateTime})
    |> Enum.take(50)
    |> Enum.map(&pulled/1)
  end

  defp records(%{impacts: read}), do: read.value || []

  defp stale?(%{scope_mode: "lake", arrivals: read}), do: unavailable?(read)
  defp stale?(%{scope_mode: "pulls", items: read}), do: unavailable?(read)
  defp stale?(assigns), do: unavailable?(assigns.scope_takes) or unavailable?(assigns.impacts)
  defp unavailable?(read), do: read.state in [:stale, :error]

  def scope(assigns) do
    payload = %{
      inputs: Enum.map(DataCatalog.list(), &Map.take(&1, [:name, :key, :description])),
      events: records(assigns),
      mode: assigns.scope_mode,
      take: assigns.scope_take
    }

    assigns =
      assign(assigns,
        payload: Jason.encode!(payload),
        stale?: stale?(assigns),
        riders?: assigns.scope_mode == "riders"
      )

    ~H"""
    <section
      id="inventory-scope"
      class="iv"
      phx-hook="InventoryScope"
      data-scope={@payload}
      data-view={@scope_mode}
      aria-label="Data input visualizer"
    >
      <header class="iv-head">
        <nav aria-label="Data views">
          <.link patch={~p"/inventory?show=lake#inventory-scope"} aria-current={!@riders? && "page"}>
            <Icons.icon name="layers" /> Data lake
          </.link>
          <.link patch={~p"/inventory?show=riders#inventory-scope"} aria-current={@riders? && "page"}>
            <Icons.icon name="activity" /> Take signals
          </.link>
        </nav>
        <form
          :if={@riders? && @scope_take}
          id="inventory-take-form"
          phx-change="scope_take"
          phx-target={@target}
        >
          <label>
            <span>Take</span>
            <select name="take_id" id="inventory-take">
              <option
                :for={take <- @scope_takes.value || []}
                value={take.id}
                selected={take.id == @scope_take}
              >
                {take.title}
              </option>
            </select>
          </label>
        </form>
        <nav :if={!@riders? && @actor} aria-label="Lake collection">
          <.link
            patch={~p"/inventory?show=lake#inventory-scope"}
            aria-current={@scope_mode == "lake" && "page"}
          >Public Lake</.link>
          <.link
            patch={~p"/inventory?show=pulls#inventory-scope"}
            aria-current={@scope_mode == "pulls" && "page"}
          >My pulls</.link>
        </nav>
        <.link
          :if={@riders? && @scope_take}
          navigate={~p"/takes/#{@scope_take}"}
          class="iv-open"
        >Open Take ↗</.link>
      </header>
      <p :if={@stale?} role="status" class="iv-warning">
        The latest records are unavailable.
        <button type="button" phx-click="scope_refresh" phx-target={@target}>Retry</button>
      </p>
      <p :if={@riders? && !@scope_take && !@stale?} role="status" class="iv-warning">
        No published Takes yet. Signals will appear here when a Take has evidence.
      </p>
      <div hidden={@riders? && !@scope_take}>
        <div id="inventory-stage" class="iv-main" phx-update="ignore">
          <div class="iv-plot">
            <div class="iv-tools">
              <span data-status></span>
              <span data-stats></span>
              <button type="button" data-play>Pause</button>
              <button type="button" data-reset>Reset view</button>
            </div>
            <.streams />
            <svg data-scene role="img" aria-label="Evidence by input, oldest to newest"></svg>
            <div class="iv-legend">
              <span>↑ Supports   ↓ Challenges   — No effect</span><span>Drag to rotate</span>
            </div>
          </div>
          <aside class="iv-readout" aria-label="Inspect input">
            <div class="iv-label"><span data-number></span><span data-position></span></div>
            <select data-choose aria-label="Inspect an input"></select>
            <div class="iv-copy">
              <strong data-kind></strong>
              <h3 data-title></h3>
              <p data-detail></p>
              <a data-source target="_blank" rel="noopener noreferrer" hidden>Open source ↗</a>
            </div>
            <footer>
              <button type="button" data-step="-1" aria-label="Previous record">←</button>
              <time data-time></time>
              <button type="button" data-step="1" aria-label="Next record">→</button>
              <button type="button" data-follow>Latest</button>
            </footer>
          </aside>
        </div>
      </div>
      <noscript>Turn on JavaScript to explore the graph. All catalog sources are listed above.</noscript>
    </section>
    """
  end

  defp streams(assigns) do
    ~H"""
    <div class="iv-streams">
      <div class="iv-guide">
        <span data-origins></span>
        <span data-destinations></span>
        <span>Slide to hide a source</span>
      </div>
      <div class="iv-channels" data-channels>
        <svg data-flow aria-hidden="true"></svg>
        <div class="iv-inlets" data-inlets>
          <div :for={i <- 0..5} data-inlet={i} hidden>
            <button type="button" data-site={i}>
              <b aria-hidden="true"></b><span></span><small></small>
            </button>
            <button type="button" role="switch" data-switch={i} aria-checked="true">
              <span></span>
            </button>
          </div>
        </div>
        <p data-empty hidden>No arrivals in this window</p>
      </div>
      <div class="iv-totals" aria-live="polite">
        <div><span data-summary>Showing</span><strong data-count></strong></div>
        <div data-outlets>
          <button :for={i <- 0..3} type="button" data-outlet={i}>
            <span></span><strong></strong>
          </button>
        </div>
      </div>
      <div class="iv-window">
        <span>Look back</span>
        <div>
          <div class="iv-ticks">
            <button
              :for={{label, i} <- Enum.with_index(~w(1h 3h 6h 12h 24h 48h 72h))}
              type="button"
              data-tick={i}
            >{label}</button>
          </div>
          <input
            type="range"
            min="0"
            max="6"
            value="6"
            step="1"
            aria-label="Arrival window"
            data-window
          />
        </div>
      </div>
    </div>
    """
  end
end
