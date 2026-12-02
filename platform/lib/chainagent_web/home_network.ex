defmodule ChainagentWeb.HomeNetwork do
  @moduledoc """
  The homepage picture: the Workbench's three chains drawn as one evidence network in
  three dimensions.

  Time runs along x, from the Lake's oldest column on the left to the terminal on the
  right, where the core chain ends and both feeders merge. y and z carry no unit; each
  look bends the same network into its own shape along time and has its own resting
  camera. The server places every ring and link once, deterministically, so the canvas
  and the still draw the same network: the canvas animates it, the still projects it
  with the look's resting camera.
  """

  alias ChainagentWeb.HomeWorkbench

  @looks ~w(lens strata braid funnel)
  @inks ~w(ground lift ring link ghost lit fact signal event hype risk)

  @span 4.8
  @width 760
  @height 320
  @fov 30
  @tries 12

  @columns [-4.8, -3.3, -1.8, -0.3, 1.2, 2.7]
  @lake %{
    "lens" => [2, 2, 3, 2, 2, 2],
    "strata" => [2, 3, 3, 2, 2, 2],
    "braid" => [2, 2, 3, 2, 2, 2],
    "funnel" => [3, 3, 3, 2, 1, 1]
  }
  @ghosts %{"lens" => 6, "strata" => 5, "braid" => 6, "funnel" => 5}

  @cameras %{
    "lens" => %{yaw: 0.38, pitch: 0.22, distance: 10.6, sway: 0.12, curve: 0.5, tempo: 1.0},
    "strata" => %{yaw: 0.5, pitch: 0.32, distance: 11.4, sway: 0.1, curve: 0.5, tempo: 0.85},
    "braid" => %{yaw: 0.3, pitch: 0.15, distance: 11.2, sway: 0.14, curve: 0.42, tempo: 1.15},
    "funnel" => %{yaw: 0.5, pitch: 0.26, distance: 11.8, sway: 0.12, curve: 0.55, tempo: 1.0}
  }

  # Where each chain runs across (y, z) before a look bends it, and over which stretch of
  # time. The core ends on the terminal; the feeders end about 78% of the way along.
  @feeder_end -@span + 0.78 * 2 * @span
  @lanes %{
    0 => %{from: {0.3, 1.4}, to: {0.0, 0.0}, bend: {0.45, -0.35}, start: -3.6, stop: @span},
    1 => %{
      from: {1.6, -0.9},
      to: {1.2, -0.9},
      bend: {-0.3, -0.45},
      start: -4.4,
      stop: @feeder_end
    },
    2 => %{
      from: {-1.6, -0.5},
      to: {-1.1, 0.6},
      bend: {0.3, 0.45},
      start: -4.1,
      stop: @feeder_end
    }
  }
  @sheets {1.9, 0.0, -1.9}
  @radius %{chain: 0.26, terminal: 0.36, lake: 0.2, ghost: 0.19}
  @axis %{origin: [-5.3, -2.4, -1.4], x: 10.7, y: 1.1, z: 1.5}

  @doc "The picture's looks; the first is the default."
  def looks, do: @looks

  @doc "The named inks the picture paints with, as the page's probe lists them."
  def inks, do: @inks

  @doc "The look a raw `look` parameter names, or `\"lens\"` when it names none."
  def look(name) when name in @looks, do: name
  def look(_name), do: "lens"

  @doc """
  The network for the Workbench's core nodes, its feeding chains, the terminal's effect
  (`1` or `-1`) and a look name, ready to encode once into the picture's `data-scene`.
  Every float is rounded to three places.
  """
  def scene(core, feeders, terminal_effect, look) do
    chains = [
      %{id: "core", title: HomeWorkbench.chain_label("core"), lane: 0, impact: nil, nodes: core}
      | Enum.map(feeders, &Map.take(&1, [:id, :title, :lane, :impact, :nodes]))
    ]

    chain_nodes = Enum.flat_map(chains, &chain_nodes(&1, look, terminal_effect))
    terminal = Enum.find(chain_nodes, & &1.terminal)
    lake = lake(look, chain_nodes)
    ghosts = ghosts(look, chain_nodes ++ lake)

    links =
      mesh(look, lake, chain_nodes) ++
        ghost_links(ghosts, chain_nodes ++ lake) ++
        feeds(chain_nodes, lake) ++
        Enum.flat_map(chains, &rails(&1, chain_nodes)) ++
        Enum.flat_map(feeders, &merge(&1, chain_nodes, terminal))

    %{
      look: Map.put(round_all(@cameras[look]), :name, look),
      axis: axis(),
      chains: Enum.map(chains, &Map.take(&1, [:id, :title, :lane, :impact])),
      nodes: Enum.map(chain_nodes ++ lake ++ ghosts, &encode_node/1),
      links: links
    }
  end

  @doc """
  The scene projected for the server's still with the look's resting camera: what
  `ChainagentWeb.HomeLive` draws in a `0 0 760 320` view box, nodes far to near.
  """
  def still(%{look: look, axis: axis, nodes: nodes, links: links}) do
    camera = camera(look)
    by_id = Map.new(nodes, &{&1.id, &1})
    {left, top, _depth, _scale} = project(axis.x, camera)

    %{
      nodes: nodes |> Enum.map(&still_node(&1, camera)) |> Enum.sort_by(& &1.depth, :desc),
      links: Enum.map(links, &still_link(&1, by_id, look.curve, camera)),
      axes: Enum.map([axis.x, axis.y, axis.z], &still_line(axis.origin, &1, camera)),
      ticks: Enum.map(axis.ticks, &still_line(&1, add(&1, [0.0, -0.16, 0.0]), camera)),
      label: %{x: Float.round(left / @width, 4), y: Float.round(top / @height, 4)}
    }
  end

  # Chains

  defp chain_nodes(%{lane: lane, nodes: nodes}, look, terminal_effect) do
    count = length(nodes)
    shrink = min(1, 6 / count)

    nodes
    |> Enum.with_index()
    |> Enum.map(fn {node, i} ->
      terminal? = lane == 0 and i == count - 1
      drag? = node.polarity in [:bearish, :risk_cap] or (lane > 0 and node.polarity == :noise)

      %{
        id: node.id,
        p: chain_point(look, lane, i, count),
        r: if(terminal?, do: @radius.terminal, else: @radius.chain * shrink),
        kind: "chain",
        lane: lane,
        index: i,
        tag: node.tag,
        title: node.title,
        polarity: node.polarity,
        effect: node.effect,
        subtracted: node.subtracted?,
        powered: !(drag? and node.subtracted?),
        terminal: terminal?,
        ink: chain_ink(terminal?, terminal_effect, drag? or node.subtracted?),
        feed: intake(node.tag, drag?)
      }
    end)
  end

  # A chain is lit in one ink; what pulls against the verdict is drawn in the risk ink, and
  # each node's tag rides in on its feed.
  defp chain_ink(true, 1, _against?), do: "fact"
  defp chain_ink(true, -1, _against?), do: "risk"
  defp chain_ink(false, _effect, true), do: "risk"
  defp chain_ink(false, _effect, false), do: "lit"

  defp intake(_tag, true), do: "risk"
  defp intake(:prior, false), do: "fact"
  defp intake(tag, false), do: Atom.to_string(tag)

  defp chain_point(look, lane, i, count) do
    %{from: {y0, z0}, to: {y1, z1}, bend: {by, bz}, start: x0, stop: x1} = @lanes[lane]
    s = i / max(count - 1, 1)
    wave = :math.sin(:math.pi() * s)
    {jy, jz} = jitter({:chain, lane, i}, 0.14)
    x = x0 + (x1 - x0) * s
    y = y0 + (y1 - y0) * s + (by + jy) * wave
    z = z0 + (z1 - z0) * s + (bz + jz) * wave
    place(look, x, layer(look, lane, {y, z}))
  end

  # Lake and rims

  defp lake(look, chain_nodes) do
    @lake[look]
    |> Enum.with_index()
    |> Enum.flat_map(fn {count, column} -> for k <- 0..(count - 1), do: {column, k, count} end)
    |> Enum.with_index()
    |> Enum.map_reduce(Enum.map(chain_nodes, & &1.p), fn {{column, k, count}, n}, taken ->
      p =
        clearest(taken, for(try <- 0..(@tries - 1), do: lake_try(look, column, k, count, n, try)))

      {lake_node(column, k, n, p), [p | taken]}
    end)
    |> elem(0)
  end

  defp lake_try(look, column, k, count, n, try) do
    y =
      -1.7 + 3.4 * (k + 0.5) / count +
        (rand({:lake, look, column, k, try, :y}) - 0.5) * (0.9 + 0.15 * try)

    z = (rand({:lake, look, column, k, try, :z}) - 0.5) * 3.2
    x = Enum.at(@columns, column) + (rand({:lake, look, column, k, try, :x}) - 0.5) * 0.3
    place(look, x, layer(look, rem(n, 3), {y, z}))
  end

  defp lake_node(column, k, n, p) do
    %{
      id: "lake-#{column}-#{k}",
      p: p,
      r: @radius.lake,
      kind: "lake",
      ink: "ring",
      column: column,
      sheet: rem(n, 3)
    }
  end

  defp ghosts(look, placed) do
    count = @ghosts[look]

    0..(count - 1)
    |> Enum.map_reduce(Enum.map(placed, & &1.p), fn k, taken ->
      p = clearest(taken, for(try <- 0..(@tries - 1), do: ghost_try(look, k, count, try)))
      {%{id: "ghost-#{k}", p: p, r: @radius.ghost, kind: "ghost", ink: "ghost"}, [p | taken]}
    end)
    |> elem(0)
  end

  defp ghost_try(look, k, count, try) do
    side = if rem(k, 2) == 0, do: 1, else: -1
    # Below the network a ghost keeps to the two far sheets: on the near one it would hang
    # under the frame.
    sheet = if side > 0, do: rem(k, 3), else: 1 + rem(div(k, 2), 2)
    x = -3.9 + 7.2 * k / (count - 1) + (rand({:ghost, look, k, try, :x}) - 0.5) * 0.6
    y = side * (2.2 + rand({:ghost, look, k, try, :y}) * 0.3)
    z = (rand({:ghost, look, k, try, :z}) - 0.5) * 2.4
    place(look, x, layer(look, sheet, {y, z}))
  end

  # The candidate farthest from every node already placed.
  defp clearest(taken, candidates), do: Enum.max_by(candidates, &clearance(&1, taken))

  # Measured across the picture, ignoring depth, so rings do not cover each other at rest.
  defp clearance(p, taken), do: taken |> Enum.map(&planar(&1, p)) |> Enum.min(fn -> 100.0 end)

  # Links

  defp rails(%{lane: lane}, chain_nodes) do
    chain_nodes
    |> Enum.filter(&(&1.lane == lane))
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [a, b] ->
      link(a.id, b.id, "rail", lane, a.ink, a.powered and b.powered, 1.0)
    end)
  end

  defp merge(%{lane: lane, impact: impact}, chain_nodes, terminal) do
    source = chain_nodes |> Enum.filter(&(&1.lane == lane)) |> List.last()
    ink = if impact > 0, do: "fact", else: "risk"
    strength = abs(impact) / if(lane == 1, do: 12, else: 10)
    [link(source.id, terminal.id, "merge", lane, ink, impact != 0, strength)]
  end

  defp feeds(chain_nodes, lake) do
    Enum.map(chain_nodes, fn node ->
      earlier = Enum.filter(lake, &(Enum.at(@columns, &1.column) < hd(node.p) - 0.35))
      source = Enum.min_by(earlier, &distance(&1.p, node.p))
      link(source.id, node.id, "feed", node.lane, node.feed, node.powered, 1.0)
    end)
  end

  # Each Lake node reaches the nearest two or three nodes one time step on, on its own sheet
  # when the look has sheets.
  defp mesh(look, lake, chain_nodes) do
    Enum.flat_map(lake, fn node ->
      (lake ++ chain_nodes)
      |> Enum.filter(&(step_ahead?(node, &1) and same_sheet?(look, node, &1)))
      |> Enum.sort_by(&planar(&1.p, node.p))
      |> Enum.take(2 + :erlang.phash2(node.id, 2))
      |> Enum.map(&link(node.id, &1.id, "mesh", nil, "link", true, 1.0))
    end)
  end

  defp step_ahead?(%{p: [x | _]}, %{p: [later | _]}), do: later - x > 0.7 and later - x < 2.4

  defp same_sheet?("strata", a, b), do: sheet(a) == sheet(b)
  defp same_sheet?(_look, _a, _b), do: true

  defp sheet(%{kind: "lake", sheet: sheet}), do: sheet
  defp sheet(%{kind: "chain", lane: lane}), do: lane

  defp ghost_links(ghosts, placed) do
    Enum.map(ghosts, fn ghost ->
      target = Enum.min_by(placed, &distance(&1.p, ghost.p))
      link(ghost.id, target.id, "ghost", nil, "lit", false, 1.0)
    end)
  end

  defp link(a, b, kind, lane, ink, powered, strength) do
    %{a: a, b: b, kind: kind, lane: lane, ink: ink, powered: powered, strength: round3(strength)}
  end

  # Shape: each look bends (y, z) along time u in 0..1.

  defp place(look, x, yz) do
    u = min(max((x + @span) / (2 * @span), 0.0), 1.0)
    {y, z} = bend(look, u, yz)
    [x, y, z]
  end

  defp layer("strata", sheet, {y, _z}), do: {y, elem(@sheets, sheet)}
  defp layer(_look, _sheet, yz), do: yz

  defp bend("lens", u, yz), do: scale(yz, lens(u))
  defp bend("strata", u, {y, z}), do: {y, z * (1 - smoothstep(0.72, 1.0, u))}
  defp bend("braid", u, yz), do: yz |> turn(1.6 * :math.pi() * (u - 0.5)) |> scale(lens(u))
  defp bend("funnel", u, yz), do: scale(yz, 1.15 - 0.85 * :math.pow(u, 1.25))

  defp lens(u), do: 0.42 + 0.58 * :math.sin(:math.pi() * (0.06 + 0.88 * u))

  defp scale({y, z}, k), do: {y * k, z * k}

  defp turn({y, z}, angle) do
    {c, s} = {:math.cos(angle), :math.sin(angle)}
    {y * c - z * s, y * s + z * c}
  end

  defp smoothstep(e0, e1, x) do
    t = min(max((x - e0) / (e1 - e0), 0.0), 1.0)
    t * t * (3 - 2 * t)
  end

  defp axis do
    %{origin: [ox, oy, oz] = origin, x: x, y: y, z: z} = @axis

    round_all(%{
      origin: origin,
      x: [ox + x, oy, oz],
      y: [ox, oy + y, oz],
      z: [ox, oy, oz + z],
      ticks: Enum.map(@columns ++ [@span], &[&1, oy, oz])
    })
  end

  # Still: the look's resting camera, orbiting the scene's centre.

  defp camera(%{yaw: yaw, pitch: pitch, distance: distance}) do
    {sy, cy, sp, cp} = {:math.sin(yaw), :math.cos(yaw), :math.sin(pitch), :math.cos(pitch)}

    %{
      eye: [distance * cp * sy, distance * sp, distance * cp * cy],
      right: [cy, 0.0, -sy],
      up: [-sp * sy, cp, -sp * cy],
      forward: [-cp * sy, -sp, -cp * cy],
      focal: 1 / :math.tan(@fov * :math.pi() / 360)
    }
  end

  defp project(p, camera) do
    relative = sub(p, camera.eye)
    depth = dot(relative, camera.forward)
    scale = camera.focal * @height / 2 / depth

    {@width / 2 + dot(relative, camera.right) * scale,
     @height / 2 - dot(relative, camera.up) * scale, depth, scale}
  end

  defp still_node(node, camera) do
    {x, y, depth, scale} = project(node.p, camera)
    radius = max(node.r * scale, 2.5)

    Map.merge(node, %{
      cx: round1(x),
      cy: round1(y),
      radius: round1(radius),
      halo: round1(radius * 1.5),
      centre: round1(radius * 0.36),
      depth: depth,
      lit: node.kind == "chain" and node.powered
    })
  end

  defp still_link(link, by_id, curve, camera) do
    p0 = by_id[link.a].p
    p3 = by_id[link.b].p
    reach = [(hd(p3) - hd(p0)) * curve, 0.0, 0.0]

    points =
      [p0, add(p0, reach), sub(p3, reach), p3]
      |> Enum.map(&project(&1, camera))
      |> Enum.map(fn {x, y, _depth, _scale} -> "#{round1(x)} #{round1(y)}" end)

    [start | controls] = points
    width = if link.kind == "merge", do: round1(0.8 + 2.4 * link.strength)

    Map.merge(link, %{d: "M#{start} C#{Enum.join(controls, " ")}", width: width})
  end

  defp still_line(from, to, camera) do
    {x1, y1, _, _} = project(from, camera)
    {x2, y2, _, _} = project(to, camera)
    %{x1: round1(x1), y1: round1(y1), x2: round1(x2), y2: round1(y2)}
  end

  # Values

  defp encode_node(node) do
    node
    |> Map.drop([:feed, :column, :sheet])
    |> Map.update!(:p, &Enum.map(&1, fn v -> round3(v) end))
    |> Map.update!(:r, &round3/1)
    |> then(&Map.merge(blank(), &1))
  end

  defp blank do
    %{
      lane: nil,
      index: nil,
      tag: nil,
      title: nil,
      polarity: nil,
      effect: nil,
      subtracted: nil,
      powered: nil,
      terminal: false
    }
  end

  defp round_all(map) when is_map(map), do: Map.new(map, fn {k, v} -> {k, round_all(v)} end)
  defp round_all(list) when is_list(list), do: Enum.map(list, &round_all/1)
  defp round_all(value), do: round3(value)

  defp round3(value), do: Float.round(value / 1, 3)
  defp round1(value), do: Float.round(value / 1, 1)

  defp rand(term), do: :erlang.phash2(term, 1_000_000) / 1_000_000

  defp jitter(term, amount),
    do: {(rand({term, :y}) - 0.5) * 2 * amount, (rand({term, :z}) - 0.5) * 2 * amount}

  defp add([a, b, c], [x, y, z]), do: [a + x, b + y, c + z]
  defp sub([a, b, c], [x, y, z]), do: [a - x, b - y, c - z]
  defp dot([a, b, c], [x, y, z]), do: a * x + b * y + c * z
  defp distance(p, q), do: :math.sqrt(dot(sub(p, q), sub(p, q)))
  defp planar([x, y, _], [a, b, _]), do: :math.sqrt((x - a) ** 2 + (y - b) ** 2)
end
