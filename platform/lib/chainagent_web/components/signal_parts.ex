defmodule ChainagentWeb.Components.SignalParts do
  @moduledoc """
  Restrained, tabular UI components for:
  - live Hyperliquid & Polymarket price markers (`live_markers_strip/1`, `market_pulse/1`)
  - 3-axis Jev Hype / Fact / Signal readouts (`hfs_scores/1`)
  - per-card thesis signal routing (`thesis_router/1`) letting people send any
    daily event or Lake item as Agree or Disagree to any of their C&E Chains.
  """

  use Phoenix.Component
  use ChainagentWeb, :verified_routes

  alias Regent.Icons

  attr :id, :string, required: true
  attr :markers, :list, default: []
  attr :watchlist_matches, :list, default: []
  attr :heading, :string, default: "Live price markers"

  @doc "Horizontal strip of live Hyperliquid perp and Polymarket odds markers for a C&E Chain."
  def live_markers_strip(assigns) do
    ~H"""
    <section
      :if={@markers != [] or @watchlist_matches != []}
      id={@id}
      class="signal-markers"
      aria-label={@heading}
    >
      <div :if={@watchlist_matches != []} id={"#{@id}-watchlist"} class="signal-watchlist-match">
        <Icons.icon name="wallet" />
        <span>Touches your watchlist:</span>
        <strong>{Enum.join(@watchlist_matches, " · ")}</strong>
      </div>

      <ul :if={@markers != []} class="signal-markers__list">
        <li :for={marker <- @markers} class="signal-marker" data-venue={marker.venue}>
          <a
            href={marker.url}
            target="_blank"
            rel="noopener noreferrer"
            class="signal-marker__link"
          >
            <span class="signal-marker__venue">{marker.venue_label}</span>
            <span class="signal-marker__label">{marker.label}</span>
            <span class="signal-marker__price">{marker.price_text}</span>
            <span
              :if={marker.delta_text}
              class={["signal-marker__delta", "signal-marker__delta--#{marker.delta_dir}"]}
            >
              {marker.delta_text}
            </span>
            <span :if={marker.funding_text} class="signal-marker__funding">
              {marker.funding_text}
            </span>
          </a>
        </li>
      </ul>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :pulse, :map, required: true

  @doc "Compact live Market Pulse bar combining Hyperliquid majors and active Polymarket catalysts."
  def market_pulse(assigns) do
    hl = Map.get(assigns.pulse, :hyperliquid, [])
    pm = Map.get(assigns.pulse, :polymarket, [])
    assigns = assign(assigns, hl: hl, pm: pm, empty?: hl == [] and pm == [])

    ~H"""
    <div
      :if={!@empty?}
      id={@id}
      class="signal-pulse"
      aria-label="Live Hyperliquid and Polymarket markers"
    >
      <div :if={@hl != []} class="signal-pulse__group">
        <span class="signal-pulse__group-label">Hyperliquid</span>
        <ul class="signal-markers__list">
          <li
            :for={marker <- @hl}
            class="signal-marker"
            data-venue="hyperliquid"
            data-watched={to_string(marker.watched?)}
          >
            <a href={marker.url} target="_blank" rel="noopener noreferrer" class="signal-marker__link">
              <span class="signal-marker__label">{marker.label}</span>
              <span class="signal-marker__price">{marker.price_text}</span>
              <span
                :if={marker.delta_text}
                class={["signal-marker__delta", "signal-marker__delta--#{marker.delta_dir}"]}
              >
                {marker.delta_text}
              </span>
            </a>
          </li>
        </ul>
      </div>

      <div :if={@pm != []} class="signal-pulse__group">
        <span class="signal-pulse__group-label">Polymarket</span>
        <ul class="signal-markers__list">
          <li :for={marker <- @pm} class="signal-marker" data-venue="polymarket">
            <a href={marker.url} target="_blank" rel="noopener noreferrer" class="signal-marker__link">
              <span class="signal-marker__label">{marker.label}</span>
              <span class="signal-marker__price">{marker.price_text}</span>
              <span
                :if={marker.delta_text}
                class={["signal-marker__delta", "signal-marker__delta--#{marker.delta_dir}"]}
              >
                {marker.delta_text}
              </span>
            </a>
          </li>
        </ul>
      </div>
    </div>
    """
  end

  attr :source, :map, required: true

  @doc "Compact 3-axis Jev Hype / Fact / Signal score readout."
  def hfs_scores(assigns) do
    has_scores? = is_integer(Map.get(assigns.source, :signal_score))
    assigns = assign(assigns, :has_scores?, has_scores?)

    ~H"""
    <span :if={@has_scores?} class="signal-hfs" aria-label="Jev Signal, Fact, and Hype scores">
      <span>S {@source.signal_score}</span>
      <span>F {@source.fact_score}</span>
      <span>H {@source.hype_score}</span>
      <span :if={@source.suspect_combo} class="signal-hfs__suspect">Unverified hype</span>
    </span>
    """
  end

  attr :id, :string, required: true
  attr :source_id, :string, required: true
  attr :actor, :map, default: nil
  attr :my_chains, :list, default: []
  attr :selected_chain_id, :string, default: nil
  attr :routed, :map, default: nil
  attr :myself, :any, required: true

  @doc """
  Per-card thesis router: lets signed-in users pick any of their C&E Chains and send
  an incoming signal as Agree (`supports`), Disagree (`contradicts`), or Skip.
  """
  def thesis_router(assigns) do
    ~H"""
    <div id={@id} class="signal-router">
      <%= cond do %>
        <% @routed != nil -> %>
          <div id={"#{@id}-result"} class="signal-router__done" role="status">
            <span class={["signal-router__stance", "signal-router__stance--#{@routed.bearing}"]}>
              {routed_label(@routed.bearing)}
            </span>
            <span :if={@routed.chain_title}>
              on <.link navigate={~p"/chains/#{@routed.chain_id}"}>{@routed.chain_title}</.link>
            </span>
          </div>
        <% is_nil(@actor) -> %>
          <p class="signal-router__guest">
            <button
              type="button"
              class="signal-router__signin"
              data-account-target="sign-in"
            >
              Sign in
            </button>
            to send signals as Agree or Disagree to your C&amp;E Chains.
          </p>
        <% @my_chains == [] -> %>
          <p class="signal-router__guest">
            <.link navigate={~p"/app/chains"}>Create a C&amp;E Chain</.link>
            to route signals as Agree or Disagree.
          </p>
        <% true -> %>
          <form
            id={"#{@id}-form"}
            class="signal-router__form"
            phx-change="pick_signal_chain"
            phx-target={@myself}
          >
            <input type="hidden" name="source_id" value={@source_id} />
            <label class="visually-hidden" for={"#{@id}-chain"}>Target C&amp;E Chain</label>
            <select id={"#{@id}-chain"} name="chain_id" class="signal-router__select">
              <option
                :for={chain <- @my_chains}
                value={chain.id}
                selected={chain.id == @selected_chain_id}
              >
                {chain.title}
              </option>
            </select>
            <div class="signal-router__actions" role="group" aria-label="Send signal to thesis">
              <button
                id={"#{@id}-agree"}
                type="button"
                class="signal-router__btn signal-router__btn--agree"
                phx-click="route_signal"
                phx-value-source={@source_id}
                phx-value-chain={@selected_chain_id || hd(@my_chains).id}
                phx-value-stance="agree"
                phx-target={@myself}
              >
                Agree
              </button>
              <button
                id={"#{@id}-disagree"}
                type="button"
                class="signal-router__btn signal-router__btn--disagree"
                phx-click="route_signal"
                phx-value-source={@source_id}
                phx-value-chain={@selected_chain_id || hd(@my_chains).id}
                phx-value-stance="disagree"
                phx-target={@myself}
              >
                Disagree
              </button>
              <button
                id={"#{@id}-skip"}
                type="button"
                class="signal-router__btn signal-router__btn--skip"
                phx-click="route_signal"
                phx-value-source={@source_id}
                phx-value-chain={@selected_chain_id || hd(@my_chains).id}
                phx-value-stance="skip"
                phx-target={@myself}
              >
                Skip
              </button>
            </div>
          </form>
      <% end %>
    </div>
    """
  end

  defp routed_label(:supports), do: "Sent as Agree"
  defp routed_label(:contradicts), do: "Sent as Disagree"
  defp routed_label(:skipped), do: "Skipped"
  defp routed_label(_), do: "Saved"
end
