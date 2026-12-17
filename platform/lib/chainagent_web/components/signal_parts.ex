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

  alias ChainagentWeb.Format
  alias Regent.{Charts, Icons, Primitives}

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
            <span class="signal-marker__label" title={marker.label}>{marker.label}</span>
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
  attr :order, :string, default: nil
  attr :target, :any, default: nil

  @doc "Compact live Market Pulse bar combining Hyperliquid majors and active Polymarket catalysts."
  def market_pulse(assigns) do
    hl = Map.get(assigns.pulse, :hyperliquid, [])
    pm = Map.get(assigns.pulse, :polymarket, [])

    hl =
      if assigns.order == "best" do
        Enum.sort_by(hl, &{is_number(&1.change_24h_pct), &1.change_24h_pct}, :desc)
      else
        hl
      end

    changes =
      for %{change_24h_pct: value} = m <- hl,
          is_number(value),
          do: %{label: m.label, value: value, figure: m.delta_text}

    assigns =
      assign(assigns,
        hl: hl,
        pm: pm,
        changes: changes,
        chart?: assigns.order != nil and match?([_, _ | _], changes),
        empty?: hl == [] and pm == []
      )

    ~H"""
    <div
      :if={!@empty?}
      id={@id}
      class="signal-pulse"
      aria-label="Live Hyperliquid and Polymarket markers"
    >
      <Charts.bars
        :if={@chart?}
        id={"#{@id}-changes"}
        label="Hyperliquid · 24h change (%)"
        points={@changes}
        phx-hook="ParticleChart"
        signed
      >
        <:period>
          <form id={"#{@id}-sort"} phx-change="pulse_order" phx-target={@target}>
            <Primitives.segmented
              id={"#{@id}-order"}
              label="Token order"
              name="order"
              phx-hook="MotionTravel"
              options={[%{value: "market", label: "Default"}, %{value: "best", label: "Best first"}]}
              value={@order}
            />
          </form>
        </:period>
      </Charts.bars>
      <div :if={@hl != []} class="signal-pulse__group">
        <span :if={!@chart?} class="signal-pulse__group-label">Hyperliquid</span>
        <ul class="signal-markers__list">
          <li
            :for={marker <- @hl}
            class="signal-marker"
            data-venue="hyperliquid"
            data-watched={to_string(marker.watched?)}
          >
            <a href={marker.url} target="_blank" rel="noopener noreferrer" class="signal-marker__link">
              <span class="signal-marker__label" title={marker.label}>{marker.label}</span>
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
              <span class="signal-marker__label" title={marker.label}>{marker.label}</span>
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
    chains = assigns.my_chains || []
    selected_id = assigns.selected_chain_id || (List.first(chains) && List.first(chains).id)
    selected_chain = Enum.find(chains, &(&1.id == selected_id)) || List.first(chains)
    options = router_chain_options(chains, selected_chain)

    assigns =
      assign(assigns,
        selected_id: selected_chain && selected_chain.id,
        selected_title: selected_chain && selected_chain.title,
        chain_options: options
      )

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
            <select
              id={"#{@id}-chain"}
              name="chain_id"
              class="signal-router__select"
              title={@selected_title}
            >
              <option
                :for={chain <- @chain_options}
                value={chain.id}
                selected={chain.id == @selected_id}
              >
                {Format.truncate(chain.title, 48)}
              </option>
            </select>
            <div class="signal-router__actions" role="group" aria-label="Send signal to thesis">
              <button
                id={"#{@id}-agree"}
                type="button"
                class="signal-router__btn signal-router__btn--agree"
                phx-click="route_signal"
                phx-value-source={@source_id}
                phx-value-chain={@selected_id}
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
                phx-value-chain={@selected_id}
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
                phx-value-chain={@selected_id}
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

  defp router_chain_options(chains, nil), do: Enum.take(chains, 20)

  defp router_chain_options(chains, selected) do
    first_20 = Enum.take(chains, 20)

    if Enum.any?(first_20, &(&1.id == selected.id)) do
      first_20
    else
      [selected | Enum.take(first_20, 19)]
    end
  end

  attr :id, :string, required: true
  attr :my_chains, :list, default: []
  attr :selected_chain_id, :string, default: nil
  attr :query, :string, default: ""
  attr :myself, :any, required: true

  @doc """
  Shared searchable default target-chain selector shown when a user has more than
  20 C&E Chains so all chains remain 1-click reachable without duplicating 100
  options inside every card.
  """
  def chain_target_bar(assigns) do
    q = assigns.query |> to_string() |> String.trim() |> String.downcase()

    matched =
      if q == "" do
        assigns.my_chains
      else
        Enum.filter(assigns.my_chains, &String.contains?(String.downcase(&1.title || ""), q))
      end

    assigns = assign(assigns, matched: matched, total: length(assigns.my_chains))

    ~H"""
    <div :if={@total > 20} id={@id} class="signal-chain-bar">
      <form
        id={"#{@id}-search"}
        class="signal-chain-bar__search"
        phx-change="filter_target_chains"
        phx-submit="filter_target_chains"
        phx-target={@myself}
      >
        <label class="board-meta" for={"#{@id}-q"}>
          Target C&amp;E Chain ({Format.int(@total)})
        </label>
        <input
          id={"#{@id}-q"}
          type="search"
          name="q"
          value={@query}
          maxlength="80"
          placeholder="Search your C&E Chains…"
          phx-debounce="180"
        />
      </form>
      <form
        id={"#{@id}-pick"}
        class="signal-chain-bar__pick"
        phx-change="pick_default_signal_chain"
        phx-target={@myself}
      >
        <label class="visually-hidden" for={"#{@id}-select"}>Default target C&amp;E Chain</label>
        <select id={"#{@id}-select"} name="chain_id" class="signal-router__select">
          <option
            :for={chain <- @matched}
            value={chain.id}
            selected={chain.id == @selected_chain_id}
          >
            {Format.truncate(chain.title, 60)}
          </option>
          <option :if={@matched == []} value="" disabled>No matching chains</option>
        </select>
      </form>
    </div>
    """
  end

  defp routed_label(:supports), do: "Sent as Agree"
  defp routed_label(:contradicts), do: "Sent as Disagree"
  defp routed_label(:skipped), do: "Skipped"
  defp routed_label(_), do: "Saved"
end
