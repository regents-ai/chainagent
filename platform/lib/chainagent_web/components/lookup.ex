defmodule ChainagentWeb.Components.Lookup do
  @moduledoc """
  A chain owner's lookup on the chain's Add view (`ChainagentWeb.ChainEditLive`):
  one field for words, spoken or typed, and the possible items the words find
  (`Chainagent.Research.Lookup`) as one deck of cards, events and markets
  together, the top card in front and the next peeking behind it.

  Each card is decided by its own buttons under the deck, or by throwing it:
  right for its claim (For, or Supports for a market), left against it
  (Against, or Disputes). The `LookupDeck` hook throws a card by pointer or the
  arrow keys, and every throw presses the matching button, so a person on a
  keyboard, or an agent, does the same with the buttons alone. The `LookupVoice`
  hook writes what the microphone hears into the field and sends it when the
  person stops speaking.
  """

  use Phoenix.Component

  alias ChainagentWeb.Components.ChainParts
  alias Phoenix.LiveView.JS
  alias Regent.{Icons, Primitives}

  # What each choice is called, and the way a card is thrown for it.
  @choices %{
    event: [{"against", "Against", "left"}, {"neither", "Neither", nil}, {"for", "For", "right"}],
    stream: [{"disputes", "Disputes", "left"}, {"supports", "Supports", "right"}]
  }

  # How long a card that has left stays on the page while it flies off.
  @leaving_ms 240

  @doc """
  The cards `events` and `streams` deal, in one deck: after every two events one
  market, until either runs out, then the rest of the other. Each card carries
  the `words` that found it, an id unique to the lookup `round`, and how many
  times it came `back` to the deck after a refused choice.
  """
  def deal(events, streams, words, round) do
    events
    |> Enum.map(&{:event, &1})
    |> interleave(Enum.map(streams, &{:stream, &1}))
    |> Enum.with_index(fn {kind, item}, index ->
      %{id: "#{round}-#{index}", kind: kind, item: item, words: words, sending?: false, back: 0}
    end)
  end

  defp interleave([first, second | events], [stream | streams]),
    do: [first, second, stream | interleave(events, streams)]

  defp interleave(events, streams), do: events ++ streams

  @doc "A choice's word, as the line after it lands says it: For, Supports, ..."
  def word(choice) do
    @choices
    |> Map.values()
    |> List.flatten()
    |> Enum.find_value(fn {value, label, _way} -> value == choice && label end)
  end

  attr :words, :string, required: true
  attr :target, :any, required: true

  @doc """
  The words to look up: a large field, the microphone where the browser can
  listen, and Look up.
  """
  def lookup_form(assigns) do
    ~H"""
    <form
      id="lookup-form"
      class="lookup"
      phx-hook="LookupVoice"
      phx-change="words"
      phx-submit="look_up"
      phx-target={@target}
    >
      <label for="lookup-words" class="lookup__label">Lookup</label>
      <div class="lookup__bar">
        <input
          id="lookup-words"
          name="words"
          type="search"
          value={@words}
          class="lookup__field"
          placeholder="Search events, headlines, or markets…"
          maxlength="300"
          autocomplete="off"
          enterkeyhint="search"
          required
          phx-debounce="250"
        />
        <button
          id="lookup-voice"
          type="button"
          class="lookup__voice"
          aria-pressed="false"
          aria-label="Voice"
          hidden
          phx-mounted={JS.ignore_attributes(["hidden", "aria-pressed"])}
        >
          <Icons.icon name="mic" />
        </button>
        <Primitives.button id="lookup-submit" type="submit" class="lookup__submit">
          Look up
        </Primitives.button>
      </div>
      <p id="lookup-voice-said" class="lookup__said" aria-live="polite" phx-update="ignore"></p>
    </form>
    """
  end

  attr :state, :atom,
    required: true,
    doc: "the lookup's: `:idle`, `:loading`, `:ready` or `:refused`"

  attr :refused, :string, default: nil, doc: "the lookup's refusal, in the backend's words"
  attr :cards, :list, required: true, doc: "the lookup's cards still to decide or sending"
  attr :total, :integer, required: true, doc: "how many cards the lookup dealt"
  attr :said, :string, default: nil, doc: "the answer to the last choice"
  attr :target, :any, required: true

  @doc """
  The deck: its top three cards waiting, in front first, with the top card's
  buttons and how far through the deck it is under them. It keeps one height
  through waiting, loading, cards and done.
  """
  def deck(assigns) do
    waiting = Enum.reject(assigns.cards, & &1.sending?)
    top = List.first(waiting)

    assigns =
      assign(assigns,
        shown: waiting |> Enum.take(3) |> Enum.with_index(),
        top: top,
        place: assigns.total - length(waiting) + 1,
        choices: top && Map.fetch!(@choices, top.kind)
      )

    ~H"""
    <section
      id="lookup-deck"
      class="lookup-deck"
      aria-label="Results"
      data-state={@state}
      phx-hook="LookupDeck"
    >
      <div
        class="lookup-deck__stage"
        role="group"
        aria-label="Cards"
        tabindex={@state == :ready and @top != nil and "0"}
      >
        <div :if={@state == :loading} id="lookup-loading" class="lookup-deck__note" role="status">
          <span class="lookup-deck__pulse" aria-hidden="true"></span>
          <span>Looking</span>
        </div>
        <p :if={@state == :refused} id="lookup-refused" class="lookup-deck__note" role="alert">
          {@refused}
        </p>
        <Primitives.empty_state
          :if={@state == :idle}
          id="lookup-idle"
          class="lookup-deck__note"
          title="Results"
        >
          Speak or type a few words.
        </Primitives.empty_state>
        <Primitives.empty_state
          :if={@state == :ready and @total == 0}
          id="lookup-none"
          class="lookup-deck__note"
          title="No results"
        />
        <Primitives.empty_state
          :if={@state == :ready and @total > 0 and is_nil(@top)}
          id="lookup-done"
          class="lookup-deck__note"
          title="Done"
        />
        <.card :for={{card, depth} <- @shown} :if={@state == :ready} card={card} depth={depth} />
      </div>

      <div class="lookup-deck__controls">
        <fieldset :if={@state == :ready and @top} id="lookup-choices" class="lookup-deck__choices">
          <legend class="visually-hidden">Choice</legend>
          <Primitives.button
            :for={{value, label, way} <- @choices}
            id={"lookup-#{value}"}
            type="button"
            variant="secondary"
            arrow={false}
            class="lookup-deck__choice"
            data-throw={way}
            phx-click="choose"
            phx-value-card={@top.id}
            phx-value-choice={value}
            phx-target={@target}
          >
            {label}
          </Primitives.button>
          <Primitives.button
            id="lookup-skip"
            type="button"
            variant="quiet"
            arrow={false}
            class="lookup-deck__choice"
            data-throw="skip"
            phx-click="choose"
            phx-value-card={@top.id}
            phx-value-choice="skip"
            phx-target={@target}
          >
            Skip
          </Primitives.button>
        </fieldset>
        <p class="lookup-deck__meta">
          <span :if={@state == :ready and @top} id="lookup-count" class="lookup-deck__count">
            <Primitives.figure value={ChainagentWeb.Format.int(@place)} /> of
            <Primitives.figure value={ChainagentWeb.Format.int(@total)} />
          </span>
          <span id="lookup-said" class="lookup-deck__said" title={@said} aria-live="polite">
            {@said}
          </span>
        </p>
      </div>
    </section>
    """
  end

  attr :card, :map, required: true
  attr :depth, :integer, required: true, doc: "0 for the top card, then 1 and 2 behind it"

  defp card(assigns) do
    ways =
      for {_value, label, way} <- Map.fetch!(@choices, assigns.card.kind), way, do: {way, label}

    assigns = assign(assigns, :ways, ways)

    ~H"""
    <article
      id={"lookup-card-#{@card.id}-#{@card.back}"}
      class="lookup-card"
      data-kind={@card.kind}
      data-depth={@depth}
      aria-hidden={@depth > 0 && "true"}
      inert={@depth > 0}
      phx-mounted={JS.ignore_attributes(["style", "data-leaning", "data-thrown"])}
      phx-remove={JS.transition("lookup-card--leaving", time: leaving_ms())}
    >
      <span :for={{way, label} <- @ways} class="lookup-card__lean" data-way={way} aria-hidden="true">
        {label}
      </span>
      <%= case @card.kind do %>
        <% :event -> %>
          <p class="lookup-card__top">
            <Primitives.status>Event</Primitives.status>
            <span class="lookup-card__day">{ChainParts.date(@card.item.on)}</span>
          </p>
          <h3 class="lookup-card__title" title={@card.item.title}>{@card.item.title}</h3>
          <p class="lookup-card__foot">
            <span class="lookup-card__from" title={ChainParts.publisher(@card.item)}>
              {ChainParts.publisher(@card.item)}
            </span>
            <a
              href={@card.item.url}
              class="lookup-card__link"
              target="_blank"
              rel="noopener noreferrer"
            >
              Open<Icons.icon name="arrow-up-right" />
            </a>
          </p>
        <% :stream -> %>
          <p class="lookup-card__top">
            <Primitives.status tone="info">Series</Primitives.status>
            <span class="lookup-card__day">Polymarket · {@card.item.outcome}</span>
          </p>
          <h3 class="lookup-card__title" title={@card.item.name}>{@card.item.name}</h3>
          <p class="lookup-card__foot">
            <span class="lookup-card__from">Polymarket</span>
            <a
              href={@card.item.url}
              class="lookup-card__link"
              target="_blank"
              rel="noopener noreferrer"
            >
              Open<Icons.icon name="arrow-up-right" />
            </a>
          </p>
      <% end %>
    </article>
    """
  end

  defp leaving_ms, do: @leaving_ms
end
