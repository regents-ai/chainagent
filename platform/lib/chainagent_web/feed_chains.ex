defmodule ChainagentWeb.FeedChains do
  @moduledoc """
  The chains a Feed page shows beside its items, the same on the Canvas
  (`ChainagentWeb.Canvas.FeedPicture`) and on the River
  (`ChainagentWeb.Components.River`): on the Feed the public chains that placed
  the slice's items, on Yours the reader's own chains, in the Layers list's
  order. Each wears its chain colour by its place in that list, so a chain has
  the same colour in either view, and the same address (`?layers=`) turns on the
  same chains in both; with none named, the first few are on.
  """

  alias ChainagentWeb.Canvas

  # The chains on when the address names none: the first few in the list.
  @first_on 3

  @doc """
  The chains, each `%{chain, sources}` (`sources` the ids of the slice's items it
  holds) in the Layers list's order, with its colour (`tone`) and whether it is
  on (`on?`): on when the address's `layers` name it, or with none named, when
  it is one of the first few.
  """
  def list(chains, layers) do
    on = on(layers, Enum.map(chains, & &1.chain.id))

    chains
    |> Enum.with_index()
    |> Enum.map(fn {chain, index} ->
      Map.merge(chain, %{tone: Canvas.tone(index), on?: chain.chain.id in on})
    end)
  end

  @doc "The ids of the chains on, in the list's order."
  def on_ids(chains), do: for(%{on?: true, chain: chain} <- chains, do: chain.id)

  @doc "The Layers panel's one group, each chain a layer in its colour."
  def groups(chains) do
    [
      %{
        key: "chains",
        title: "C&E Chains",
        layers:
          Enum.map(chains, fn %{chain: chain, sources: sources, tone: tone, on?: on?} ->
            %{
              key: chain.id,
              title: chain.title,
              sub: items_word(sources),
              mark: "circle",
              tone: tone,
              line: :solid,
              on?: on?
            }
          end)
      }
    ]
  end

  defp on(nil, ids), do: Enum.take(ids, @first_on)
  defp on(layers, _ids), do: layers

  defp items_word([_one]), do: "1 item"
  defp items_word(items), do: "#{length(items)} items"
end
