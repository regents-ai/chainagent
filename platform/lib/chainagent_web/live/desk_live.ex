defmodule ChainagentWeb.DeskLive do
  @moduledoc """
  Interactive Strategy & Chart Signals Desk (`/desk`).

  Two-column split workspace:
  - Left persistent thesis rail: thesis summary, max win/loss, trade legs with
    margin/SL/TP/rationale, linked prediction market catalyst, position & activity.
  - Right workspace toggled via a floating bottom `Strategy | Data` pill:
    - `Strategy`: visual left-to-right causal execution flow (`Budget -> Signal
      -> When -> Leg cards`) with live controls (`Pause`, `Stop`, `Paper | Live`).
    - `Data`: multi-asset mini candlestick overview grid drilling into a full
      interactive candlestick chart (`1H | 1D | 1W`, `News` dots, `Select range`
      drag-to-explain, single-candle click attribution popover with `What likely
      moved it`, dated Lake/news citations, prediction market probability shifts,
      and bottom Funding + RSI/MACD/Moving Averages analytics).
  """

  use ChainagentWeb, :live_component

  alias Chainagent.Actors.Human
  alias Chainagent.{Autotake, Research}
  alias Chainagent.Research.{ChartAttribution, ChartSliceRouter, SignalRouter, StrategyDesk}
  alias ChainagentWeb.Components.DeskParts
  alias ChainagentWeb.Live.Session
  alias Regent.Icons

  @timeframes ~w(1H 1D 1W)

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(
       account: nil,
       actor: nil,
       initialized?: false,
       theses: StrategyDesk.list_theses(),
       thesis: nil,
       thesis_expanded?: false,
       editing?: false,
       exec_mode: :paper,
       run_state: :running,
       pane: :strategy,
       selected_symbol: nil,
       timeframe: "1D",
       show_news?: true,
       select_range?: false,
       chart_expanded?: false,
       overview_cards: [],
       assets_by_sym: %{},
       active_asset: nil,
       attribution: nil,
       popover_side: "right",
       popover_anchor_pct: 50.0,
       my_chains: [],
       routed_ids: MapSet.new(),
       slice_chain_id: nil,
       slice_stance: "supports",
       clipped_slice: nil,
       position: nil,
       ledger: %{realized_pnl_usd: 0.0, closed_trades: 0},
       activity: [],
       notice: nil
     )}
  end

  defp take_account(socket, account), do: assign(socket, actor: Human.for_account(account))

  @impl true
  def update(assigns, socket) do
    account = assigns[:account]
    actor = account && Human.for_account(account)
    prev_actor = socket.assigns.actor

    socket =
      socket
      |> assign(id: assigns.id, account: account, lease: assigns[:lease], actor: actor)
      |> maybe_load_chains(actor, prev_actor)
      |> maybe_initialize(assigns)

    {:ok, socket}
  end

  defp maybe_load_chains(socket, nil, _prev), do: assign(socket, my_chains: [])

  defp maybe_load_chains(socket, actor, prev) when actor == prev and socket.assigns.initialized?,
    do: socket

  defp maybe_load_chains(socket, actor, _prev) do
    chains =
      case Research.list_chains_by_owner(actor.human_account_id,
             actor: actor,
             page: [limit: 12]
           ) do
        {:ok, page} -> page.results
        _ -> []
      end

    default_chain = List.first(chains)
    assign(socket, my_chains: chains, slice_chain_id: default_chain && default_chain.id)
  end

  defp maybe_initialize(%{assigns: %{initialized?: true}} = socket, _assigns), do: socket

  defp maybe_initialize(socket, assigns) do
    thesis =
      resolve_initial_thesis(assigns[:take_id], assigns[:thesis_slug], socket.assigns.actor)

    cards = StrategyDesk.overview_cards(thesis)
    by_sym = Map.new(cards, &{&1.symbol, &1})

    pane = if assigns[:desk_mode] == "data", do: :data, else: :strategy
    tf = if assigns[:desk_tf] in @timeframes, do: assigns[:desk_tf], else: "1D"

    socket =
      socket
      |> assign(
        initialized?: true,
        thesis: thesis,
        overview_cards: cards,
        assets_by_sym: by_sym,
        pane: pane,
        timeframe: tf
      )
      |> maybe_auto_trigger()

    if is_binary(assigns[:desk_asset]) and assigns[:desk_asset] != "" do
      socket
      |> open_asset(assigns[:desk_asset], tf)
      |> maybe_select_date_range(assigns[:desk_from], assigns[:desk_to])
    else
      socket
    end
  end

  defp resolve_initial_thesis(take_id, slug, actor) when is_binary(take_id) and take_id != "" do
    with {:ok, uuid} <- Ecto.UUID.cast(take_id),
         {:ok, take} when not is_nil(take) <-
           Autotake.get_take(uuid, actor: actor, load: Autotake.take_loads()) do
      StrategyDesk.from_take(take)
    else
      _ -> StrategyDesk.fetch_thesis(slug)
    end
  end

  defp resolve_initial_thesis(_take_id, slug, _actor), do: StrategyDesk.fetch_thesis(slug)

  @impl true
  def handle_event("switch_pane", %{"pane" => pane}, socket) when pane in ["strategy", "data"] do
    next_pane = String.to_existing_atom(pane)
    {:noreply, assign(socket, pane: next_pane, notice: nil)}
  end

  def handle_event("switch_thesis", %{"slug" => slug}, socket) do
    thesis = StrategyDesk.fetch_thesis(slug)
    cards = StrategyDesk.overview_cards(thesis)

    {:noreply,
     socket
     |> assign(
       thesis: thesis,
       thesis_expanded?: false,
       editing?: false,
       overview_cards: cards,
       assets_by_sym: Map.new(cards, &{&1.symbol, &1}),
       selected_symbol: nil,
       active_asset: nil,
       attribution: nil,
       select_range?: false,
       position: nil,
       run_state: :running,
       notice: nil
     )
     |> maybe_auto_trigger()}
  end

  def handle_event("set_exec_mode", %{"mode" => mode}, socket) when mode in ["paper", "live"] do
    next_mode = String.to_existing_atom(mode)

    label =
      if next_mode == :live,
        do: "Switched strategy view to Live quotes",
        else: "Switched to Paper simulation"

    {:noreply,
     socket
     |> assign(exec_mode: next_mode)
     |> log_activity(label)}
  end

  def handle_event("toggle_thesis_more", _params, socket),
    do: {:noreply, update(socket, :thesis_expanded?, &(not &1))}

  def handle_event("toggle_edit", _params, socket),
    do: {:noreply, update(socket, :editing?, &(not &1))}

  def handle_event("save_thesis_edit", params, socket) do
    updated = StrategyDesk.apply_edit(socket.assigns.thesis, params)

    {:noreply,
     socket
     |> assign(thesis: updated, editing?: false)
     |> log_activity(
       "Updated thesis budget to #{StrategyDesk.format_compact_usd(updated.budget_usd)} (trigger #{updated.trigger.threshold_pct}%)"
     )}
  end

  def handle_event("toggle_pause", _params, socket) do
    next = if socket.assigns.run_state == :paused, do: :running, else: :paused
    msg = if next == :paused, do: "Strategy paused", else: "Strategy resumed"

    {:noreply, socket |> assign(run_state: next) |> log_activity(msg)}
  end

  def handle_event("stop_strategy", _params, socket) do
    socket =
      case socket.assigns.position do
        %{status: :open} = pos ->
          {_closed, realized} = StrategyDesk.close_paper_position(pos)

          socket
          |> record_realized(realized)
          |> assign(position: nil, run_state: :stopped)
          |> log_activity(
            "Strategy stopped; closed paper position (#{StrategyDesk.format_signed_usd(realized)})"
          )

        _ ->
          socket |> assign(run_state: :stopped) |> log_activity("Strategy stopped")
      end

    {:noreply, socket}
  end

  def handle_event("fire_paper_trigger", _params, socket) do
    %{thesis: thesis, assets_by_sym: by_sym} = socket.assigns

    position =
      StrategyDesk.open_paper_position(thesis, by_sym,
        trigger_odds_pct: max(thesis.signal.odds_pct, thesis.trigger.threshold_pct * 1.0)
      )

    {:noreply,
     socket
     |> assign(position: position, run_state: :running, notice: nil)
     |> log_activity(
       "Paper trigger fired at #{position.trigger_odds_pct}% odds (#{length(position.legs)} legs filled)"
     )}
  end

  def handle_event("mark_position", %{"shock" => mode}, socket)
      when mode in ["favor", "against", "live"] do
    case socket.assigns.position do
      %{status: :open} = pos ->
        {socket, shock, label} = prepare_mark(socket, mode)

        updated =
          StrategyDesk.mark_paper_position(pos, socket.assigns.assets_by_sym, shock: shock)

        {:noreply, commit_marked_position(socket, updated, label)}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("close_position", _params, socket) do
    case socket.assigns.position do
      %{status: :open} = pos ->
        {_closed, realized} = StrategyDesk.close_paper_position(pos)

        {:noreply,
         socket
         |> record_realized(realized)
         |> assign(position: nil)
         |> log_activity(
           "Closed paper position: #{StrategyDesk.format_signed_usd(realized)} realized"
         )}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("select_asset", %{"symbol" => symbol}, socket) do
    {:noreply, open_asset(socket, symbol, socket.assigns.timeframe)}
  end

  def handle_event("back_to_grid", _params, socket) do
    {:noreply,
     assign(socket,
       pane: :data,
       selected_symbol: nil,
       active_asset: nil,
       attribution: nil,
       select_range?: false,
       chart_expanded?: false
     )}
  end

  def handle_event("set_timeframe", %{"tf" => tf}, socket) when tf in @timeframes do
    case socket.assigns.selected_symbol do
      nil -> {:noreply, assign(socket, timeframe: tf)}
      sym -> {:noreply, open_asset(socket, sym, tf)}
    end
  end

  def handle_event("toggle_news", _params, socket) do
    next_show = not socket.assigns.show_news?
    socket = assign(socket, show_news?: next_show)

    socket =
      if next_show and is_nil(socket.assigns.attribution) and socket.assigns.active_asset != nil do
        select_latest_notable(socket)
      else
        socket
      end

    {:noreply, socket}
  end

  def handle_event("toggle_select_range", _params, socket),
    do: {:noreply, update(socket, :select_range?, &(not &1))}

  def handle_event("toggle_expand", _params, socket),
    do: {:noreply, update(socket, :chart_expanded?, &(not &1))}

  def handle_event("select_range", %{"from_idx" => from_raw, "to_idx" => to_raw}, socket) do
    with %{symbol: sym, candles: candles} <- socket.assigns.active_asset,
         {from_idx, to_idx} <- parse_indices(from_raw, to_raw),
         attribution when not is_nil(attribution) <-
           ChartAttribution.explain(sym, candles, from_idx, to_idx) do
      {side, anchor_pct} = popover_placement(attribution, length(candles))

      {:noreply,
       assign(socket,
         attribution: attribution,
         popover_side: side,
         popover_anchor_pct: anchor_pct,
         select_range?: false,
         clipped_slice: nil
       )}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("step_move", %{"idx" => idx_raw}, socket) do
    with %{symbol: sym, candles: candles} <- socket.assigns.active_asset,
         {idx, _} <- Integer.parse(to_string(idx_raw)),
         attribution when not is_nil(attribution) <-
           ChartAttribution.explain(sym, candles, idx, idx) do
      {side, anchor_pct} = popover_placement(attribution, length(candles))

      {:noreply,
       assign(socket,
         attribution: attribution,
         popover_side: side,
         popover_anchor_pct: anchor_pct,
         clipped_slice: nil
       )}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("close_attribution", _params, socket),
    do: {:noreply, assign(socket, attribution: nil, clipped_slice: nil)}

  def handle_event("clip_slice_to_chain", params, socket) do
    with %Human{} = actor <- socket.assigns.actor,
         %{candles: candles} <- socket.assigns.active_asset,
         attribution when not is_nil(attribution) <- socket.assigns.attribution,
         chain_id when is_binary(chain_id) and chain_id != "" <-
           params["chain_id"] || socket.assigns.slice_chain_id,
         stance = params["stance"] || socket.assigns.slice_stance || "supports",
         {:ok, %{chain: chain, node: node}} <-
           ChartSliceRouter.add_slice(actor, chain_id, attribution, candles,
             timeframe: socket.assigns.timeframe,
             stance: stance
           ) do
      {:noreply,
       socket
       |> assign(
         slice_chain_id: chain.id,
         slice_stance: stance,
         clipped_slice: %{chain_id: chain.id, chain_title: chain.title, node_id: node.id},
         notice: "Clipped #{attribution.symbol} slice to #{chain.title}."
       )
       |> log_activity(
         "Clipped #{attribution.symbol} (#{attribution.pct_label}) slice to #{chain.title}"
       )}
    else
      nil ->
        {:noreply, assign(socket, notice: "Sign in with a C&E Chain to clip chart slices.")}

      {:error, _reason} ->
        {:noreply, assign(socket, notice: "Could not clip that slice to the selected chain.")}

      _ ->
        {:noreply, assign(socket, notice: "Select a chain to clip this slice.")}
    end
  end

  def handle_event("route_source", %{"source-id" => source_id}, socket) do
    case {socket.assigns.actor, socket.assigns.my_chains} do
      {%Human{} = actor, [chain | _]} ->
        case SignalRouter.route(actor, chain.id, source_id, :supports,
               reason:
                 "Routed from Strategy Desk chart signal (#{socket.assigns.selected_symbol})"
             ) do
          {:ok, _} ->
            {:noreply,
             socket
             |> update(:routed_ids, &MapSet.put(&1, source_id))
             |> assign(notice: "Added to #{chain.title}.")
             |> log_activity("Routed source to #{chain.title}")}

          {:error, _} ->
            {:noreply, assign(socket, notice: "Could not add that source to your chain.")}
        end

      _ ->
        {:noreply, assign(socket, notice: "Sign in with a C&E Chain to route sources.")}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp open_asset(socket, symbol, tf) do
    bundle = StrategyDesk.asset_bundle(symbol, tf)
    by_sym = Map.put(socket.assigns.assets_by_sym, bundle.symbol, bundle)

    assign(socket,
      pane: :data,
      selected_symbol: bundle.symbol,
      timeframe: tf,
      active_asset: bundle,
      assets_by_sym: by_sym,
      attribution: nil,
      select_range?: false
    )
  end

  defp maybe_select_date_range(socket, from_str, to_str)
       when is_binary(from_str) and from_str != "" do
    case socket.assigns.active_asset do
      %{symbol: sym, candles: [_ | _] = candles} ->
        from_idx = closest_date_index(candles, from_str)

        to_idx =
          if is_binary(to_str) and to_str != "",
            do: closest_date_index(candles, to_str),
            else: from_idx

        attribution = ChartAttribution.explain(sym, candles, from_idx, to_idx)
        {side, anchor_pct} = popover_placement(attribution, length(candles))

        assign(socket,
          attribution: attribution,
          popover_side: side,
          popover_anchor_pct: anchor_pct
        )

      _ ->
        socket
    end
  end

  defp maybe_select_date_range(socket, _from, _to), do: socket

  defp closest_date_index(candles, iso_str) do
    case Date.from_iso8601(iso_str) do
      {:ok, target} ->
        candles
        |> Enum.with_index()
        |> Enum.min_by(fn {c, _idx} -> date_distance(c.date, target) end)
        |> elem(1)

      _ ->
        max(length(candles) - 1, 0)
    end
  end

  defp date_distance(iso_date, target) do
    case Date.from_iso8601(iso_date) do
      {:ok, d} -> abs(Date.diff(d, target))
      _ -> 99_999
    end
  end

  defp select_latest_notable(%{assigns: %{active_asset: asset}} = socket) do
    case List.last(asset.notable_moves) do
      %{index: idx} ->
        attribution = ChartAttribution.explain(asset.symbol, asset.candles, idx, idx)
        {side, anchor_pct} = popover_placement(attribution, length(asset.candles))

        assign(socket,
          attribution: attribution,
          popover_side: side,
          popover_anchor_pct: anchor_pct
        )

      _ ->
        socket
    end
  end

  defp popover_placement(attribution, total) when total > 0 do
    mid = (attribution.from_idx + attribution.to_idx) / 2.0
    pct = mid / max(total - 1, 1) * 100.0
    side = if pct >= 52.0, do: "left", else: "right"
    {side, Float.round(pct, 1)}
  end

  defp popover_placement(_, _), do: {"right", 50.0}

  defp parse_indices(from_raw, to_raw) do
    with {f, ""} <- Integer.parse(to_string(from_raw)),
         {t, ""} <- Integer.parse(to_string(to_raw)) do
      {f, t}
    else
      _ -> :error
    end
  end

  defp log_activity(socket, text) do
    stamp = Calendar.strftime(DateTime.utc_now(), "%H:%M UTC")
    entry = %{at: stamp, text: text}
    assign(socket, activity: [entry | Enum.take(socket.assigns.activity, 7)])
  end

  defp maybe_auto_trigger(
         %{assigns: %{thesis: thesis, position: nil, assets_by_sym: by_sym}} = socket
       ) do
    if StrategyDesk.trigger_met?(thesis, thesis.signal.odds_pct) do
      position =
        StrategyDesk.open_paper_position(thesis, by_sym, trigger_odds_pct: thesis.signal.odds_pct)

      socket
      |> assign(position: position)
      |> log_activity(
        "Auto-triggered paper entry at #{thesis.signal.odds_pct}% odds (#{length(position.legs)} legs)"
      )
    else
      socket
    end
  end

  defp maybe_auto_trigger(socket), do: socket

  defp prepare_mark(socket, "live") do
    cards = StrategyDesk.overview_cards(socket.assigns.thesis)
    by_sym = Map.new(cards, &{&1.symbol, &1})

    active =
      if socket.assigns.selected_symbol do
        StrategyDesk.asset_bundle(socket.assigns.selected_symbol, socket.assigns.timeframe)
      else
        nil
      end

    socket = assign(socket, overview_cards: cards, assets_by_sym: by_sym, active_asset: active)
    {socket, nil, "Marked legs to latest quotes"}
  end

  defp prepare_mark(socket, "favor"), do: {socket, :favor, "Simulated +3% thesis move"}
  defp prepare_mark(socket, "against"), do: {socket, :against, "Simulated -3% adverse move"}

  defp commit_marked_position(socket, %{status: :closed, unrealized_pnl_usd: pnl}, label) do
    socket
    |> record_realized(pnl)
    |> assign(position: nil)
    |> log_activity("#{label}; brackets closed position (#{StrategyDesk.format_signed_usd(pnl)})")
  end

  defp commit_marked_position(socket, updated, label) do
    socket
    |> assign(position: updated)
    |> log_activity(
      "#{label}: #{StrategyDesk.format_signed_usd(updated.unrealized_pnl_usd)} open"
    )
  end

  defp record_realized(socket, delta) do
    update(socket, :ledger, fn ledger ->
      %{
        ledger
        | realized_pnl_usd: Float.round(ledger.realized_pnl_usd + delta, 2),
          closed_trades: ledger.closed_trades + 1
      }
    end)
  end

  defp chart_payload(asset, attribution, show_news?, select_range?, position) do
    selection =
      if attribution do
        %{
          fromIdx: attribution.from_idx,
          toIdx: attribution.to_idx,
          pctLabel: attribution.pct_label,
          direction: Atom.to_string(attribution.direction)
        }
      else
        nil
      end

    fills =
      case StrategyDesk.paper_fill_for_asset(position, asset.symbol, asset.candles) do
        nil -> asset.fills
        paper_fill -> asset.fills ++ [paper_fill]
      end

    Jason.encode!(%{
      symbol: asset.symbol,
      timeframe: asset.timeframe,
      candles: asset.candles,
      fills: fills,
      newsIndices: asset.news_indices,
      showNews: show_news?,
      selectMode: select_range?,
      selection: selection
    })
  end

  defp leg_status_tag(:tp_hit), do: "TP hit"
  defp leg_status_tag(:sl_hit), do: "SL hit"
  defp leg_status_tag(_), do: nil

  @impl true
  def render(assigns) do
    ~H"""
    <article
      id="signal-desk"
      class={["desk-workspace", @chart_expanded? && "desk-workspace--expanded"]}
    >
      <aside class="desk-rail" aria-label="Strategy thesis" tabindex="0">
        <div class="desk-rail__top">
          <div class="desk-exec-toggle" role="group" aria-label="Execution mode">
            <button
              type="button"
              class={["desk-exec-toggle__btn", @exec_mode == :live && "is-active"]}
              aria-pressed={to_string(@exec_mode == :live)}
              phx-click="set_exec_mode"
              phx-value-mode="live"
              phx-target={@myself}
            >
              <span class="desk-exec-toggle__dot" aria-hidden="true"></span> Live
            </button>
            <button
              type="button"
              class={["desk-exec-toggle__btn", @exec_mode == :paper && "is-active"]}
              aria-pressed={to_string(@exec_mode == :paper)}
              phx-click="set_exec_mode"
              phx-value-mode="paper"
              phx-target={@myself}
            >
              Paper
            </button>
          </div>
          <div class="desk-rail__top-actions">
            <form
              id="desk-thesis-select-form"
              phx-change="switch_thesis"
              phx-target={@myself}
              class="desk-thesis-select-form"
            >
              <label for="desk-thesis-picker" class="visually-hidden">Choose strategy thesis</label>
              <select id="desk-thesis-picker" name="slug" class="desk-thesis-select">
                <option
                  :for={item <- @theses}
                  value={item.slug}
                  selected={item.slug == @thesis.slug}
                >
                  {item.title}
                </option>
              </select>
            </form>
            <button
              type="button"
              class="desk-edit-btn"
              aria-expanded={to_string(@editing?)}
              phx-click="toggle_edit"
              phx-target={@myself}
            >
              Edit
            </button>
          </div>
        </div>

        <form
          :if={@editing?}
          id="desk-edit-form"
          class="desk-edit-form"
          phx-submit="save_thesis_edit"
          phx-target={@myself}
        >
          <label class="desk-edit-field">
            <span>Thesis title</span>
            <input type="text" name="title" value={@thesis.title} maxlength="120" required />
          </label>
          <div class="desk-edit-grid">
            <label class="desk-edit-field">
              <span>Budget (USD)</span>
              <input
                type="number"
                name="budget_usd"
                value={@thesis.budget_usd}
                min="1000"
                max="1000000"
                step="500"
                required
              />
            </label>
            <label class="desk-edit-field">
              <span>Trigger odds (%)</span>
              <input
                type="number"
                name="threshold_pct"
                value={@thesis.trigger.threshold_pct}
                min="5"
                max="95"
                required
              />
            </label>
          </div>
          <div class="desk-edit-actions">
            <button type="submit" class="desk-ctrl-btn desk-ctrl-btn--primary">Save</button>
            <button type="button" class="desk-ctrl-btn" phx-click="toggle_edit" phx-target={@myself}>
              Cancel
            </button>
          </div>
        </form>

        <header class="desk-thesis-head">
          <h1 id="desk-title" class="desk-thesis-title">{@thesis.title}</h1>
          <p class="desk-thesis-copy">{@thesis.summary}</p>
          <p :if={@thesis_expanded?} class="desk-thesis-copy desk-thesis-copy--more">
            {@thesis.detail}
          </p>
          <button
            type="button"
            class="desk-text-toggle"
            phx-click="toggle_thesis_more"
            phx-target={@myself}
          >
            {if @thesis_expanded?, do: "Show less", else: "Show more"}
          </button>
          <dl class="desk-risk-row">
            <div class="desk-risk-item">
              <dt>Max win</dt>
              <dd class="desk-delta desk-delta--pos">
                {StrategyDesk.format_signed_usd(@thesis.max_win_usd)}
              </dd>
            </div>
            <div class="desk-risk-item">
              <dt>Max loss</dt>
              <dd class="desk-delta desk-delta--neg">
                {StrategyDesk.format_signed_usd(@thesis.max_loss_usd)}
              </dd>
            </div>
          </dl>
        </header>

        <section class="desk-rail-section" aria-labelledby="desk-trades-heading">
          <h2 id="desk-trades-heading" class="desk-rail-heading">Trades</h2>
          <ul class="desk-legs-list">
            <li :for={leg <- @thesis.legs}>
              <button
                type="button"
                class={["desk-leg-row", @selected_symbol == leg.symbol && "is-selected"]}
                phx-click="select_asset"
                phx-value-symbol={leg.symbol}
                phx-target={@myself}
              >
                <div class="desk-leg-row__main">
                  <DeskParts.token_badge symbol={leg.symbol} size="md" />
                  <div class="desk-leg-row__left">
                    <span class="desk-leg-row__title">
                      {DeskParts.side_label(leg.side)} {leg.symbol}
                    </span>
                    <span class="desk-leg-row__rule">
                      Stop -{leg.stop_loss_pct}% on margin, take +{leg.take_profit_pct}% on margin
                    </span>
                  </div>
                  <div class="desk-leg-row__right">
                    <span class="desk-leg-row__notional">
                      {StrategyDesk.format_compact_usd(leg.notional_usd)}
                    </span>
                    <span class="desk-leg-row__margin">
                      {StrategyDesk.format_compact_usd(leg.margin_usd)} margin, {leg.leverage}x {leg.margin_mode}
                    </span>
                  </div>
                </div>
                <p class="desk-leg-row__why">{leg.rationale}</p>
              </button>
            </li>
          </ul>
        </section>

        <section class="desk-rail-section" aria-labelledby="desk-watching-heading">
          <div class="desk-rail-head-row">
            <h2 id="desk-watching-heading" class="desk-rail-heading">Watching</h2>
            <.link patch={~p"/feed?tab=deck"} class="desk-rail-link">Signal Deck ↗</.link>
          </div>
          <div class="desk-watch-card">
            <span class="desk-catalyst-icon" aria-hidden="true">
              <Icons.icon name="landmark" class="desk-catalyst-icon__glyph" />
            </span>
            <div class="desk-watch-card__copy">
              <p class="desk-watch-card__title">{@thesis.signal.title}</p>
              <p class="desk-watch-card__meta">
                {@thesis.signal.status}, {@thesis.signal.ends_label}
              </p>
            </div>
            <span class="desk-watch-card__odds">{@thesis.signal.odds_pct}%</span>
          </div>
        </section>

        <section id="desk-position-card" class="desk-box" aria-labelledby="desk-position-heading">
          <div class="desk-rail-head-row">
            <h2 id="desk-position-heading" class="desk-rail-heading">Position</h2>
            <span
              :if={@position}
              class={["desk-delta", DeskParts.delta_class(@position.unrealized_pnl_usd)]}
            >
              {StrategyDesk.format_signed_usd(@position.unrealized_pnl_usd)} ({StrategyDesk.format_signed_pct(
                @position.roe_pct
              )})
            </span>
            <button
              :if={!@position && @run_state != :stopped}
              id="desk-position-fire-btn"
              type="button"
              class="desk-pos-trigger-btn"
              phx-click="fire_paper_trigger"
              phx-target={@myself}
            >
              Fire paper entry
            </button>
          </div>

          <p :if={!@position} class="desk-box__empty">No position yet. Waiting for the entry.</p>

          <p :if={!@position && @ledger.closed_trades > 0} class="desk-pos-ledger">
            Realized ({@ledger.closed_trades}):
            <strong class={["desk-delta", DeskParts.delta_class(@ledger.realized_pnl_usd)]}>
              {StrategyDesk.format_signed_usd(@ledger.realized_pnl_usd)}
            </strong>
          </p>

          <div :if={@position} class="desk-pos-live">
            <p class="desk-pos-meta">
              Open (Paper) · Triggered at {@position.trigger_odds_pct}% · {StrategyDesk.format_compact_usd(
                @position.margin_used_usd
              )} margin
            </p>
            <ul class="desk-pos-legs">
              <li :for={pleg <- @position.legs}>
                <button
                  type="button"
                  class="desk-pos-leg"
                  phx-click="select_asset"
                  phx-value-symbol={pleg.symbol}
                  phx-target={@myself}
                >
                  <span class="desk-pos-leg__name">
                    <span class={["desk-side", "desk-side--#{pleg.side}"]}>
                      {DeskParts.side_label(pleg.side)}
                    </span>
                    {pleg.symbol}
                    <span :if={tag = leg_status_tag(pleg.status)} class="desk-pos-leg__tag">
                      {tag}
                    </span>
                  </span>
                  <span class="desk-pos-leg__px">
                    {StrategyDesk.format_price(pleg.entry_price)} → {StrategyDesk.format_price(
                      pleg.mark_price
                    )}
                  </span>
                  <span class={["desk-delta", DeskParts.delta_class(pleg.unrealized_pnl_usd)]}>
                    {StrategyDesk.format_signed_usd(pleg.unrealized_pnl_usd)}
                  </span>
                </button>
              </li>
            </ul>
            <div class="desk-pos-actions">
              <button
                id="desk-pos-favor"
                type="button"
                class="desk-pos-btn"
                phx-click="mark_position"
                phx-value-shock="favor"
                phx-target={@myself}
              >
                +3% favor
              </button>
              <button
                id="desk-pos-against"
                type="button"
                class="desk-pos-btn"
                phx-click="mark_position"
                phx-value-shock="against"
                phx-target={@myself}
              >
                -3% against
              </button>
              <button
                id="desk-pos-refresh"
                type="button"
                class="desk-pos-btn"
                phx-click="mark_position"
                phx-value-shock="live"
                phx-target={@myself}
              >
                Mark live
              </button>
              <button
                id="desk-pos-close"
                type="button"
                class="desk-pos-btn desk-pos-btn--danger"
                phx-click="close_position"
                phx-target={@myself}
              >
                Close
              </button>
            </div>
          </div>
        </section>

        <section class="desk-box" aria-labelledby="desk-activity-heading">
          <h2 id="desk-activity-heading" class="desk-rail-heading">Activity</h2>
          <p :if={@activity == []} class="desk-box__empty">Nothing has happened yet.</p>
          <ul :if={@activity != []} class="desk-activity-list">
            <li :for={item <- @activity}>
              <span class="desk-activity-list__time">{item.at}</span>
              <span>{item.text}</span>
            </li>
          </ul>
        </section>
      </aside>

      <section class="desk-stage" aria-label="Workspace canvas">
        <p :if={@notice} class="desk-notice" role="status">{@notice}</p>

        <DeskParts.strategy_flow
          :if={@pane == :strategy}
          thesis={@thesis}
          assets_by_sym={@assets_by_sym}
          run_state={@run_state}
          exec_mode={@exec_mode}
          position={@position}
          target={@myself}
        />

        <div :if={@pane == :data && is_nil(@active_asset)} id="desk-data-grid" class="desk-grid">
          <button
            :for={asset <- @overview_cards}
            type="button"
            class="desk-mini-card"
            data-asset={asset.symbol}
            phx-click="select_asset"
            phx-value-symbol={asset.symbol}
            phx-target={@myself}
          >
            <div class="desk-mini-card__head">
              <div class="desk-mini-card__id">
                <DeskParts.token_badge symbol={asset.symbol} size="sm" />
                <span class="desk-mini-card__sym">{asset.symbol}</span>
              </div>
              <div class="desk-mini-card__quote">
                <span class="desk-mini-card__price">{StrategyDesk.format_price(asset.price)}</span>
                <span class={["desk-delta", DeskParts.delta_class(asset.change_24h_pct)]}>
                  {StrategyDesk.format_signed_pct(asset.change_24h_pct)}
                </span>
              </div>
            </div>

            <div class="desk-mini-card__chart">
              <DeskParts.mini_candle_svg asset={asset} />
            </div>

            <dl class="desk-mini-card__stats">
              <div>
                <dt>Funding</dt>
                <dd>{asset.funding_label}</dd>
              </div>
              <div>
                <dt>OI</dt>
                <dd>{StrategyDesk.format_compact_usd(asset.open_interest_usd)}</dd>
              </div>
              <div>
                <dt>Vol</dt>
                <dd>{StrategyDesk.format_compact_usd(asset.volume_24h_usd)}</dd>
              </div>
            </dl>
          </button>
        </div>

        <div :if={@pane == :data && @active_asset} id="desk-asset-detail" class="desk-detail">
          <header class="desk-detail__head">
            <div class="desk-detail__asset">
              <button
                type="button"
                id="desk-back-grid"
                class="desk-icon-btn"
                aria-label="Back to all assets"
                phx-click="back_to_grid"
                phx-target={@myself}
              >
                <Icons.icon name="arrow-left" />
              </button>
              <DeskParts.token_badge symbol={@active_asset.symbol} size="md" />
              <div class="desk-detail__quote">
                <span class="desk-detail__sym">{@active_asset.symbol}</span>
                <div class="desk-detail__price-row">
                  <span class="desk-detail__price">
                    {StrategyDesk.format_price(@active_asset.price)}
                  </span>
                  <span class={["desk-delta", DeskParts.delta_class(@active_asset.change_24h_pct)]}>
                    {StrategyDesk.format_signed_pct(@active_asset.change_24h_pct)}
                  </span>
                </div>
              </div>
            </div>

            <div class="desk-detail__controls">
              <button
                type="button"
                id="desk-news-toggle"
                class={["desk-tool-btn", @show_news? && "is-active"]}
                aria-pressed={to_string(@show_news?)}
                phx-click="toggle_news"
                phx-target={@myself}
              >
                <Icons.icon name="newspaper" class="desk-tool-btn__icon" />
                <span>News</span>
              </button>

              <button
                type="button"
                id="desk-range-toggle"
                class={["desk-tool-btn", @select_range? && "is-active"]}
                aria-pressed={to_string(@select_range?)}
                phx-click="toggle_select_range"
                phx-target={@myself}
              >
                <Icons.icon name="scan" class="desk-tool-btn__icon" />
                <span>{if @select_range?, do: "Drag on chart", else: "Select range"}</span>
              </button>

              <div class="desk-tf-group" role="group" aria-label="Chart timeframe">
                <button
                  :for={tf <- ~w(1H 1D 1W)}
                  type="button"
                  class={["desk-tf-btn", @timeframe == tf && "is-active"]}
                  aria-pressed={to_string(@timeframe == tf)}
                  phx-click="set_timeframe"
                  phx-value-tf={tf}
                  phx-target={@myself}
                >
                  {tf}
                </button>
              </div>

              <button
                type="button"
                id="desk-expand-btn"
                class="desk-icon-btn"
                aria-label={if @chart_expanded?, do: "Restore thesis rail", else: "Expand chart"}
                aria-pressed={to_string(@chart_expanded?)}
                phx-click="toggle_expand"
                phx-target={@myself}
              >
                <Icons.icon name={if @chart_expanded?, do: "minimize-2", else: "maximize-2"} />
              </button>
            </div>
          </header>

          <div class="desk-chart-frame">
            <div
              id={"desk-chart-canvas-#{@active_asset.symbol}-#{@timeframe}"}
              class={["desk-chart-host", @select_range? && "is-selecting"]}
              phx-hook="ChartSignals"
              phx-target={@myself}
              data-target={@myself}
              data-chart={
                chart_payload(@active_asset, @attribution, @show_news?, @select_range?, @position)
              }
            >
              <canvas
                class="desk-chart-canvas"
                phx-update="ignore"
                id={"desk-canvas-el-#{@active_asset.symbol}-#{@timeframe}"}
                tabindex="0"
                role="img"
                aria-label={"#{@active_asset.symbol} #{@timeframe} candlestick chart. Click a candle or drag a range to inspect news and prediction market moves."}
              ></canvas>
              <div class="desk-hover-receipt" data-hover-receipt hidden></div>
            </div>

            <DeskParts.attribution_popover
              :if={@attribution}
              attribution={@attribution}
              timeframe={@timeframe}
              side={@popover_side}
              anchor_pct={@popover_anchor_pct}
              target={@myself}
              actor={@actor}
              my_chains={@my_chains}
              slice_chain_id={@slice_chain_id}
              slice_stance={@slice_stance}
              clipped_slice={@clipped_slice}
              routed_ids={@routed_ids}
            />
          </div>

          <div class="desk-analytics">
            <section class="desk-panel" aria-label="Perpetual funding and market structure">
              <div class="desk-panel__spark">
                <DeskParts.funding_sparkline_svg series={@active_asset.indicators.funding_sparkline} />
              </div>
              <dl class="desk-metrics-grid">
                <div class="desk-metric">
                  <dt>Funding</dt>
                  <dd>{@active_asset.indicators.funding_label}</dd>
                </div>
                <div class="desk-metric">
                  <dt>Open interest</dt>
                  <dd>
                    {StrategyDesk.format_compact_usd(@active_asset.indicators.open_interest_usd)}
                  </dd>
                </div>
                <div class="desk-metric">
                  <dt>Volume 24h</dt>
                  <dd>{StrategyDesk.format_compact_usd(@active_asset.indicators.volume_24h_usd)}</dd>
                </div>
                <div class="desk-metric">
                  <dt>7 days</dt>
                  <dd class={DeskParts.delta_class(@active_asset.indicators.change_7d_pct)}>
                    {StrategyDesk.format_signed_pct(@active_asset.indicators.change_7d_pct)}
                  </dd>
                </div>
                <div class="desk-metric">
                  <dt>30 days</dt>
                  <dd class={DeskParts.delta_class(@active_asset.indicators.change_30d_pct)}>
                    {StrategyDesk.format_signed_pct(@active_asset.indicators.change_30d_pct)}
                  </dd>
                </div>
                <div class="desk-metric">
                  <dt>Leverage</dt>
                  <dd>{@active_asset.indicators.max_leverage}</dd>
                </div>
                <div class="desk-metric">
                  <dt>Margin</dt>
                  <dd>{@active_asset.indicators.margin_mode}</dd>
                </div>
              </dl>
            </section>

            <section class="desk-panel" aria-label="Technical indicators">
              <div class="desk-rsi">
                <span class="desk-panel__kicker">RSI 14</span>
                <div class="desk-rsi__head">
                  <strong class="desk-rsi__val">{@active_asset.indicators.rsi.value}</strong>
                  <span class="desk-rsi__zone">{@active_asset.indicators.rsi.zone}</span>
                </div>
                <div class="desk-rsi__track" aria-hidden="true">
                  <span class="desk-rsi__band"></span>
                  <span
                    class="desk-rsi__needle"
                    style={"inset-inline-start: #{@active_asset.indicators.rsi.pct}%"}
                  ></span>
                </div>
                <div class="desk-rsi__ticks" aria-hidden="true">
                  <span class="desk-rsi__tick-30">30</span>
                  <span class="desk-rsi__tick-70">70</span>
                </div>
              </div>

              <dl class="desk-trend-row">
                <div class="desk-trend-item">
                  <dt>Trend</dt>
                  <dd>{@active_asset.indicators.trend}</dd>
                </div>
                <div class="desk-trend-item">
                  <dt>MACD</dt>
                  <dd>{@active_asset.indicators.macd.state}</dd>
                </div>
              </dl>

              <div class="desk-ma">
                <h3 class="desk-panel__kicker">Moving averages</h3>
                <ul class="desk-ma__list">
                  <li :for={ma <- @active_asset.indicators.moving_averages} class="desk-ma__row">
                    <span class="desk-ma__name">
                      <span class="desk-ma__dot" aria-hidden="true"></span>
                      {ma.label}
                    </span>
                    <span class="desk-ma__vals">
                      <span class="desk-ma__price">{StrategyDesk.format_price(ma.price)}</span>
                      <span class={[
                        "desk-pill",
                        if(ma.direction == :above, do: "desk-pill--pos", else: "desk-pill--neg")
                      ]}>
                        {ma.badge}
                      </span>
                    </span>
                  </li>
                </ul>
              </div>
            </section>
          </div>
        </div>

        <nav class="desk-mode-dock" aria-label="Workspace mode">
          <div class="desk-mode-pill" role="tablist">
            <button
              id="desk-mode-strategy"
              type="button"
              role="tab"
              aria-selected={to_string(@pane == :strategy)}
              class={["desk-mode-pill__btn", @pane == :strategy && "is-active"]}
              phx-click="switch_pane"
              phx-value-pane="strategy"
              phx-target={@myself}
            >
              Strategy
            </button>
            <button
              id="desk-mode-data"
              type="button"
              role="tab"
              aria-selected={to_string(@pane == :data)}
              class={["desk-mode-pill__btn", @pane == :data && "is-active"]}
              phx-click="switch_pane"
              phx-value-pane="data"
              phx-target={@myself}
            >
              Data
            </button>
          </div>
        </nav>
      </section>
    </article>
    """
  end
end
