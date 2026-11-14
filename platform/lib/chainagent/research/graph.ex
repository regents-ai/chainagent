defmodule Chainagent.Research.Graph do
  @moduledoc """
  The plain computations on a chain's nodes and links: whether one node reaches
  another, the dated planes a chain is drawn on, and its spine. Nothing here reads
  or writes the database.
  """

  @doc """
  Whether `target` can be reached from `from` by following `edges`, each a
  `{from, to}` pair. A node reaches itself.
  """
  @spec reaches?([{term, term}], term, term) :: boolean
  def reaches?(edges, from, target) do
    next = Enum.group_by(edges, &elem(&1, 0), &elem(&1, 1))
    walk([from], next, MapSet.new(), target)
  end

  defp walk([], _next, _seen, _target), do: false
  defp walk([target | _], _next, _seen, target), do: true

  defp walk([id | rest], next, seen, target) do
    if MapSet.member?(seen, id),
      do: walk(rest, next, seen, target),
      else: walk(Map.get(next, id, []) ++ rest, next, MapSet.put(seen, id), target)
  end

  @doc """
  The chain's nodes on their dated planes, by id: one plane per `event_on` date,
  earliest first, then one plane of the undated nodes (`on: nil`). Within a plane,
  nodes come in the order the site learned of them.
  """
  @spec planes([map]) :: [%{on: Date.t() | nil, node_ids: [Ecto.UUID.t()]}]
  def planes(nodes) do
    nodes
    |> Enum.sort_by(&order_key/1)
    |> Enum.chunk_by(& &1.event_on)
    |> Enum.map(fn [first | _] = plane ->
      %{on: first.event_on, node_ids: Enum.map(plane, & &1.id)}
    end)
  end

  @doc """
  The chain's spine: one path of `led_to` links for each final node, each path a
  list of node ids from its first cause to that final node.

  A final node is one that a `led_to` link points to and that no `led_to` link
  leaves. Its path is the longest run of `led_to` links ending at it. When two runs
  are equally long, the one whose nodes come first in the chain's order wins, node
  by node. The chain's order is by `event_on`, undated last, then by when the site
  learned of the node, then by id. Paths are listed in the order of their final
  nodes. A chain without `led_to` links has no spine.

  `led_to` links never form a loop (`Chainagent.Research.Link`), so every run
  is finite.
  """
  @spec spine([map], [map]) :: [[Ecto.UUID.t()]]
  def spine(nodes, links),
    do: nodes |> Enum.sort_by(&order_key/1) |> Enum.map(& &1.id) |> spine_in_order(links)

  @doc """
  The spine as `spine/2` finds it, for nodes already in the chain's order, given
  by their ids: the order a revision lists them in once they stand on their
  planes (`ChainagentWeb.Components.ChainParts.from_revision/2`).
  """
  @spec spine_in_order([Ecto.UUID.t()], [map]) :: [[Ecto.UUID.t()]]
  def spine_in_order(order, links) do
    rank = order |> Enum.with_index() |> Map.new()

    led_to = for %{relation: :led_to} = link <- links, do: {link.from_node_id, link.to_node_id}
    causes = Enum.group_by(led_to, &elem(&1, 1), &elem(&1, 0))
    leaving = MapSet.new(led_to, &elem(&1, 0))

    led_to
    |> Enum.map(&elem(&1, 1))
    |> Enum.uniq()
    |> Enum.reject(&MapSet.member?(leaving, &1))
    |> Enum.sort_by(&Map.fetch!(rank, &1))
    |> Enum.map_reduce(%{}, &longest(&1, causes, rank, &2))
    |> elem(0)
  end

  defp longest(id, causes, rank, memo) do
    case memo do
      %{^id => path} ->
        {path, memo}

      _ ->
        {runs, memo} =
          causes |> Map.get(id, []) |> Enum.map_reduce(memo, &longest(&1, causes, rank, &2))

        path = first_longest(runs, rank) ++ [id]
        {path, Map.put(memo, id, path)}
    end
  end

  defp first_longest([], _rank), do: []

  defp first_longest(runs, rank),
    do: Enum.min_by(runs, fn run -> {-length(run), Enum.map(run, &Map.fetch!(rank, &1))} end)

  # Undated after dated; ISO dates sort as text for years 0 to 9999.
  defp order_key(node),
    do:
      {is_nil(node.event_on), node.event_on && Date.to_iso8601(node.event_on),
       DateTime.to_unix(node.inserted_at, :microsecond), node.id}
end
