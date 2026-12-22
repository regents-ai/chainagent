defmodule ChainagentWeb.SourceLive do
  @moduledoc """
  A source's page (`Chainagent.Research.Source`): its title, who published it, a
  link out to it, the excerpt the site read from its page (or, until then, what
  its feed said of it) and whether the site could read it: Link supplied until it
  is read, Retrieved and when, or Unavailable, when and why, which a signed-in
  reader asks to be read again. Jev's label shows beside it once given, with its
  one reason, what Jev read (the page, the feed or the link as given) and what
  the labels mean; until then it says Waiting, Unlabelled when Jev gave none, or
  Private for an item outside the Lake, which Jev is never asked about.
  The Stream that brought it shows, if one did, and the market whose large move
  it notes, opening that market's page, if it is a move.

  Under it, every public chain citing it, as Explore's tile with the nodes that
  cite it, read as a signed-out reader reads them. The reader's own private chains
  citing it are listed apart under Private, each marked so; nobody else's private
  chains are shown or counted.

  The page's words are shown as text, never as markup. The source and its chains
  are read for the page, and the source again each time the shell says the site
  read it (`Chainagent.Research.Source.topic/1`).
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Ash.Error.Changes.InvalidAttribute
  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.{LiveQuotes, MarketPrice, Node, Polymarket, Source}
  alias ChainagentWeb.Components.ChainParts
  alias ChainagentWeb.Live.Session
  alias ChainagentWeb.{Read, TimeZone}
  alias Regent.Primitives

  @page 24
  @pm_poll_ms 60_000
  @tile [:first_on, :last_on, :source_count, :owner_person, :supporting_count, :disputing_count]
  @not_again "That couldn’t be asked again. Refresh the page and try again."

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(
       actor: nil,
       shown: :nobody,
       source: %Read{},
       public: %Read{},
       own: %Read{},
       pm_slug: nil,
       pm_quote: nil,
       pm_at: nil,
       pm_market: nil,
       related_chains: [],
       said: nil
     )}
  end

  # The site read the source, or was asked to again: only the source is read again.
  @impl true
  def update(%{changed: true}, socket),
    do: {:ok, socket |> read_source() |> load_polymarket_state()}

  # Periodic live Polymarket refresh while open; stops once closed or navigated away.
  def update(%{live_market_for: slug}, %{assigns: %{pm_slug: slug}} = socket) do
    {:ok, refresh_polymarket_quote(socket, slug)}
  end

  def update(%{live_market_for: _other}, socket), do: {:ok, socket}

  # The shell renders this with every update of its own, so the page is read
  # again only for a different reader or source.
  def update(
        %{id: id, lease: lease, account: account, source_id: source_id, time_zone: zone},
        socket
      ) do
    actor = account && Human.for_account(account)

    socket =
      assign(socket, id: id, lease: lease, actor: actor, source_id: source_id, time_zone: zone)

    if socket.assigns.shown == {actor, source_id},
      do: {:ok, socket},
      else:
        {:ok,
         socket
         |> assign(shown: {actor, source_id}, said: nil)
         |> read_source()
         |> load_polymarket_state()
         |> Read.clear(:public)
         |> Read.clear(:own)
         |> read_page(:public, nil)
         |> read_page(:own, nil)}
  end

  @impl true
  def handle_event(
        "retry",
        _params,
        %{assigns: %{source: %Read{value: %Source{} = source}}} = socket
      ) do
    case Research.retry_source(source, load: [:label_state], actor: socket.assigns.actor) do
      {:ok, source} ->
        {:noreply, assign(socket, source: %{socket.assigns.source | value: source}, said: nil)}

      {:error, error} ->
        {:noreply, assign(socket, :said, refusal(error))}
    end
  end

  def handle_event("more", %{"list" => list}, socket) do
    name = Map.fetch!(%{"public" => :public, "own" => :own}, list)
    {_shown, more} = Map.fetch!(socket.assigns, name).value
    {:noreply, read_page(socket, name, more)}
  end

  # The account as it reads now, before each event (`Session.check_component_lease/2`).
  defp take_account(socket, account), do: assign(socket, :actor, Human.for_account(account))

  @impl true
  def render(%{source: %Read{value: %Source{} = source}} = assigns) do
    {public, more_public} = assigns.public.value || {[], nil}
    {own, more_own} = assigns.own.value || {[], nil}

    snapshot_day = Polymarket.snapshot_day(source.url)
    pm_ended? = is_map(assigns.pm_quote) and Polymarket.ended?(assigns.pm_quote)

    assigns =
      assign(assigns,
        shown_source: source,
        public_shown: public,
        more_public: more_public,
        own_shown: own,
        more_own: more_own,
        snapshot_day: snapshot_day,
        pm_ended?: pm_ended?
      )

    ~H"""
    <article id="source-page" class="account-page source-page">
      <.page_head title={@shown_source.title}>
        <:actions>
          <a
            id="source-open"
            href={@shown_source.url}
            class="rg-button rg-button--secondary"
            target="_blank"
            rel="noopener noreferrer"
          >
            <span class="rg-button__label">Open</span>
          </a>
        </:actions>
      </.page_head>

      <p class="chain-meta">
        <span class="chain-meta__title">{ChainParts.publisher(@shown_source)}</span>
        <span :if={@shown_source.published_on}>
          {ChainParts.date(@shown_source.published_on)}
        </span>
        <ChainParts.source_state id="source-state" source={@shown_source} />
        <ChainParts.lake_label id="source-label" source={@shown_source} states reason />
      </p>

      <section
        :if={@pm_quote}
        id="source-polymarket-status"
        class="chain-panel source-market-card"
        data-closed={to_string(@pm_ended?)}
        aria-labelledby="source-pm-title"
      >
        <div class="source-market-card__head">
          <h2 id="source-pm-title">
            {if @pm_ended?, do: "Polymarket final result", else: "Live Polymarket odds"}
          </h2>
          <Primitives.status
            id="source-pm-state"
            tone={if @pm_ended?, do: "neutral", else: "success"}
          >
            {if @pm_ended?, do: "Closed on Polymarket", else: "Open · updates until closed"}
          </Primitives.status>
        </div>
        <div class="source-market-card__reading">
          <strong>
            {@pm_quote.outcome} {MarketPrice.figure(@pm_quote.price, :percent)}
          </strong>
          <span :if={is_number(@pm_quote.change_24h_pts)}>
            {format_pm_delta(@pm_quote.change_24h_pts)} 24h
          </span>
          <span :if={is_number(@pm_quote.volume_24h_usd) and @pm_quote.volume_24h_usd > 0}>
            ${:erlang.float_to_binary(@pm_quote.volume_24h_usd / 1_000_000.0, decimals: 2)}M vol
          </span>
        </div>
        <p class="source-market-card__note">
          <%= if @pm_ended? do %>
            Market closed on Polymarket; odds are final and no longer updating.
            <span :if={@pm_quote.ends_at}>
              Ended {TimeZone.date(@pm_quote.ends_at, @time_zone)}.
            </span>
          <% else %>
            Refreshes automatically every 60s while this market stays open, and stops once closed.
            <span :if={@pm_quote.ends_at}>
              Scheduled close {TimeZone.date(@pm_quote.ends_at, @time_zone)}.
            </span>
          <% end %>
          <span :if={@pm_at}> Checked {@pm_at}.</span>
          <span :if={@snapshot_day}>
            Below is the archived snapshot captured on {ChainParts.date(@snapshot_day)}.
          </span>
        </p>
        <p :if={@pm_market} class="source-market-card__link">
          <.link navigate={~p"/markets/#{@pm_market.id}"}>
            View full price history on Chainagent ↗
          </.link>
        </p>
      </section>

      <blockquote
        :if={@shown_source.excerpt || @shown_source.summary}
        id="source-excerpt"
        class="source-excerpt"
      >
        <p class="take-prose">{@shown_source.excerpt || @shown_source.summary}</p>
      </blockquote>

      <section id="source-about" class="chain-panel source-about" aria-labelledby="source-about-title">
        <h2 id="source-about-title">Details</h2>
        <dl class="chain-facts">
          <div>
            <dt>Link</dt>
            <dd class="source-about__link">
              <a href={@shown_source.url} target="_blank" rel="noopener noreferrer">
                {@shown_source.url}
              </a>
            </dd>
          </div>
          <div>
            <dt>Added</dt>
            <dd>{TimeZone.date(@shown_source.inserted_at, @time_zone)}</dd>
          </div>
          <div :if={@shown_source.stream}>
            <dt>Stream</dt>
            <dd id="source-stream">{@shown_source.stream.name}</dd>
          </div>
          <div :if={@shown_source.market}>
            <dt>Market</dt>
            <dd id="source-market">
              <.link navigate={~p"/markets/#{@shown_source.market.id}"}>
                {@shown_source.market.name}
              </.link>
            </dd>
          </div>
          <div :if={@shown_source.date_source && @shown_source.date_source != :unknown}>
            <dt>Date from</dt>
            <dd id="source-date-source">{ChainParts.date_source(@shown_source.date_source)}</dd>
          </div>
          <div :if={@shown_source.release_version}>
            <dt>Release</dt>
            <dd id="source-release">{@shown_source.release_version}</dd>
          </div>
          <div :if={@shown_source.labelled_at}>
            <dt>Labelled</dt>
            <dd id="source-labelled-at">
              {TimeZone.date(@shown_source.labelled_at, @time_zone)}
            </dd>
          </div>
          <div :if={
            is_integer(@shown_source.hype_score) and is_integer(@shown_source.fact_score) and
              is_integer(@shown_source.signal_score)
          }>
            <dt>Scores</dt>
            <dd id="source-hfs-scores">
              Hype {@shown_source.hype_score} · Fact {@shown_source.fact_score} · Signal {@shown_source.signal_score}
            </dd>
          </div>
          <div :if={@shown_source.label}>
            <dt>Read from</dt>
            <dd id="source-label-basis">{ChainParts.label_basis(@shown_source.label_basis)}</dd>
          </div>
          <div :if={@shown_source.fetch_state == :retrieved}>
            <dt>Retrieved</dt>
            <dd id="source-read-at">{TimeZone.date(@shown_source.read_at, @time_zone)}</dd>
          </div>
          <div :if={@shown_source.fetch_state == :unavailable}>
            <dt>Tried</dt>
            <dd id="source-read-at">{TimeZone.date(@shown_source.read_at, @time_zone)}</dd>
          </div>
          <div :if={@shown_source.fetch_state == :unavailable}>
            <dt>Reason</dt>
            <dd id="source-reason">{ChainParts.unread_reason(@shown_source.unavailable_reason)}</dd>
          </div>
          <div :if={@shown_source.fetch_state == :link_supplied}>
            <dt>Page</dt>
            <dd id="source-waiting">Not read yet</dd>
          </div>
        </dl>
        <Primitives.notice :if={@shown_source.suspect_combo} id="source-suspect-notice" tone="warning">
          High hype and signal with low primary-source facts: verify before acting on this item.
        </Primitives.notice>
        <p :if={@shown_source.label} id="source-label-meaning" class="source-about__note">
          {ChainParts.label_meaning()}
        </p>
        <div :if={@actor && @shown_source.fetch_state == :unavailable} class="source-about__retry">
          <Primitives.button
            id="source-retry"
            type="button"
            variant="secondary"
            phx-click="retry"
            phx-target={@myself}
            phx-disable-with="Asking…"
          >
            Read again
          </Primitives.button>
          <div
            id="source-retry-said"
            class="rg-field-errors"
            aria-live="polite"
            phx-hook="MotionRefusal"
            data-refused={@said != nil}
          >
            <p :if={@said}>{@said}</p>
          </div>
        </div>
      </section>

      <section id="source-chains" class="chain-section" aria-labelledby="source-chains-title">
        <h2 id="source-chains-title">Cause &amp; Effect Chains</h2>
        <Primitives.notice :if={@public.state in [:error, :stale]} tone="error">
          The C&amp;E Chains couldn’t be loaded. Refresh the page to try again.
        </Primitives.notice>
        <Primitives.empty_state
          :if={@public.state == :ready and @public_shown == [] and @related_chains == []}
          id="source-chains-empty"
          title="No public C&E Chains"
        />
        <ChainParts.citing_tiles
          :if={@public_shown != []}
          id="source-chains-list"
          chains={@public_shown}
        />
        <div :if={@public_shown == [] and @related_chains != []} id="source-related-chains">
          <p class="source-about__note">
            Public chains tracking this Polymarket market across dated snapshots:
          </p>
          <ul class="chain-tiles">
            <li :for={chain <- @related_chains}>
              <ChainParts.tile
                id={"related-#{chain.id}"}
                chain={chain}
                href={~p"/chains/#{chain.id}"}
              />
            </li>
          </ul>
        </div>
        <.more :if={@more_public} list="public" myself={@myself} />
      </section>

      <section
        :if={@own_shown != [] or @own.state in [:error, :stale]}
        id="source-private"
        class="chain-section"
        aria-labelledby="source-private-title"
      >
        <h2 id="source-private-title">Private</h2>
        <Primitives.notice :if={@own.state in [:error, :stale]} tone="error">
          Your draft C&amp;E Chains couldn’t be loaded. Refresh the page to try again.
        </Primitives.notice>
        <ChainParts.citing_tiles
          :if={@own_shown != []}
          id="source-private-list"
          chains={@own_shown}
          private
        />
        <.more :if={@more_own} list="own" myself={@myself} />
      </section>
    </article>
    """
  end

  def render(assigns) do
    ~H"""
    <article id="source-page" class="account-page">
      <.page_head title="Source" />
      <Primitives.notice :if={@source.state == :error} tone="error">
        This source couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>
      <Primitives.empty_state :if={@source.state == :empty} id="source-gone" title="Not available" />
    </article>
    """
  end

  attr :list, :string, required: true, doc: "public or own"
  attr :myself, :any, required: true

  defp more(assigns) do
    ~H"""
    <div class="chain-more">
      <Primitives.button
        id={"source-#{@list}-more"}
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

  defp read_source(%{assigns: %{source_id: id}} = socket),
    do:
      Read.now(socket, :source, id, fn ->
        Research.get_source(id, load: [:stream, :market], actor: socket.assigns.actor)
      end)

  defp load_polymarket_state(%{assigns: %{source: %Read{value: %Source{} = source}}} = socket) do
    case Polymarket.slug(source.url) do
      {:ok, slug} ->
        pm_market = source.market || find_listed_market(slug)
        related = find_related_chains(slug)

        socket
        |> assign(pm_slug: slug, pm_market: pm_market, related_chains: related)
        |> refresh_polymarket_quote(slug)

      :error ->
        assign(socket,
          pm_slug: nil,
          pm_quote: nil,
          pm_at: nil,
          pm_market: nil,
          related_chains: []
        )
    end
  end

  defp load_polymarket_state(socket) do
    assign(socket, pm_slug: nil, pm_quote: nil, pm_at: nil, pm_market: nil, related_chains: [])
  end

  defp refresh_polymarket_quote(socket, slug) do
    quote = LiveQuotes.polymarket_quote(slug)
    at = if quote, do: Calendar.strftime(DateTime.utc_now(), "%H:%M UTC")

    if connected?(socket) and is_map(quote) and not Polymarket.ended?(quote) do
      send_update_after(socket.assigns.myself, [live_market_for: slug], @pm_poll_ms)
    end

    assign(socket, pm_quote: quote, pm_at: at)
  end

  defp find_listed_market(slug) do
    case Research.list_markets() do
      {:ok, markets} -> Enum.find(markets, &(&1.venue == :polymarket and &1.slug == slug))
      _ -> nil
    end
  end

  defp find_related_chains(slug) do
    prefix = Polymarket.url(slug)

    case Research.list_public_chains_citing_prefix(prefix, load: @tile, page: [limit: 6]) do
      {:ok, %{results: results}} -> results
      {:ok, results} when is_list(results) -> results
      _ -> []
    end
  end

  defp format_pm_delta(delta) when is_number(delta) do
    sign = if delta > 0, do: "+", else: ""
    "#{sign}#{:erlang.float_to_binary(delta * 1.0, decimals: 1)}pt"
  end

  # The public chains citing the source (`:public`), read as nobody in particular,
  # or the reader's own private ones (`:own`), none for a visitor, on screen and
  # where the next page starts, nil after the last.
  defp read_page(%{assigns: %{actor: nil}} = socket, :own, _after_keyset),
    do: Read.clear(socket, :own)

  defp read_page(%{assigns: %{source_id: id}} = socket, name, after_keyset) do
    {shown, _more} = Map.fetch!(socket.assigns, name).value || {[], nil}
    page = if after_keyset, do: [limit: @page, after: after_keyset], else: [limit: @page]
    load = @tile ++ [nodes: Node.citing(id)]

    Read.now(socket, name, owner(name, socket), fn ->
      with {:ok, page} <- list_page(name, id, socket.assigns.actor, page: page, load: load) do
        more = if page.more?, do: List.last(page.results).__metadata__.keyset
        {:ok, {shown ++ page.results, more}}
      end
    end)
  end

  defp list_page(:public, id, _actor, opts), do: Research.list_public_chains_citing(id, opts)

  defp list_page(:own, id, actor, opts),
    do: Research.list_private_chains_citing(id, [actor: actor] ++ opts)

  defp owner(:public, %{assigns: %{source_id: id}}), do: {id, :everyone}

  defp owner(:own, %{assigns: %{source_id: id, actor: actor}}), do: {id, actor.human_account_id}

  # The allowance's own words once the reader has asked as often as a day allows;
  # anything else, such as a source read since the page showed it, asks again.
  defp refusal(error) do
    error
    |> Ash.Error.to_error_class()
    |> Map.get(:errors, [])
    |> Enum.find_value(@not_again, fn
      %InvalidAttribute{vars: vars, message: message} -> vars[:retry_after] && message
      _other -> nil
    end)
  end
end
