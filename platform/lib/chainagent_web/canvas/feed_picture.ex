defmodule ChainagentWeb.Canvas.FeedPicture do
  @moduledoc """
  A Feed slice as a canvas (`ChainagentWeb.Canvas`): the slice's Lake items in
  the first lane, down the page by when each was placed or kept, those in the
  same moment by Jev's label, Fact, Signal, Hype, then no label, each card
  marked with its label. Each chain switched on stands in a lane of its own to
  the right, with a mark level with each of its items, joined to it, so the
  chain shows where its items sit. Each chain keeps one colour, mark and line,
  given by its place in the list of chains, so turning another on or off never
  changes it.
  """

  alias ChainagentWeb.Canvas
  alias ChainagentWeb.Components.ChainParts
  alias ChainagentWeb.TimeZone

  @looks [
    %{tone: "var(--ash-ink)", shape: :circle, mark: "circle", line: :solid},
    %{tone: "var(--ash-signal)", shape: :square, mark: "square", line: :dashed},
    %{tone: "var(--ash-quiet)", shape: :diamond, mark: "diamond", line: :dotted},
    %{tone: "var(--ash-ink)", shape: :triangle, mark: "triangle", line: :dashed},
    %{tone: "var(--ash-signal)", shape: :diamond, mark: "diamond", line: :solid},
    %{tone: "var(--ash-quiet)", shape: :triangle, mark: "triangle", line: :solid}
  ]
  @label_order %{fact: 0, signal: 1, hype: 2}
  @tones %{
    "neutral" => "var(--ash-quiet)",
    "info" => "var(--ash-ink)",
    "warning" => "var(--ash-signal)"
  }
  # How long each row of a slice lasts, in seconds.
  @rows %{hour: 600, day: 3600, week: 86_400}

  @doc "The look of the chain at `index` in the page's list of chains."
  def look(index), do: Enum.at(@looks, rem(index, length(@looks)))

  @doc "How many of the slice's items a chain holds, as its row in Layers says it."
  def items_word([_one]), do: "1 item"
  def items_word(items), do: "#{length(items)} items"

  @doc """
  The picture for `items` (each `%{source, at}`, `at` when it was placed or
  kept) in `slice`, named in `zone`, with the chains on (each `%{chain, index,
  sources}`, `sources` the ids of its items here).
  """
  def picture(items, chains, slice, zone) do
    step = Map.fetch!(@rows, slice.size)
    row = fn at -> div(DateTime.diff(at, slice.starts_at), step) end

    cards =
      items
      |> Enum.sort_by(&{row.(&1.at), Map.get(@label_order, &1.source.label, 3)})
      |> Enum.map(&card(&1, row.(&1.at), slice.size, zone))

    rows =
      for n <- cards |> Enum.map(& &1.row) |> Enum.uniq() do
        at = DateTime.add(slice.starts_at, n * step)
        %{key: n, label: row_label(slice.size, at, zone)}
      end

    lake = %{
      key: "lake",
      kind: :cards,
      title: "Lake",
      href: nil,
      mark: "layers",
      tone: "var(--ash-quiet)",
      line: :solid,
      cards: cards
    }

    lanes =
      for %{chain: chain, index: index, sources: sources} <- chains do
        look = look(index)

        %{
          key: "c-#{chain.id}",
          kind: :marks,
          title: chain.title,
          href: "/chains/#{chain.id}",
          mark: look.mark,
          shape: look.shape,
          tone: look.tone,
          line: look.line,
          marks: for(id <- sources, do: %{key: "#{chain.id}-#{id}", card: "i-#{id}"})
        }
      end

    Canvas.layout(rows, [lake | lanes], [])
  end

  defp row_label(:week, at, zone), do: TimeZone.date(at, zone)
  defp row_label(_size, at, zone), do: TimeZone.clock(at, zone)

  defp card(%{source: source, at: at}, row, size, zone) do
    {kicker, mark, tone} =
      case source.label do
        nil ->
          {"No label", "circle-dashed", "var(--ash-quiet)"}

        label ->
          {word, icon, tone} = ChainParts.label_parts(label)
          {word, icon, Map.fetch!(@tones, tone)}
      end

    %{
      key: "i-#{source.id}",
      row: row,
      link: {:navigate, "/sources/#{source.id}"},
      title: source.title,
      mark: mark,
      kicker: kicker,
      label: source.label,
      reason: source.label && source.label_reason && ChainParts.label_reason(source.label_reason),
      origin: ChainParts.origin(source),
      when: if(size == :week, do: TimeZone.moment(at, zone), else: TimeZone.clock(at, zone)),
      tone: tone
    }
  end
end
