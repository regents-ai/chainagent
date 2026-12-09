defmodule ChainagentWeb.Components.Edition do
  @moduledoc """
  The Feed's second view, the Edition (`docs/prd.md` §6): the slice's items in
  three columns by Jev's label, Hype, Fact and Signal, with the unlabelled under
  them, one card per item; on Yours, the person's chains in a row above, each folding open in place
  to show its dated items. The third view is the Canvas
  (`ChainagentWeb.Components.Canvas`, laid out by
  `ChainagentWeb.Canvas.FeedPicture`), with the chains turned on as layers; the
  fourth the River (`ChainagentWeb.Components.River`), the items as a column
  beside the same chains. The view is in the page's address (`?view=edition`,
  `?view=canvas`, `?view=river`, the last two with the chains on in `layers`)
  and changes by patch, so the slice on screen stays; moving between the Canvas
  and the River keeps the chains on. It is never stored.
  """

  use Phoenix.Component
  use ChainagentWeb, :verified_routes

  alias ChainagentWeb.Components.{Canvas, ChainParts}
  alias ChainagentWeb.TimeZone
  alias Regent.{Icons, Primitives}

  @views [
    %{value: "list", label: "List"},
    %{value: "edition", label: "Edition"},
    %{value: "canvas", label: "Canvas"},
    %{value: "river", label: "River"}
  ]
  @view_names %{"list" => :list, "edition" => :edition, "canvas" => :canvas, "river" => :river}
  @columns [hype: "Hype", fact: "Fact", signal: "Signal"]

  @doc "The view a page's address asks for: the Edition, the Canvas, the River, or the list."
  def view(%{"view" => name}) when is_map_key(@view_names, name),
    do: Map.fetch!(@view_names, name)

  def view(_params), do: :list

  @doc """
  Patches the Feed page at `path` to the view the reader chose on the switch,
  unless it is the one on screen; the Canvas and the River keep the chains on.
  """
  def choose(socket, name, path) do
    view = Map.get(@view_names, name)

    if view in [nil, socket.assigns.view],
      do: socket,
      else:
        Phoenix.LiveView.push_patch(socket,
          to: address(path, view, socket.assigns.layers && Canvas.address(socket.assigns.layers))
        )
  end

  @doc """
  The Feed page at `path` in `view`, with the layers `on` (as the address writes
  them, or nil for the page's own first layers) on the Canvas and the River,
  and the Canvas filling the window when `full?`.
  """
  def address(path, view, on, full? \\ false)
  def address(path, :list, _on, _full?), do: path
  def address(path, :edition, _on, _full?), do: path <> "?" <> URI.encode_query(view: "edition")

  def address(path, view, on, full?) do
    query =
      [view: Atom.to_string(view), layers: on, full: view == :canvas and full? and "1"]
      |> Enum.reject(&(elem(&1, 1) in [nil, false]))

    path <> "?" <> URI.encode_query(query)
  end

  attr :id, :string, required: true
  attr :view, :atom, required: true
  attr :myself, :any, required: true

  @doc "The one control that moves between the list, the Edition, the Canvas and the River."
  def switch(assigns) do
    assigns = assign(assigns, :views, @views)

    ~H"""
    <form id={@id} class="edition-switch" phx-change="view" phx-target={@myself}>
      <Primitives.segmented
        id={"#{@id}-view"}
        label="View"
        name="view"
        phx-hook="MotionTravel"
        options={@views}
        value={Atom.to_string(@view)}
      />
    </form>
    """
  end

  @doc """
  The items in the Edition's columns, Hype, Fact and Signal, each always there,
  then the unlabelled when there are any. `label_of` gives an item's label;
  `shown?` keeps the ones on screen, and each column counts all of its own.
  """
  def by_label(items, label_of, shown? \\ fn _item -> true end) do
    grouped = Enum.group_by(items, &(label_of.(&1) || :none))

    columns =
      for {label, name} <- @columns, do: column(label, name, Map.get(grouped, label, []), shown?)

    case Map.get(grouped, :none, []) do
      [] -> columns
      unlabelled -> columns ++ [column(:none, "No label", unlabelled, shown?)]
    end
  end

  defp column(label, name, items, shown?),
    do: %{label: label, name: name, items: Enum.filter(items, shown?), total: length(items)}

  attr :id, :string, required: true
  attr :columns, :list, required: true, doc: "as `by_label/3` gives them"
  slot :card, required: true, doc: "one item's `<li>`, given the item"

  @doc "The columns side by side, one under another on a phone, and the unlabelled under them."
  def columns(assigns) do
    ~H"""
    <div id={@id} class="edition-columns">
      <section
        :for={column <- @columns}
        id={"#{@id}-#{column.label}"}
        class="edition-column"
        data-label={column.label}
        aria-labelledby={"#{@id}-#{column.label}-title"}
      >
        <h2 id={"#{@id}-#{column.label}-title"} class="edition-column__head">
          <span>{column.name}</span>
          <span id={"#{@id}-#{column.label}-count"} class="edition-column__count">
            <Primitives.figure value={ChainagentWeb.Format.int(length(column.items))} />
            <span :if={length(column.items) != column.total}>
              of <Primitives.figure value={ChainagentWeb.Format.int(column.total)} />
            </span>
          </span>
        </h2>
        <ol :if={column.items != []} class="edition-cards">
          <%= for item <- column.items do %>
            {render_slot(@card, item)}
          <% end %>
        </ol>
        <p :if={column.items == []} class="edition-column__none">
          {if column.total == 0, do: "None", else: "All on their C&E Chains"}
        </p>
      </section>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :chains, :list, required: true, doc: "the person's chains, with `first_on` and `last_on`"
  attr :keeps, :list, required: true, doc: "the slice's keeps on screen"
  attr :open, :any, required: true, doc: "the id of the chain open, :loose, or nil"
  attr :myself, :any, required: true

  @doc """
  The person's chains as a row of tiles, each saying how many of the slice's
  keeps are for it, and Loose last; pressing one folds it open under the row.
  """
  def chain_row(assigns) do
    kept = Enum.reject(assigns.keeps, &(&1.placement == :removed))
    by_chain = Enum.frequencies_by(kept, & &1.chain_id)
    assigns = assign(assigns, by_chain: by_chain)

    ~H"""
    <ul id={@id} class="edition-chains" aria-label="C&E Chains">
      <li :for={chain <- @chains}>
        <button
          id={"#{@id}-#{chain.id}"}
          type="button"
          class="edition-chain"
          aria-expanded={to_string(@open == chain.id)}
          aria-controls={"#{@id}-open"}
          phx-click="open"
          phx-value-chain={chain.id}
          phx-target={@myself}
        >
          <span class="edition-chain__title" title={chain.title}>{chain.title}</span>
          <span class="edition-chain__meta">
            <span>{ChainParts.span(chain.first_on, chain.last_on)}</span>
            <span :if={@by_chain[chain.id]} class="edition-chain__kept">
              +<Primitives.figure value={ChainagentWeb.Format.int(@by_chain[chain.id])} />
            </span>
          </span>
        </button>
      </li>
      <li>
        <button
          id={"#{@id}-loose"}
          type="button"
          class="edition-chain edition-chain--loose"
          aria-expanded={to_string(@open == :loose)}
          aria-controls={"#{@id}-open"}
          phx-click="open"
          phx-value-chain="loose"
          phx-target={@myself}
        >
          <span class="edition-chain__title">Loose</span>
          <span class="edition-chain__meta">
            <Primitives.figure value={ChainagentWeb.Format.int(Map.get(@by_chain, nil, 0))} />
          </span>
        </button>
      </li>
    </ul>
    """
  end

  attr :id, :string, required: true
  attr :chain, :map, required: true, doc: "with its `nodes` and `planes`"
  attr :placed, :any, required: true, doc: "the node ids the slice's keeps placed, as a MapSet"
  attr :myself, :any, required: true

  @doc "A chain folded open: its items on their dated planes, the slice's own marked."
  def open_chain(assigns) do
    assigns = assign(assigns, :nodes, Map.new(assigns.chain.nodes, &{&1.id, &1}))

    ~H"""
    <section id={@id} class="edition-open" aria-labelledby={"#{@id}-title"}>
      <div class="edition-open__head">
        <h2 id={"#{@id}-title"} class="edition-open__title">
          <.link navigate={~p"/chains/#{@chain.id}"}>{@chain.title}</.link>
        </h2>
        <.close myself={@myself} id={"#{@id}-close"} />
      </div>
      <p :if={@chain.planes == []} class="edition-column__none">Nothing on it yet.</p>
      <ol :if={@chain.planes != []} class="edition-planes">
        <li :for={plane <- @chain.planes} class="edition-plane">
          <h3 class="edition-plane__on">{ChainParts.plane_name(plane.on)}</h3>
          <ul class="edition-plane__nodes">
            <li
              :for={node_id <- plane.node_ids}
              id={"#{@id}-node-#{node_id}"}
              class="edition-node"
              data-placed={MapSet.member?(@placed, node_id)}
            >
              <.link navigate={~p"/chains/#{@chain.id}?#{[node: node_id]}"}>
                {(@nodes[node_id] && ChainParts.label(@nodes[node_id])) || "Node"}
              </.link>
              <span :if={@nodes[node_id]} class="edition-node__kind">
                {ChainParts.kind(@nodes[node_id].kind)}
              </span>
              <Primitives.status
                :if={MapSet.member?(@placed, node_id)}
                id={"#{@id}-node-#{node_id}-new"}
                tone="success"
              >
                New
              </Primitives.status>
            </li>
          </ul>
        </li>
      </ol>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :keeps, :list, required: true, doc: "the slice's loose keeps on screen"

  attr :time_zone, :string,
    required: true,
    doc: "the reader's, as `ChainagentWeb.TimeZone` gives it"

  attr :myself, :any, required: true

  @doc "Loose folded open: the slice's keeps for no chain yet, each with the day it was kept."
  def open_loose(assigns) do
    ~H"""
    <section id={@id} class="edition-open" aria-labelledby={"#{@id}-title"}>
      <div class="edition-open__head">
        <h2 id={"#{@id}-title"} class="edition-open__title">Loose</h2>
        <.close myself={@myself} id={"#{@id}-close"} />
      </div>
      <p :if={@keeps == []} class="edition-column__none">None</p>
      <ul :if={@keeps != []} class="edition-plane__nodes">
        <li :for={keep <- @keeps} id={"#{@id}-keep-#{keep.id}"} class="edition-node">
          <.link navigate={~p"/sources/#{keep.source.id}"}>{keep.source.title}</.link>
          <span class="edition-node__kind">
            {TimeZone.date(keep.inserted_at, @time_zone)} · {ChainParts.publisher(keep.source)}
          </span>
        </li>
      </ul>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :myself, :any, required: true

  defp close(assigns) do
    ~H"""
    <Primitives.button
      id={@id}
      type="button"
      variant="quiet"
      arrow={false}
      phx-click="open"
      phx-value-chain=""
      phx-target={@myself}
    >
      <Icons.icon name="x" />Close
    </Primitives.button>
    """
  end
end
