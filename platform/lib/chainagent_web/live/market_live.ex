defmodule ChainagentWeb.MarketLive do
  @moduledoc """
  A market's page (`Chainagent.Research.Market`), for anyone: its question, the
  outcome it follows with that outcome's latest price and the hour it was read,
  and its venue, a link to the market there. Price draws the price over the
  last week hour by hour, or over the last quarter as each day's last price.
  Moves lists the Lake items its large moves made, newest first, each opening
  its own page; Chains lists the public chains tied to it, newest published
  first. Every time is UTC, as the venue's hours are.

  `/markets/:id/:day` is one day's page, the link of the move item noted that
  day: the item itself, and the price hour by hour from the start of the day
  before to the end of the day, so the whole move shows.

  A price is context, never advice. The page is read when it opens; a price read
  since shows the next time it is opened.
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Research
  alias Chainagent.Research.{Market, MarketPrice}
  alias Chainagent.Research.Market.Move
  alias ChainagentWeb.Components.ChainParts
  alias ChainagentWeb.{Motion, Read}
  alias Regent.{Charts, Icons, Primitives}

  @periods [%{value: "week", label: "Week"}, %{value: "quarter", label: "Quarter"}]
  @tile [:first_on, :last_on, :source_count, :owner_person, :supporting_count, :disputing_count]
  @page 12

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       shown: nil,
       period: "week",
       market: %Read{},
       prices: %Read{},
       move: %Read{},
       moves: %Read{},
       chains: %Read{}
     )}
  end

  # The shell renders this with every update of its own, so the page is read
  # again only for a different market or day.
  @impl true
  def update(%{id: id, market_id: market_id, day: day}, socket) do
    socket = assign(socket, id: id, market_id: market_id, day: day)

    if socket.assigns.shown == {market_id, day},
      do: {:ok, socket},
      else:
        {:ok,
         socket
         |> assign(shown: {market_id, day}, period: "week")
         |> Read.now(:market, market_id, fn ->
           Research.get_market(market_id, load: [:latest_price, :latest_hour])
         end)
         |> read_prices()
         |> read_move()
         |> Read.clear(:moves)
         |> Read.clear(:chains)
         |> read_page(:moves, nil)
         |> read_page(:chains, nil)}
  end

  @impl true
  def handle_event("period", %{"period" => period}, socket) when period in ["week", "quarter"],
    do: {:noreply, socket |> assign(:period, period) |> read_prices()}

  def handle_event("more", %{"list" => list}, socket) do
    name = Map.fetch!(%{"moves" => :moves, "chains" => :chains}, list)
    {_shown, more} = Map.fetch!(socket.assigns, name).value
    {:noreply, read_page(socket, name, more)}
  end

  @impl true
  def render(%{market: %Read{value: %Market{} = market}} = assigns) do
    {moves, more_moves} = assigns.moves.value || {[], nil}
    {chains, more_chains} = assigns.chains.value || {[], nil}

    past_end? =
      is_struct(market.ends_at, DateTime) and DateTime.before?(market.ends_at, DateTime.utc_now())

    assigns =
      assign(assigns,
        shown_market: market,
        past_end?: past_end?,
        venue: Market.venue_name(market.venue),
        moves_shown: moves,
        more_moves: more_moves,
        chains_shown: chains,
        more_chains: more_chains
      )

    ~H"""
    <article id="market-page" class="account-page market-page">
      <.page_head title={@shown_market.name} />

      <p
        id="market-meta"
        class="chain-meta"
        phx-hook="MotionCount"
        data-variant={Motion.standard("count")}
      >
        <span class="chain-meta__title">{@shown_market.outcome}</span>
        <Primitives.figure
          :if={@shown_market.latest_price}
          id="market-price"
          class="market-page__price"
          value={MarketPrice.figure(@shown_market.latest_price, @shown_market.unit || :percent)}
        />
        <span :if={@shown_market.latest_hour} id="market-hour">
          {MarketPrice.hour(@shown_market.latest_hour)}
        </span>
        <span :if={!@shown_market.latest_price}>No price yet</span>
        <Primitives.status :if={@shown_market.state != :active} id="market-state">
          {Market.state_name(@shown_market.state)}
        </Primitives.status>
        <Primitives.status
          :if={@shown_market.state == :active && @past_end?}
          id="market-state-closing"
        >
          Past end time · closing
        </Primitives.status>
        <a
          id="market-venue"
          href={@shown_market.url}
          class="chain-source__out"
          target="_blank"
          rel="noopener noreferrer"
        >
          {@venue}<Icons.icon name="arrow-up-right" />
        </a>
      </p>

      <section
        :if={@day}
        id="market-day"
        class="chain-panel market-day"
        aria-labelledby="market-day-title"
      >
        <h2 id="market-day-title">{ChainParts.date(@day)}</h2>
        <Primitives.notice :if={@move.state in [:error, :stale]} tone="error">
          This day’s move couldn’t be loaded. Refresh the page to try again.
        </Primitives.notice>
        <p :if={@move.state == :empty} id="market-day-none">
          No large move was noted this day.
        </p>
        <.move :if={@move.value} id="market-day-move" source={@move.value} />
        <.link id="market-all" navigate={~p"/markets/#{@shown_market.id}"} class="market-day__all">
          All prices
        </.link>
      </section>

      <section id="market-prices" class="chain-section" aria-labelledby="market-prices-title">
        <h2 id="market-prices-title">Price</h2>
        <div class="market-chart-wrap">
          <Charts.line
            id="market-chart"
            label={"#{@shown_market.outcome} (#{if @shown_market.unit == :usd, do: "USD", else: "%"})"}
            phx-hook="ParticleChart"
            series={series(@prices, @shown_market.outcome, @shown_market.unit || :percent)}
            fill
            trend
          >
            <:period :if={!@day}>
              <form id="market-period" phx-change="period" phx-target={@myself}>
                <Primitives.segmented
                  id="market-period-choice"
                  label="Period"
                  name="period"
                  phx-hook="MotionTravel"
                  options={periods()}
                  value={@period}
                />
              </form>
            </:period>
          </Charts.line>
        </div>
        <p class="market-page__credit">
          Prices from <a href={@shown_market.url} target="_blank" rel="noopener noreferrer">{@venue}</a>,
          read hourly. {if @shown_market.unit == :usd,
            do: "Live price for #{@shown_market.outcome}; not advice.",
            else: "The probability its traders gave #{@shown_market.outcome}; not advice."}
        </p>
      </section>

      <section id="market-about" class="chain-panel" aria-labelledby="market-about-title">
        <h2 id="market-about-title">Details</h2>
        <dl class="chain-facts">
          <div>
            <dt>Venue</dt>
            <dd>{@venue}</dd>
          </div>
          <div>
            <dt>Outcome</dt>
            <dd>{@shown_market.outcome}</dd>
          </div>
          <div>
            <dt>Unit</dt>
            <dd>{if @shown_market.unit == :usd, do: "USD", else: "Percent, 0 to 100"}</dd>
          </div>
          <div :if={@shown_market.ends_at}>
            <dt>{if @shown_market.state == :ended || @past_end?, do: "Ended", else: "Ends"}</dt>
            <dd id="market-ends">{MarketPrice.hour(@shown_market.ends_at)}</dd>
          </div>
          <div>
            <dt>Link</dt>
            <dd class="source-about__link">
              <a href={@shown_market.url} target="_blank" rel="noopener noreferrer">
                {@shown_market.url}
              </a>
            </dd>
          </div>
        </dl>
      </section>

      <section id="market-moves" class="chain-section" aria-labelledby="market-moves-title">
        <h2 id="market-moves-title">Moves</h2>
        <Primitives.notice :if={@moves.state in [:error, :stale]} tone="error">
          The moves couldn’t be loaded. Refresh the page to try again.
        </Primitives.notice>
        <Primitives.empty_state
          :if={@moves.state == :ready and @moves_shown == []}
          id="market-moves-empty"
          title="No large moves"
        />
        <ul :if={@moves_shown != []} id="market-moves-list" class="market-moves">
          <li :for={source <- @moves_shown}>
            <.move id={"market-move-#{source.id}"} source={source} />
          </li>
        </ul>
        <.more :if={@more_moves} list="moves" myself={@myself} />
      </section>

      <section id="market-chains" class="chain-section" aria-labelledby="market-chains-title">
        <h2 id="market-chains-title">Cause &amp; Effect Chains</h2>
        <Primitives.notice :if={@chains.state in [:error, :stale]} tone="error">
          The C&amp;E Chains couldn’t be loaded. Refresh the page to try again.
        </Primitives.notice>
        <Primitives.empty_state
          :if={@chains.state == :ready and @chains_shown == []}
          id="market-chains-empty"
          title="No public C&E Chains"
        />
        <ul :if={@chains_shown != []} id="market-chains-list" class="chain-tiles">
          <li :for={chain <- @chains_shown}>
            <ChainParts.tile id={"market-#{chain.id}"} chain={chain} href={~p"/chains/#{chain.id}"}>
              <:meta>
                <ChainParts.owner id={"market-#{chain.id}-owner"} person={chain.owner_person} />
                <ChainParts.standing id={"market-#{chain.id}"} chain={chain} />
              </:meta>
            </ChainParts.tile>
          </li>
        </ul>
        <.more :if={@more_chains} list="chains" myself={@myself} />
      </section>
    </article>
    """
  end

  def render(assigns) do
    ~H"""
    <article id="market-page" class="account-page">
      <.page_head title="Market" />
      <Primitives.notice :if={@market.state == :error} tone="error">
        This market couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>
      <Primitives.empty_state :if={@market.state == :empty} id="market-gone" title="Not available" />
    </article>
    """
  end

  attr :id, :string, required: true
  attr :source, :map, required: true, doc: "a move's Lake item"

  # A move's Lake item: its title opening its page, when it was observed and Jev's label.
  defp move(assigns) do
    ~H"""
    <article id={@id} class="market-move">
      <.link navigate={~p"/sources/#{@source.id}"} class="market-move__title">
        {@source.title}
      </.link>
      <p class="market-move__excerpt">{@source.excerpt}</p>
      <p class="market-move__meta">
        <span :if={@source.published_at}>
          {MarketPrice.hour(DateTime.truncate(@source.published_at, :second))}
        </span>
        <span :if={is_nil(@source.published_at) and @source.published_on}>
          {ChainParts.date(@source.published_on)}
        </span>
        <ChainParts.lake_label id={"#{@id}-label"} source={@source} states />
      </p>
    </article>
    """
  end

  attr :list, :string, required: true, doc: "moves or chains"
  attr :myself, :any, required: true

  defp more(assigns) do
    ~H"""
    <div class="chain-more">
      <Primitives.button
        id={"market-#{@list}-more"}
        type="button"
        variant="secondary"
        phx-click="more"
        phx-value-list={@list}
        phx-target={@myself}
        phx-disable-with="Loading…"
      >
        More
      </Primitives.button>
    </div>
    """
  end

  defp periods, do: @periods

  # The chart's one series: the outcome's price at each point, oldest first.
  defp series(%Read{value: prices}, outcome, unit) when is_list(prices),
    do: [%{name: outcome, points: Enum.map(prices, &point(&1, unit))}]

  defp series(%Read{state: state}, _outcome, _unit) when state in [:error, :stale],
    do: :unavailable

  defp series(_read, _outcome, _unit), do: :loading

  defp point(%MarketPrice{hour: hour, price: price}, unit),
    do: %{
      at: hour,
      value: Decimal.to_float(price),
      figure: MarketPrice.figure(price, unit),
      time: MarketPrice.hour(hour)
    }

  # The prices the chart draws: a day's page the day before and the day itself
  # hour by hour; otherwise the last week hour by hour, or the last quarter as
  # each day's last price.
  defp read_prices(%{assigns: %{market_id: id, day: %Date{} = day}} = socket) do
    Read.now(socket, :prices, {id, day}, fn ->
      Research.list_market_prices(id, midnight(Date.add(day, -1)), midnight(Date.add(day, 1)))
    end)
  end

  defp read_prices(%{assigns: %{market_id: id, period: "week"}} = socket) do
    today = Date.utc_today()

    Read.now(socket, :prices, {id, "week"}, fn ->
      Research.list_market_prices(id, midnight(Date.add(today, -6)), midnight(Date.add(today, 1)))
    end)
  end

  defp read_prices(%{assigns: %{market_id: id, period: "quarter"}} = socket) do
    today = Date.utc_today()

    Read.now(socket, :prices, {id, "quarter"}, fn ->
      with {:ok, closes} <- MarketPrice.closes_between(id, Date.add(today, -89), today),
           do: {:ok, closes |> Map.values() |> Enum.sort_by(& &1.hour, DateTime)}
    end)
  end

  # The move item noted on the day's page, if one was.
  defp read_move(%{assigns: %{day: nil}} = socket), do: Read.clear(socket, :move)

  defp read_move(%{assigns: %{market_id: id, day: day}} = socket) do
    Read.now(socket, :move, {id, day}, fn ->
      Research.get_source_by_url(Move.url(%Market{id: id}, day))
    end)
  end

  # The market's move items (`:moves`) or the public chains tied to it
  # (`:chains`) on screen, and where the next page starts, nil after the last.
  defp read_page(%{assigns: %{market_id: id}} = socket, name, after_keyset) do
    {shown, _more} = Map.fetch!(socket.assigns, name).value || {[], nil}
    page = if after_keyset, do: [limit: @page, after: after_keyset], else: [limit: @page]

    Read.now(socket, name, id, fn ->
      with {:ok, page} <- list_page(name, id, page: page) do
        more = if page.more?, do: List.last(page.results).__metadata__.keyset
        {:ok, {shown ++ page.results, more}}
      end
    end)
  end

  defp list_page(:moves, id, opts), do: Research.list_market_moves(id, opts)

  defp list_page(:chains, id, opts),
    do: Research.list_chains_tied_to_market(id, [load: @tile] ++ opts)

  defp midnight(%Date{} = day), do: DateTime.new!(day, ~T[00:00:00])
end
