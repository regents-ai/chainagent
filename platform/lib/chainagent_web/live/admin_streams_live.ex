defmodule ChainagentWeb.AdminStreamsLive do
  @moduledoc """
  The Streams (`Chainagent.Research.Stream`): the RSS, Atom and JSON feeds the
  site collects into the Lake, for the site's admins only. The route sits behind
  the same check as the saved errors and the team's messages (`RegentPrivy.Owners`
  reading `ChainagentWeb.ErrorsAdmin`), `ErrorsAdmin` hands the page its admin
  actor, and every action's own policy asks again (`RegentAgents.Checks.Admin`).

  An admin adds a Stream by its name and feed address, pauses, resumes or removes
  one. Each shows, in plain words, when it last collected, how many items it
  brought and why its last read failed, if it did. Removing a Stream keeps its
  items in the Lake. Above them, what Jev's answers cost today, in UTC
  (`Chainagent.Research.Lake.jev_cost/2`).

  Under Markets (`Chainagent.Research.Market`) an admin adds a prediction
  market by its Polymarket link or slug and the outcome whose price it follows,
  which is checked at Polymarket before it is kept, and pauses, resumes or
  removes one. Each shows when it was last read, its latest price and hour, and
  why its last read failed, in plain words; the large move that makes a Lake
  item shows above them. Removing a market stops its reads and keeps its
  prices, its Lake items and the chains tied to it.
  """

  use ChainagentWeb, :live_view

  alias Chainagent.Research
  alias Chainagent.Research.{Lake, Market, MarketPrice, Slice, StreamLead}
  alias Chainagent.Research.Stream.Discover
  alias ChainagentWeb.{FormErrors, Read}
  alias Regent.Primitives

  @failures %{
    not_secure: "Only secure addresses are read.",
    private_address: "The address leads to a private network.",
    not_found: "The site has no feed at this address.",
    refused: "The site turned the visit away.",
    site_error: "The site had a problem answering.",
    timed_out: "The site took too long to answer.",
    unreachable: "The site couldn’t be reached.",
    too_large: "The feed is too large to read.",
    too_many_redirects: "The address sends visitors on too many times.",
    unreadable: "The feed is broken and couldn’t be read.",
    not_a_feed: "The address isn’t a feed.",
    no_feed_found: "No RSS, Atom, JSON feed, or article listing was found at that link."
  }
  @kinds %{
    feed: "Feed",
    github_releases: "GitHub releases",
    web_page: "Listing page"
  }
  @statuses %{
    ok: "Updated",
    not_modified: "Not modified (304)",
    unchanged: "Unchanged",
    skipped_rate_limit: "Rate-limited skip",
    error: "Error"
  }
  @not_changed "That Stream couldn’t be changed. Refresh the page and try again."
  @lead_not_changed "That Stream lead couldn’t be updated. Refresh the page and try again."
  @market_not_changed "That market couldn’t be changed. Refresh the page and try again."

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: "Streams",
       page_description: "The feeds the site collects into the Input Lake.",
       stream_list: %Read{},
       lead_list: %Read{},
       market_list: %Read{},
       jev_cost: %Read{},
       said: nil,
       discover_said: nil,
       lead_said: nil,
       market_said: nil
     )
     |> fresh_form()
     |> fresh_market_form()
     |> read_streams()
     |> read_leads()
     |> read_markets()
     |> read_jev_cost()}
  end

  @impl true
  def handle_event("validate", %{"market" => typed}, socket),
    do: {:noreply, update(socket, :market_form, &AshPhoenix.Form.validate(&1, typed))}

  def handle_event("validate", %{"form" => typed}, socket),
    do:
      {:noreply,
       socket
       |> assign(:discover_said, nil)
       |> update(:form, &AshPhoenix.Form.validate(&1, typed))}

  def handle_event("discover", _params, socket) do
    url = to_string(socket.assigns.form[:url].value || "") |> String.trim()

    case Discover.discover(url) do
      {:ok, found} ->
        typed = %{
          "name" => found.name,
          "url" => found.url,
          "kind" => Atom.to_string(found.kind)
        }

        form = AshPhoenix.Form.validate(socket.assigns.form, typed)

        {:noreply,
         assign(socket,
           form: form,
           discover_said:
             "Found #{kind_label(found.kind)} (#{found.entries} items). Press Add to watch it."
         )}

      {:error, reason} ->
        {:noreply, assign(socket, :discover_said, failure(reason))}
    end
  end

  def handle_event("add", %{"market" => typed}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.market_form, params: typed) do
      {:ok, _market} ->
        {:noreply, socket |> assign(:market_said, nil) |> fresh_market_form() |> read_markets()}

      {:error, form} ->
        {:noreply, assign(socket, :market_form, form)}
    end
  end

  def handle_event("add", %{"form" => typed}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.form, params: typed) do
      {:ok, stream} ->
        resolve_matching_lead(stream, socket.assigns.admin)

        {:noreply,
         socket
         |> assign(said: nil, discover_said: nil)
         |> fresh_form()
         |> read_streams()
         |> read_leads()}

      {:error, form} ->
        {:noreply, assign(socket, :form, form)}
    end
  end

  def handle_event("promote_lead", %{"id" => id}, socket) do
    admin = socket.assigns.admin

    case Research.get_stream_lead(id, actor: admin) do
      {:ok, %StreamLead{} = lead} ->
        {:noreply, promote_lead(socket, lead, admin)}

      _ ->
        {:noreply, socket |> assign(:lead_said, @lead_not_changed) |> read_leads()}
    end
  end

  def handle_event("skip_lead", %{"id" => id}, socket) do
    admin = socket.assigns.admin

    with {:ok, %StreamLead{} = lead} <- Research.get_stream_lead(id, actor: admin),
         {:ok, _skipped} <- Research.skip_stream_lead(lead, %{}, actor: admin) do
      {:noreply, socket |> assign(:lead_said, nil) |> read_leads()}
    else
      _ -> {:noreply, socket |> assign(:lead_said, @lead_not_changed) |> read_leads()}
    end
  end

  def handle_event(change, %{"id" => id}, socket) when change in ["pause", "resume", "remove"] do
    admin = socket.assigns.admin

    result =
      with {:ok, stream} <- Research.get_stream(id, actor: admin) do
        case change do
          "pause" -> Research.pause_stream(stream, actor: admin)
          "resume" -> Research.resume_stream(stream, actor: admin)
          "remove" -> Research.remove_stream(stream, actor: admin)
        end
      end

    case result do
      {:error, _error} -> {:noreply, socket |> assign(:said, @not_changed) |> read_streams()}
      _changed -> {:noreply, socket |> assign(:said, nil) |> read_streams()}
    end
  end

  def handle_event(change, %{"market" => id}, socket)
      when change in ["pause", "resume", "remove"] do
    admin = socket.assigns.admin

    result =
      with {:ok, %Market{} = market} <- Research.get_market(id, actor: admin) do
        case change do
          "pause" -> Research.pause_market(market, actor: admin)
          "resume" -> Research.resume_market(market, actor: admin)
          "remove" -> Research.remove_market(market, actor: admin)
        end
      end

    case result do
      {:ok, %Market{}} ->
        {:noreply, socket |> assign(:market_said, nil) |> read_markets()}

      _refused ->
        {:noreply, socket |> assign(:market_said, @market_not_changed) |> read_markets()}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="rl-root legal-root rg-sheet rg-frame admin-streams">
      <main class="legal-page">
        <h1>Streams</h1>

        <section id="streams-jev" aria-labelledby="streams-jev-title">
          <h2 id="streams-jev-title">Jev</h2>
          <Primitives.notice :if={@jev_cost.state in [:error, :stale]} tone="error">
            Jev’s cost couldn’t be read. Refresh the page to try again.
          </Primitives.notice>
          <dl :if={@jev_cost.value} class="admin-messages__meta">
            <div>
              <dt>Today, UTC</dt>
              <dd id="streams-jev-today">
                <Primitives.figure value={dollars(@jev_cost.value)} />
              </dd>
            </div>
          </dl>
        </section>

        <section id="streams-add" class="admin-streams__add" aria-labelledby="streams-add-title">
          <h2 id="streams-add-title">Add</h2>
          <.form
            for={@form}
            id="streams-form"
            class="admin-streams__form"
            phx-change="validate"
            phx-submit="add"
          >
            <Primitives.field
              :let={field}
              id="streams-name"
              label="Name"
              errors={FormErrors.messages(@form[:name])}
            >
              <input
                id={field.id}
                type="text"
                name={@form[:name].name}
                value={@form[:name].value}
                maxlength="80"
                autocomplete="off"
                aria-invalid={field.aria_invalid}
                aria-describedby={field.described_by}
              />
            </Primitives.field>
            <Primitives.field
              :let={field}
              id="streams-url"
              label="Feed"
              errors={FormErrors.messages(@form[:url])}
            >
              <input
                id={field.id}
                type="url"
                name={@form[:url].name}
                value={@form[:url].value}
                placeholder="https://example.com/feed.xml"
                inputmode="url"
                autocomplete="off"
                spellcheck="false"
                aria-invalid={field.aria_invalid}
                aria-describedby={field.described_by}
              />
            </Primitives.field>
            <input
              type="hidden"
              name={@form[:kind].name}
              value={@form[:kind].value || "feed"}
            />
            <div class="admin-streams__submit">
              <Primitives.button
                id="streams-discover"
                type="button"
                variant="secondary"
                phx-click="discover"
                phx-disable-with="Checking…"
              >
                Discover
              </Primitives.button>
              <Primitives.button type="submit" phx-disable-with="Adding…">Add</Primitives.button>
            </div>
          </.form>
          <div id="streams-discover-said" class="rg-field-errors" aria-live="polite">
            <p :if={@discover_said}>{@discover_said}</p>
          </div>
        </section>

        <section id="streams-list" aria-labelledby="streams-list-title">
          <h2 id="streams-list-title">Streams</h2>
          <div id="streams-said" class="rg-field-errors" aria-live="polite">
            <p :if={@said}>{@said}</p>
          </div>
          <Primitives.notice :if={@stream_list.state in [:error, :stale]} tone="error">
            The Streams couldn’t be read. Refresh the page to try again.
          </Primitives.notice>
          <Primitives.empty_state
            :if={@stream_list.state in [:ready, :empty] and @stream_list.value in [nil, []]}
            id="streams-empty"
            title="No Streams"
          >
            Add a feed above to start collecting.
          </Primitives.empty_state>
          <ol :if={@stream_list.value not in [nil, []]} id="streams" class="admin-messages__list">
            <li :for={stream <- @stream_list.value} id={"stream-#{stream.id}"} class="admin-stream">
              <div class="admin-stream__head">
                <h3>{stream.name}</h3>
                <Primitives.status
                  id={"stream-#{stream.id}-state"}
                  tone={if stream.state == :active, do: "success", else: "neutral"}
                >
                  {if stream.state == :active, do: "Active", else: "Paused"}
                </Primitives.status>
              </div>
              <p class="admin-stream__url"><bdi>{stream.url}</bdi></p>
              <dl class="admin-messages__meta">
                <div>
                  <dt>Kind</dt>
                  <dd id={"stream-#{stream.id}-kind"}>{kind_label(stream.kind)}</dd>
                </div>
                <div>
                  <dt>Collected</dt>
                  <dd id={"stream-#{stream.id}-collected"}>{collected(stream.collected_at)}</dd>
                </div>
                <div :if={stream.last_status}>
                  <dt>Last check</dt>
                  <dd id={"stream-#{stream.id}-status"}>{status_label(stream.last_status)}</dd>
                </div>
                <div>
                  <dt>Items</dt>
                  <dd id={"stream-#{stream.id}-items"}>
                    <Primitives.figure value={Integer.to_string(stream.item_count)} />
                  </dd>
                </div>
                <div>
                  <dt>Problem</dt>
                  <dd id={"stream-#{stream.id}-failure"}>{failure(stream.failure)}</dd>
                </div>
              </dl>
              <div class="admin-stream__actions">
                <Primitives.button
                  :if={stream.state == :active}
                  id={"stream-#{stream.id}-pause"}
                  type="button"
                  variant="secondary"
                  phx-click="pause"
                  phx-value-id={stream.id}
                >
                  Pause
                </Primitives.button>
                <Primitives.button
                  :if={stream.state == :paused}
                  id={"stream-#{stream.id}-resume"}
                  type="button"
                  variant="secondary"
                  phx-click="resume"
                  phx-value-id={stream.id}
                >
                  Resume
                </Primitives.button>
                <Primitives.button
                  id={"stream-#{stream.id}-remove"}
                  type="button"
                  variant="quiet"
                  phx-click="remove"
                  phx-value-id={stream.id}
                >
                  Remove
                </Primitives.button>
              </div>
            </li>
          </ol>
        </section>

        <section
          :if={@lead_list.value not in [nil, []]}
          id="stream-leads"
          aria-labelledby="stream-leads-title"
        >
          <h2 id="stream-leads-title">Stream leads</h2>
          <div id="stream-leads-said" class="rg-field-errors" aria-live="polite">
            <p :if={@lead_said}>{@lead_said}</p>
          </div>
          <ol id="leads" class="admin-messages__list">
            <li :for={lead <- @lead_list.value} id={"lead-#{lead.id}"} class="admin-stream">
              <div class="admin-stream__head">
                <h3>{lead.site}</h3>
                <Primitives.status id={"lead-#{lead.id}-sightings"} tone="info">
                  {lead.sightings} {if lead.sightings == 1, do: "sighting", else: "sightings"}
                </Primitives.status>
              </div>
              <p class="admin-stream__url"><bdi>{lead.sample_url}</bdi></p>
              <div class="admin-stream__actions">
                <Primitives.button
                  id={"lead-#{lead.id}-promote"}
                  type="button"
                  variant="secondary"
                  phx-click="promote_lead"
                  phx-value-id={lead.id}
                  phx-disable-with="Discovering…"
                >
                  Discover &amp; add
                </Primitives.button>
                <Primitives.button
                  id={"lead-#{lead.id}-skip"}
                  type="button"
                  variant="quiet"
                  phx-click="skip_lead"
                  phx-value-id={lead.id}
                >
                  Skip
                </Primitives.button>
              </div>
            </li>
          </ol>
        </section>

        <section id="markets" class="admin-markets" aria-labelledby="markets-title">
          <h2 id="markets-title">Markets</h2>
          <dl class="admin-messages__meta">
            <div>
              <dt>Large move</dt>
              <dd id="markets-large-move">
                <Primitives.figure value={points(:polymarket)} /> percentage points within 24 hours
              </dd>
            </div>
            <div>
              <dt>Read</dt>
              <dd>Hourly, the first time 90 days back</dd>
            </div>
          </dl>
          <.form
            for={@market_form}
            id="markets-form"
            class="admin-streams__form admin-markets__form"
            phx-change="validate"
            phx-submit="add"
          >
            <Primitives.field
              :let={field}
              id="markets-link"
              label="Market"
              errors={FormErrors.messages(@market_form[:link])}
            >
              <input
                id={field.id}
                type="text"
                name={@market_form[:link].name}
                value={@market_form[:link].value}
                placeholder="https://polymarket.com/event/…"
                inputmode="url"
                autocomplete="off"
                spellcheck="false"
                aria-invalid={field.aria_invalid}
                aria-describedby={field.described_by}
              />
            </Primitives.field>
            <Primitives.field
              :let={field}
              id="markets-outcome"
              label="Outcome"
              errors={FormErrors.messages(@market_form[:outcome])}
            >
              <input
                id={field.id}
                type="text"
                name={@market_form[:outcome].name}
                value={@market_form[:outcome].value}
                placeholder="Yes"
                maxlength="100"
                autocomplete="off"
                aria-invalid={field.aria_invalid}
                aria-describedby={field.described_by}
              />
            </Primitives.field>
            <div class="admin-streams__submit">
              <Primitives.button type="submit" phx-disable-with="Checking…">Add</Primitives.button>
            </div>
          </.form>

          <div id="markets-said" class="rg-field-errors" aria-live="polite">
            <p :if={@market_said}>{@market_said}</p>
          </div>
          <Primitives.notice :if={@market_list.state in [:error, :stale]} tone="error">
            The markets couldn’t be read. Refresh the page to try again.
          </Primitives.notice>
          <Primitives.empty_state
            :if={@market_list.state in [:ready, :empty] and @market_list.value in [nil, []]}
            id="markets-empty"
            title="No markets"
          >
            Add a Polymarket link above to start reading its price.
          </Primitives.empty_state>
          <ol :if={@market_list.value not in [nil, []]} id="markets-list" class="admin-messages__list">
            <li :for={market <- @market_list.value} id={"market-#{market.id}"} class="admin-stream">
              <div class="admin-stream__head">
                <h3><.link navigate={~p"/markets/#{market.id}"}>{market.name}</.link></h3>
                <Primitives.status
                  id={"market-#{market.id}-state"}
                  tone={if market.state == :active, do: "success", else: "neutral"}
                >
                  {Market.state_name(market.state)}
                </Primitives.status>
              </div>
              <p class="admin-stream__url"><bdi>{market.url}</bdi></p>
              <dl class="admin-messages__meta">
                <div>
                  <dt>Outcome</dt>
                  <dd>{market.outcome}</dd>
                </div>
                <div>
                  <dt>Read</dt>
                  <dd id={"market-#{market.id}-read"}>{collected(market.checked_at)}</dd>
                </div>
                <div>
                  <dt>Price</dt>
                  <dd id={"market-#{market.id}-price"}>
                    <span :if={!market.latest_price}>None yet</span>
                    <span :if={market.latest_price}>
                      <Primitives.figure value={
                        MarketPrice.figure(market.latest_price, market.unit || :percent)
                      } /> at {MarketPrice.hour(market.latest_hour)}
                    </span>
                  </dd>
                </div>
                <div>
                  <dt>Problem</dt>
                  <dd id={"market-#{market.id}-failure"}>
                    {market_failure(market.failure, Market.venue_name(market.venue))}
                  </dd>
                </div>
              </dl>
              <div class="admin-stream__actions">
                <Primitives.button
                  :if={market.state == :active}
                  id={"market-#{market.id}-pause"}
                  type="button"
                  variant="secondary"
                  phx-click="pause"
                  phx-value-market={market.id}
                >
                  Pause
                </Primitives.button>
                <Primitives.button
                  :if={market.state == :paused}
                  id={"market-#{market.id}-resume"}
                  type="button"
                  variant="secondary"
                  phx-click="resume"
                  phx-value-market={market.id}
                >
                  Resume
                </Primitives.button>
                <Primitives.button
                  id={"market-#{market.id}-remove"}
                  type="button"
                  variant="quiet"
                  phx-click="remove"
                  phx-value-market={market.id}
                >
                  Remove
                </Primitives.button>
              </div>
            </li>
          </ol>
        </section>
      </main>
    </div>
    """
  end

  defp collected(nil), do: "Not yet"
  defp collected(at), do: Calendar.strftime(at, "%-d %b %Y, %H:%M UTC")

  defp failure(nil), do: "None"
  defp failure(reason), do: Map.get(@failures, reason, "The feed couldn’t be checked.")

  defp kind_label(kind), do: Map.get(@kinds, kind, "Feed")
  defp status_label(status), do: Map.get(@statuses, status, "Checked")

  defp promote_lead(socket, lead, admin) do
    streams = socket.assigns.stream_list.value || []

    case Discover.watching(streams, lead.sample_url) do
      %{id: stream_id} ->
        _ = Research.mark_stream_lead_saved(lead, %{stream_id: stream_id}, actor: admin)
        socket |> assign(:lead_said, nil) |> read_leads()

      nil ->
        discover_and_save_lead(socket, lead, admin)
    end
  end

  defp discover_and_save_lead(socket, lead, admin) do
    with {:ok, found} <- Discover.discover(lead.sample_url),
         {:ok, stream} <-
           Research.add_stream(
             %{name: found.name, url: found.url, kind: found.kind},
             actor: admin
           ),
         {:ok, _saved} <-
           Research.mark_stream_lead_saved(lead, %{stream_id: stream.id}, actor: admin) do
      socket |> assign(:lead_said, nil) |> read_streams() |> read_leads()
    else
      {:error, reason} when is_atom(reason) ->
        assign(socket, :lead_said, "#{lead.site}: #{failure(reason)}")

      {:error, _other} ->
        assign(socket, :lead_said, @lead_not_changed)
    end
  end

  defp resolve_matching_lead(stream, admin) do
    with {:ok, site} <- Discover.site_key(stream.url),
         {:ok, leads} <- Research.list_open_stream_leads(actor: admin),
         %StreamLead{} = lead <- Enum.find(leads, &(&1.site == site)) do
      _ = Research.mark_stream_lead_saved(lead, %{stream_id: stream.id}, actor: admin)
      :ok
    else
      _ -> :ok
    end
  end

  defp read_leads(socket) do
    Read.now(socket, :lead_list, :admin, fn ->
      Research.list_open_stream_leads(actor: socket.assigns.admin)
    end)
  end

  defp market_failure(nil, _venue), do: "None"
  defp market_failure(:not_secure, _venue), do: "Only secure addresses are read."
  defp market_failure(:private_address, _venue), do: "The address leads to a private network."
  defp market_failure(:not_found, venue), do: "#{venue} has no prices for this market."
  defp market_failure(:refused, venue), do: "#{venue} turned the read away."
  defp market_failure(:site_error, venue), do: "#{venue} had a problem answering."
  defp market_failure(:timed_out, venue), do: "#{venue} took too long to answer."
  defp market_failure(:unreachable, venue), do: "#{venue} couldn’t be reached."
  defp market_failure(:too_large, venue), do: "#{venue}’s answer was too large to read."
  defp market_failure(:too_many_redirects, venue), do: "#{venue} sent the read on too many times."
  defp market_failure(:unreadable, venue), do: "#{venue}’s answer couldn’t be read."

  defp points(venue),
    do: venue |> Market.large_move_points() |> Decimal.normalize() |> Decimal.to_string(:normal)

  defp fresh_form(socket),
    do:
      assign(socket, :form, Research.form_to_add_stream(actor: socket.assigns.admin) |> to_form())

  defp fresh_market_form(socket),
    do:
      assign(
        socket,
        :market_form,
        Research.form_to_add_market(actor: socket.assigns.admin, as: "market") |> to_form()
      )

  defp dollars(cost), do: "$" <> (cost |> Decimal.round(4) |> Decimal.to_string(:normal))

  defp read_jev_cost(socket) do
    Read.now(socket, :jev_cost, :admin, fn ->
      Lake.jev_cost(Slice.at(:day, DateTime.utc_now()), socket.assigns.admin)
    end)
  end

  defp read_markets(socket) do
    Read.now(socket, :market_list, :admin, fn ->
      Research.list_markets(actor: socket.assigns.admin)
    end)
  end

  defp read_streams(socket) do
    Read.now(socket, :stream_list, :admin, fn ->
      Research.list_streams(load: [:item_count], actor: socket.assigns.admin)
    end)
  end
end
