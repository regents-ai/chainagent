defmodule ChainagentWeb.Canvas.FeedPicture do
  @moduledoc """
  A Feed slice as a canvas (`ChainagentWeb.Canvas`): time down the page, a row
  for each step of the slice, and a lane for each chain in the page's Layers
  list, in its order, keeping its place and its colour whether it is on or
  off. A chain on shows the slice's items it holds as cards, each marked with
  Jev's label; every item on no chain on is a dot in the Lake beneath them, at
  its time, so turning a chain on lifts its items out of the Lake.
  """

  alias ChainagentWeb.Canvas
  alias ChainagentWeb.Components.ChainParts
  alias ChainagentWeb.TimeZone

  @label_order %{fact: 0, signal: 1, hype: 2}
  # How long each row of a slice lasts, in seconds.
  @rows %{hour: 600, day: 3600, week: 86_400}
  # The chains on when the address names none: the first few in the list.
  @first_on 3

  @doc "How many of the slice's items a chain holds, as its row in Layers says it."
  def items_word([_one]), do: "1 item"
  def items_word(items), do: "#{length(items)} items"

  @doc "The chains on when the address names none: the first few of `ids`, in the list's order."
  def first_on(ids), do: Enum.take(ids, @first_on)

  @doc """
  The picture for `items` (each `%{source, at}`, `at` when it was placed or
  kept) in `slice`, named in `zone`, with `chains` in the Layers list's order
  (each `%{chain, sources, on?}`, `sources` the ids of its items here).
  """
  def picture(items, chains, slice, zone) do
    step = Map.fetch!(@rows, slice.size)
    row = fn at -> div(DateTime.diff(at, slice.starts_at), step) end

    items =
      items
      |> Enum.sort_by(&{row.(&1.at), Map.get(@label_order, &1.source.label, 3), &1.source.id})
      |> Enum.map(&Map.put(&1, :row, row.(&1.at)))

    rows =
      for n <- items |> Enum.map(& &1.row) |> Enum.uniq() do
        %{key: n, label: row_label(slice.size, DateTime.add(slice.starts_at, n * step), zone)}
      end

    lanes =
      chains
      |> Enum.with_index()
      |> Enum.map(fn {%{chain: chain, sources: sources, on?: on?}, index} ->
        held = MapSet.new(sources)

        %{
          key: "c-#{chain.id}",
          on?: on?,
          title: chain.title,
          href: "/chains/#{chain.id}",
          mark: "circle",
          tone: Canvas.tone(index),
          line: :solid,
          cards:
            for(
              item <- items,
              item.source.id in held,
              do: card(item, "c-#{chain.id}-#{item.source.id}", slice.size, zone)
            )
        }
      end)

    shown = MapSet.new(for %{on?: true, sources: sources} <- chains, id <- sources, do: id)

    Canvas.layout(rows, lanes,
      dots: for(item <- items, item.source.id not in shown, do: dot(item, slice.size, zone))
    )
  end

  defp row_label(:week, at, zone), do: TimeZone.date(at, zone)
  defp row_label(_size, at, zone), do: TimeZone.clock(at, zone)

  defp moment(:week, at, zone), do: TimeZone.moment(at, zone)
  defp moment(_size, at, zone), do: TimeZone.clock(at, zone)

  defp card(%{source: source, at: at, row: row}, key, size, zone) do
    {kicker, mark} =
      case source.label do
        nil ->
          {"No label", "circle-dashed"}

        label ->
          {word, icon, _tone} = ChainParts.label_parts(label)
          {word, icon}
      end

    %{
      key: key,
      row: row,
      link: {:navigate, "/sources/#{source.id}"},
      title: source.title,
      mark: mark,
      kicker: kicker,
      label: source.label,
      reason: source.label && source.label_reason && ChainParts.label_reason(source.label_reason),
      origin: ChainParts.origin(source),
      when: moment(size, at, zone)
    }
  end

  defp dot(%{source: source, at: at, row: row}, size, zone),
    do: %{
      key: "d-#{source.id}",
      row: row,
      href: "/sources/#{source.id}",
      title: source.title,
      label: source.label,
      origin: ChainParts.origin(source),
      when: moment(size, at, zone)
    }
end
