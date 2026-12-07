defmodule ChainagentWeb.ExploreLive do
  @moduledoc """
  Explore: every public chain (`Chainagent.Research`), newest first by default, each as one
  tile with its claim, title, the days its nodes span, its sources, its owner and
  how many attached chains support and dispute its claim. Anyone reads it, as
  nobody in particular. It is read once for the page, and "More" adds the next
  page under the ones on screen.

  Its search takes a link: pasted or sent, the link is put in the one spelling
  saving a source puts it in (`Chainagent.Research.SourceUrl`), and the public
  chains citing the source kept under it take the list's place, each with the
  nodes that cite it. The source is found only while it is in the Lake, or is
  the reader's own (`Chainagent.Research.Source` `in_lake`); any other link, and
  a link nobody has cited yet, offers to start a chain.
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.{Node, Source, SourceUrl}
  alias ChainagentWeb.Components.{ChainParts, TelemetryStage, Tour}
  alias ChainagentWeb.{Read, ShowcaseParts, TelemetryViews}
  alias Regent.Primitives

  @tour [
    %{
      target: "#explore-new",
      title: "New chain",
      text: "Start a fresh Cause & Effect Chain from a starter template or blank claim."
    },
    %{
      target: "#explore-search",
      title: "Source lookup",
      text: "Paste any URL to find every public C&E Chain already citing that source."
    },
    %{
      target: "#explore-order",
      title: "Sort",
      text: "Sort public chains by newest activity or most cited sources."
    },
    %{
      target: "#explore-chains",
      title: "Chains",
      text: "Open any chain to inspect its dated nodes, conviction score, and attached disputes."
    },
    %{
      target: "#explore-telemetry",
      title: "Preview",
      text: "Inspect the live causal telemetry preview when browsing the sample C&E Chain."
    }
  ]

  @page 24
  @tile [:first_on, :last_on, :source_count, :owner_person, :supporting_count, :disputing_count]
  @not_a_link "Paste a full link, such as https://example.com/story."

  @impl true
  def mount(socket),
    do:
      {:ok,
       assign(socket,
         actor: nil,
         chains: %Read{},
         found: %Read{},
         link: nil,
         typed: "",
         sort: "newest",
         link_error: nil
       )}

  # The shell renders this with every update of its own; the list is read once.
  @impl true
  def update(%{public_activity: true}, socket) do
    {:ok, if(socket.assigns.chains.value == {[], nil}, do: read(socket, nil), else: socket)}
  end

  def update(%{id: id, account: account}, socket) do
    socket =
      assign(socket,
        id: id,
        actor: account && Human.for_account(account)
      )

    if socket.assigns.chains.generation == 0,
      do: {:ok, read(socket, nil)},
      else: {:ok, socket}
  end

  # A link pasted or typed is looked up as soon as it is one; anything else waits
  # to be sent, and an empty box brings the newest chains back.
  @impl true
  def handle_event("typed", %{"link" => typed}, socket) do
    case SourceUrl.normalize(String.trim(typed)) do
      {:ok, url} -> {:noreply, look_up(socket, typed, url)}
      :error -> {:noreply, typed(socket, typed)}
    end
  end

  def handle_event("look_up", %{"link" => typed}, socket) do
    case SourceUrl.normalize(String.trim(typed)) do
      {:ok, url} -> {:noreply, look_up(socket, typed, url)}
      :error -> {:noreply, socket |> typed(typed) |> assign(:link_error, @not_a_link)}
    end
  end

  def handle_event("sort", %{"sort" => sort}, socket) when sort in ["newest", "sources"] do
    socket = socket |> assign(:sort, sort) |> Read.clear(:chains) |> read(nil)

    if socket.assigns.link,
      do: {:noreply, socket |> Read.clear(:found) |> find(nil)},
      else: {:noreply, socket}
  end

  def handle_event("sort", _params, socket), do: {:noreply, socket}

  def handle_event("more", _params, %{assigns: %{link: nil}} = socket) do
    {_shown, more} = socket.assigns.chains.value
    {:noreply, read(socket, more)}
  end

  def handle_event("more", _params, socket) do
    {_source, _shown, more} = socket.assigns.found.value
    {:noreply, find(socket, more)}
  end

  @impl true
  def render(assigns) do
    {shown, more} = assigns.chains.value || {[], nil}
    {source, found, more_found} = assigns.found.value || {nil, [], nil}

    visible = if assigns.link, do: found, else: shown

    showcase? = !assigns.link and assigns.chains.state == :ready and shown == []

    assigns =
      assign(assigns,
        stats: [
          {"C&E Chains shown", length(visible)},
          {"Sources cited", Enum.sum_by(visible, & &1.source_count)},
          {"Disputes", Enum.sum_by(visible, & &1.disputing_count)}
        ],
        shown: shown,
        more: more,
        source: source,
        found_shown: found,
        more_found: more_found,
        showcase?: showcase?,
        telemetry_sample_chain:
          if(showcase?, do: TelemetryViews.sample_chain_payload(assigns.sort), else: nil),
        tour: @tour
      )

    ~H"""
    <article id="explore-page" class="account-page board-page explore-page">
      <.page_head title="Explore">
        <:subtitle>
          Cause &amp; Effect Chains built from dated sources. Start a new C&amp;E Chain, edit an existing one, or search by source URL.
        </:subtitle>
        <:actions>
          <Tour.start_button for="explore-tour" />
          <.link id="explore-new" navigate={~p"/app/chains"} class="explore-cta explore-cta--primary">
            <Regent.Icons.icon name="plus" />New C&amp;E Chain
          </.link>
          <.link
            id="explore-edit-existing"
            navigate={~p"/app/chains#my-chains"}
            class="explore-cta explore-cta--secondary"
          >
            <Regent.Icons.icon name="pencil" />Edit Existing
          </.link>
        </:actions>
      </.page_head>

      <dl
        :if={if @link, do: @found.value, else: @shown != []}
        id="explore-stats"
        class="board-stats"
        aria-label="Totals for the C&E Chains shown"
      >
        <div :for={{label, value} <- @stats}>
          <dt>{label}</dt><dd><Primitives.figure value={to_string(value)} /></dd>
        </div>
      </dl>

      <div class="explore-controls">
        <form
          id="explore-search"
          class="explore-search"
          role="search"
          phx-change="typed"
          phx-submit="look_up"
          phx-target={@myself}
        >
          <Primitives.field
            :let={field}
            id="explore-link"
            label="Find by source"
            errors={List.wrap(@link_error)}
          >
            <input
              id={field.id}
              type="search"
              name="link"
              value={@typed}
              placeholder="Paste a source URL"
              inputmode="url"
              autocomplete="off"
              spellcheck="false"
              phx-debounce="300"
              aria-invalid={field.aria_invalid}
              aria-describedby={field.described_by}
            />
          </Primitives.field>
        </form>
        <form id="explore-order" phx-change="sort" phx-target={@myself}>
          <Primitives.field :let={field} id="explore-sort" label="Sort">
            <select id={field.id} name="sort">
              <option value="newest" selected={@sort == "newest"}>Newest</option>
              <option value="sources" selected={@sort == "sources"}>Most sources</option>
            </select>
          </Primitives.field>
        </form>
      </div>

      <TelemetryStage.chain_stage
        :if={@showcase? and @telemetry_sample_chain}
        id="explore-telemetry"
        payload={@telemetry_sample_chain}
      />

      <ShowcaseParts.explore :if={@showcase?} sort={@sort} />

      <.live_component module={ChainagentWeb.WatchReactLive} id="explore-watch" />

      <section
        :if={@link}
        id="explore-found"
        class="chain-section"
        aria-labelledby="explore-found-title"
      >
        <h2 id="explore-found-title">Results</h2>
        <Primitives.notice :if={@found.state in [:error, :stale]} tone="error">
          That link couldn’t be looked up. Try again.
        </Primitives.notice>
        <p :if={@source} id="explore-found-source" class="chain-meta">
          <.link navigate={~p"/sources/#{@source.id}"} class="chain-meta__title">{@source.title}</.link>
          <span>{ChainParts.publisher(@source)}</span>
          <ChainParts.source_state source={@source} />
          <ChainParts.lake_label id="explore-found-label" source={@source} />
        </p>
        <Primitives.empty_state
          :if={@found.state == :ready and @found_shown == []}
          id="explore-found-empty"
          title="No C&E Chains"
        >
          {if @source,
            do: "No public C&E Chain cites this link yet.",
            else: "Nobody has cited this link yet."}
          <:action>
            <ChainParts.link_button id="explore-found-start" navigate={~p"/app/chains"}>
              New C&amp;E Chain
            </ChainParts.link_button>
          </:action>
        </Primitives.empty_state>
        <ChainParts.citing_tiles
          :if={@found_shown != []}
          id="explore-found-chains"
          chains={@found_shown}
        />
        <.more :if={@more_found} myself={@myself} />
      </section>

      <Primitives.notice :if={!@link and @chains.state in [:error, :stale]} tone="error">
        The C&amp;E Chains couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>

      <ul :if={!@link and @shown != []} id="explore-chains" class="chain-tiles">
        <li :for={chain <- @shown}>
          <ChainParts.tile id={"explore-#{chain.id}"} chain={chain} href={~p"/chains/#{chain.id}"}>
            <:meta>
              <ChainParts.owner id={"explore-#{chain.id}-owner"} person={chain.owner_person} />
              <ChainParts.standing id={"explore-#{chain.id}"} chain={chain} />
            </:meta>
          </ChainParts.tile>
          <ChainagentWeb.Components.AgentCopy.controls
            id={"explore-copy-#{chain.id}"}
            kind={:chain}
            record={chain}
          />
        </li>
      </ul>

      <.more :if={!@link and @more} myself={@myself} />
      <Tour.tour id="explore-tour" name="explore" steps={@tour} />
    </article>
    """
  end

  attr :myself, :any, required: true

  defp more(assigns) do
    ~H"""
    <div class="chain-more">
      <Primitives.button
        id="explore-more"
        type="button"
        variant="secondary"
        phx-click="more"
        phx-target={@myself}
        phx-disable-with="Loading…"
      >
        More
      </Primitives.button>
    </div>
    """
  end

  # What is in the box, not a link (yet): the newest chains come back once it is empty.
  defp typed(socket, typed) do
    socket = assign(socket, typed: typed, link_error: nil)

    if String.trim(typed) == "",
      do: socket |> assign(:link, nil) |> Read.clear(:found),
      else: socket
  end

  defp look_up(%{assigns: %{link: url}} = socket, typed, url),
    do: assign(socket, typed: typed, link_error: nil)

  defp look_up(socket, typed, url) do
    socket
    |> assign(typed: typed, link: url, link_error: nil)
    |> Read.clear(:found)
    |> find(nil)
  end

  # The chains on screen and where the next page starts, nil after the last.
  defp read(socket, after_keyset) do
    {shown, _more} = socket.assigns.chains.value || {[], nil}

    options = page_options(socket.assigns.sort, after_keyset)

    Read.now(socket, :chains, :everyone, fn ->
      with {:ok, page} <- Research.list_public_chains(Keyword.put(options, :load, @tile)) do
        {:ok, {shown ++ page.results, next(page)}}
      end
    end)
  end

  # The source kept under the link, if the reader may read it, and the public
  # chains citing it, read as nobody in particular: on screen, and where the next
  # page starts.
  defp find(%{assigns: %{link: url, actor: actor}} = socket, after_keyset) do
    {_source, shown, _more} = socket.assigns.found.value || {nil, [], nil}

    options = page_options(socket.assigns.sort, after_keyset)

    Read.now(socket, :found, url, fn ->
      with {:ok, source} <- Research.get_source_by_url(url, actor: actor),
           {:ok, chains, more} <- citing(source, options),
           do: {:ok, {source, shown ++ chains, more}}
    end)
  end

  # A link nobody has cited has no source, and no chain cites it.
  defp citing(nil, _options), do: {:ok, [], nil}

  defp citing(%Source{id: id}, options) do
    with {:ok, page} <-
           Research.list_public_chains_citing(
             id,
             Keyword.put(options, :load, @tile ++ [nodes: Node.citing(id)])
           ),
         do: {:ok, page.results, next(page)}
  end

  # The read actions append publication date and id, making ties stable across pages.
  defp page_options("sources", keyset),
    do: [query: [sort: [source_count: :desc]], page: page(keyset)]

  defp page_options("newest", keyset), do: [page: page(keyset)]

  defp page(nil), do: [limit: @page]
  defp page(after_keyset), do: [limit: @page, after: after_keyset]

  defp next(%{more?: true, results: results}), do: List.last(results).__metadata__.keyset
  defp next(_page), do: nil
end
