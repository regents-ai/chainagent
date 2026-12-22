defmodule ChainagentWeb.Components.DeskParts do
  @moduledoc """
  Functional HEEx building blocks for the interactive Strategy & Chart Signals
  Desk (`ChainagentWeb.DeskLive`): token glyphs, mini OHLC candlestick SVGs,
  funding sparklines, Strategy execution flow nodes, and the Signal Attribution
  popover.
  """

  use Phoenix.Component
  use ChainagentWeb, :verified_routes

  alias Chainagent.Research.{ChartSliceRouter, StrategyDesk}
  alias Regent.Icons

  @mini_w 280.0
  @mini_h 106.0
  @mini_pad_r 52.0
  @mini_pad_b 18.0
  @mini_pad_t 8.0

  attr :symbol, :string, required: true
  attr :size, :string, default: "md"

  def token_badge(assigns) do
    sym = String.upcase(assigns.symbol)
    assigns = assign(assigns, sym: sym, accent: token_accent(sym), mark: token_mark(sym))

    ~H"""
    <span class={["desk-token", "desk-token--#{@accent}", "desk-token--#{@size}"]} aria-hidden="true">
      {@mark}
    </span>
    """
  end

  attr :asset, :map, required: true

  def mini_candle_svg(assigns) do
    geo = build_mini_geometry(assigns.asset)
    assigns = assign(assigns, geo: geo)

    ~H"""
    <svg
      class="desk-mini-svg"
      viewBox={"0 0 #{trunc(@geo.width)} #{trunc(@geo.height)}"}
      preserveAspectRatio="none"
      aria-hidden="true"
    >
      <line
        :for={tick <- @geo.y_ticks}
        class="desk-mini-svg__grid"
        x1="4"
        y1={tick.y}
        x2={@geo.plot_w}
        y2={tick.y}
      />
      <text
        :for={tick <- @geo.y_ticks}
        class="desk-mini-svg__axis"
        x={@geo.width - 3}
        y={tick.y + 3}
        text-anchor="end"
      >
        {tick.label}
      </text>
      <line
        class={["desk-mini-svg__ref", "desk-mini-svg__ref--#{@geo.last_dir}"]}
        x1="4"
        y1={@geo.last_y}
        x2={@geo.plot_w}
        y2={@geo.last_y}
      />
      <g :for={bar <- @geo.bars}>
        <line
          class={["desk-mini-svg__wick", "desk-mini-svg__wick--#{bar.dir}"]}
          x1={bar.cx}
          y1={bar.y_high}
          x2={bar.cx}
          y2={bar.y_low}
        />
        <rect
          class={["desk-mini-svg__body", "desk-mini-svg__body--#{bar.dir}"]}
          x={bar.x}
          y={bar.y_top}
          width={bar.w}
          height={bar.h}
          rx="0.6"
        />
      </g>
      <polygon
        :for={arrow <- @geo.arrows}
        class={["desk-mini-svg__arrow", "desk-mini-svg__arrow--#{arrow.side}"]}
        points={arrow.points}
      />
      <rect
        class={["desk-mini-svg__pill", "desk-mini-svg__pill--#{@geo.last_dir}"]}
        x={@geo.plot_w + 3}
        y={@geo.last_pill_y}
        width="47"
        height="13"
        rx="2.5"
      />
      <text
        class="desk-mini-svg__pill-text"
        x={@geo.width - 3}
        y={@geo.last_pill_y + 9.5}
        text-anchor="end"
      >
        {@geo.last_label}
      </text>
      <text
        :for={xt <- @geo.x_ticks}
        class="desk-mini-svg__axis"
        x={xt.x}
        y={@geo.height - 4}
        text-anchor="middle"
      >
        {xt.label}
      </text>
    </svg>
    """
  end

  attr :series, :list, required: true

  def funding_sparkline_svg(assigns) do
    path = build_funding_paths(assigns.series)
    assigns = assign(assigns, path: path)

    ~H"""
    <svg class="desk-funding-svg" viewBox="0 0 360 54" preserveAspectRatio="none" aria-hidden="true">
      <line class="desk-funding-svg__zero" x1="0" y1={@path.zero_y} x2="360" y2={@path.zero_y} />
      <path :if={@path.area != ""} class="desk-funding-svg__area" d={@path.area} />
      <path :if={@path.line != ""} class="desk-funding-svg__line" d={@path.line} />
    </svg>
    """
  end

  attr :thesis, :map, required: true
  attr :assets_by_sym, :map, required: true
  attr :run_state, :atom, required: true
  attr :exec_mode, :atom, required: true
  attr :position, :map, default: nil
  attr :target, :any, required: true

  def strategy_flow(assigns) do
    legs = Enum.with_index(assigns.thesis.legs)
    edge_paths = build_fan_edges(length(legs))
    pos_legs = position_legs_by_sym(assigns.position)
    triggered? = assigns.position != nil and assigns.position.status == :open

    odds =
      if triggered?,
        do: max(assigns.thesis.signal.odds_pct, assigns.position.trigger_odds_pct),
        else: assigns.thesis.signal.odds_pct

    threshold = assigns.thesis.trigger.threshold_pct

    assigns =
      assign(assigns,
        indexed_legs: legs,
        edge_paths: edge_paths,
        pos_legs: pos_legs,
        triggered?: triggered?,
        odds_pct: min(max(odds, 0.0), 100.0),
        threshold_pct: min(max(threshold * 1.0, 5.0), 95.0)
      )

    ~H"""
    <div id="desk-strategy-view" class="desk-strategy">
      <div class="desk-strategy__toolbar">
        <div class="desk-status-pill">
          <span
            class={[
              "desk-status-dot",
              @run_state == :running && "desk-status-dot--active",
              @run_state == :paused && "desk-status-dot--paused",
              @run_state == :stopped && "desk-status-dot--stopped"
            ]}
            aria-hidden="true"
          ></span>
          <span class="desk-status-pill__label">{status_text(@exec_mode, @run_state)}</span>
        </div>
        <div class="desk-strategy__controls">
          <button
            :if={!@triggered? && @run_state != :stopped}
            id="desk-flow-fire-trigger"
            type="button"
            class="desk-ctrl-btn desk-ctrl-btn--primary"
            phx-click="fire_paper_trigger"
            phx-target={@target}
          >
            Test trigger
          </button>
          <button
            type="button"
            class="desk-ctrl-btn"
            phx-click="toggle_pause"
            phx-target={@target}
          >
            {if @run_state == :paused, do: "Resume", else: "Pause"}
          </button>
          <button
            type="button"
            class="desk-ctrl-btn desk-ctrl-btn--danger"
            phx-click="stop_strategy"
            phx-target={@target}
            disabled={@run_state == :stopped}
          >
            Stop
          </button>
        </div>
      </div>

      <div class="desk-flow" tabindex="0">
        <div class="desk-flow__node desk-node">
          <div class="desk-node__head">
            <Icons.icon name="wallet" class="desk-node__icon" />
            <span>Budget</span>
          </div>
          <p class="desk-node__figure">{StrategyDesk.format_compact_usd(@thesis.budget_usd)}</p>
          <div class="desk-meter" aria-hidden="true">
            <span class="desk-meter__fill" style={"width: #{@thesis.allocated_pct}%"}></span>
          </div>
          <p class="desk-node__foot">
            {StrategyDesk.format_compact_usd(@thesis.allocated_usd)} across {length(@thesis.legs)} entries, {StrategyDesk.format_compact_usd(
              @thesis.spare_usd
            )} spare
          </p>
        </div>

        <svg class="desk-flow__connector" viewBox="0 0 40 24" aria-hidden="true">
          <line x1="0" y1="12" x2="40" y2="12" />
        </svg>

        <div class="desk-flow__node desk-node desk-node--signal">
          <div class="desk-node__head">
            <Icons.icon name="radio" class="desk-node__icon" />
            <span>Signal</span>
          </div>
          <div class="desk-signal-row">
            <span class="desk-catalyst-icon" aria-hidden="true">
              <Icons.icon name="landmark" class="desk-catalyst-icon__glyph" />
            </span>
            <div class="desk-signal-row__copy">
              <p class="desk-signal-row__title">{@thesis.signal.title}</p>
              <p class="desk-signal-row__venue">Odds on {@thesis.signal.venue}</p>
            </div>
          </div>
          <div class="desk-signal-odds">
            <span class="desk-signal-odds__num">{@thesis.signal.odds_pct}%</span>
            <span class="desk-signal-odds__tag">{if @exec_mode == :live, do: "Live", else: "Paper"}</span>
          </div>
          <div class="desk-meter" aria-hidden="true">
            <span class="desk-meter__fill desk-meter__fill--accent" style={"width: #{@odds_pct}%"}></span>
          </div>
          <p class="desk-node__foot">
            {@thesis.signal.status} · {@thesis.signal.ends_label} · {@thesis.signal.volume_label}
          </p>
        </div>

        <svg class="desk-flow__connector" viewBox="0 0 40 24" aria-hidden="true">
          <line x1="0" y1="12" x2="40" y2="12" />
        </svg>

        <div class="desk-flow__node desk-node desk-node--trigger">
          <div class="desk-node__head">
            <Icons.icon name="zap" class="desk-node__icon" />
            <span>When</span>
          </div>
          <div class="desk-trigger-copy">
            <p class="desk-trigger-copy__rule">{@thesis.trigger.summary}</p>
            <span class="desk-trigger-copy__live">{@odds_pct}%</span>
          </div>
          <div class="desk-threshold-bar" aria-hidden="true">
            <span class="desk-threshold-bar__current" style={"width: #{@odds_pct}%"}></span>
            <span class="desk-threshold-bar__mark" style={"inset-inline-start: #{@threshold_pct}%"}></span>
          </div>
          <div class="desk-node__foot-row">
            <span>{@thesis.trigger.frequency}</span>
            <span class={@triggered? && "desk-delta desk-delta--pos"}>
              {trigger_state_label(@triggered?, @exec_mode, @run_state)}
            </span>
          </div>
        </div>

        <svg
          class="desk-flow__fan"
          viewBox={"0 0 96 #{max(length(@indexed_legs) * 114, 140)}"}
          preserveAspectRatio="none"
          aria-hidden="true"
        >
          <path
            :for={edge <- @edge_paths}
            class="desk-flow__curve"
            d={edge.d}
          />
          <g :for={{edge, {leg, _idx}} <- Enum.zip(@edge_paths, @indexed_legs)}>
            <rect
              class="desk-flow__weight-bg"
              x={edge.lx - 17}
              y={edge.ly - 10}
              width="34"
              height="20"
              rx="6"
            />
            <text class="desk-flow__weight-text" x={edge.lx} y={edge.ly + 4} text-anchor="middle">
              {leg.alloc_pct}%
            </text>
          </g>
        </svg>

        <div class="desk-flow__legs">
          <button
            :for={{leg, _idx} <- @indexed_legs}
            type="button"
            class="desk-leg-node"
            phx-click="select_asset"
            phx-value-symbol={leg.symbol}
            phx-target={@target}
          >
            <div class="desk-leg-node__head">
              <span class={["desk-side", "desk-side--#{leg.side}"]}>{side_label(leg.side)}</span>
              <.token_badge symbol={leg.symbol} size="xs" />
              <span class="desk-leg-node__sym">{leg.symbol}</span>
              <span class="desk-leg-node__venue">on Hyperliquid</span>
            </div>
            <div class="desk-leg-node__alloc">
              <span>Allocate <strong>{StrategyDesk.format_compact_usd(leg.notional_usd)}</strong></span>
              <span class="desk-pill desk-pill--neg">SL -{leg.stop_loss_pct}%</span>
              <span class="desk-pill desk-pill--pos">TP +{leg.take_profit_pct}%</span>
            </div>
            <div :if={asset = Map.get(@assets_by_sym, leg.symbol)} class="desk-leg-node__quote">
              <span class="desk-leg-node__price">{StrategyDesk.format_price(asset.price)}</span>
              <span class={["desk-delta", delta_class(asset.change_7d_pct)]}>
                {StrategyDesk.format_signed_pct(asset.change_7d_pct)} this week
              </span>
            </div>
            <div class="desk-node__foot-row">
              <span
                :if={pos_leg = Map.get(@pos_legs, leg.symbol)}
                class={["desk-delta", delta_class(pos_leg.unrealized_pnl_usd)]}
              >
                {leg_position_status(pos_leg)}
              </span>
              <span :if={!Map.has_key?(@pos_legs, leg.symbol)}>
                {if @run_state == :running, do: "Armed", else: "Inactive"}
              </span>
              <span>{leg.leverage}x {leg.margin_mode}</span>
            </div>
          </button>
        </div>
      </div>
    </div>
    """
  end

  attr :attribution, :map, required: true
  attr :timeframe, :string, default: "1D"
  attr :side, :string, default: "right"
  attr :anchor_pct, :float, default: 50.0
  attr :target, :any, required: true
  attr :actor, :any, default: nil
  attr :my_chains, :list, default: []
  attr :slice_chain_id, :string, default: nil
  attr :slice_stance, :string, default: "supports"
  attr :clipped_slice, :map, default: nil
  attr :routed_ids, :any, required: true

  def attribution_popover(assigns) do
    assigns = assign(assigns, clamped_pct: min(max(assigns.anchor_pct, 8.0), 92.0))

    ~H"""
    <aside
      id="desk-attribution"
      class={["desk-popover", "desk-popover--#{@side}"]}
      aria-label="Move attribution"
    >
      <header class="desk-popover__head">
        <div class="desk-popover__title-group">
          <h3 class="desk-popover__date">{@attribution.date_label}</h3>
          <p class="desk-popover__move">
            <span class={["desk-delta", delta_class(@attribution.pct_change)]}>
              {@attribution.pct_label}
            </span>
            <span class="desk-popover__prices">
              {StrategyDesk.format_price(@attribution.from_price)} to {StrategyDesk.format_price(
                @attribution.to_price
              )}
            </span>
          </p>
        </div>
        <div class="desk-popover__nav">
          <button
            type="button"
            class="desk-icon-btn"
            aria-label="Previous notable move"
            disabled={is_nil(@attribution.prev_move)}
            phx-click="step_move"
            phx-value-idx={@attribution.prev_move}
            phx-target={@target}
          >
            <Icons.icon name="chevron-left" />
          </button>
          <button
            type="button"
            class="desk-icon-btn"
            aria-label="Next notable move"
            disabled={is_nil(@attribution.next_move)}
            phx-click="step_move"
            phx-value-idx={@attribution.next_move}
            phx-target={@target}
          >
            <Icons.icon name="chevron-right" />
          </button>
          <button
            type="button"
            class="desk-icon-btn"
            aria-label="Close attribution"
            phx-click="close_attribution"
            phx-target={@target}
          >
            <Icons.icon name="x" />
          </button>
        </div>
      </header>

      <div class="desk-popover__body" tabindex="0">
        <section class="desk-popover__section">
          <h4 class="desk-popover__label">What likely moved it</h4>
          <p class="desk-popover__summary">{@attribution.summary}</p>
        </section>

        <section :if={@attribution.news != []} class="desk-popover__section">
          <h4 class="desk-popover__label">News</h4>
          <ul class="desk-news-list">
            <li :for={item <- @attribution.news} class="desk-news-item">
              <span class="desk-news-item__badge" aria-hidden="true">{item.monogram}</span>
              <div class="desk-news-item__copy">
                <.link
                  :if={item.source_id}
                  patch={~p"/sources/#{item.source_id}"}
                  class="desk-news-item__title"
                >
                  {item.title}
                </.link>
                <a
                  :if={!item.source_id}
                  href={item.url}
                  target="_blank"
                  rel="noopener noreferrer"
                  class="desk-news-item__title"
                >
                  {item.title}
                </a>
                <p class="desk-news-item__meta">
                  <span>{item.domain}</span>
                  <span>·</span>
                  <span>{item.date_label}</span>
                  <span :if={Map.get(item, :cluster_count, 1) > 1} class="desk-news-item__cluster">
                    +{item.cluster_count - 1} more
                  </span>
                  <span :if={Map.get(item, :catalyst_role) == :recap} class="desk-news-item__recap">
                    Recap
                  </span>
                  <button
                    :if={
                      item.source_id && @actor && @my_chains != [] &&
                        !MapSet.member?(@routed_ids, item.source_id)
                    }
                    type="button"
                    class="desk-news-item__route"
                    phx-click="route_source"
                    phx-value-source-id={item.source_id}
                    phx-target={@target}
                  >
                    Add to chain
                  </button>
                  <span
                    :if={item.source_id && MapSet.member?(@routed_ids, item.source_id)}
                    class="desk-news-item__routed"
                  >
                    Added
                  </span>
                </p>
              </div>
            </li>
          </ul>
        </section>

        <section :if={@attribution.prediction_markets != []} class="desk-popover__section">
          <h4 class="desk-popover__label">Prediction markets</h4>
          <ul class="desk-pm-list">
            <li :for={pm <- @attribution.prediction_markets} class="desk-pm-item">
              <div class="desk-pm-item__copy">
                <p class="desk-pm-item__q">{pm.question}</p>
                <p class="desk-pm-item__sub">{pm.subtitle}</p>
              </div>
              <div class="desk-pm-item__shift">
                <span class="desk-pm-item__range">{pm.from_pct}% to {pm.to_pct}%</span>
                <span class={["desk-delta", delta_class(pm.delta_pts)]}>
                  {format_pts(pm.delta_pts)}
                </span>
              </div>
            </li>
          </ul>
        </section>
      </div>

      <footer class="desk-popover__clip">
        <div :if={@clipped_slice} id="desk-slice-clipped" class="desk-clip-done" role="status">
          <span>Clipped to {@clipped_slice.chain_title}</span>
          <.link
            patch={~p"/chains/#{@clipped_slice.chain_id}?node=#{@clipped_slice.node_id}"}
            class="desk-clip-done__link"
          >
            Open chain →
          </.link>
        </div>

        <form
          :if={!@clipped_slice && @actor && @my_chains != []}
          id="desk-clip-slice-form"
          class="desk-clip-form"
          phx-submit="clip_slice_to_chain"
          phx-target={@target}
        >
          <div class="desk-clip-form__row">
            <label for="desk-clip-chain" class="visually-hidden">Target C&amp;E Chain</label>
            <select id="desk-clip-chain" name="chain_id" class="desk-clip-select">
              <option
                :for={chain <- @my_chains}
                value={chain.id}
                selected={chain.id == @slice_chain_id}
              >
                {chain.title}
              </option>
            </select>
            <label for="desk-clip-stance" class="visually-hidden">Stance</label>
            <select id="desk-clip-stance" name="stance" class="desk-clip-stance">
              <option value="supports" selected={@slice_stance == "supports"}>Supports</option>
              <option value="disputes" selected={@slice_stance == "disputes"}>Disputes</option>
            </select>
          </div>
          <button id="desk-clip-submit" type="submit" class="desk-clip-btn">
            Add slice to C&amp;E Chain
          </button>
        </form>

        <p :if={!@clipped_slice && @actor && @my_chains == []} class="desk-clip-hint">
          <.link patch={~p"/app/chains"}>Create a C&amp;E Chain</.link>
          to clip this {@timeframe} slice.
        </p>

        <p :if={!@clipped_slice && !@actor} class="desk-clip-hint">
          Sign in to clip this {@attribution.symbol} slice onto a C&amp;E Chain.
        </p>
      </footer>
    </aside>
    """
  end

  attr :slice, :map, required: true

  @doc "Compact embedded candlestick chart slice rendered on C&E Chain node cards."
  def slice_card(assigns) do
    slice = assigns.slice
    candles = slice_candles(slice)
    symbol = Map.get(slice, "symbol", "BTC")
    timeframe = Map.get(slice, "timeframe", "1D")
    pct = Map.get(slice, "pct_change", 0.0)
    pct_label = Map.get(slice, "pct_label", StrategyDesk.format_signed_pct(pct))
    from_px = Map.get(slice, "from_price", 0.0)
    to_px = Map.get(slice, "to_price", 0.0)

    date_label =
      Map.get(slice, "date_label") ||
        "#{Map.get(slice, "from_date", "")} to #{Map.get(slice, "to_date", "")}"

    stance = Map.get(slice, "stance", "supports")
    mini_asset = %{price: to_px, mini_candles: candles}

    assigns =
      assign(assigns,
        symbol: symbol,
        timeframe: timeframe,
        pct: pct,
        pct_label: pct_label,
        from_px: from_px,
        to_px: to_px,
        date_label: date_label,
        stance: stance,
        desk_href: ChartSliceRouter.desk_url(slice),
        mini_asset: mini_asset
      )

    ~H"""
    <div class="desk-slice-card" data-chart-slice={@symbol}>
      <div class="desk-slice-card__head">
        <div class="desk-slice-card__id">
          <.token_badge symbol={@symbol} size="xs" />
          <strong>{@symbol}</strong>
          <span class="desk-slice-card__tf">{@timeframe}</span>
          <span class="desk-slice-card__dates">{@date_label}</span>
        </div>
        <div class="desk-slice-card__move">
          <span class={["desk-delta", delta_class(@pct)]}>{@pct_label}</span>
          <span class="desk-slice-card__px">
            {StrategyDesk.format_price(@from_px)} to {StrategyDesk.format_price(@to_px)}
          </span>
        </div>
      </div>

      <div :if={@mini_asset.mini_candles != []} class="desk-slice-card__svg">
        <.mini_candle_svg asset={@mini_asset} />
      </div>

      <div class="desk-slice-card__foot">
        <span class={[
          "desk-pill",
          if(@stance == "disputes", do: "desk-pill--neg", else: "desk-pill--pos")
        ]}>
          {if @stance == "disputes", do: "Disputes", else: "Supports"}
        </span>
        <.link patch={@desk_href} class="desk-slice-card__link">
          Inspect slice on Desk →
        </.link>
      </div>
    </div>
    """
  end

  defp slice_candles(slice) do
    slice
    |> Map.get("candles", [])
    |> Enum.flat_map(fn
      %{"o" => o, "h" => h, "l" => l, "c" => c} = row when is_number(o) and is_number(c) ->
        [
          %{
            date: Map.get(row, "d", ""),
            open: o * 1.0,
            high: h * 1.0,
            low: l * 1.0,
            close: c * 1.0
          }
        ]

      _ ->
        []
    end)
  end

  def side_label(:long), do: "Long"
  def side_label(:short), do: "Short"
  def side_label(_), do: "Long"

  def delta_class(val) when is_number(val) and val > 0.04, do: "desk-delta--pos"
  def delta_class(val) when is_number(val) and val < -0.04, do: "desk-delta--neg"
  def delta_class(_), do: "desk-delta--flat"

  defp status_text(_mode, :paused), do: "Paused"
  defp status_text(_mode, :stopped), do: "Stopped"
  defp status_text(:live, :running), do: "Live"
  defp status_text(:paper, :running), do: "Paper"

  defp trigger_state_label(true, _mode, _run_state), do: "Triggered"
  defp trigger_state_label(false, _mode, :running), do: "Waiting"
  defp trigger_state_label(false, mode, run_state), do: status_text(mode, run_state)

  defp position_legs_by_sym(%{legs: legs}), do: Map.new(legs, &{&1.symbol, &1})
  defp position_legs_by_sym(_), do: %{}

  defp leg_position_status(%{status: :tp_hit, unrealized_pnl_usd: pnl}),
    do: "TP hit · #{StrategyDesk.format_signed_usd(pnl)}"

  defp leg_position_status(%{status: :sl_hit, unrealized_pnl_usd: pnl}),
    do: "SL hit · #{StrategyDesk.format_signed_usd(pnl)}"

  defp leg_position_status(%{status: :closed, unrealized_pnl_usd: pnl}),
    do: "Closed · #{StrategyDesk.format_signed_usd(pnl)}"

  defp leg_position_status(%{unrealized_pnl_usd: pnl}),
    do: "Open · #{StrategyDesk.format_signed_usd(pnl)}"

  defp format_pts(pts) when is_integer(pts) and pts > 0, do: "+#{pts} pts"
  defp format_pts(pts) when is_integer(pts), do: "#{pts} pts"
  defp format_pts(_), do: "0 pts"

  defp token_accent("GOLD"), do: "gold"
  defp token_accent("BTC"), do: "btc"
  defp token_accent("ETH"), do: "eth"
  defp token_accent("SOL"), do: "sol"
  defp token_accent("HYPE"), do: "hype"
  defp token_accent("LINK"), do: "link"
  defp token_accent(_), do: "neutral"

  defp token_mark("GOLD"), do: "Au"
  defp token_mark("BTC"), do: "B"
  defp token_mark("ETH"), do: "E"
  defp token_mark("SOL"), do: "S"
  defp token_mark("HYPE"), do: "H"
  defp token_mark("LINK"), do: "L"
  defp token_mark(sym), do: String.slice(sym, 0, 2)

  defp build_fan_edges(count) when count <= 0, do: []

  defp build_fan_edges(count) do
    total_h = max(count * 114, 140)
    mid_y = total_h / 2.0

    0..(count - 1)
    |> Enum.map(fn idx ->
      target_y = idx * 114 + 54.0

      d =
        "M 0 #{Float.round(mid_y, 1)} C 42 #{Float.round(mid_y, 1)}, 46 #{Float.round(target_y, 1)}, 96 #{Float.round(target_y, 1)}"

      %{d: d, lx: 58.0, ly: Float.round(target_y, 1)}
    end)
  end

  defp build_mini_geometry(asset) do
    candles = asset.mini_candles
    plot_w = @mini_w - @mini_pad_r
    plot_h = @mini_h - @mini_pad_b - @mini_pad_t

    {lo, hi} = mini_bounds(candles, asset.price)
    span = max(hi - lo, 0.0001)
    step = (plot_w - 8.0) / max(length(candles), 1)
    body_w = max(min(step * 0.62, 4.2), 1.4)

    y_of = fn p ->
      @mini_pad_t + (hi - p) / span * plot_h
    end

    bars =
      candles
      |> Enum.with_index()
      |> Enum.map(fn {c, idx} ->
        cx = Float.round(6.0 + idx * step + step * 0.5, 1)
        yo = y_of.(c.open)
        yc = y_of.(c.close)

        %{
          cx: cx,
          x: Float.round(cx - body_w / 2.0, 1),
          w: Float.round(body_w, 1),
          y_high: Float.round(y_of.(c.high), 1),
          y_low: Float.round(y_of.(c.low), 1),
          y_top: Float.round(min(yo, yc), 1),
          h: Float.round(max(abs(yc - yo), 1.2), 1),
          dir: if(c.close >= c.open, do: "up", else: "down")
        }
      end)

    last = List.last(candles)
    last_price = if(last, do: last.close, else: asset.price)
    last_y = Float.round(y_of.(last_price), 1)
    last_dir = if(last && last.close >= last.open, do: "up", else: "down")

    last_pill_y =
      last_y |> Kernel.-(6.5) |> max(2.0) |> min(@mini_h - @mini_pad_b - 13.0) |> Float.round(1)

    y_ticks =
      [0.2, 0.55, 0.88]
      |> Enum.map(fn frac ->
        p = hi - frac * span
        %{y: Float.round(@mini_pad_t + frac * plot_h, 1), label: format_axis_num(p)}
      end)

    x_ticks = mini_x_ticks(candles, step)
    arrows = mini_arrows(bars)

    %{
      width: @mini_w,
      height: @mini_h,
      plot_w: plot_w,
      bars: bars,
      y_ticks: y_ticks,
      x_ticks: x_ticks,
      arrows: arrows,
      last_y: last_y,
      last_pill_y: last_pill_y,
      last_dir: last_dir,
      last_label: format_axis_num(last_price)
    }
  end

  defp mini_bounds([], price), do: {price * 0.95, price * 1.05}

  defp mini_bounds(candles, _price) do
    lo = candles |> Enum.map(& &1.low) |> Enum.min()
    hi = candles |> Enum.map(& &1.high) |> Enum.max()
    pad = max((hi - lo) * 0.1, lo * 0.005)
    {lo - pad, hi + pad}
  end

  defp mini_x_ticks(candles, step) do
    if Enum.count_until(candles, 8) < 8 do
      []
    else
      len = length(candles)

      [round(len * 0.12), round(len * 0.4), round(len * 0.68), round(len * 0.9)]
      |> Enum.uniq()
      |> Enum.map(fn idx ->
        c = Enum.at(candles, min(idx, len - 1))
        day = c.date |> String.split("-") |> List.last() || ""
        %{x: Float.round(6.0 + idx * step + step * 0.5, 1), label: String.trim_leading(day, "0")}
      end)
    end
  end

  defp mini_arrows(bars) do
    if Enum.count_until(bars, 12) < 12 do
      []
    else
      len = length(bars)
      b1 = Enum.at(bars, round(len * 0.24))
      b2 = Enum.at(bars, round(len * 0.52))
      b3 = Enum.at(bars, round(len * 0.76))

      [
        %{side: "buy", points: up_tri(b1.cx, min(b1.y_low + 7.0, @mini_h - @mini_pad_b - 2.0))},
        %{side: "sell", points: down_tri(b2.cx, max(b2.y_high - 7.0, 5.0))},
        %{side: "buy", points: up_tri(b3.cx, min(b3.y_low + 7.0, @mini_h - @mini_pad_b - 2.0))}
      ]
    end
  end

  defp up_tri(x, y), do: "#{x},#{y - 4.5} #{x - 3.0},#{y + 1.5} #{x + 3.0},#{y + 1.5}"
  defp down_tri(x, y), do: "#{x},#{y + 4.5} #{x - 3.0},#{y - 1.5} #{x + 3.0},#{y - 1.5}"

  defp format_axis_num(val) when val >= 1_000.0,
    do: :erlang.float_to_binary(val * 1.0, decimals: 0)

  defp format_axis_num(val) when val >= 10.0,
    do: :erlang.float_to_binary(val * 1.0, decimals: 2)

  defp format_axis_num(val),
    do: :erlang.float_to_binary(val * 1.0, decimals: 3)

  defp build_funding_paths([]), do: %{line: "", area: "", zero_y: 27.0}

  defp build_funding_paths(series) do
    lo = min(Enum.min(series), -0.0001)
    hi = max(Enum.max(series), 0.0001)
    span = max(hi - lo, 0.00001)
    step = 360.0 / max(length(series) - 1, 1)

    y_of = fn v -> Float.round(6.0 + (hi - v) / span * 42.0, 1) end

    coords =
      series
      |> Enum.with_index()
      |> Enum.map(fn {v, idx} -> {Float.round(idx * step, 1), y_of.(v)} end)

    line =
      coords
      |> Enum.with_index()
      |> Enum.map_join(" ", fn {{x, y}, idx} ->
        prefix = if idx == 0, do: "M", else: "L"
        "#{prefix} #{x} #{y}"
      end)

    {last_x, _} = List.last(coords)
    {first_x, _} = hd(coords)
    area = "#{line} L #{last_x} 54 L #{first_x} 54 Z"

    %{line: line, area: area, zero_y: y_of.(0.0)}
  end
end
