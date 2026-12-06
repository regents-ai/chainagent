defmodule Chainagent.Research.FeedEntry.FilterFollowing do
  @moduledoc """
  Narrows `Chainagent.Research.FeedEntry` `:stream` to entries from people or
  chains the reader follows when `scope: :following` is requested. Returns an
  empty query when signed out or following nobody.
  """

  use Ash.Resource.Preparation
  require Ash.Query

  alias Chainagent.Research.Follow

  @impl true
  def prepare(query, _opts, context) do
    case Ash.Query.get_argument(query, :scope) do
      :following -> filter_for_actor(query, context.actor)
      _everyone -> query
    end
  end

  defp filter_for_actor(query, nil), do: Ash.Query.filter(query, false)

  defp filter_for_actor(query, actor) do
    case Follow |> Ash.Query.for_read(:mine_all, %{}, actor: actor) |> Ash.read(actor: actor) do
      {:ok, []} ->
        Ash.Query.filter(query, false)

      {:ok, follows} ->
        people = for %{subject_kind: :person, subject_person_id: id} <- follows, do: id
        chains = for %{subject_kind: :chain, subject_chain_id: id} <- follows, do: id
        apply_follow_filter(query, people, chains)

      {:error, _error} ->
        Ash.Query.filter(query, false)
    end
  end

  defp apply_follow_filter(query, [], []), do: Ash.Query.filter(query, false)

  defp apply_follow_filter(query, people, []),
    do: Ash.Query.filter(query, actor_id in ^people)

  defp apply_follow_filter(query, [], chains),
    do: Ash.Query.filter(query, chain_id in ^chains)

  defp apply_follow_filter(query, people, chains),
    do: Ash.Query.filter(query, actor_id in ^people or chain_id in ^chains)
end
