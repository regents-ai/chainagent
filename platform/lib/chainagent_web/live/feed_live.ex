defmodule ChainagentWeb.FeedLive do
  @moduledoc """
  The Feed: for a slice of time, an hour, a day or a week in UTC, the items
  people placed on public chains then (`Chainagent.Research.Source` `:feed`), the
  ones the most public chains placed first. Each shows Jev's label, where it came
  from (the Stream that brought it, or a person or agent saving it), how many
  public chains placed it in the slice and up to three of them. A private chain
  is never counted or shown.

  Anyone reads it, as nobody in particular. A page is read at a time, and "More"
  adds the next under the ones on screen. An item Jev labels while the page is
  open takes its label in place, as the shell hears it
  (`Chainagent.Research.Source.lake_topic/0`).
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Research
  alias Chainagent.Research.{Lake, Slice}
  alias ChainagentWeb.Components.ChainParts
  alias ChainagentWeb.{LakeLive, Read}
  alias Regent.{Icons, Primitives}

  @page 24
  @sizes [
    %{value: "hour", label: "Hour"},
    %{value: "day", label: "Day"},
    %{value: "week", label: "Week"}
  ]
  @size_names %{"hour" => :hour, "day" => :day, "week" => :week}

  @impl true
  def mount(socket),
    do: {:ok, assign(socket, slice: Slice.at(:day, DateTime.utc_now()), items: %Read{})}

  # An item Jev labelled takes its label in place if it is on screen.
  @impl true
  def update(%{labelled: %{id: id, label: label}}, socket) do
    {shown, more} = socket.assigns.items.value || {[], nil}

    shown =
      Enum.map(shown, fn
        %{item: %{id: ^id} = item} = placed -> %{placed | item: %{item | label: label}}
        placed -> placed
      end)

    {:ok, assign(socket, :items, %{socket.assigns.items | value: {shown, more}})}
  end

  # The shell renders this with every update of its own; the page is read once.
  def update(%{id: id}, socket) do
    socket = assign(socket, :id, id)

    if socket.assigns.items.generation == 0,
      do: {:ok, read_slice(socket)},
      else: {:ok, socket}
  end

  @impl true
  def handle_event("filter", %{"size" => size}, socket) do
    size = Map.get(@size_names, size, socket.assigns.slice.size)

    if size == socket.assigns.slice.size,
      do: {:noreply, socket},
      else:
        {:noreply,
         socket
         |> assign(:slice, Slice.at(size, LakeLive.latest(socket.assigns.slice)))
         |> read_slice()}
  end

  def handle_event("earlier", _params, socket),
    do: {:noreply, socket |> assign(:slice, Slice.previous(socket.assigns.slice)) |> read_slice()}

  def handle_event("later", _params, socket) do
    if Slice.current?(socket.assigns.slice),
      do: {:noreply, socket},
      else: {:noreply, socket |> assign(:slice, Slice.next(socket.assigns.slice)) |> read_slice()}
  end

  def handle_event("more", _params, socket) do
    {_shown, more} = socket.assigns.items.value
    {:noreply, read_items(socket, more)}
  end

  @impl true
  def render(assigns) do
    {shown, more} = assigns.items.value || {[], nil}
    assigns = assign(assigns, shown: shown, more: more)

    ~H"""
    <article id="feed-page" class="account-page feed-page">
      <.page_head title="Feed">
        <:tip>
          The links people placed on public chains, the most placed first.
        </:tip>
        <:actions>
          <ChainParts.link_button id="feed-lake" navigate={~p"/lake"}>Lake</ChainParts.link_button>
        </:actions>
      </.page_head>

      <form id="feed-filters" class="lake-filters" phx-change="filter" phx-target={@myself}>
        <Primitives.segmented
          id="feed-size"
          label="Slice"
          name="size"
          phx-hook="MotionTravel"
          options={sizes()}
          value={Atom.to_string(@slice.size)}
        />
      </form>

      <LakeLive.slice_nav id="feed-slice" slice={@slice} myself={@myself} />

      <Primitives.notice :if={@items.state in [:error, :stale]} tone="error">
        The Feed couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>

      <Primitives.empty_state
        :if={@items.state in [:ready, :empty] and @shown == []}
        id="feed-empty"
        title="No placements"
      >
        Nothing was placed on a public chain in this {LakeLive.slice_word(@slice.size)}.
      </Primitives.empty_state>

      <ol :if={@shown != []} id="feed-items" class="lake-items feed-items">
        <li :for={placed <- @shown} id={"feed-#{placed.item.id}"} class="lake-item feed-item">
          <div class="lake-item__head">
            <.link navigate={~p"/sources/#{placed.item.id}"} class="lake-item__title">
              {placed.item.title}
            </.link>
            <ChainParts.lake_label id={"feed-#{placed.item.id}-label"} source={placed.item} />
          </div>
          <p :if={placed.item.summary} class="lake-item__summary">{placed.item.summary}</p>
          <p class="lake-item__meta">
            <span>{ChainParts.publisher(placed.item)}</span>
            <span id={"feed-#{placed.item.id}-origin"} class="lake-item__origin">
              <Icons.icon name={origin_icon(placed.item)} />{origin(placed.item)}
            </span>
            <span id={"feed-#{placed.item.id}-placements"} class="feed-item__placements">
              Placed on <ChainParts.count value={placed.placements} one="chain" many="chains" />
            </span>
          </p>
          <span class="chain-cited">
            <span class="chain-cited__label">Chains</span>
            <.link
              :for={chain <- placed.chains}
              id={"feed-#{placed.item.id}-chain-#{chain.id}"}
              navigate={~p"/chains/#{chain.id}"}
            >
              {chain.title}
            </.link>
          </span>
        </li>
      </ol>

      <div :if={@more} class="chain-more">
        <Primitives.button
          id="feed-more"
          type="button"
          variant="secondary"
          phx-click="more"
          phx-target={@myself}
          phx-disable-with="Loading…"
        >
          More
        </Primitives.button>
      </div>
    </article>
    """
  end

  defp sizes, do: @sizes

  # Where an item came from: the Stream that brought it, or a person or agent.
  defp origin(%{stream: %{name: name}}), do: name
  defp origin(_item), do: "Saved link"

  defp origin_icon(%{stream: %{}}), do: "rss"
  defp origin_icon(_item), do: "link"

  defp read_slice(socket), do: socket |> Read.clear(:items) |> read_items(nil)

  # The items on screen, each with the public chains shown for it, and where the
  # next page starts, nil after the last.
  defp read_items(%{assigns: %{slice: slice}} = socket, after_keyset) do
    {shown, _more} = socket.assigns.items.value || {[], nil}
    page = if after_keyset, do: [limit: @page, after: after_keyset], else: [limit: @page]

    Read.now(socket, :items, slice, fn ->
      with {:ok, page} <-
             Research.list_feed(slice.starts_at, slice.ends_at,
               page: page,
               load: [:public_chain_count, :stream]
             ),
           {:ok, chains} <- Lake.placing_chains(page.results) do
        more = if page.more?, do: List.last(page.results).__metadata__.keyset
        {:ok, {shown ++ Enum.map(page.results, &placed(&1, chains)), more}}
      end
    end)
  end

  defp placed(item, chains),
    do: %{item: item, placements: item.placements, chains: Map.fetch!(chains, item.id)}
end
