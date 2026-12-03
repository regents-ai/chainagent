defmodule ChainagentWeb.HomeNetwork do
  @moduledoc """
  The homepage picture: the Workbench's three chains in a room of days.

  Time runs along x. Every day of the Workbench's window is a solid plane standing on
  the floor, evenly spaced, the last one today. One-time events rest on the face of
  their day's plane at the height of their chain, sized by importance, and each links
  to its chain's next event and on to the chain's output, which stands free one place
  past today. Every series is one strand of a fibre ribbon on the floor in front of the
  planes, from its first day (or the window's edge) to today, where a riser climbs from
  its tip to its chain's output. The three outputs meet in the conclusion, one place
  further on. The same geometry drives the live canvas and the server-rendered still.
  """

  alias ChainagentWeb.HomeWorkbench

  @inks ~w(ground lift lit supports disputes)

  @width 760
  @height 320
  @fov 25
  # Points fit inside 96% of the frame.
  @spare 0.96

  # The room: planes every @step along x, standing on the floor at y = 0.
  @first_x -5.0
  @step 1.4
  @top 2.7
  @plate_back -1.1
  @plate_front 0.8
  @plate_half 0.04
  @lane_y %{0 => 1.38, 1 => 2.1, 2 => 0.66}
  # A node rests on a face as near its front edge as it fits. A day's row of one chain's
  # events runs from there back to @row_back, each node's far side no further: past it
  # the next plane would hide most of a node on the oldest days, where the eye looks
  # along the planes most steeply.
  @face_gap 0.04
  @row_back -0.2
  # The ribbon: strands from the planes' feet toward the eye, drag nearest, macro last,
  # so no riser crosses another.
  @ribbon_order %{2 => 0, 0 => 1, 1 => 2}
  @ribbon_z 1.12
  @strand_gap 0.16
  @chain_gap 0.12
  @strand_y 0.025
  @lead 0.7
  @tip_r 0.08
  # The outputs stand one place past today, the conclusion one place past them.
  @place 1.2
  @output_r 0.24
  @conclusion_r 0.36
  # Each chain's first lit stream carries a chip; on the still it waits this far along,
  # far enough from the others that no two touch.
  @chip_at [0.5, 0.06, 0.84]
  @rest %{yaw: 0.62, pitch: 0.36}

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

    now = x(today, today)
    planes = planes(today)
    events = Enum.flat_map(chains, &chain_events(&1, today))
    streams = streams(chains, today, now)
    outputs = Enum.map(chains, &output(&1, summary, now)) ++ [conclusion(chains, summary, now)]
    nodes = events ++ streams ++ outputs
    floor = floor(streams, now)

    %{
      camera: camera(nodes, planes, floor),
      planes: planes,
      floor: floor,
      chains: Enum.map(chains, &Map.take(&1, [:id, :title, :lane, :impact])),
      nodes: Enum.map(nodes, &encode/1),
      links: Enum.flat_map(chains, &links(&1, nodes, outputs)),
      chips: chips(chains, streams)
    }
  end

  @doc """
  The scene projected for the server's still with the resting camera: what
  `ChainagentWeb.HomeLive` draws in a `0 0 760 320` view box. The planes come back to
  front, each with what stands between it and the next plane: the pieces of links that
  cross that gap and the nodes resting there, so a nearer plane hides what is behind it
  as it does on the canvas. The ribbon lies in front of every plane. Each plane's date
  and each chip sit in 0..1 of the box.
  """
  def still(%{camera: camera, planes: planes, floor: floor, nodes: nodes, links: links} = scene) do
    view = view(camera)
    by_id = Map.new(nodes, &{&1.id, &1})
    {streams, solids} = Enum.split_with(nodes, &(&1.kind == "series"))
    ends = Enum.map(Enum.drop(planes, 1), & &1.x) ++ [floor.x1]

    %{
      floor: still_floor(floor, planes, view),
      layers:
        planes
        |> Enum.zip(ends)
        |> Enum.map(fn {plane, upto} -> still_layer(plane, upto, solids, links, by_id, view) end),
      strands: Enum.map(streams, &still_strand(&1, view)),
      tips: Enum.map(streams, &still_node(&1, view)),
      labels: Enum.map(planes, &still_label(&1, view)),
      chips:
        scene.chips
        |> Enum.zip(@chip_at)
        |> Enum.map(fn {id, at} -> still_chip(by_id[id], at, view) end)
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

  # Time: today's plane is the last of the window's evenly spaced days.

  defp x(date, today),
    do: @first_x + @step * (HomeWorkbench.window_days() - Date.diff(today, date))

  defp planes(today) do
    days = HomeWorkbench.window_days()

    for ago <- days..0//-1 do
      day = Date.add(today, -ago)

      %{
        x: round3(x(day, today)),
        y0: 0.0,
        y1: @top,
        z0: @plate_back,
        z1: @plate_front,
        half: @plate_half,
        label: if(ago == 0, do: "Now", else: HomeWorkbench.short_date(day)),
        today: ago == 0
      }
    end
  end

  # Events rest on the face of their day's plane, today's as every other. Those of one
  # chain on one day stand in a row from the front edge back, evenly spaced.

  defp chain_events(chain, today) do
    chain.nodes
    |> Enum.filter(&(&1.kind == :event))
    |> Enum.group_by(& &1.on)
    |> Enum.flat_map(fn {_on, same_day} ->
      last = max(length(same_day) - 1, 1)

      same_day
      |> Enum.with_index()
      |> Enum.map(fn {node, place} -> event(node, chain, place / last, today) end)
    end)
  end

  # `back` is how far along its day's row the event stands: 0 at the front, 1 at the back.
  defp event(node, chain, back, today) do
    r = 0.15 + 0.035 * node.importance
    front = face_z(r)

    base(node, chain)
    |> Map.merge(%{
      kind: "event",
      p: [
        on_face(x(node.on, today), r),
        @lane_y[chain.lane],
        front - back * (front - (@row_back + r))
      ],
      r: r,
      when: HomeWorkbench.short_date(node.on),
      importance: node.importance
    })
  end

  defp on_face(plane_x, r), do: plane_x + @plate_half + r + 0.01

  defp face_z(r), do: @plate_front - @face_gap - r

  defp streams(chains, today, now) do
    pairs =
      for chain <- Enum.sort_by(chains, &@ribbon_order[&1.lane]),
          node <- chain.nodes,
          node.kind == :series,
          do: {chain, node}

    {strands, _last} =
      Enum.map_reduce(pairs, {@ribbon_z - @strand_gap, nil}, fn {chain, node}, {z, last} ->
        z = z + @strand_gap + if(last && last != chain.id, do: @chain_gap, else: 0)
        {series(node, chain, z, today, now), {z, chain.id}}
      end)

    strands
  end

  defp series(node, chain, z, today, now) do
    from = [max(x(node.since, today), @first_x - @lead), @strand_y, z]
    tip = [now, @strand_y, z]

    base(node, chain)
    |> Map.merge(%{
      kind: "series",
      p: tip,
      r: @tip_r,
      strength: node.strength,
      feed: Enum.map(node.feed, &%{text: &1.text, ink: ink(&1.polarity)}),
      path: [from, tip]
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
      stance: stance(node),
      subtracted: node.subtracted?,
      powered: !node.subtracted?,
      ink: ink(node.polarity),
      terminal: false
    }
  end

  defp ink(:bullish), do: "supports"
  defp ink(_polarity), do: "disputes"

  defp stance(%{subtracted?: true}), do: "Excluded"
  defp stance(%{polarity: :noise}), do: "Noise"
  defp stance(%{polarity: :risk_cap}), do: "Risk cap"
  defp stance(%{polarity: :bullish}), do: "Supports"
  defp stance(%{polarity: :bearish}), do: "Disputes"

  # Outputs stand free one place past today at their chain's height, level with the
  # events' front place; the conclusion one place past them.

  defp output(%{id: id, lane: lane, nodes: nodes} = chain, summary, now) do
    %{
      id: "output-#{id}",
      kind: "output",
      p: [now + @place, @lane_y[lane], face_z(@output_r)],
      r: @output_r,
      lane: lane,
      chain: id,
      tag: nil,
      title: output_title(chain),
      when: nil,
      effect: nil,
      subtracted: false,
      powered: Enum.any?(nodes, &(!&1.subtracted?)),
      ink: output_ink(chain, summary),
      terminal: false
    }
  end

  defp conclusion([core | _feeders], summary, now) do
    %{
      id: "conclusion",
      kind: "output",
      p: [now + 2 * @place, @lane_y[core.lane], face_z(@output_r)],
      r: @conclusion_r,
      lane: core.lane,
      chain: core.id,
      tag: nil,
      title: "Conviction #{summary.conviction}% · #{summary.headline}",
      when: nil,
      effect: nil,
      subtracted: false,
      powered: Enum.any?(core.nodes, &(!&1.subtracted?)),
      ink: tone_ink(summary.tone),
      terminal: true
    }
  end

  defp output_title(%{id: "core", nodes: nodes}) do
    agreed = Enum.count(nodes, &(!&1.subtracted?))
    "#{HomeWorkbench.chain_label("core")} · #{agreed}/#{length(nodes)} agreed"
  end

  defp output_title(%{title: title, impact: impact}),
    do: "#{title} · #{HomeWorkbench.signed_impact(impact)}"

  defp output_ink(%{id: "core"}, summary), do: tone_ink(summary.tone)
  defp output_ink(%{impact: impact}, _summary), do: impact_ink(impact)

  defp tone_ink(:bull), do: "supports"
  defp tone_ink(:bear), do: "disputes"
  defp tone_ink(:neutral), do: "lit"

  defp impact_ink(impact) when impact > 0, do: "supports"
  defp impact_ink(impact) when impact < 0, do: "disputes"
  defp impact_ink(0), do: "lit"

  # Links: a chain's events in date order and on to its output, each series' riser into
  # that output, and every output into the conclusion.

  defp links(%{id: id, lane: lane} = chain, nodes, outputs) do
    own = Enum.filter(nodes, &(&1.chain == id))
    out = Enum.find(outputs, &(&1.id == "output-#{id}"))

    rails =
      own
      |> Enum.filter(&(&1.kind == "event"))
      |> Enum.sort_by(fn %{p: [x, _y, z]} -> {x, -z} end)
      |> Kernel.++([out])
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [a, b] -> link(a, b, "rail", lane, "lit", 1.0) end)

    reads =
      for %{kind: "series"} = node <- own,
          do: link(node, out, "read", lane, node.ink, min(1, node.strength / 3))

    rails ++ reads ++ [merge(chain, out, Enum.find(outputs, & &1.terminal))]
  end

  defp merge(%{id: "core", lane: lane}, out, conclusion),
    do: link(out, conclusion, "merge", lane, out.ink, 1.0)

  defp merge(%{lane: lane, impact: impact}, out, conclusion) do
    %{
      link(out, conclusion, "merge", lane, impact_ink(impact), min(1, abs(impact) / 12))
      | powered: impact != 0
    }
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

  # The chips: each chain's first lit stream, in chain order.
  defp chips(chains, streams) do
    Enum.flat_map(chains, fn chain ->
      streams
      |> Enum.filter(&(&1.chain == chain.id and &1.powered))
      |> Enum.take(1)
      |> Enum.map(& &1.id)
    end)
  end

  # The floor runs from just before the first plane to past the conclusion, and from
  # behind the planes to in front of the ribbon.
  defp floor(streams, now) do
    front = streams |> Enum.map(fn %{p: [_x, _y, z]} -> z end) |> Enum.max(fn -> @plate_front end)

    %{
      x0: round3(@first_x - @lead - 0.3),
      x1: round3(now + 2 * @place + 0.9),
      z0: round3(@plate_back - 0.6),
      z1: round3(front + 0.9),
      y: 0.0
    }
  end

  # Every point the picture must keep in frame for a node: its reach on each axis and,
  # for a series, its whole strand.
  defp extent(%{p: [x, y, z], r: r} = node) do
    [[x - r, y, z], [x + r, y, z], [x, y - r, z], [x, y + r, z], [x, y, z - r], [x, y, z + r]] ++
      Map.get(node, :path, [])
  end

  defp corners(%{x: x, y0: y0, y1: y1, z0: z0, z1: z1}),
    do: for(dx <- [-@plate_half, @plate_half], y <- [y0, y1], z <- [z0, z1], do: [x + dx, y, z])

  # Room above each plane for its date, and in front of the ribbon for the chips.
  defp label_point(plane), do: [plane.x, plane.y1 + 0.42, plane.z1 - 0.2]

  defp chip_room(floor),
    do: [[@first_x, 0.0, floor.z1 - 0.3], [floor.x1 - 0.9, 0.0, floor.z1 - 0.3]]

  # Camera: one resting view, far enough back that everything fits.

  defp camera(nodes, planes, floor) do
    points =
      Enum.flat_map(nodes, &extent/1) ++
        Enum.flat_map(planes, &corners/1) ++
        Enum.map(planes, &label_point/1) ++ chip_room(floor)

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

  defp still_floor(floor, [first | _] = planes, view) do
    corners = [
      [floor.x0, floor.y, floor.z0],
      [floor.x1, floor.y, floor.z0],
      [floor.x1, floor.y, floor.z1],
      [floor.x0, floor.y, floor.z1]
    ]

    feet =
      Enum.map(planes, fn plane ->
        still_line([plane.x, floor.y, floor.z0], [plane.x, floor.y, floor.z1], view)
      end)

    front = still_line([first.x - 0.2, floor.y, first.z1], [floor.x1, floor.y, first.z1], view)
    %{points: polygon(corners, view), lines: [front | feet]}
  end

  defp still_layer(plane, upto, solids, links, by_id, view) do
    %{
      plane: still_plane(plane, view),
      links:
        Enum.flat_map(links, fn link ->
          case crossing(by_id[link.a].p, by_id[link.b].p, plane.x, upto) do
            nil -> []
            {from, to} -> [still_link(link, from, to, view)]
          end
        end),
      nodes:
        solids
        |> Enum.filter(fn %{p: [x | _]} -> x >= plane.x and x < upto end)
        |> Enum.map(&still_node(&1, view))
        |> Enum.sort_by(& &1.depth, :desc)
    }
  end

  # The piece of the segment from a to b whose x lies in [lo, hi), if any.
  defp crossing([ax | _] = a, [bx | _] = b, lo, hi) when ax == bx,
    do: if(ax >= lo and ax < hi, do: {a, b})

  defp crossing([ax | _] = a, [bx | _] = b, lo, hi) do
    {t0, t1} = Enum.min_max([(lo - ax) / (bx - ax), (hi - ax) / (bx - ax)])
    {t0, t1} = {max(t0, 0.0), min(t1, 1.0)}
    if t0 < t1, do: {along(a, b, t0), along(a, b, t1)}
  end

  # A plane as the eye sees it: the face turned toward the eye, its top and its front edge.
  defp still_plane(%{x: x, y0: y0, y1: y1, z0: z0, z1: z1} = plane, view) do
    near = if hd(view.eye) >= x, do: x + @plate_half, else: x - @plate_half
    {left, right} = {x - @plate_half, x + @plate_half}

    %{
      face: polygon([[near, y0, z0], [near, y1, z0], [near, y1, z1], [near, y0, z1]], view),
      top: polygon([[left, y1, z0], [right, y1, z0], [right, y1, z1], [left, y1, z1]], view),
      edge: polygon([[left, y0, z1], [right, y0, z1], [right, y1, z1], [left, y1, z1]], view),
      label: plane.label,
      today: plane.today
    }
  end

  defp still_node(node, view) do
    {x, y, depth, scale} = project(node.p, view)
    radius = max(node.r * scale, 2.5)

    Map.merge(node, %{
      cx: round1(x),
      cy: round1(y),
      radius: round1(radius),
      halo: round1(radius * 1.6),
      centre: round1(radius * 0.45),
      depth: depth,
      lit: node.powered
    })
  end

  defp still_link(link, from, to, view) do
    width = if link.kind == "merge", do: round1(0.9 + 2.2 * link.strength)

    link
    |> Map.merge(still_line(from, to, view))
    |> Map.put(:width, width)
  end

  defp still_strand(%{path: [from, to]} = node, view) do
    node
    |> Map.take([:id, :lane, :ink, :powered])
    |> Map.merge(still_line(from, to, view))
  end

  defp still_label(plane, view) do
    plane
    |> label_anchor()
    |> spot(view)
    |> Map.merge(%{label: plane.label, today: plane.today})
  end

  # A plane's date rides just above the front of its top edge.
  defp label_anchor(plane), do: [plane.x, plane.y1, plane.z1 - 0.2]

  # The still's chip shows the latest item, in that item's ink.
  defp still_chip(%{path: [from, to], feed: feed} = stream, at, view) do
    from
    |> along(to, at)
    |> spot(view)
    |> Map.merge(List.last(feed))
    |> Map.merge(%{id: stream.id, lane: stream.lane})
  end

  defp still_line(from, to, view), do: %{d: "M#{point(from, view)} L#{point(to, view)}"}

  defp polygon(corners, view), do: Enum.map_join(corners, " ", &point(&1, view))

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
  defp along(a, b, t), do: add(a, Enum.map(sub(b, a), &(&1 * t)))
end
