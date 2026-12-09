defmodule ChainagentWeb.Components.Canvas do
  @moduledoc """
  The canvas a chain's page and the Feed draw (`docs/prd.md` §6): time down the
  page, a lane for each layer on, side by side in the order of the Layers list,
  laid out by `ChainagentWeb.Canvas`. Every card is a real link, in date order
  on the page, so the keyboard and a screen reader meet them in that order; the
  lines are a picture behind them, hidden from assistive tech, which reads each
  card's own words. Each layer wears its chain colour (`data-tone`, 1 to 8, the
  chain a page is about in ink) on its cards, its spine and its lines; its
  stance still shows without colour, in its line and its mark. The Lake's items
  on none of the lanes on are dots beneath them, each a link to its item. A
  market's price runs down a quiet track left of the lanes, each row's figure
  beside it, named Price over its venue's name, a link to the market there;
  the Timeline gives the same prices in words. Each Series runs down a track of
  its own between them, named by its title, a link to its node like its card,
  in its reading's colour and line, the sentence of its move its name.

  The Canvas hook (`assets/js/hooks/canvas.ts`) pans and zooms the whole
  picture by its transform, keeps the lane names and the dates in view at its
  edges, and says how near the reader is (`data-detail`): far, the cards are
  blocks of their colour; middle, a title; near, a title, where it came from and
  Jev's reason. Its controls float in a corner; Fit and the first view bring
  everything on into the room the controls and the Layers panel leave. With
  `full` the canvas fills the window, and Close or Escape returns. Without the
  hook the canvas stays hidden and the page's list stands alone.

  `layers/1` is the Layers panel, floating over the canvas at its right, or a
  sheet from the foot on a phone, opened from the Layers control.
  """

  use Phoenix.Component

  alias Chainagent.Research.MarketPrice
  alias ChainagentWeb.Components.Shell
  alias Phoenix.LiveView.JS
  alias Regent.Icons

  # How a lane or a layer leaves when it is turned off: as it came, faded and
  # lifted, in the time the stylesheet gives it.
  @leave {"canvas-leave", "canvas-in", "canvas-out"}

  attr :id, :string, required: true
  attr :picture, :map, required: true, doc: "as `ChainagentWeb.Canvas.layout/3` gives it"
  attr :title, :string, default: "Canvas"
  attr :focus, :string, default: nil, doc: "the key of the card to stand in the middle at first"

  attr :still, :boolean,
    default: false,
    doc: "a still picture: it fits, and the page scrolls past it"

  attr :full, :boolean, default: false, doc: "whether it fills the window"
  attr :expand, :string, default: nil, doc: "the address with the canvas filling the window"
  attr :close, :string, default: nil, doc: "the address with the canvas back in the page"
  attr :class, :string, default: nil
  slot :layers, doc: "the Layers panel (`layers/1`)"
  slot :note, doc: "a few words under the picture, such as that it was cut short"

  def canvas(assigns) do
    ~H"""
    <section
      id={@id}
      class={["canvas", @class]}
      aria-labelledby={"#{@id}-title"}
      phx-hook="Canvas"
      phx-mounted={JS.ignore_attributes(["data-ready", "data-detail", "data-dragging", "data-panel"])}
      data-width={@picture.width}
      data-height={@picture.height}
      data-bounds={bounds(@picture.bounds)}
      data-lanes={Enum.map_join(@picture.lanes, " ", & &1.key)}
      data-focus={@focus}
      data-still={to_string(@still)}
      data-full={to_string(@full)}
      style={@still && "--canvas-h: #{@picture.height}"}
    >
      <h2 id={"#{@id}-title"} class="visually-hidden">{@title}</h2>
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
          <.series_line :for={track <- @picture.series} id={@id} picture={@picture} track={track} />
          <div
            :if={@picture.head}
            id={"#{@id}-head"}
            class="canvas-head"
            style={"left: #{@picture.head.x}px; top: #{@picture.head.y}px"}
          >
            <span class="canvas-head__kicker">Claim</span>
            <span class="canvas-head__text" title={@picture.head.text}>{@picture.head.text}</span>
          </div>
          <.card :for={card <- @picture.cards} id={@id} card={card} />
          <.dot :for={dot <- @picture.dots} id={@id} dot={dot} />
        </div>
        <ol class="canvas__rows" aria-hidden="true">
          <li
            :for={row <- @picture.rows}
            id={"#{@id}-row-#{row.key}"}
            class="canvas__row"
            data-canvas-row
            data-y={row.y}
            phx-mounted={JS.ignore_attributes(["style"])}
          >
            {row.label}
          </li>
        </ol>
        <ul class="canvas__lanes" aria-label="Lanes">
          <li
            :if={@picture.price}
            id={"#{@id}-lane-price"}
            class="canvas__lane canvas__lane--price"
            data-canvas-lane
            data-x={@picture.price.x}
            data-w={@picture.price.w}
            data-tone="quiet"
            phx-mounted={JS.ignore_attributes(["style"])}
          >
            <span class="canvas__lane-name">
              <Icons.icon name="chart-line" />
              <span class="canvas__lane-title">Price</span>
            </span>
            <a
              href={@picture.price.url}
              class="canvas__lane-owner canvas__price-venue"
              target="_blank"
              rel="noopener noreferrer"
            >
              {@picture.price.venue}
            </a>
          </li>
          <li
            :for={track <- @picture.series}
            id={"#{@id}-lane-#{track.key}"}
            class="canvas__lane canvas__lane--series"
            data-canvas-lane
            data-x={track.x}
            data-w={track.w}
            data-reading={track.reading}
            phx-mounted={JS.ignore_attributes(["style"])}
          >
            <.card_link link={track.link} class="canvas__lane-name">
              <Icons.icon name="chart-line" />
              <span class="canvas__lane-title" title={track.title}>{track.title}</span>
            </.card_link>
          </li>
          <li
            :for={lane <- @picture.lanes}
            id={"#{@id}-lane-#{lane.key}"}
            class="canvas__lane"
            data-canvas-lane
            data-x={lane.x}
            data-w={lane.w}
            data-tone={lane.tone}
            data-line={lane.line}
            phx-mounted={JS.ignore_attributes(["style"])}
            phx-remove={JS.transition(leave(), time: 200)}
          >
            <.lane_name id={"#{@id}-lane-#{lane.key}"} lane={lane} />
          </li>
        </ul>
      </div>
      <div :if={!@still} class="canvas__tools" data-canvas-tools role="group" aria-label="View">
        <button type="button" class="canvas__tool" data-canvas-zoom="out" aria-label="Zoom out">
          <Icons.icon name="minus" />
        </button>
        <button type="button" class="canvas__tool" data-canvas-zoom="in" aria-label="Zoom in">
          <Icons.icon name="plus" />
        </button>
        <button type="button" class="canvas__tool canvas__tool--word" data-canvas-zoom="fit">
          Fit
        </button>
        <button
          :if={@layers != []}
          id={"#{@id}-layers-toggle"}
          type="button"
          class="canvas__tool canvas__tool--word canvas__tool--gap"
          data-canvas-panel-toggle
          aria-controls={"#{@id}-panel"}
          phx-mounted={JS.ignore_attributes(["aria-expanded"])}
        >
          <Icons.icon name="layers" /> Layers
        </button>
        <.link
          :if={@expand && !@full}
          id={"#{@id}-expand"}
          patch={@expand}
          class="canvas__tool canvas__tool--gap"
          aria-label="Expand"
        >
          <Icons.icon name="maximize-2" />
        </.link>
        <.link
          :if={@close && @full}
          id={"#{@id}-close"}
          patch={@close}
          class="canvas__tool canvas__tool--word canvas__tool--gap"
          data-canvas-close
          aria-keyshortcuts="Escape"
        >
          <Icons.icon name="minimize-2" /> Close
        </.link>
      </div>
      <div
        :if={@layers != []}
        id={"#{@id}-panel"}
        class="canvas__panel"
        data-canvas-panel
        phx-mounted={JS.ignore_attributes(["data-sheet"])}
      >
        {render_slot(@layers)}
      </div>
      <p :if={@note != []} class="canvas__note">{render_slot(@note)}</p>
    </section>
    """
  end

  defp bounds(%{x: x, y: y, w: w, h: h}), do: "#{x} #{y} #{w} #{h}"

  attr :id, :string, required: true
  attr :lane, :map, required: true

  defp lane_name(%{lane: %{href: href}} = assigns) when is_binary(href) do
    ~H"""
    <.link navigate={@lane.href} class="canvas__lane-name">
      <Icons.icon :if={@lane.mark} name={@lane.mark} />
      <span class="canvas__lane-title" title={@lane.title}>{@lane.title}</span>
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
      <span class="canvas__lane-title" title={@lane.title}>{@lane.title}</span>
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
      data-h={@card.h}
      data-importance={@card[:importance]}
      data-tone={@card.tone}
      data-label={@card[:label]}
      data-kind={@card[:kind]}
      data-line={@card[:line]}
      data-reading={@card[:reading]}
      data-selected={to_string(@card[:selected] == true)}
      style={"left: #{@card.x}px; top: #{@card.y}px; block-size: #{@card.h}px"}
      phx-remove={JS.transition(leave(), time: 200)}
    >
      <.card_link link={@card.link} class="canvas-card__link">
        <span class="canvas-card__title" title={@card.title}>
          <Icons.icon name={@card.mark} />
          <span>{@card.title}</span>
          <span :if={@card[:reading_word]} class="canvas-card__reading">{@card.reading_word}</span>
        </span>
        <span class="canvas-card__meta">
          <span class="canvas-card__kicker">{@card.kicker}</span>
          <span :if={@card[:sentence]} class="canvas-card__sentence">{@card.sentence}</span>
          <span :if={@card[:reason]} class="canvas-card__reason" title={@card.reason}>{@card.reason}</span>
          <span :if={@card[:origin]} class="canvas-card__origin">{@card.origin}</span>
          <span :if={@card[:when]}>{@card.when}</span>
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

  defp leave, do: @leave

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

  defp card_link(%{link: {:click, event, id, target}} = assigns) do
    assigns = assign(assigns, event: event, id: id, target: target)

    ~H"""
    <button
      type="button"
      class={@class}
      phx-click={@event}
      phx-value-id={@id}
      phx-target={@target}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  attr :id, :string, required: true
  attr :dot, :map, required: true

  # One of the Lake's items: a dot that is a link to it, named by its title,
  # with a small card of it on hover and focus.
  defp dot(assigns) do
    ~H"""
    <.link
      id={"#{@id}-dot-#{@dot.key}"}
      navigate={@dot.href}
      class="canvas-dot"
      data-canvas-dot
      data-label={@dot.label}
      style={"left: #{@dot.x}px; top: #{@dot.y}px"}
      aria-label={@dot.title}
    >
      <span class="canvas-dot__card" aria-hidden="true">
        <span class="canvas-dot__title">{@dot.title}</span>
        <span class="canvas-dot__meta">
          <span :if={@dot.origin}>{@dot.origin}</span>
          <span :if={@dot.when}>{@dot.when}</span>
        </span>
      </span>
    </.link>
    """
  end

  attr :id, :string, required: true
  attr :picture, :map, required: true

  # The picture behind the cards: the rule above each row, then each lane on in
  # its colour, its spine and its lines with their words, as one group that
  # comes and goes with the lane.
  defp lines(assigns) do
    ~H"""
    <svg
      class="canvas__lines"
      width={@picture.width}
      height={@picture.height}
      viewBox={"0 0 #{@picture.width} #{@picture.height}"}
      aria-hidden="true"
    >
      <line
        :for={row <- tl_or_empty(@picture.rows)}
        class="canvas__rule"
        x1="0"
        x2={@picture.width}
        y1={row.y}
        y2={row.y}
      />
      <g :if={@picture.price} id={"#{@id}-price"} class="canvas__price" data-tone="quiet">
        <line
          :for={x <- [@picture.price.x, @picture.price.x + @picture.price.line_w]}
          class="canvas__price-edge"
          x1={x}
          x2={x}
          y1={@picture.price.y}
          y2={@picture.price.y + @picture.price.h}
        />
        <path class="canvas__price-line" d={@picture.price.d} />
        <g :for={point <- @picture.price.points} data-canvas-price={point.key}>
          <circle class="canvas__price-point" cx={point.x} cy={point.y} r="3" />
          <text
            class="canvas__price-figure"
            x={@picture.price.x + @picture.price.line_w + 6}
            y={point.y}
          >
            {MarketPrice.figure(point.value, @picture.price[:unit] || :percent)}
          </text>
        </g>
      </g>
      <g
        :for={lane <- @picture.lanes}
        id={"#{@id}-lines-#{lane.key}"}
        class="canvas__lane-lines"
        data-tone={lane.tone}
        phx-remove={JS.transition(leave(), time: 200)}
      >
        <marker
          id={"#{@id}-arrow-#{lane.key}"}
          viewBox="0 0 8 8"
          refX="7"
          refY="4"
          markerWidth="7"
          markerHeight="7"
          orient="auto"
        >
          <path d="M0 0 L8 4 L0 8 z" class="canvas__arrow" />
        </marker>
        <line
          :if={lane.spine}
          class="canvas__spine"
          data-line={lane.line}
          x1={lane.spine.x}
          x2={lane.spine.x}
          y1={lane.spine.y1}
          y2={lane.spine.y2}
        />
        <path
          :for={route <- lane.routes}
          class="canvas__line"
          data-relation={route.relation}
          data-reading={route[:reading]}
          data-line={route.line}
          d={route.d}
          marker-end={route.arrow && "url(##{@id}-arrow-#{lane.key})"}
        />
        <g
          :for={route <- lane.routes}
          :if={route.word}
          class="canvas__word"
          data-canvas-word
          data-reading={route[:reading]}
        >
          <rect x={route.word.x} y={route.word.y} width={route.word.w} height={route.word.h} rx="4" />
          <text x={route.word.x + div(route.word.w, 2)} y={route.word.y + div(route.word.h, 2)}>
            {route.word.text}
          </text>
        </g>
      </g>
    </svg>
    """
  end

  defp tl_or_empty([]), do: []
  defp tl_or_empty([_first | rest]), do: rest

  attr :id, :string, required: true
  attr :picture, :map, required: true
  attr :track, :map, required: true

  # One Series' line down its track, a picture of its own named by the sentence
  # of its move: the track's edges, the line out of its card in its reading's
  # colour, line and weight, a point on each row it has a close for, its start
  # figure, and its latest figure with the move under it.
  defp series_line(assigns) do
    ~H"""
    <svg
      id={"#{@id}-series-#{@track.key}"}
      class="canvas__series"
      data-reading={@track.reading}
      data-importance={@track.importance}
      width={@picture.width}
      height={@picture.height}
      viewBox={"0 0 #{@picture.width} #{@picture.height}"}
      role="img"
      aria-labelledby={"#{@id}-series-#{@track.key}-name"}
    >
      <title id={"#{@id}-series-#{@track.key}-name"}>{@track.sentence}</title>
      <line
        :for={x <- [@track.x, @track.x + @track.line_w]}
        class="canvas__price-edge"
        x1={x}
        x2={x}
        y1={@track.y}
        y2={@track.y + @track.h}
      />
      <path class="canvas__series-line" d={@track.d} />
      <circle
        :for={point <- @track.points}
        class="canvas__series-point"
        data-canvas-series={point.key}
        cx={point.x}
        cy={point.y}
        r="3"
      />
      <text :if={@track.from} class="canvas__series-start" x={@track.from.x} y={@track.from.y}>
        {MarketPrice.figure(@track.from.value, @track[:unit] || :percent)}
      </text>
      <text class="canvas__series-figure" x={@track.to.x} y={@track.to.y}>
        {MarketPrice.figure(@track.to.value, @track[:unit] || :percent)}
      </text>
      <text class="canvas__series-move" x={@track.to.x} y={@track.to.y + 13}>{@track.move}</text>
    </svg>
    """
  end

  attr :id, :string, required: true

  attr :groups, :list,
    required: true,
    doc:
      "each `%{key, title, layers}`, each layer `%{key, title, mark, tone, line, on?}`, in the list's order"

  attr :myself, :any, required: true
  attr :event, :string, default: "layer"
  attr :all, :string, default: "layers", doc: "the event All and None send, with `to`"

  attr :popover, :string,
    default: nil,
    doc:
      "the id of the pop-over it opens in, which Close hides; nil in a canvas, whose hook closes it"

  @doc """
  The Layers panel: how many are on, All and None, then each layer in groups,
  its row in its chain colour with its mark and its line. Each press changes the
  page's address, so the same layers open again from it. It sits in a canvas
  (`canvas/1`), or in the River's pop-over (`ChainagentWeb.Components.River`).
  """
  def layers(assigns) do
    shown = Enum.flat_map(assigns.groups, & &1.layers)
    assigns = assign(assigns, on: Enum.count(shown, & &1.on?), total: length(shown))

    ~H"""
    <section id={@id} class="canvas-layers" aria-labelledby={"#{@id}-title"}>
      <div class="canvas-layers__top">
        <h2 id={"#{@id}-title"} class="canvas-layers__title">Layers</h2>
        <span class="canvas-layers__count">{@on} of {@total}</span>
        <div :if={@total > 0} class="canvas-layers__all" role="group" aria-label="Every layer">
          <button
            id={"#{@id}-all"}
            type="button"
            class="canvas-layers__pick"
            phx-click={@all}
            phx-value-to="all"
            phx-target={@myself}
          >
            All
          </button>
          <button
            id={"#{@id}-none"}
            type="button"
            class="canvas-layers__pick"
            phx-click={@all}
            phx-value-to="none"
            phx-target={@myself}
          >
            None
          </button>
        </div>
        <button
          type="button"
          class="canvas-layers__close"
          data-canvas-panel-close={is_nil(@popover)}
          popovertarget={@popover}
          popovertargetaction={@popover && "hide"}
          aria-label="Close layers"
        >
          <Icons.icon name="x" />
        </button>
      </div>
      <p :if={@total == 0} class="canvas-layers__none">None</p>
      <div :for={group <- @groups} id={"#{@id}-group-#{group.key}"} class="canvas-layers__group">
        <h3 class="canvas-layers__head">{group.title}</h3>
        <ul class="canvas-layers__list">
          <li :for={layer <- group.layers}>
            <button
              id={"#{@id}-#{layer.key}"}
              type="button"
              class="canvas-layer"
              data-tone={layer.tone}
              data-line={layer.line}
              aria-pressed={to_string(layer.on?)}
              phx-click={@event}
              phx-value-layer={layer.key}
              phx-target={@myself}
            >
              <span class="canvas-layer__mark"><Icons.icon name={layer.mark} /></span>
              <span class="canvas-layer__words">
                <span class="canvas-layer__name" title={layer.title}>{layer.title}</span>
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
