defmodule ChainagentWeb.HomeChain do
  @moduledoc """
  The homepage Chain, drawn from the Workbench's three chains.

  Every event is a square glass block on its chain's row, oldest on the left, evenly
  spaced, and a little larger for a more important event. The chain chosen in the
  Workbench is the focused row: the middle band, full-size blocks with their dates. The
  other two keep their order and peek above and below it with smaller blocks and no
  dates. Each block's `cell` is the width its press covers; on a crowded focused row
  every second block, counting back from the newest, shows its date.

  A beam of light runs through each row's blocks in date order and on into the thesis,
  a glass orb filled to the summary's conviction in its tone's colour. From the orb
  three glass pipes lead to the Autotakes, and the running one carries light. Every
  series is a current in the river along the top, joining it at a glass bead, older
  series further left; the river ends above the orb, and each switched-on current's
  latest reading falls from there into it.

  `scene/4` lays all of it out once, in the units of the picture's 760 × 320 box. The
  canvas draws from it, and so does the drawing the server sends, through `still/1`.
  """

  alias ChainagentWeb.HomeWorkbench

  @inks ~w(ground lift lit supports disputes)
  @lanes %{"core" => 0, "macro" => 1, "drag" => 2}
  @order ~w(macro core drag)
  @bands [116, 196, 276]
  @focused %{smallest: 30, largest: 46}
  @peeking %{smallest: 14, largest: 22}
  @blocks %{from: 126, to: 410, cell: 96}
  @orb %{x: 470, y: 196, r: 54}
  @stack %{x: 660, ys: [150, 204, 258], r: 12}
  @river %{lanes: %{"macro" => 34, "core" => 46, "drag" => 58}, from: 32, to: 344, bend: 410}
  @bead 8
  @lip [470, 80]

  @doc "The page inks the picture is drawn in, probed from the stylesheet by the canvas."
  def inks, do: @inks

  @doc """
  The picture for the Workbench's core nodes, its feeding chains, its summary and the
  chain it has chosen, in the units of a 760 × 320 box with y growing downward.
  """
  def scene(core, feeders, summary, selected) do
    chains = [{"core", core} | Enum.map(feeders, &{&1.id, &1.nodes})]
    bands = bands(selected)

    blocks =
      Enum.flat_map(chains, fn {chain, nodes} ->
        row(chain, Enum.filter(nodes, &(&1.kind == :event)), bands[chain], chain == selected)
      end)

    %{
      rows:
        for chain <- Enum.sort_by(@order, &bands[&1]) do
          %{id: chain, name: HomeWorkbench.chain_label(chain), y: bands[chain], focused: chain == selected}
        end,
      blocks: blocks,
      beams: Enum.flat_map(chains, fn {chain, _} -> beams(Enum.filter(blocks, &(&1.chain == chain))) end),
      orb: Map.merge(@orb, %{conviction: summary.conviction, ink: tone_ink(summary.tone)}),
      autotakes: autotakes(HomeWorkbench.autotakes(summary)),
      currents: currents(for {chain, nodes} <- chains, node <- nodes, node.kind == :series, do: {chain, node}),
      lip: @lip
    }
  end

  # The chosen chain takes the middle band; the other two keep their order around it.
  defp bands(selected) do
    [above, below] = List.delete(@order, selected)
    Map.new(Enum.zip([above, selected, below], @bands))
  end

  defp row(chain, events, y, focused?) do
    events = Enum.sort_by(events, & &1.on, Date)
    count = length(events)
    pitch = (@blocks.to - @blocks.from) / max(count, 1)
    sizes = if focused?, do: @focused, else: @peeking

    events
    |> Enum.with_index()
    |> Enum.map(fn {event, i} ->
      %{
        id: event.id,
        chain: chain,
        lane: @lanes[chain],
        x: round1(@blocks.from + (i + 0.5) * pitch),
        y: y,
        size: round1(min(size(sizes, event.importance), pitch * 0.72)),
        cell: round1(min(pitch, @blocks.cell)),
        ink: ink(event.polarity),
        on: not event.subtracted?,
        title: event.title,
        date: HomeWorkbench.short_date(event.on),
        dated: focused? and (count <= 5 or rem(count - 1 - i, 2) == 0),
        side: side(event.polarity)
      }
    end)
  end

  defp size(sizes, importance),
    do: sizes.smallest + (importance - 1) * (sizes.largest - sizes.smallest) / 4

  # Each segment carries the light of the last switched-on block it has passed, so a
  # switched-off block adds nothing and a row with none on stays dark. `next` names the
  # block it runs to; the last runs to the orb.
  defp beams(blocks) do
    ends = Enum.map(Enum.drop(blocks, 1), &{&1.id, [&1.x, &1.y]}) ++ [{nil, [@orb.x, @orb.y]}]

    blocks
    |> Enum.zip(ends)
    |> Enum.map_reduce("dark", fn {block, {next, to}}, carried ->
      carried = if block.on, do: block.ink, else: carried

      {%{id: block.id, lane: block.lane, next: next, from: [block.x, block.y], to: to, ink: carried},
       carried}
    end)
    |> elem(0)
  end

  defp autotakes(takes) do
    takes
    |> Enum.zip(@stack.ys)
    |> Enum.map(fn {take, y} ->
      {ux, uy} = unit(@stack.x - @orb.x, y - @orb.y)

      Map.merge(take, %{
        x: @stack.x,
        y: y,
        r: @stack.r,
        pipe: [
          [round1(@orb.x + ux * @orb.r), round1(@orb.y + uy * @orb.r)],
          [round1(@stack.x - ux * @stack.r), round1(y - uy * @stack.r)]
        ]
      })
    end)
  end

  defp currents(series) do
    series = Enum.sort_by(series, fn {_chain, node} -> node.since end, Date)
    step = (@river.to - @river.from) / max(length(series) - 1, 1)

    series
    |> Enum.with_index()
    |> Enum.map(fn {{chain, node}, i} ->
      x = round1(@river.from + i * step)
      y = @river.lanes[chain]

      %{
        id: node.id,
        chain: chain,
        lane: @lanes[chain],
        title: node.title,
        x: x,
        y: y,
        r: @bead,
        cell: round1(min(step, 56)),
        path: river_path(x, y),
        on: not node.subtracted?,
        ink: ink(node.polarity),
        side: side(node.polarity),
        latest: List.last(node.feed).text
      }
    end)
  end

  # A current runs level to the bend, then curves down to the lip above the orb.
  defp river_path(x, y) do
    [lx, ly] = @lip
    start = [@river.bend, y]
    control = [lx - 8, y]
    curve = for t <- [0.25, 0.5, 0.75, 1.0], do: quad(start, control, [lx, ly], t)
    [[x, y], start | curve]
  end

  defp quad([ax, ay], [bx, by], [cx, cy], t) do
    s = 1 - t
    [round1(s * s * ax + 2 * s * t * bx + t * t * cx), round1(s * s * ay + 2 * s * t * by + t * t * cy)]
  end

  @doc """
  What the server draws before the canvas does, and for every visitor it cannot: the
  beams, pipes and river as paths with the river's glints as dots, and three readings
  part-way down to the orb, the lowest one's text beside it. The blocks, beads, orb and
  Autotakes are drawn by the page around the paths.
  """
  def still(scene) do
    [lx, ly] = scene.lip
    top = scene.orb.y - scene.orb.r - 6
    on = Enum.filter(scene.currents, & &1.on)

    drops =
      on
      |> Enum.take(3)
      |> Enum.zip([0.18, 0.5, 0.82])
      |> Enum.map(fn {current, f} -> %{d: dot(lx, ly + 6 + f * (top - ly - 6)), ink: current.ink} end)

    %{
      beams: Enum.map(scene.beams, &Map.put(&1, :d, "M#{point(&1.from)} L#{point(&1.to)}")),
      currents:
        Enum.map(scene.currents, fn current ->
          Map.merge(current, %{
            d: "M" <> Enum.map_join(current.path, " L", &point/1),
            glints: glints(current)
          })
        end),
      pipes:
        Enum.map(scene.autotakes, fn take ->
          %{d: "M#{point(hd(take.pipe))} L#{point(List.last(take.pipe))}", running: take.running}
        end),
      drops: drops,
      chip: chip(on, top)
    }
  end

  # The first reading on its way down carries its text beside it.
  defp chip([], _top), do: nil

  defp chip([current | _], top) do
    [lx, ly] = @lip
    %{x: lx, y: round1(ly + 6 + 0.18 * (top - ly - 6)), text: current.latest, ink: current.ink}
  end

  # Small lights scattered along a current's level run, the same for every render.
  defp glints(%{x: x, y: y, id: id}) do
    seed = :erlang.phash2(id, 997)

    for i <- 0..trunc((@river.bend - x) / 18) do
      jitter = rem(seed * (i + 3), 7) - 3
      %{d: dot(x + 10 + i * 18 + rem(seed + i * 5, 9), y + jitter * 0.8), size: rem(seed + i, 3)}
    end
  end

  # A point drawn as a round-capped line of no length, so it stays round however the
  # picture stretches.
  defp dot(x, y), do: "M#{round1(x)} #{round1(y)}h0"

  defp unit(dx, dy) do
    length = :math.sqrt(dx * dx + dy * dy)
    {dx / length, dy / length}
  end

  defp point([x, y]), do: "#{x} #{y}"

  defp ink(:bullish), do: "supports"
  defp ink(_polarity), do: "disputes"

  defp side(:bullish), do: "Supports"
  defp side(_polarity), do: "No support"

  defp tone_ink(:bull), do: "supports"
  defp tone_ink(:bear), do: "disputes"
  defp tone_ink(:neutral), do: "lit"

  defp round1(value), do: Float.round(value / 1, 1)
end
