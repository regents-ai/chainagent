defmodule ChainagentWeb.HomeNetwork do
  @moduledoc """
  The homepage picture: the Workbench's three chains laid out by their own nodes and
  times, in three dimensions.

  Time runs along x, from the earliest node's date on the left to today. Each chain
  has its own plane. An event is a ring fixed at its date, sized by its importance. A
  time series is a line through its readings, from its first date to today, ending on
  a ring sized by its latest reading's strength. Past today each chain ends on its
  output, and the two feeding chains' outputs merge into the conclusion. The server
  places everything once, deterministically, so the canvas and the still draw the same
  picture: the canvas animates it, the still projects it with the resting camera.
  """

  alias ChainagentWeb.HomeWorkbench

  @inks ~w(ground lift axis lit supports disputes)

  @width 760
  @height 320
  @fov 30
  # Points fit inside 96% of the frame.
  @spare 0.96

  @half 5.2
  @planes %{0 => {0.0, 0.0}, 1 => {1.55, -1.5}, 2 => {-1.55, 1.5}}
  @crowd 0.5
  @stagger 0.28
  @swing 0.42
  @output %{x: 6.1, r: 0.26}
  @conclusion %{x: 7.1, r: 0.4}
  @rest %{yaw: 0.42, pitch: 0.24, sway: 0.1, curve: 0.5}
  @axis_end 5.6
  @tick 0.16
  @ticks 4

  @doc "The named inks the picture paints with, as the page's probe lists them."
  def inks, do: @inks

  @doc """
  The picture for the Workbench's core nodes, its feeding chains, its summary and
  today, ready to encode once into the picture's `data-scene`. Every float is rounded
  to three places.
  """
  def scene(core, feeders, summary, %Date{} = today) do
    chains = [
      %{
        id: "core",
        title: HomeWorkbench.chain_label("core"),
        lane: 0,
        impact: nil,
        nodes: core
      }
      | Enum.map(feeders, &Map.take(&1, [:id, :title, :lane, :impact, :nodes]))
    ]

    window = window(chains, today)
    nodes = Enum.flat_map(chains, &chain_nodes(&1, window))
    outputs = Enum.map(chains, &output(&1, summary))
    links = Enum.flat_map(chains, &links(&1, nodes, outputs))
    axis = axis(window, nodes ++ outputs)

    %{
      camera: camera(nodes ++ outputs, axis),
      axis: axis,
      chains: Enum.map(chains, &Map.take(&1, [:id, :title, :lane, :impact])),
      nodes: Enum.map(nodes ++ outputs, &encode/1),
      links: links
    }
  end

  @doc """
  The scene projected for the server's still with the resting camera: what
  `ChainagentWeb.HomeLive` draws in a `0 0 760 320` view box, nodes far to near, and
  where each date label sits in 0..1 of that box.
  """
  def still(%{camera: camera, axis: axis, nodes: nodes, links: links}) do
    view = view(camera)
    by_id = Map.new(nodes, &{&1.id, &1})

    %{
      axes: Enum.map([axis.x, axis.y, axis.z], &still_line(axis.origin, &1, view)),
      ticks: Enum.map(axis.ticks, &still_tick(&1, view)),
      links: Enum.map(links, &still_link(&1, by_id, camera.curve, view)),
      series: for(%{kind: "series"} = node <- nodes, do: still_series(node, view)),
      nodes: nodes |> Enum.map(&still_node(&1, view)) |> Enum.sort_by(& &1.depth, :desc)
    }
  end

  @doc """
  A series' readings as a small line for its Workbench row, in a `0 0 60 20` box, with
  the latest reading's spot.
  """
  def sparkline(readings) do
    last = length(readings) - 1

    points =
      readings
      |> Enum.with_index()
      |> Enum.map(fn {reading, i} -> {58 - 56 * (last - i) / max(last, 1), 10 - 7 * reading} end)

    {cx, cy} = List.last(points)

    %{
      box: "0 0 60 20",
      d: "M" <> Enum.map_join(points, " L", fn {x, y} -> "#{round1(x)} #{round1(y)}" end),
      cx: round1(cx),
      cy: round1(cy)
    }
  end

  # Time

  defp window(chains, today) do
    earliest =
      chains
      |> Enum.flat_map(& &1.nodes)
      |> Enum.map(&first_day/1)
      |> Enum.min(Date, fn -> today end)

    from = if Date.compare(earliest, today) == :lt, do: earliest, else: Date.add(today, -1)
    %{from: from, today: today, days: Date.diff(today, from)}
  end

  defp first_day(%{kind: :event, on: on}), do: on
  defp first_day(%{kind: :series, since: since}), do: since

  defp x(window, date), do: -@half + 2 * @half * Date.diff(date, window.from) / window.days

  # Chains

  defp chain_nodes(%{nodes: nodes} = chain, window) do
    staggered = nodes |> Enum.filter(&(&1.kind == :event)) |> stagger(window)

    tracks =
      nodes
      |> Enum.filter(&(&1.kind == :series))
      |> Enum.with_index()
      |> Map.new(fn {node, k} -> {node.id, k} end)

    Enum.map(nodes, fn
      %{kind: :event} = node -> event(node, chain, Map.fetch!(staggered, node.id), window)
      %{kind: :series} = node -> series(node, chain, Map.fetch!(tracks, node.id), window)
    end)
  end

  # Events of one chain closer than @crowd on x step apart on y, alternating sides.
  defp stagger(events, window) do
    events
    |> Enum.sort_by(& &1.on, Date)
    |> Enum.chunk_while(
      [],
      fn
        node, [last | _] = cluster ->
          if x(window, node.on) - x(window, last.on) < @crowd,
            do: {:cont, [node | cluster]},
            else: {:cont, Enum.reverse(cluster), [node]}

        node, [] ->
          {:cont, [node]}
      end,
      fn cluster -> {:cont, Enum.reverse(cluster), []} end
    )
    |> Enum.flat_map(fn
      [single] ->
        [{single.id, 0.0}]

      cluster ->
        cluster
        |> Enum.with_index()
        |> Enum.map(fn {node, i} -> {node.id, side(i) * @stagger * (div(i, 2) + 1)} end)
    end)
    |> Map.new()
  end

  defp event(node, chain, offset, window) do
    {py, pz} = @planes[chain.lane]

    base(node, chain)
    |> Map.merge(%{
      kind: "event",
      p: [x(window, node.on), py + offset, pz],
      r: 0.15 + 0.035 * node.importance,
      when: HomeWorkbench.short_date(node.on),
      importance: node.importance
    })
  end

  # The k-th series of a chain runs on its own track in the chain's plane: +, −, then
  # further out on each side.
  defp series(node, chain, k, window) do
    {py, pz} = @planes[chain.lane]
    level = div(k, 2)
    track_y = py + side(k) * (0.55 + 0.4 * level)
    track_z = pz + side(k) * (0.35 + 0.35 * level)
    start = x(window, node.since)
    stop = x(window, window.today)
    last = length(node.readings) - 1

    path =
      node.readings
      |> Enum.with_index()
      |> Enum.map(fn {reading, i} ->
        [stop - (stop - start) * (last - i) / max(last, 1), track_y + @swing * reading, track_z]
      end)

    base(node, chain)
    |> Map.merge(%{
      kind: "series",
      p: List.last(path),
      r: 0.12 + 0.03 * node.strength,
      when: "Latest #{HomeWorkbench.short_date(window.today)}",
      strength: node.strength,
      path: path
    })
  end

  defp base(node, chain) do
    %{
      id: node.id,
      lane: chain.lane,
      chain: chain.id,
      tag: node.tag,
      title: node.title,
      effect: node.effect,
      subtracted: node.subtracted?,
      powered: !node.subtracted?,
      ink: if(node.polarity == :bullish, do: "supports", else: "disputes"),
      terminal: false
    }
  end

  defp side(i), do: if(rem(i, 2) == 0, do: 1, else: -1)

  # Outputs: each feeder ends past today on its own plane; the core ends on the conclusion.

  defp output(%{id: "core", lane: lane, nodes: nodes}, summary) do
    %{
      id: "output-core",
      kind: "output",
      p: [@conclusion.x, 0.0, 0.0],
      r: @conclusion.r,
      lane: lane,
      chain: "core",
      tag: nil,
      title: "Conviction #{summary.conviction}% · #{summary.headline}",
      when: nil,
      effect: nil,
      subtracted: false,
      powered: Enum.any?(nodes, &(!&1.subtracted?)),
      ink: tone_ink(summary.tone),
      terminal: true
    }
  end

  defp output(%{id: id, lane: lane, title: title, impact: impact, nodes: nodes}, _summary) do
    {py, pz} = @planes[lane]

    %{
      id: "output-#{id}",
      kind: "output",
      p: [@output.x, py, pz],
      r: @output.r,
      lane: lane,
      chain: id,
      tag: nil,
      title: "#{title} · #{HomeWorkbench.signed_impact(impact)}",
      when: nil,
      effect: nil,
      subtracted: false,
      powered: Enum.any?(nodes, &(!&1.subtracted?)),
      ink: impact_ink(impact),
      terminal: false
    }
  end

  defp tone_ink(:bull), do: "supports"
  defp tone_ink(:bear), do: "disputes"
  defp tone_ink(:neutral), do: "lit"

  defp impact_ink(impact) when impact > 0, do: "supports"
  defp impact_ink(impact) when impact < 0, do: "disputes"
  defp impact_ink(0), do: "lit"

  # Links: a chain's events in date order and on to its output, each series read into
  # its output, and each feeder's output merged into the conclusion.

  defp links(%{id: id, lane: lane} = chain, nodes, outputs) do
    own = Enum.filter(nodes, &(&1.chain == id))
    out = Enum.find(outputs, &(&1.chain == id))

    rails =
      own
      |> Enum.filter(&(&1.kind == "event"))
      |> Enum.sort_by(&hd(&1.p))
      |> Kernel.++([out])
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [a, b] -> link(a, b, "rail", lane, "lit", 1.0) end)

    reads =
      for %{kind: "series"} = node <- own,
          do: link(node, out, "read", lane, node.ink, min(1, node.strength / 3))

    rails ++ reads ++ merge(chain, out, Enum.find(outputs, & &1.terminal))
  end

  defp merge(%{id: "core"}, _out, _conclusion), do: []

  defp merge(%{lane: lane, impact: impact}, out, conclusion) do
    [
      %{
        link(out, conclusion, "merge", lane, impact_ink(impact), min(1, abs(impact) / 12))
        | powered: impact != 0
      }
    ]
  end

  defp link(a, b, kind, lane, ink, strength) do
    %{
      a: a.id,
      b: b.id,
      kind: kind,
      lane: lane,
      ink: ink,
      powered: a.powered and b.powered,
      strength: round3(strength)
    }
  end

  # Axis: below and in front of everything, so its dates sit clear under the picture,
  # with time along x and five dated ticks.

  defp axis(window, nodes) do
    points = Enum.flat_map(nodes, &extent/1)
    oy = (points |> Enum.map(&Enum.at(&1, 1)) |> Enum.min()) - 0.35
    oz = (points |> Enum.map(&Enum.at(&1, 2)) |> Enum.max()) + 0.35
    ox = -@half - 0.4

    ticks =
      for i <- 0..@ticks do
        date = Date.add(window.from, round(window.days * i / @ticks))
        label = if i == @ticks, do: "Now", else: HomeWorkbench.short_date(date)
        %{p: round_all([x(window, date), oy, oz]), label: label}
      end

    %{
      origin: round_all([ox, oy, oz]),
      x: round_all([@axis_end, oy, oz]),
      y: round_all([ox, oy + 0.9, oz]),
      z: round_all([ox, oy, oz - 1.2]),
      tick: @tick,
      ticks: ticks
    }
  end

  # Every point the picture must keep in frame for a node: its ring's reach on each axis
  # and, for a series, its whole line.
  defp extent(%{p: [x, y, z], r: r} = node) do
    [[x - r, y, z], [x + r, y, z], [x, y - r, z], [x, y + r, z], [x, y, z - r], [x, y, z + r]] ++
      Map.get(node, :path, [])
  end

  # Camera: one resting view, far enough back that everything fits.

  defp camera(nodes, axis) do
    tick_points = Enum.flat_map(axis.ticks, &[&1.p, tick_foot(&1.p, 0.45)])

    points =
      Enum.flat_map(nodes, &extent/1) ++ [axis.origin, axis.x, axis.y, axis.z | tick_points]

    {lows, highs} = points |> Enum.zip_with(&Enum.min_max/1) |> Enum.unzip()
    centre = Enum.zip_with(lows, highs, &((&1 + &2) / 2))
    # Perspective draws the far end smaller, so the box's centre sits off the frame's
    # centre: a few steps move the target until the picture is centred on screen.
    target = Enum.reduce(1..4, centre, fn _step, target -> recentre(points, target) end)

    @rest
    |> Map.merge(%{target: target, distance: fit(points, target)})
    |> round_all()
  end

  defp recentre(points, target) do
    view = view(Map.merge(@rest, %{target: target, distance: fit(points, target)}))

    {xs, ys} =
      points
      |> Enum.map(&project(&1, view))
      |> Enum.map(&{elem(&1, 0), elem(&1, 1)})
      |> Enum.unzip()

    {left, right} = Enum.min_max(xs)
    {top, bottom} = Enum.min_max(ys)
    {_x, _y, _depth, scale} = project(target, view)
    across = ((left + right) / 2 - @width / 2) / scale
    down = ((top + bottom) / 2 - @height / 2) / scale

    target |> add(Enum.map(view.right, &(&1 * across))) |> sub(Enum.map(view.up, &(&1 * down)))
  end

  defp fit(points, [tx, ty, tz]) do
    %{yaw: yaw, pitch: pitch} = @rest
    tan = :math.tan(@fov * :math.pi() / 360) * @spare
    aspect = @width / @height
    {sy, cy, sp, cp} = {:math.sin(yaw), :math.cos(yaw), :math.sin(pitch), :math.cos(pitch)}

    points
    |> Enum.map(fn [px, py, pz] ->
      {x, y, z} = {px - tx, py - ty, pz - tz}
      toward = cp * sy * x + sp * y + cp * cy * z
      across = abs(cy * x - sy * z) / (tan * aspect)
      upward = abs(cp * y - sp * (sy * x + cy * z)) / tan
      toward + max(across, upward)
    end)
    |> Enum.max()
  end

  defp tick_foot([x, y, z], drop), do: [x, y - drop, z]

  # Still: the resting camera, orbiting the scene's centre.

  defp view(%{yaw: yaw, pitch: pitch, distance: distance, target: target}) do
    {sy, cy, sp, cp} = {:math.sin(yaw), :math.cos(yaw), :math.sin(pitch), :math.cos(pitch)}

    %{
      eye: add(target, [distance * cp * sy, distance * sp, distance * cp * cy]),
      right: [cy, 0.0, -sy],
      up: [-sp * sy, cp, -sp * cy],
      forward: [-cp * sy, -sp, -cp * cy],
      focal: 1 / :math.tan(@fov * :math.pi() / 360)
    }
  end

  defp project(p, view) do
    relative = sub(p, view.eye)
    depth = dot(relative, view.forward)
    scale = view.focal * @height / 2 / depth

    {@width / 2 + dot(relative, view.right) * scale, @height / 2 - dot(relative, view.up) * scale,
     depth, scale}
  end

  defp still_node(node, view) do
    {x, y, depth, scale} = project(node.p, view)
    radius = max(node.r * scale, 2.5)

    Map.merge(node, %{
      cx: round1(x),
      cy: round1(y),
      radius: round1(radius),
      halo: round1(radius * 1.5),
      centre: round1(radius * 0.36),
      depth: depth,
      lit: node.powered
    })
  end

  defp still_link(link, by_id, curve, view) do
    p0 = by_id[link.a].p
    p3 = by_id[link.b].p
    reach = [(hd(p3) - hd(p0)) * curve, 0.0, 0.0]

    [start | controls] =
      Enum.map([p0, add(p0, reach), sub(p3, reach), p3], &point(&1, view))

    width = if link.kind == "merge", do: round1(0.8 + 2.4 * link.strength)
    Map.merge(link, %{d: "M#{start} C#{Enum.join(controls, " ")}", width: width})
  end

  # A series as one smooth path through its projected readings (Catmull-Rom, with
  # mirrored ends so the line leaves and arrives straight).
  defp still_series(node, view) do
    points =
      Enum.map(node.path, fn p ->
        {x, y, _depth, _scale} = project(p, view)
        {x, y}
      end)

    [first, second | _] = points ++ [List.last(points)]
    [last, before | _] = Enum.reverse(points) ++ [hd(points)]
    padded = [mirror(first, second)] ++ points ++ [mirror(last, before)]

    curves =
      padded
      |> Enum.chunk_every(4, 1, :discard)
      |> Enum.map_join(" ", fn [{x0, y0}, {x1, y1}, {x2, y2}, {x3, y3}] ->
        "C#{round1(x1 + (x2 - x0) / 6)} #{round1(y1 + (y2 - y0) / 6)} " <>
          "#{round1(x2 - (x3 - x1) / 6)} #{round1(y2 - (y3 - y1) / 6)} #{round1(x2)} #{round1(y2)}"
      end)

    {x, y} = first

    %{
      id: node.id,
      lane: node.lane,
      ink: node.ink,
      powered: node.powered,
      d: "M#{round1(x)} #{round1(y)} #{curves}"
    }
  end

  defp mirror({x, y}, {nx, ny}), do: {2 * x - nx, 2 * y - ny}

  defp still_tick(%{p: p, label: label}, view) do
    p
    |> still_line(tick_foot(p, @tick), view)
    |> Map.merge(%{label: label, at: spot(tick_foot(p, @tick), view)})
  end

  defp still_line(from, to, view) do
    {x1, y1, _, _} = project(from, view)
    {x2, y2, _, _} = project(to, view)
    %{x1: round1(x1), y1: round1(y1), x2: round1(x2), y2: round1(y2)}
  end

  defp point(p, view) do
    {x, y, _depth, _scale} = project(p, view)
    "#{round1(x)} #{round1(y)}"
  end

  defp spot(p, view) do
    {left, top, _depth, _scale} = project(p, view)
    %{x: Float.round(left / @width, 4), y: Float.round(top / @height, 4)}
  end

  # Values

  defp encode(node) do
    node
    |> Map.update!(:p, &round_all/1)
    |> Map.update!(:r, &round3/1)
    |> then(fn
      %{path: path} = series -> %{series | path: round_all(path)}
      other -> other
    end)
  end

  defp round_all(map) when is_map(map), do: Map.new(map, fn {k, v} -> {k, round_all(v)} end)
  defp round_all(list) when is_list(list), do: Enum.map(list, &round_all/1)
  defp round_all(value) when is_number(value), do: round3(value)

  defp round3(value), do: Float.round(value / 1, 3)
  defp round1(value), do: Float.round(value / 1, 1)

  defp add([a, b, c], [x, y, z]), do: [a + x, b + y, c + z]
  defp sub([a, b, c], [x, y, z]), do: [a - x, b - y, c - z]
  defp dot([a, b, c], [x, y, z]), do: a * x + b * y + c * z
end
