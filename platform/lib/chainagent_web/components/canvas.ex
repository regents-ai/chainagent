defmodule ChainagentWeb.Components.Canvas do
  @moduledoc """
  The canvas a chain's page and the Feed draw (`docs/prd.md` §6): time down the
  page, lanes side by side, laid out by `ChainagentWeb.Canvas`. Every card is a
  real link, in date order on the page, so the keyboard and a screen reader meet
  them in that order; the lines are a picture behind them, hidden from assistive
  tech, which reads each card's own words. The Canvas hook
  (`assets/js/hooks/canvas.ts`) pans and zooms the whole picture by its
  transform, keeps the lane names and the dates in view at its edges, and says
  how near the reader is (`data-detail`): far, the cards are dots with their
  mark; middle, a title; near, a title, where it came from and Jev's reason.
  Without the hook the canvas stays hidden and the page's list stands alone.

  `layers/1` is the list of layers a reader turns on and off, each told apart by
  its mark and its line as well as its colour.
  """

  use Phoenix.Component

  alias ChainagentWeb.Components.Shell
  alias Phoenix.LiveView.JS
  alias Regent.Icons

  # Each relation's word on its line, as the node it leaves says it.
  @words %{led_to: "led to", supports: "supports", contradicts: "contradicts", related: "related"}

  attr :id, :string, required: true
  attr :picture, :map, required: true, doc: "as `ChainagentWeb.Canvas.layout/3` gives it"
  attr :title, :string, default: "Canvas"
  attr :focus, :string, default: nil, doc: "the key of the card to stand in the middle at first"

  attr :still, :boolean,
    default: false,
    doc: "a still picture: it fits, and the page scrolls past it"

  attr :class, :string, default: nil
  slot :note, doc: "a few words under the picture, such as that it was cut short"

  def canvas(assigns) do
    ~H"""
    <section
      id={@id}
      class={["canvas", @class]}
      aria-labelledby={"#{@id}-title"}
      phx-hook="Canvas"
      phx-mounted={JS.ignore_attributes(["data-ready", "data-detail", "data-dragging"])}
      data-width={@picture.width}
      data-height={@picture.height}
      data-lanes={Enum.map_join(@picture.lanes, " ", & &1.key)}
      data-focus={@focus}
      data-still={to_string(@still)}
      style={@still && "--canvas-h: #{@picture.height}"}
    >
      <h2 id={"#{@id}-title"} class={["canvas__title", @still && "visually-hidden"]}>{@title}</h2>
      <div
        id={"#{@id}-stage"}
        class="canvas__stage"
        data-canvas-stage
        tabindex={if @still, do: nil, else: "0"}
        aria-label={if @still, do: nil, else: "#{@title}, arrows move, plus and minus zoom"}
        aria-keyshortcuts={if @still, do: nil, else: "ArrowUp ArrowDown ArrowLeft ArrowRight + - 0"}
      >
        <div
          id={"#{@id}-world"}
          class="canvas__world"
          data-canvas-world
          style={"inline-size: #{@picture.width}px; block-size: #{@picture.height}px"}
          phx-mounted={JS.ignore_attributes(["style"])}
        >
          <.lines id={@id} picture={@picture} />
          <.card :for={card <- @picture.cards} id={@id} card={card} />
        </div>
        <ol class="canvas__rows" aria-hidden="true">
          <li
            :for={row <- @picture.rows}
            id={"#{@id}-row-#{row.key}"}
            class="canvas__row"
            data-canvas-row
            data-y={row.y}
            data-h={row.h}
            phx-mounted={JS.ignore_attributes(["style"])}
          >
            {row.label}
          </li>
        </ol>
        <ul class="canvas__lanes" aria-label="Lanes">
          <li
            :for={lane <- @picture.lanes}
            id={"#{@id}-lane-#{lane.key}"}
            class="canvas__lane"
            data-canvas-lane
            data-x={lane.x}
            data-w={lane.w}
            data-line={lane.line}
            style={"--tone: #{lane.tone}"}
            phx-mounted={JS.ignore_attributes(["style"])}
          >
            <.lane_name id={"#{@id}-lane-#{lane.key}"} lane={lane} />
          </li>
        </ul>
        <div :if={!@still} class="canvas__tools" role="group" aria-label="Zoom">
          <button type="button" class="canvas__tool" data-canvas-zoom="out" aria-label="Zoom out">
            <Icons.icon name="minus" />
          </button>
          <button type="button" class="canvas__tool" data-canvas-zoom="in" aria-label="Zoom in">
            <Icons.icon name="plus" />
          </button>
          <button type="button" class="canvas__tool canvas__tool--word" data-canvas-zoom="fit">
            Fit
          </button>
        </div>
      </div>
      <p :if={@note != []} class="canvas__note">{render_slot(@note)}</p>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :lane, :map, required: true

  defp lane_name(%{lane: %{href: href}} = assigns) when is_binary(href) do
    ~H"""
    <.link navigate={@lane.href} class="canvas__lane-name">
      <Icons.icon :if={@lane.mark} name={@lane.mark} />
      <span class="canvas__lane-title">{@lane.title}</span>
    </.link>
    <span :if={@lane[:owner]} class="canvas__lane-owner">
      <Shell.person_name id={"#{@id}-owner"} person={@lane.owner} />
    </span>
    """
  end

  defp lane_name(assigns) do
    ~H"""
    <span class="canvas__lane-name">
      <Icons.icon :if={@lane.mark} name={@lane.mark} />
      <span class="canvas__lane-title">{@lane.title}</span>
    </span>
    """
  end

  attr :id, :string, required: true
  attr :card, :map, required: true

  # One card: a link to what it shows, and, on a chain card, the press that opens
  # the chain it refers to as its own layer.
  defp card(assigns) do
    ~H"""
    <div
      id={"#{@id}-card-#{@card.key}"}
      class="canvas-card"
      data-canvas-card
      data-x={@card.x}
      data-y={@card.y}
      data-label={@card[:label]}
      data-kind={@card[:kind]}
      data-line={@card[:line]}
      data-selected={to_string(@card[:selected] == true)}
      style={"left: #{@card.x}px; top: #{@card.y}px; --tone: #{@card.tone}"}
    >
      <.card_link link={@card.link} class="canvas-card__link">
        <span class="canvas-card__dot" aria-hidden="true"><Icons.icon name={@card.mark} /></span>
        <span class="canvas-card__body">
          <span class="canvas-card__kicker">
            <Icons.icon name={@card.mark} />
            <span>{@card.kicker}</span>
            <span :if={@card[:reason]} class="canvas-card__reason">· {@card.reason}</span>
          </span>
          <span class="canvas-card__title">{@card.title}</span>
          <span class="canvas-card__meta">
            <span :if={@card[:origin]}>{@card.origin}</span>
            <span :if={@card[:when]}>{@card.when}</span>
          </span>
        </span>
      </.card_link>
      <button
        :if={@card[:toggle]}
        id={"#{@id}-card-#{@card.key}-toggle"}
        type="button"
        class="canvas-card__open"
        aria-pressed={to_string(@card.toggle.on?)}
        phx-click={@card.toggle.event}
        phx-value-layer={@card.toggle.value}
        phx-target={@card.toggle.target}
      >
        {if @card.toggle.on?, do: "Close", else: "Open"}
      </button>
    </div>
    """
  end

  attr :link, :any, required: true
  attr :class, :string, required: true
  slot :inner_block, required: true

  defp card_link(%{link: {:patch, to}} = assigns) do
    assigns = assign(assigns, :to, to)
    ~H|<.link patch={@to} class={@class}>{render_slot(@inner_block)}</.link>|
  end

  defp card_link(%{link: {:navigate, to}} = assigns) do
    assigns = assign(assigns, :to, to)
    ~H|<.link navigate={@to} class={@class}>{render_slot(@inner_block)}</.link>|
  end

  attr :id, :string, required: true
  attr :picture, :map, required: true

  # The picture behind the cards: the rule above each row, each lane's own line,
  # the lines between cards with their word, and the marks of a lane of marks,
  # each joined to its card. Twice over where the shape depends on how near the
  # reader is: to the cards' edges near, to their dots far.
  defp lines(assigns) do
    ~H"""
    <svg
      class="canvas__lines"
      width={@picture.width}
      height={@picture.height}
      viewBox={"0 0 #{@picture.width} #{@picture.height}"}
      aria-hidden="true"
    >
      <defs>
        <marker
          id={"#{@id}-arrow"}
          viewBox="0 0 8 8"
          refX="7"
          refY="4"
          markerWidth="7"
          markerHeight="7"
          orient="auto"
        >
          <path d="M0 0 L8 4 L0 8 z" class="canvas__arrow" />
        </marker>
      </defs>
      <line
        :for={row <- tl_or_empty(@picture.rows)}
        class="canvas__rule"
        x1="0"
        x2={@picture.width}
        y1={row.y}
        y2={row.y}
      />
      <line
        :for={lane <- @picture.lanes}
        :if={lane[:spine]}
        class="canvas__spine"
        data-line={lane.line}
        style={"--tone: #{lane.tone}"}
        x1={lane.spine.x}
        x2={lane.spine.x}
        y1={lane.spine.y1}
        y2={lane.spine.y2}
      />
      <line
        :for={join <- @picture.joins}
        class="canvas__join"
        x1={join.x1}
        x2={join.x2}
        y1={join.y}
        y2={join.y}
      />
      <g class="canvas__near">
        <path
          :for={line <- @picture.lines}
          class="canvas__line"
          data-relation={line.relation}
          d={line.d}
          marker-end={line.relation == :led_to && "url(##{@id}-arrow)"}
        />
        <text
          :for={line <- @picture.lines}
          :if={line.word}
          class="canvas__word"
          x={line.word.x}
          y={line.word.y}
        >
          {Map.fetch!(words(), line.relation)}
        </text>
      </g>
      <g class="canvas__far">
        <path
          :for={line <- @picture.lines}
          class="canvas__line"
          data-relation={line.relation}
          d={line.far}
        />
      </g>
      <%= for lane <- @picture.lanes, lane.kind == :marks, mark <- lane.marks do %>
        <.mark shape={lane.shape} tone={lane.tone} x={mark.x} y={mark.y} />
      <% end %>
    </svg>
    """
  end

  defp words, do: @words
  defp tl_or_empty([]), do: []
  defp tl_or_empty([_first | rest]), do: rest

  attr :shape, :atom, required: true
  attr :tone, :string, required: true
  attr :x, :integer, required: true
  attr :y, :integer, required: true

  defp mark(%{shape: :circle} = assigns),
    do: ~H|<circle class="canvas__mark" style={"--tone: #{@tone}"} cx={@x} cy={@y} r="7" />|

  defp mark(%{shape: :square} = assigns),
    do: ~H"""
    <rect
      class="canvas__mark"
      style={"--tone: #{@tone}"}
      x={@x - 6}
      y={@y - 6}
      width="12"
      height="12"
    />
    """

  defp mark(%{shape: :diamond} = assigns),
    do: ~H"""
    <polygon
      class="canvas__mark"
      style={"--tone: #{@tone}"}
      points={"#{@x},#{@y - 8} #{@x + 8},#{@y} #{@x},#{@y + 8} #{@x - 8},#{@y}"}
    />
    """

  defp mark(%{shape: :triangle} = assigns),
    do: ~H"""
    <polygon
      class="canvas__mark"
      style={"--tone: #{@tone}"}
      points={"#{@x},#{@y - 8} #{@x + 8},#{@y + 6} #{@x - 8},#{@y + 6}"}
    />
    """

  attr :id, :string, required: true

  attr :groups, :list,
    required: true,
    doc: "each `%{key, title, note, layers}`, each layer `%{key, title, mark, tone, line, on?}`"

  attr :myself, :any, required: true
  attr :event, :string, default: "layer"

  @doc """
  The layers a reader turns on and off, in groups; a group's note says when its
  layers start off. Each press changes the page's address, so the same layers
  open again from it.
  """
  def layers(assigns) do
    ~H"""
    <section id={@id} class="canvas-layers" aria-labelledby={"#{@id}-title"}>
      <h2 id={"#{@id}-title"} class="canvas-layers__title">Layers</h2>
      <p :if={@groups == []} class="canvas-layers__none">None</p>
      <div :for={group <- @groups} id={"#{@id}-#{group.key}"} class="canvas-layers__group">
        <h3 class="canvas-layers__head">
          <span>{group.title}</span>
          <span :if={group[:note]} class="canvas-layers__note">{group.note}</span>
        </h3>
        <ul class="canvas-layers__list">
          <li :for={layer <- group.layers}>
            <button
              id={"#{@id}-#{layer.key}"}
              type="button"
              class="canvas-layer"
              data-line={layer.line}
              style={"--tone: #{layer.tone}"}
              aria-pressed={to_string(layer.on?)}
              phx-click={@event}
              phx-value-layer={layer.key}
              phx-target={@myself}
            >
              <span class="canvas-layer__mark"><Icons.icon name={layer.mark} /></span>
              <span class="canvas-layer__words">
                <span class="canvas-layer__name">{layer.title}</span>
                <span :if={layer[:owner]} class="canvas-layer__sub">
                  <Shell.person_name id={"#{@id}-#{layer.key}-owner"} person={layer.owner} />
                </span>
                <span :if={layer[:sub]} class="canvas-layer__sub">{layer.sub}</span>
              </span>
              <span class="canvas-layer__line" aria-hidden="true"></span>
              <span class="canvas-layer__switch" aria-hidden="true"></span>
            </button>
          </li>
        </ul>
      </div>
    </section>
    """
  end

  @doc """
  The layers an address names, from `?layers=`: nil when it names none at all,
  so the page's own first layers stand; otherwise the ids it lists, none when
  it is empty.
  """
  def named(nil), do: nil
  def named(layers), do: layers |> String.split(",", trim: true) |> Enum.uniq()

  @doc "A layer turned on or off in a list of layers on, kept in the order given."
  def toggle(on, key), do: if(key in on, do: List.delete(on, key), else: on ++ [key])

  @doc "The layers on, as an address writes them."
  def address(on), do: Enum.join(on, ",")
end
