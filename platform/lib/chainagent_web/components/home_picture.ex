defmodule ChainagentWeb.Components.HomePicture do
  @moduledoc """
  The homepage's Chain picture (`ChainagentWeb.HomeLive`): the selected chain's nodes,
  the thesis they feed and the Autotakes that act on it, left to right on a wide screen
  and stacked on a narrow one.

  Both views are always in the page. The simple view draws each node as a glass cube on
  a day axis that ends today; the detailed view draws the same nodes as cards, the
  thesis as one list and the Autotakes with the conviction after each change. The root's
  `data-view` picks one in the demo; on the journey's stage the page's chapter does.
  Every node carries `data-node`, `data-side` and its own id in both views, and the
  wires are drawn here, so the whole picture stands without scripts.

  Light flows in, and what it reaches lights up. The newest switched-on node, the
  thesis, the running Autotake and the orb's ring stand lit at rest; every
  switched-on lane carries a stream of tiny lights into its cube; the orb's ring is
  an arc as long as the conviction. The parts that only move are drawn here too,
  unseen at rest: a comet beside each wire with the trace it leaves, the droplet the
  journey's cursor carries, a glow in each cube, a light on each card, row and
  Autotake, and the cursor that sweeps the day axis.
  """

  use Phoenix.Component

  alias ChainagentWeb.Components.ChainParts
  alias ChainagentWeb.HomeWorkbench
  alias Regent.Icons

  @chain_icon "git-branch"

  # The light's spectrum, with each hue's place along a gradient.
  @spectrum [amber: 0, pink: 0.25, violet: 0.5, blue: 0.75, cyan: 1]

  @doc "Everything the picture draws, from the demo's state."
  def build(workbench) do
    summary = HomeWorkbench.summary(workbench)
    start = HomeWorkbench.window_start(workbench)
    days = Date.diff(workbench.today, start)

    nodes =
      workbench
      |> HomeWorkbench.selected_nodes()
      |> Enum.sort_by(&began/1, Date)
      |> Enum.map(&node_lane(&1, start, days, workbench))

    # The newest switched-on node stands lit.
    newest = nodes |> Enum.filter(& &1.on) |> List.last(%{}) |> Map.get(:id)
    nodes = Enum.map(nodes, &Map.put(&1, :lit, &1.id == newest))

    chains =
      if workbench.selected_chain == "core",
        do: Enum.map(HomeWorkbench.feeding_chains(workbench), &chain_lane/1),
        else: []

    lanes = nodes ++ chains

    %{
      chain: workbench.selected_chain,
      lanes: lanes,
      summary: summary,
      autotakes: HomeWorkbench.autotakes(summary),
      figures: [
        {"Nodes", length(lanes), ""},
        {"Readings", Enum.sum_by(lanes, &length(&1.readings || [])), ""},
        {"Changes", workbench.steps, ""},
        {"Conviction", summary.conviction, "%"}
      ],
      history: workbench.history,
      start: HomeWorkbench.short_date(start)
    }
  end

  attr :id, :string, required: true
  attr :picture, :map, required: true, doc: "from `build/1`"

  attr :view, :string,
    default: nil,
    doc: "simple or detailed in the demo; the journey's stage leaves it out and shows both"

  attr :rest, :global

  @doc "The picture, both views in the page."
  def picture(assigns) do
    assigns =
      assign(assigns,
        lanes: assigns.picture.lanes,
        summary: assigns.picture.summary,
        on: Enum.filter(assigns.picture.lanes, & &1.on)
      )

    ~H"""
    <div
      id={@id}
      class="chain-pic"
      data-view={@view}
      data-tone={@summary.tone}
      style={"--level: #{@summary.conviction}; --flow: url(##{@id}-flow); --spark: url(##{@id}-spark)"}
      {@rest}
    >
      <%!-- In the user space of what they paint: the wires' and the ring's 100 by 100 boxes, a sparkline's 60 by 20. --%>
      <svg class="chain-pic__defs" aria-hidden="true" focusable="false">
        <linearGradient
          :for={{name, x2, y2} <- [{"flow", 100, 0}, {"spark", 60, 0}, {"arc", 0, 100}]}
          id={"#{@id}-#{name}"}
          gradientUnits="userSpaceOnUse"
          x2={x2}
          y2={y2}
        >
          <stop :for={{hue, at} <- spectrum()} offset={at} class={"chain-pic__hue--#{hue}"} />
        </linearGradient>
      </svg>

      <div class="chain-pic__layer chain-pic__simple" data-layer="simple">
        <p class="chain-pic__label chain-pic__label--chain">C&amp;E Chain</p>
        <p class="chain-pic__label chain-pic__label--thesis">Thesis</p>
        <p class="chain-pic__label chain-pic__label--takes">Autotakes</p>

        <div class="chain-pic__chain">
          <ol class="chain-pic__lanes">
            <li
              :for={lane <- @lanes}
              id={"#{@id}-lane-#{lane.id}"}
              class="chain-pic__lane"
              data-kind={lane.kind}
              data-node={lane.id}
              data-side={lane.side}
              data-latest={lane.latest && "true"}
              data-lit={lane.lit && "true"}
            >
              <label class="chain-pic__name" for={"#{@id}-node-#{lane.id}"}>
                <span class="chain-pic__tag" aria-hidden="true"><Icons.icon name={lane.icon} /></span>
                <span class="chain-pic__title" title={lane.title}>{lane.title}</span>
                <span class="chain-pic__note" title={lane.note}>{lane.note}</span>
              </label>
              <div class="chain-pic__track" style={"--x: #{lane.x}"}>
                <span :if={lane.on} class="chain-pic__stream" aria-hidden="true">
                  <span class="chain-pic__flow"></span>
                </span>
                <span class="chain-pic__line" aria-hidden="true"></span>
                <span
                  :for={drop <- lane.drops}
                  class="chain-pic__drop"
                  style={"--x: #{drop.x}; --age: #{drop.age}"}
                  aria-hidden="true"
                ></span>
                <span :if={lane.kind != :event} class="chain-pic__ride" aria-hidden="true"></span>
                <button
                  id={"#{@id}-node-#{lane.id}"}
                  type="button"
                  class="chain-pic__cube"
                  data-node={lane.id}
                  data-side={lane.side}
                  data-size={lane.size}
                  aria-pressed={lane.kind != :chain && to_string(lane.on)}
                  aria-label={lane.name}
                  {press(lane)}
                >
                  <.cube />
                </button>
              </div>
            </li>
          </ol>
          <p class="chain-pic__axis" aria-hidden="true">
            <span>{@picture.start}</span><span>Today</span>
          </p>
          <span class="chain-pic__cursor" aria-hidden="true"></span>
          <.lane_wires lanes={@lanes} />
          <svg
            class="chain-pic__trunk"
            viewBox="0 0 100 100"
            preserveAspectRatio="none"
            aria-hidden="true"
            focusable="false"
          >
            <path data-wire="trunk" pathLength="100" d="M100 0 C100 55 50 45 50 100" />
          </svg>
        </div>

        <div class="chain-pic__thesis">
          <div class="chain-pic__orb" data-stance={@summary.stance}>
            <span class="chain-pic__liquid" aria-hidden="true"></span>
            <span class="chain-pic__drip" aria-hidden="true"></span>
            <span class="chain-pic__ripple" aria-hidden="true"></span>
            <strong class="chain-pic__level">{@summary.conviction}<small>%</small></strong>
          </div>
          <svg class="chain-pic__ring" viewBox="0 0 100 100" aria-hidden="true" focusable="false">
            <path
              :for={flash <- [false, true]}
              class={["chain-pic__arc", flash && "chain-pic__arc--flash"]}
              d="M50 .6 A49.4 49.4 0 1 1 50 99.4 A49.4 49.4 0 1 1 50 .6"
              pathLength="100"
              stroke={!flash && "url(##{@id}-arc)"}
              stroke-dasharray={"#{@summary.conviction} 100"}
            />
          </svg>
        </div>

        <div class="chain-pic__takes">
          <.take_wires autotakes={@picture.autotakes} />
          <.take_wires autotakes={@picture.autotakes} down />
          <ul class="chain-pic__ends">
            <li
              :for={take <- @picture.autotakes}
              id={"#{@id}-take-#{take.id}"}
              class="chain-pic__end"
              data-autotake={take.id}
              data-running={take.running && "true"}
            >
              <Icons.icon name={if take.running, do: "check", else: "circle"} />
              <span>{take.name}</span>
            </li>
          </ul>
        </div>
      </div>

      <div class="chain-pic__layer chain-pic__detail" data-layer="detailed">
        <dl class="chain-pic__figures">
          <div :for={{label, value, unit} <- @picture.figures} class="chain-pic__figure">
            <dt>{label}</dt>
            <dd>{value}<small :if={unit != ""}>{unit}</small></dd>
          </div>
        </dl>

        <p class="chain-pic__label chain-pic__label--chain">C&amp;E Chain</p>
        <p class="chain-pic__label chain-pic__label--thesis">Thesis</p>
        <p class="chain-pic__label chain-pic__label--takes">Autotakes</p>

        <div class="chain-pic__chain">
          <ul class="chain-pic__cards">
            <li
              :for={lane <- @lanes}
              id={"#{@id}-card-#{lane.id}"}
              class="chain-pic__card"
              data-kind={lane.kind}
              data-node={lane.id}
              data-side={lane.side}
              data-latest={lane.latest && "true"}
              data-lit={lane.lit && "true"}
            >
              <span class="chain-pic__lit" aria-hidden="true"></span>
              <p class="chain-pic__bar">
                <Icons.icon name={lane.icon} />
                <span class="chain-pic__kind">{lane.kind_word}</span>
                <span class="chain-pic__reading">{lane.note}</span>
              </p>
              <div class="chain-pic__body">
                <span class="chain-pic__title" title={lane.title}>{lane.title}</span>
                <span class="chain-pic__pill">{lane.word}</span>
                <%= case lane.kind do %>
                  <% :series -> %>
                    <span class="chain-pic__spark-row">
                      <.spark readings={lane.readings} />
                    </span>
                    <ul class="chain-pic__feed">
                      <li :for={item <- lane.feed} data-side={item.side}>{item.text}</li>
                    </ul>
                  <% :event -> %>
                    <form
                      id={"#{@id}-weight-#{lane.id}"}
                      class="chain-pic__weight"
                      phx-change="set_importance"
                      phx-value-id={lane.id}
                    >
                      <ChainParts.importance_slider
                        id={"#{@id}-importance-#{lane.id}"}
                        name="importance"
                        value={lane.importance}
                        class="chain-pic__range"
                        aria-label={"Importance: #{lane.title}"}
                      />
                    </form>
                  <% :chain -> %>
                    <span class="chain-pic__when">{lane.count}</span>
                <% end %>
              </div>
              <div class="chain-pic__controls">
                <button
                  id={"#{@id}-switch-#{lane.id}"}
                  type="button"
                  class="chain-pic__switch"
                  data-on={to_string(lane.on)}
                  aria-pressed={lane.kind != :chain && to_string(lane.on)}
                  aria-label={lane.name}
                  {press(lane)}
                >
                  <span aria-hidden="true">{switch_word(lane)}</span>
                </button>
                <button
                  :if={lane.custom}
                  id={"#{@id}-remove-#{lane.id}"}
                  type="button"
                  class="chain-pic__remove"
                  phx-click="remove_custom_node"
                  phx-value-id={lane.id}
                  aria-label={"Remove: #{lane.title}"}
                >
                  <Icons.icon name="x" />
                </button>
              </div>
            </li>
          </ul>
          <.lane_wires :for={per_row <- [3, 2]} lanes={@lanes} per_row={per_row} />
          <svg
            class="chain-pic__trunk"
            viewBox="0 0 100 100"
            preserveAspectRatio="none"
            aria-hidden="true"
            focusable="false"
          >
            <path data-wire="trunk" pathLength="100" d="M50 0 L50 100" />
          </svg>
        </div>

        <div class="chain-pic__thesis">
          <article class="chain-pic__policy">
            <span class="chain-pic__lit" aria-hidden="true"></span>
            <header class="chain-pic__policy-head">
              <span>Thesis</span>
              <strong>{@summary.conviction}<small>%</small></strong>
            </header>
            <ol class="chain-pic__rows">
              <li
                :for={lane <- @on}
                id={"#{@id}-row-#{lane.id}"}
                data-node={lane.id}
                data-side={lane.side}
                data-latest={lane.latest && "true"}
              >
                <span class="chain-pic__lit" aria-hidden="true"></span>
                <span class="chain-pic__row-title">{lane.title}</span>
                <span class="chain-pic__row-side">{lane.word} {HomeWorkbench.signed_impact(
                  lane.weight
                )}</span>
              </li>
            </ol>
            <p class="chain-pic__headline">{@summary.headline}</p>
            <footer class="chain-pic__policy-foot">
              {ChainagentWeb.Format.count(length(@on), "node", "nodes")} → {@summary.conviction}% conviction
            </footer>
          </article>
        </div>

        <div class="chain-pic__takes">
          <.take_wires autotakes={@picture.autotakes} rows={[15.5, 50, 84.5]} />
          <.take_wires autotakes={@picture.autotakes} down />
          <ul class="chain-pic__take-cards">
            <li
              :for={take <- @picture.autotakes}
              id={"#{@id}-take-card-#{take.id}"}
              class="chain-pic__take-card"
              data-autotake={take.id}
              data-running={take.running && "true"}
            >
              <span class="chain-pic__lit" aria-hidden="true"></span>
              <p class="chain-pic__take-name">
                <span>{take.name}</span>
                <Icons.icon :if={take.running} name="check" />
              </p>
              <code :if={take.running} class="chain-pic__dsl">{strategy(@summary.dsl)}</code>
            </li>
          </ul>
          <figure class="chain-pic__chart">
            <figcaption>
              <span>Conviction</span><strong>{@summary.conviction}%</strong>
            </figcaption>
            <ol class="chain-pic__bars" aria-hidden="true">
              <li :for={value <- @picture.history} style={"--value: #{value}"}></li>
            </ol>
          </figure>
        </div>
      </div>
    </div>
    """
  end

  # A cube's six faces and the light at its centre, a glow around it and its
  # reflection on the floor. The box turns; the cube around it stays flat, so it can move.
  defp cube(assigns) do
    ~H"""
    <span class="cube" aria-hidden="true">
      <span class="cube__floor"></span>
      <span class="cube__box">
        <span class="cube__face cube__face--back"></span>
        <span class="cube__face cube__face--bottom"></span>
        <span class="cube__face cube__face--left"></span>
        <span class="cube__core"></span>
        <span class="cube__face cube__face--right"></span>
        <span class="cube__face cube__face--top"></span>
        <span class="cube__face cube__face--front"></span>
      </span>
      <span class="cube__glow"></span>
    </span>
    """
  end

  attr :lanes, :list, required: true

  attr :per_row, :integer,
    default: 1,
    doc: "lanes side by side in one row: cards sit three or two to a row"

  # One curved wire from each lane into the thesis. Rows are of equal height, so a lane's
  # wire leaves at its row's middle. The detailed view draws both card layouts; the
  # picture's width picks one.
  defp lane_wires(assigns) do
    per_row = assigns.per_row
    rows = max(div(length(assigns.lanes) + per_row - 1, per_row), 1)

    wires =
      assigns.lanes
      |> Enum.with_index()
      |> Enum.map(fn {lane, index} ->
        y = round1(100 * (div(index, per_row) + 0.5) / rows)
        {lane, "M0 #{y} C55 #{y} 45 50 100 50"}
      end)

    assigns = assign(assigns, :wires, wires)

    ~H"""
    <svg
      class="chain-pic__wires chain-pic__wires--in"
      data-per-row={@per_row}
      viewBox="0 0 100 100"
      preserveAspectRatio="none"
      aria-hidden="true"
      focusable="false"
    >
      <%= for {lane, d} <- @wires do %>
        <path data-wire={lane.id} data-side={lane.side} pathLength="100" d={d} />
        <.comet id={lane.id} d={d} />
      <% end %>
    </svg>
    """
  end

  attr :id, :string, required: true
  attr :d, :string, required: true

  # The one light that runs along a wire, unseen at rest: the faint trace it leaves on
  # the wire, then a wake of sparse dots, a denser tail and a bright head, each a dash
  # on the same path.
  defp comet(assigns) do
    ~H"""
    <path class="chain-pic__trace" data-comet={@id} pathLength="100" d={@d} />
    <path
      :for={part <- ~w(wake tail head)}
      class={"chain-pic__comet chain-pic__comet--#{part}"}
      data-comet={@id}
      pathLength="100"
      d={@d}
    />
    """
  end

  attr :autotakes, :list, required: true
  attr :rows, :list, default: [100 / 6, 50, 500 / 6], doc: "each Autotake's place on the box"
  attr :down, :boolean, default: false, doc: "from the thesis above to Autotakes in a row below"

  # One wire from the thesis out to each Autotake; the running one is lit. Across, the
  # Autotakes stand in a column to the right; down, in a row below.
  defp take_wires(assigns) do
    wires =
      Enum.zip_with(assigns.autotakes, assigns.rows, &{&1, take_path(assigns.down, round1(&2))})

    assigns = assign(assigns, :wires, wires)

    ~H"""
    <svg
      class={[
        "chain-pic__wires",
        if(@down, do: "chain-pic__wires--down", else: "chain-pic__wires--out")
      ]}
      viewBox="0 0 100 100"
      preserveAspectRatio="none"
      aria-hidden="true"
      focusable="false"
    >
      <%= for {take, d} <- @wires do %>
        <path data-wire={take.id} data-running={take.running && "true"} pathLength="100" d={d} />
        <.comet id={take.id} d={d} />
      <% end %>
    </svg>
    """
  end

  defp take_path(true, at), do: "M50 0 C50 55 #{at} 45 #{at} 100"
  defp take_path(false, at), do: "M0 50 C55 50 45 #{at} 100 #{at}"

  attr :readings, :list, required: true

  # A series' readings as a small line, with a dot on the latest one.
  defp spark(assigns) do
    assigns = assign(assigns, :line, sparkline(assigns.readings))

    ~H"""
    <svg class="chain-pic__spark" viewBox="0 0 60 20" aria-hidden="true" focusable="false">
      <path d={@line.d} pathLength="100" />
      <circle cx={@line.cx} cy={@line.cy} r="2" />
    </svg>
    """
  end

  # A series' readings as a 60 × 20 line, oldest at the left, the latest at the right.
  defp sparkline([]), do: %{d: "M2 10 L58 10", cx: 58.0, cy: 10.0}

  defp sparkline(readings) do
    last = length(readings) - 1

    points =
      readings
      |> Enum.with_index()
      |> Enum.map(fn {reading, i} -> {58 - 56 * (last - i) / max(last, 1), 10 - 7 * reading} end)

    {cx, cy} = List.last(points)

    %{
      d: "M" <> Enum.map_join(points, " L", fn {x, y} -> "#{round1(x)} #{round1(y)}" end),
      cx: round1(cx),
      cy: round1(cy)
    }
  end

  defp node_lane(node, start, days, workbench) do
    side = side(node)

    %{
      id: node.id,
      kind: node.kind,
      title: node.title,
      icon: HomeWorkbench.tag_meta(node.tag).icon,
      kind_word: HomeWorkbench.tag_meta(node.tag).label,
      side: side,
      word: side_word(side),
      on: not node.subtracted?,
      custom: node.origin == :custom,
      latest: workbench.last_toggled == node.id,
      weight: node.weight,
      name: "#{node.title}, #{side_word(side)}",
      size: size(node),
      x: x(node, start, days),
      drops: drops(node, start, days),
      note: note(node, workbench.today),
      importance: Map.get(node, :importance),
      readings: Map.get(node, :readings),
      feed: feed(node)
    }
  end

  defp chain_lane(chain) do
    side = chain_side(chain.stance)

    %{
      id: chain.id,
      kind: :chain,
      title: chain.title,
      icon: @chain_icon,
      kind_word: "C&E Chain",
      side: side,
      word: chain_word(chain.stance),
      on: chain.active?,
      custom: false,
      latest: false,
      lit: false,
      weight: chain.impact,
      name: "#{chain.title}, #{HomeWorkbench.signed_impact(chain.impact)}",
      size: chain_size(chain.impact),
      x: 1,
      drops: [],
      note: HomeWorkbench.signed_impact(chain.impact),
      count: "#{Enum.count(chain.nodes, &(not &1.subtracted?))} of #{length(chain.nodes)} on",
      importance: nil,
      readings: nil,
      feed: []
    }
  end

  defp spectrum, do: @spectrum

  # A node's cube switches it off or on; a chain's cube opens that chain.
  defp press(%{kind: :chain, id: id}), do: %{"phx-click" => "select_chain", "phx-value-id" => id}
  defp press(%{id: id}), do: %{"phx-click" => "toggle_node", "phx-value-id" => id}

  # A strategy wraps only between its parts: "max_dd: 10%" keeps its value on its line.
  defp strategy(dsl), do: String.replace(dsl, ": ", ":\u00A0")

  defp switch_word(%{kind: :chain}), do: "Open"
  defp switch_word(%{on: true}), do: "On"
  defp switch_word(%{on: false}), do: "Off"

  defp side(%{subtracted?: true}), do: "off"
  defp side(%{polarity: :bullish}), do: "supports"
  defp side(%{polarity: :bearish}), do: "disputes"
  defp side(%{polarity: :noise}), do: "noise"
  defp side(%{polarity: :risk_cap}), do: "cap"

  defp side_word("off"), do: "Off"
  defp side_word("supports"), do: "Supports"
  defp side_word("disputes"), do: "Disputes"
  defp side_word("noise"), do: "Noise"
  defp side_word("cap"), do: "Risk cap"

  defp chain_side(:supporting), do: "supports"
  defp chain_side(:disputing), do: "disputes"
  defp chain_side(:muted), do: "off"
  defp chain_side(:balanced), do: "cap"

  defp chain_word(:supporting), do: "Supports"
  defp chain_word(:disputing), do: "Disputes"
  defp chain_word(:muted), do: "Off"
  defp chain_word(:balanced), do: "Even"

  defp size(%{kind: :event, importance: importance}) when importance <= 2, do: "s"
  defp size(%{kind: :event, importance: 3}), do: "m"
  defp size(%{kind: :event}), do: "l"
  defp size(%{kind: :series, strength: 1}), do: "s"
  defp size(%{kind: :series, strength: 2}), do: "m"
  defp size(%{kind: :series}), do: "l"

  defp chain_size(impact) when abs(impact) < 4, do: "s"
  defp chain_size(impact) when abs(impact) < 8, do: "m"
  defp chain_size(_impact), do: "l"

  # Where a node sits on the day axis, from 0 at its first day to 1 today. A series
  # runs to today, so its cube sits at the end.
  defp x(%{kind: :event, on: nil}, _start, _days), do: 0
  defp x(%{kind: :event}, _start, days) when not is_number(days) or days <= 0, do: 1
  defp x(%{kind: :event, on: on}, start, days), do: round2(max(Date.diff(on, start), 0) / days)
  defp x(%{kind: :series}, _start, _days), do: 1

  # A series' readings that fall on the axis, the latest under its cube left out. Each
  # sits on its own day; `age` is 0 for the newest and 1 for the oldest shown.
  defp drops(%{kind: :series, readings: [_, _ | _] = readings, since: since}, start, days)
       when is_number(days) and days > 0 do
    span = Date.diff(Date.add(start, days), since)
    last = length(readings) - 1

    shown =
      0..(last - 1)//1
      |> Enum.map(&Date.diff(Date.add(since, round(&1 * span / last)), start))
      |> Enum.filter(&(&1 >= 0))
      |> Enum.map(&(&1 / days))

    count = length(shown)

    shown
    |> Enum.with_index()
    |> Enum.map(fn {x, i} -> %{x: round2(x), age: round2((count - 1 - i) / max(count, 1))} end)
  end

  defp drops(_event, _start, _days), do: []

  defp note(%{kind: :series, feed: feed}, _today) when is_list(feed) do
    case List.last(feed) do
      %{text: text} -> text
      _ -> nil
    end
  end

  defp note(%{kind: :series}, _today), do: nil
  defp note(%{kind: :event, on: on}, today), do: when_label(on, today)

  defp when_label(nil, _today), do: nil
  defp when_label(today, today), do: "Today"
  defp when_label(on, _today), do: HomeWorkbench.short_date(on)

  defp feed(%{kind: :series, feed: feed}) do
    feed
    |> Enum.take(-3)
    |> Enum.map(&%{text: &1.text, side: side(%{subtracted?: false, polarity: &1.polarity})})
  end

  defp feed(_event), do: []

  defp began(%{kind: :event, on: %Date{} = on}), do: on
  defp began(%{kind: :series, since: %Date{} = since}), do: since
  defp began(_node), do: ~D[1970-01-01]

  defp round1(value), do: Float.round(value / 1, 1)
  defp round2(value), do: Float.round(value / 1, 2)
end
