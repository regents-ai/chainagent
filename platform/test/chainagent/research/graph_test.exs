defmodule Chainagent.Research.GraphTest do
  # Invariant: the spine is, for each final node, the longest led_to run ending at
  # it, equal runs settled by the chain's order; planes group nodes by date,
  # earliest first, undated last.
  use ExUnit.Case, async: true

  alias Chainagent.Research.Graph

  test "a chain without led_to links has no spine" do
    [a, b] = nodes([~D[2026-01-01], nil])
    assert Graph.spine([a, b], [link(a, b, :supports)]) == []
  end

  test "each final node's spine is the longest led_to run ending at it" do
    [a, b, c, d, e] = nodes([~D[2026-01-01], ~D[2026-01-02], ~D[2026-01-03], ~D[2026-01-04], nil])

    links = [
      link(a, b, :led_to),
      link(b, c, :led_to),
      link(a, c, :led_to),
      link(c, d, :led_to),
      link(a, e, :led_to),
      link(e, d, :supports)
    ]

    assert Graph.spine([e, d, c, b, a], links) == [[a.id, b.id, c.id, d.id], [a.id, e.id]]
  end

  test "equal runs are settled by the chain's order, node by node" do
    # b and c are both one step from a and one step to d; b is earlier.
    [a, b, c, d] = nodes([~D[2026-01-01], ~D[2026-01-02], ~D[2026-01-03], ~D[2026-01-04]])
    assert Graph.spine([a, b, c, d], diamond(a, b, c, d)) == [[a.id, b.id, d.id]]

    # Same date: the node the site learned of first comes first.
    [a, b, c, d] = nodes([nil, ~D[2026-01-02], ~D[2026-01-02], nil])
    assert Graph.spine([a, b, c, d], diamond(a, b, c, d)) == [[a.id, b.id, d.id]]
  end

  defp diamond(a, b, c, d),
    do: [link(a, c, :led_to), link(c, d, :led_to), link(a, b, :led_to), link(b, d, :led_to)]

  test "planes group nodes by date, earliest first, undated last, each in the order learned" do
    [a, b, c, d] = nodes([nil, ~D[2026-02-01], ~D[2026-01-01], ~D[2026-02-01]])

    assert Graph.planes([d, c, b, a]) == [
             %{on: ~D[2026-01-01], node_ids: [c.id]},
             %{on: ~D[2026-02-01], node_ids: [b.id, d.id]},
             %{on: nil, node_ids: [a.id]}
           ]
  end

  test "reaches? follows edges, and a node reaches itself" do
    edges = [{:a, :b}, {:b, :c}, {:c, :b}]
    assert Graph.reaches?(edges, :a, :c)
    assert Graph.reaches?(edges, :d, :d)
    refute Graph.reaches?(edges, :c, :a)
  end

  # Nodes learned of one microsecond apart, in list order.
  defp nodes(dates) do
    start = ~U[2026-11-13 00:00:00.000000Z]

    dates
    |> Enum.with_index()
    |> Enum.map(fn {on, index} ->
      %{
        id: Ecto.UUID.generate(),
        event_on: on,
        inserted_at: DateTime.add(start, index, :microsecond)
      }
    end)
  end

  defp link(from, to, relation),
    do: %{from_node_id: from.id, to_node_id: to.id, relation: relation}
end
