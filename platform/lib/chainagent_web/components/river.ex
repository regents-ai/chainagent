defmodule ChainagentWeb.Components.River do
  @moduledoc """
  The Feed's fourth view, the River (`docs/prd.md` §6): the slice's items as a
  readable column at the left, newest first, and the chains on to its right as
  columns, each with its name and claim at the top, a spine in its chain colour
  and a small card at the row of each item it holds, joined to that item by a
  line: solid for placed, dotted for kept and waiting. The chains are those
  `ChainagentWeb.FeedChains` gives, in the same colours as the Canvas, turned on
  from the same Layers panel (`ChainagentWeb.Components.Canvas.layers/1`).

  It is a reading view: the page scrolls it down, and only the chains' columns
  scroll sideways, in their own area beside the item column, which stays put. Rows and their
  controls come first in the page's order, then each chain's cards, so the
  keyboard meets them so. On a phone the item column stands alone, each row
  naming the chains it is on as chips in their colours, each a link to its
  chain. It is laid out by the stylesheet alone (`components/river.css`); the
  lines are drawn behind the cards and hidden from assistive tech, which reads
  each card's words.
  """

  use Phoenix.Component
  use ChainagentWeb, :verified_routes

  alias ChainagentWeb.Components.ChainParts
  alias Regent.Icons

  attr :id, :string, required: true

  attr :rows, :list,
    required: true,
    doc:
      "each `%{source, places}` in the order read, each place `%{chain, tone, waiting?, href}`, one per chain"

  attr :chains, :list,
    required: true,
    doc: "the chains, each `%{chain, tone, on?}`, in the Layers list's order"

  slot :row, required: true, doc: "what a row shows under its title, given the row"
  slot :layers, doc: "the Layers panel"

  def river(assigns) do
    on = Enum.filter(assigns.chains, & &1.on?)

    assigns =
      assign(assigns,
        columns: Enum.with_index(on, &column(&1, &2, assigns.rows)),
        on_ids: MapSet.new(on, & &1.chain.id)
      )

    ~H"""
    <section id={@id} class="river" aria-labelledby={"#{@id}-title"}>
      <div :if={@layers != [] and @chains != []} id={"#{@id}-layers"} class="river__layers" popover>
        {render_slot(@layers)}
      </div>
      <div
        class="river__grid"
        data-chains={to_string(@columns != [])}
        style={"--river-rows: #{length(@rows)}; --river-chains: #{length(@columns)}"}
      >
        <div class="river__head">
          <h2 id={"#{@id}-title"} class="river__title">River</h2>
          <button
            :if={@layers != [] and @chains != []}
            id={"#{@id}-layers-toggle"}
            type="button"
            class="river__layers-toggle"
            popovertarget={"#{@id}-layers"}
          >
            <Icons.icon name="layers" /> Layers
          </button>
        </div>
        <ol class="river__rows" aria-labelledby={"#{@id}-title"}>
          <li
            :for={row <- @rows}
            id={"#{@id}-row-#{row.source.id}"}
            class="river-row"
            data-label={row.source.label || "none"}
          >
            <.row_head id={"#{@id}-row-#{row.source.id}"} source={row.source} />
            {render_slot(@row, row)}
            <ul :if={row.places != []} class="river-row__chips" aria-label="C&E Chains">
              <li :for={place <- row.places}>
                <.link
                  id={"#{@id}-row-#{row.source.id}-chip-#{place.chain.id}"}
                  navigate={place.href}
                  class="river-chip"
                  title={place.chain.title}
                  data-tone={place.tone}
                  data-waiting={to_string(place.waiting?)}
                >
                  <span class="river-chip__label">{place.chain.title}</span>
                </.link>
              </li>
            </ul>
            <span class="river-row__ends" aria-hidden="true">
              <span
                :for={place <- row.places}
                :if={MapSet.member?(@on_ids, place.chain.id)}
                class="river-row__end"
                data-tone={place.tone}
                data-waiting={to_string(place.waiting?)}
              ></span>
            </span>
          </li>
        </ol>
        <div :if={@columns != []} class="river__chains">
          <section
            :for={column <- @columns}
            id={"#{@id}-chain-#{column.chain.id}"}
            class="river-chain"
            data-tone={column.tone}
            style={"grid-column: #{column.at + 1}; --at: #{column.at}"}
            aria-labelledby={"#{@id}-chain-#{column.chain.id}-title"}
          >
            <div class="river-chain__head">
              <h3 id={"#{@id}-chain-#{column.chain.id}-title"} class="river-chain__name">
                <.link navigate={~p"/chains/#{column.chain.id}"} title={column.chain.title}>
                  {column.chain.title}
                </.link>
              </h3>
              <p class="river-chain__claim" title={column.chain.claim}>{column.chain.claim}</p>
            </div>
            <ol class="river-chain__cards">
              <li
                :for={card <- column.cards}
                id={"#{@id}-card-#{column.chain.id}-#{card.source.id}"}
                class="river-card"
                data-waiting={to_string(card.waiting?)}
                style={"grid-row: #{card.row}"}
              >
                <.link navigate={card.href} class="river-card__link">
                  <.mark source={card.source} />
                  <span class="river-card__title" title={card.source.title}>{card.source.title}</span>
                </.link>
              </li>
            </ol>
          </section>
        </div>
      </div>
    </section>
    """
  end

  # A chain's column: where it stands, and a card at the row of each item it holds.
  defp column(%{chain: chain, tone: tone}, at, rows) do
    cards =
      for {row, n} <- Enum.with_index(rows, 1),
          place <- row.places,
          place.chain.id == chain.id,
          do: %{source: row.source, waiting?: place.waiting?, href: place.href, row: n}

    %{chain: chain, tone: tone, at: at, cards: cards}
  end

  attr :id, :string, required: true
  attr :source, :map, required: true

  # A row's first line: Jev's mark, the title, a link to the item, and where it came from.
  defp row_head(assigns) do
    ~H"""
    <p class="river-row__head">
      <.mark source={@source} />
      <.link
        id={"#{@id}-title"}
        navigate={~p"/sources/#{@source.id}"}
        class="river-row__title"
        title={@source.title}
      >
        {@source.title}
      </.link>
      <span
        id={"#{@id}-origin"}
        class="river-row__origin"
        title={ChainParts.origin(@source)}
      >
        {ChainParts.origin(@source)}
      </span>
    </p>
    """
  end

  attr :source, :map, required: true

  # Jev's label as its mark, its word for screen readers.
  defp mark(assigns) do
    {word, icon} = ChainParts.label_mark(assigns.source.label)
    assigns = assign(assigns, word: word, icon: icon)

    ~H"""
    <span class="river-mark" data-label={@source.label || "none"}>
      <Icons.icon name={@icon} /><span class="visually-hidden">{@word}</span>
    </span>
    """
  end
end
