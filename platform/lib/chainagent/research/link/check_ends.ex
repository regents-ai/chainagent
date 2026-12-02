defmodule Chainagent.Research.Link.CheckEnds do
  @moduledoc """
  Checks a new link's ends against its chain as it is, after
  `Chainagent.Research.Changes.TakeTurn` has locked the chain
  (`Chainagent.Research.Refused`):

  - both ends are nodes of the chain (`not_in_chain`), which the database also
    holds;
  - a link from a Series is a `bears_on` link to a point, a `bears_on` link
    starts at a Series, and no other link reaches one (`series_link`);
  - a `led_to` link between two dated nodes points from the earlier date to the
    same or a later one (`led_to_backward`);
  - a `led_to` link does not close a loop of `led_to` links, which it would when
    its end already leads to its start (`led_to_loop`).
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Chainagent.Research.{Graph, Link, Node, Refused}

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      chain_id = Ash.Changeset.get_attribute(changeset, :chain_id)
      from = Ash.Changeset.get_attribute(changeset, :from_node_id)
      to = Ash.Changeset.get_attribute(changeset, :to_node_id)
      relation = Ash.Changeset.get_attribute(changeset, :relation)

      case check(chain_id, from, to, relation, context) do
        :ok -> changeset
        {:error, error} -> Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  defp check(chain_id, from, to, relation, context) do
    with {:ok, ends} <-
           Node
           |> Ash.Query.filter(chain_id == ^chain_id and id in ^[from, to])
           |> Ash.read(scope: context),
         {:ok, ends} <- both(ends, from, to),
         :ok <- series(ends[from].kind, ends[to].kind, relation, from, to) do
      if relation == :led_to, do: led_to(chain_id, ends, from, to, context), else: :ok
    end
  end

  defp both(ends, from, to) do
    ends = Map.new(ends, &{&1.id, &1})

    case ends do
      %{^from => _, ^to => _} -> {:ok, ends}
      _ -> {:error, Refused.exception(code: :not_in_chain, ids: [from, to])}
    end
  end

  defp series(:series, :point, :bears_on, _from, _to), do: :ok

  defp series(from_kind, to_kind, relation, from, to)
       when :series in [from_kind, to_kind] or relation == :bears_on,
       do: {:error, Refused.exception(code: :series_link, ids: [from, to])}

  defp series(_from_kind, _to_kind, _relation, _from, _to), do: :ok

  defp led_to(chain_id, ends, from, to, context) do
    with :ok <- forward(ends[from].event_on, ends[to].event_on, from, to),
         {:ok, links} <-
           Link
           |> Ash.Query.filter(chain_id == ^chain_id and relation == :led_to)
           |> Ash.read(scope: context) do
      edges = Enum.map(links, &{&1.from_node_id, &1.to_node_id})

      if Graph.reaches?(edges, to, from),
        do: {:error, Refused.exception(code: :led_to_loop, ids: [from, to])},
        else: :ok
    end
  end

  defp forward(%Date{} = from_on, %Date{} = to_on, from, to) do
    if Date.after?(from_on, to_on),
      do: {:error, Refused.exception(code: :led_to_backward, ids: [from, to])},
      else: :ok
  end

  defp forward(_from_on, _to_on, _from, _to), do: :ok
end
