defmodule ChainagentWeb.FeedLive do
  @moduledoc """
  The Feed: for a slice of time, an hour, a day or a week in UTC shown in the
  reader's own zone (`ChainagentWeb.TimeZone`), the items
  people placed on public chains then (`Chainagent.Research.Source` `:feed`),
  ranked by how many people placed each, one person counted once however many
  chains or agents they have, then by the most recent placement. A line under the
  slice says so, and that the rank is not a measure of truth. Each shows Jev's
  label (its reason opens from it), where it came from (the Stream that brought
  it, or a person or agent saving it), how many people and how many public chains
  placed it in the slice, and up to three of those chains. A chain made public
  later counts from when it was published; a private chain is never counted or
  shown.

  It shows as a list, or as the Edition (`ChainagentWeb.Components.Edition`):
  the same items in columns by Jev's label, each with the label's reason
  beside it. The view is in the address and changes by patch, so the slice on
  screen stays.

  Anyone reads it, as nobody in particular. A page is read at a time, and "More"
  adds the next under the ones on screen. An item Jev labels while the page is
  open takes its label in place, as the shell hears it
  (`Chainagent.Research.Source.lake_topic/0`).
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Research
  alias Chainagent.Research.{Lake, Slice}
  alias ChainagentWeb.Components.{ChainParts, Edition}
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
    do:
      {:ok,
       assign(socket, slice: Slice.at(:day, DateTime.utc_now()), items: %Read{}, view: :list)}

  # An item Jev was asked about takes its label, or its state, in place if it
  # is on screen.
  @impl true
  def update(%{labelled: %{id: id} = labelled}, socket) do
    {shown, more} = socket.assigns.items.value || {[], nil}

    shown =
      Enum.map(shown, fn
        %{item: %{id: ^id} = item} = placed -> %{placed | item: Map.merge(item, labelled)}
        placed -> placed
      end)

    {:ok, assign(socket, :items, %{socket.assigns.items | value: {shown, more}})}
  end

  # The shell renders this with every update of its own; the page is read once.
  def update(%{id: id, view: view, time_zone: zone}, socket) do
    socket = assign(socket, id: id, view: view, time_zone: zone)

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

  def handle_event("view", %{"view" => view}, socket),
    do: {:noreply, Edition.choose(socket, view, ~p"/feed")}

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
          The links people placed on public chains, ranked by how many people placed each.
        </:tip>
        <:actions>
          <Edition.switch id="feed-switch" view={@view} myself={@myself} />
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

      <LakeLive.slice_nav id="feed-slice" slice={@slice} time_zone={@time_zone} myself={@myself} />

      <p id="feed-rule" class="feed-rule">
        Ranked by how many people built on it. Not a measure of truth.
      </p>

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

      <ol :if={@view == :list and @shown != []} id="feed-items" class="lake-items feed-items">
        <li :for={placed <- @shown} id={"feed-#{placed.item.id}"} class="lake-item feed-item">
          <div class="lake-item__head">
            <.link navigate={~p"/sources/#{placed.item.id}"} class="lake-item__title">
              {placed.item.title}
            </.link>
            <ChainParts.lake_label
              id={"feed-#{placed.item.id}-label"}
              source={placed.item}
              states
            />
          </div>
          <p :if={placed.item.summary} class="lake-item__summary">{placed.item.summary}</p>
          <p class="lake-item__meta">
            <span>{ChainParts.publisher(placed.item)}</span>
            <span id={"feed-#{placed.item.id}-origin"} class="lake-item__origin">
              <Icons.icon name={ChainParts.origin_icon(placed.item)} />{ChainParts.origin(placed.item)}
            </span>
            <span id={"feed-#{placed.item.id}-people"} class="feed-item__placements">
              <ChainParts.count value={placed.people_count} one="person" many="people" />
            </span>
            <span id={"feed-#{placed.item.id}-chains"}>
              <ChainParts.count value={placed.chain_count} one="public chain" many="public chains" />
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

      <Edition.columns
        :if={@view == :edition and @shown != []}
        id="feed-edition"
        columns={Edition.by_label(@shown, & &1.item.label)}
      >
        <:card :let={placed}>
          <li id={"feed-#{placed.item.id}"} class="edition-card" data-label={placed.item.label}>
            <ChainParts.lake_label
              id={"feed-#{placed.item.id}-label"}
              source={placed.item}
              states
              reason
            />
            <.link navigate={~p"/sources/#{placed.item.id}"} class="edition-card__title">
              {placed.item.title}
            </.link>
            <p class="lake-item__meta">
              <span>{ChainParts.publisher(placed.item)}</span>
              <span id={"feed-#{placed.item.id}-origin"} class="lake-item__origin">
                <Icons.icon name={ChainParts.origin_icon(placed.item)} />{ChainParts.origin(
                  placed.item
                )}
              </span>
            </p>
            <p class="lake-item__meta">
              <span id={"feed-#{placed.item.id}-people"} class="feed-item__placements">
                <ChainParts.count value={placed.people_count} one="person" many="people" />
              </span>
              <span id={"feed-#{placed.item.id}-chains"}>
                <ChainParts.count
                  value={placed.chain_count}
                  one="public chain"
                  many="public chains"
                />
              </span>
            </p>
            <span class="edition-card__chains">
              <.link
                :for={chain <- placed.chains}
                id={"feed-#{placed.item.id}-chain-#{chain.id}"}
                class="edition-chip"
                navigate={~p"/chains/#{chain.id}"}
              >
                {chain.title}
              </.link>
            </span>
          </li>
        </:card>
      </Edition.columns>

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
    do: %{
      item: item,
      people_count: item.people_count,
      chain_count: item.chain_count,
      chains: Map.fetch!(chains, item.id)
    }
end
