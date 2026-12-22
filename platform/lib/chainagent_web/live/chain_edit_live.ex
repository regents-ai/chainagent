defmodule ChainagentWeb.ChainEditLive do
  @moduledoc """
  A chain's editor, for its owner alone (`Chainagent.Research`), in three views
  that each fill the window, moved between by one control at the top: Add, Edit
  and Timeline. The view is in the page's address (`?show=edit`,
  `?show=timeline`, with `&node=` for the node open there; Add has none), so
  Back, Forward and a reload keep it.

  - **Add** looks up words, spoken or typed, and deals what they find as one
    deck of cards (`ChainagentWeb.Components.Lookup`): a dated event is kept as
    evidence For, Against or Neither the claim (`Chainagent.Research.Keep`
    `:keep_found`), and a market is added as a Series that a rise Supports or
    Disputes (`Chainagent.Research.Node` `:add_found_series`). Under the deck,
    Manual holds one control that shows one adding form at a time: evidence, a
    point, a Series on a market from the site's list, a link between nodes, or a
    reference to another chain. A link from a Series reaches only a point and
    carries the Series' reading, which the link form shows instead of a relation
    to choose.
  - **Edit** holds the chain's details, whether it is public and its market.
  - **Timeline** shows the chain's Timeline; a node chosen on it opens beside it,
    or over it on a phone, with its own form, its sources and its links, each
    with its own Remove, and Remove for the node itself.

  Every change is sent at the revision the page shows. One that meets a newer
  revision is refused as a conflict: the page says so, reads the chain again and
  keeps what the person typed. A change one of the chain's rules refuses is
  answered in plain words beside the control that sent it.

  The choices on the deck are sent one at a time, in the order they were made,
  each at the revision the last one left; a card leaves the deck when its choice
  is made and comes back to the top when the choice is refused. A page already
  kept for the chain leaves for good.

  The chain is read for the page, after each change sent from it, and each time
  the shell says it changed anywhere (`Chainagent.Research.Chain.topic/1`) or that
  the site read one of its sources (`ChainagentWeb.ShellLive.cites/2`).

  Under Market the owner ties the chain to one market from the site's list
  (`Chainagent.Research.Market` `:listed`), changes it for another or unties
  it; each is a change at the revision shown, like any other.

  A node without a date whose sources state when they were published is offered
  the earliest of those dates in its own form, which the person may take or leave.

  A private chain says it is private to the person, and Publish first shows
  exactly what becomes public, read from the chain as it is now: its claim, title
  and description, the market it is tied to, each node with its comment and sources, and, on each one the
  person's agent placed, its bearing on the claim (For, Against or Neither),
  its links, the chains used in it and its earlier revisions; and that the
  keeps' reasons, and items kept and not placed, stay private. Publish there publishes it at the revision shown, and
  Cancel puts the preview away.
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias AshStateMachine.Errors.NoMatchingTransition
  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.{Chain, Conflict, Market, Refused}
  alias ChainagentWeb.Components.{ChainParts, Lookup}
  alias ChainagentWeb.FormErrors
  alias ChainagentWeb.Live.Session
  alias ChainagentWeb.{Read, ShellLive}
  alias Phoenix.LiveView.JS
  alias Regent.Primitives

  @forms %{
    "details" => :details,
    "evidence" => :evidence,
    "point" => :point,
    "series" => :series,
    "reference" => :reference,
    "link" => :link,
    "market" => :market,
    "node" => :node,
    "source" => :source
  }

  @modes [{"Reporting", :reporting}, {"Thesis", :thesis}, {"Prediction", :prediction}]

  # The adding forms, one shown at a time under one control (chains.css), in the
  # order a chain is built.
  @adding [
    %{value: "evidence", label: "Evidence"},
    %{value: "point", label: "Point"},
    %{value: "series", label: "Series"},
    %{value: "link", label: "Link"},
    %{value: "chain", label: "C&E Chain"}
  ]

  @views [
    %{value: "add", label: "Add"},
    %{value: "edit", label: "Edit"},
    %{value: "timeline", label: "Timeline"}
  ]

  # The views the address names; with none named, the page shows Add.
  @shown_views %{"edit" => :edit, "timeline" => :timeline}

  # A choice on a card, as the backend takes it: an event's bearing on the
  # claim, a market's reading of a rise.
  @bearings %{"for" => :supports, "against" => :contradicts, "neither" => :neither}
  @rises %{"supports" => :supports, "disputes" => :disputes}

  @unknown_chain "No C&E Chain you can read has that address."
  @failed "That couldn’t be saved. Try again."
  @lookup_failed "That lookup didn’t finish. Try again."
  @already_kept "Already on this C&E Chain"

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(
       actor: nil,
       chain_id: nil,
       shown: :nobody,
       view: :add,
       # The node open on the Timeline, from the address.
       node_id: nil,
       chain: %Read{},
       markets: %Read{},
       forms: %{},
       # What the page answered each control's last press with.
       said: %{},
       # Whether Publish is showing what becomes public, before it publishes.
       previewing?: false
     )
     |> assign(fresh_deck())}
  end

  # The lookup as the page opens: no words, no cards, nothing sent. `round`
  # numbers each lookup, so only the latest one's answer lands; `queue` holds the
  # choices made on cards, in order, the first of them sending.
  defp fresh_deck,
    do: [
      lookup: %{words: "", asked: "", state: :idle, refused: nil, round: 0},
      cards: [],
      total: 0,
      queue: [],
      deck_said: nil
    ]

  @impl true
  def update(%{changed: true}, socket), do: {:ok, reload(socket)}

  # The shell renders this with every update of its own, so the chain is read
  # again only for a different person or chain.
  def update(
        %{
          id: id,
          lease: lease,
          account: account,
          chain_id: chain_id,
          show: show,
          node_id: node_id
        },
        socket
      ) do
    actor = account && Human.for_account(account)
    view = Map.get(@shown_views, show, :add)

    socket =
      socket
      |> assign(id: id, lease: lease, actor: actor, chain_id: chain_id, view: view)
      |> select(if(view == :timeline, do: node_id))

    if socket.assigns.shown == {actor, chain_id},
      do: {:ok, socket},
      else:
        {:ok,
         socket
         |> assign(shown: {actor, chain_id}, forms: %{}, said: %{}, previewing?: false)
         |> assign(fresh_deck())
         |> reload()}
  end

  @impl true
  def handle_event("show", %{"show" => name}, socket) do
    view = Map.get(@shown_views, name, :add)

    if view == socket.assigns.view,
      do: {:noreply, socket},
      else: {:noreply, push_patch(socket, to: view_path(socket.assigns.chain_id, view))}
  end

  def handle_event("words", %{"words" => words}, socket),
    do: {:noreply, update(socket, :lookup, &%{&1 | words: words})}

  def handle_event("look_up", %{"words" => words}, socket) do
    %{chain_id: chain_id, actor: actor, lookup: lookup} = socket.assigns
    round = lookup.round + 1

    {:noreply,
     socket
     |> assign(:lookup, %{lookup | words: words, asked: words, state: :loading, round: round})
     |> start_async({:lookup, round}, fn -> Research.look_up(chain_id, words, actor: actor) end)}
  end

  def handle_event("choose", %{"card" => id, "choice" => choice}, socket) do
    case Enum.find(socket.assigns.cards, &(&1.id == id and not &1.sending?)) do
      nil -> {:noreply, socket}
      card -> {:noreply, choose(socket, card, choice)}
    end
  end

  def handle_event("validate", %{"form" => name} = params, socket) do
    with {:ok, key} <- Map.fetch(@forms, name),
         {:ok, form} <- Map.fetch(socket.assigns.forms, key) do
      updated = AshPhoenix.Form.validate(form, Map.get(params, name, %{}))
      {:noreply, update(socket, :forms, &Map.put(&1, key, updated))}
    else
      :error -> {:noreply, reload(socket)}
    end
  end

  # The date the node's sources were published, put in its open form; saved only
  # when the person saves the form.
  def handle_event("use_date", %{"date" => date}, socket) do
    case Map.fetch(socket.assigns.forms, :node) do
      {:ok, form} ->
        updated = AshPhoenix.Form.validate(form, Map.put(form.params, "event_on", date))
        {:noreply, update(socket, :forms, &Map.put(&1, :node, updated))}

      :error ->
        {:noreply, reload(socket)}
    end
  end

  def handle_event("submit", %{"form" => name} = params, socket) do
    case Map.fetch(@forms, name) do
      {:ok, key} -> {:noreply, submit(socket, key, Map.get(params, name, %{}))}
      :error -> {:noreply, reload(socket)}
    end
  end

  def handle_event("preview_publish", _params, socket),
    do: {:noreply, assign(socket, :previewing?, true)}

  def handle_event("cancel_publish", _params, socket),
    do: {:noreply, assign(socket, :previewing?, false)}

  def handle_event("publish", _params, %{assigns: %{chain: %Read{value: chain}}} = socket),
    do:
      {:noreply,
       socket
       |> assign(:previewing?, false)
       |> write(:publish, &Research.publish_chain(chain, &1, actor: &2))}

  def handle_event("unpublish", _params, %{assigns: %{chain: %Read{value: chain}}} = socket),
    do: {:noreply, write(socket, :publish, &Research.unpublish_chain(chain, &1, actor: &2))}

  def handle_event("untie", _params, %{assigns: %{chain: %Read{value: chain}}} = socket),
    do: {:noreply, write(socket, :market, &Research.untie_chain(chain, &1, actor: &2))}

  # A node removed closes where it was open.
  def handle_event("remove_node", %{"node" => id}, socket) do
    case find(socket, :nodes, id) do
      nil ->
        {:noreply, reload(socket)}

      node ->
        socket = write(socket, {:node, id}, &Research.remove_node(node, &1, actor: &2))

        if find(socket, :nodes, id),
          do: {:noreply, socket},
          else: {:noreply, push_patch(socket, to: view_path(socket.assigns.chain_id, :timeline))}
    end
  end

  def handle_event("remove_source", %{"node" => node_id, "citation" => id}, socket) do
    with %{citations: citations} <- find(socket, :nodes, node_id),
         %{} = citation <- Enum.find(citations, &(&1.id == id)) do
      {:noreply,
       write(socket, {:node, node_id}, &Research.remove_citation(citation, &1, actor: &2))}
    else
      _gone -> {:noreply, reload(socket)}
    end
  end

  def handle_event("remove_link", %{"link" => id}, socket) do
    case find(socket, :links, id) do
      nil ->
        {:noreply, reload(socket)}

      link ->
        {:noreply,
         write(socket, {:node, link.from_node_id}, &Research.remove_link(link, &1, actor: &2))}
    end
  end

  # Only the latest lookup's answer lands, and each choice's answer in the order
  # the choices were sent.
  @impl true
  def handle_async({:lookup, round}, result, %{assigns: %{lookup: %{round: round}}} = socket),
    do: {:noreply, found(socket, result)}

  def handle_async({:lookup, _earlier}, _result, socket), do: {:noreply, socket}

  def handle_async(
        {:choice, id},
        result,
        %{assigns: %{queue: [{%{id: id} = card, choice} | rest]}} = socket
      ),
      do:
        {:noreply,
         socket
         |> assign(:queue, rest)
         |> landed(card, choice, result)
         |> reload()
         |> send_next()}

  def handle_async({:choice, _left}, _result, socket), do: {:noreply, socket}

  # The account as it reads now, before each event (`Session.check_component_lease/2`).
  defp take_account(socket, account), do: assign(socket, :actor, Human.for_account(account))

  @impl true
  def render(%{actor: nil} = assigns) do
    ~H"""
    <article id="chain-edit-page" class="account-page">
      <.page_head title="Edit" />
      <.signed_out id="chain-edit-signed-out">Sign in to edit this C&amp;E Chain.</.signed_out>
    </article>
    """
  end

  def render(%{chain: %Read{value: %Chain{} = chain}} = assigns) do
    nodes = Map.new(chain.nodes, &{&1.id, &1})
    ordered = for plane <- chain.planes, id <- plane.node_ids, do: Map.fetch!(nodes, id)

    assigns =
      assign(assigns,
        shown_chain: chain,
        nodes: nodes,
        ordered: ordered,
        selected: assigns.node_id && nodes[assigns.node_id]
      )

    ~H"""
    <article id="chain-edit-page" class="chain-editor" data-view={@view}>
      <header class="chain-editor__bar">
        <h1
          id="page-title"
          class="chain-editor__title"
          tabindex="-1"
          title={@shown_chain.title}
        >
          {@shown_chain.title}
        </h1>
        <form
          id="chain-studio-switch"
          class="chain-editor__switch"
          phx-change="show"
          phx-target={@myself}
        >
          <Primitives.segmented
            id="chain-studio-view"
            label="View"
            name="show"
            phx-hook="MotionTravel"
            options={views()}
            value={Atom.to_string(@view)}
          />
        </form>
        <div class="chain-editor__actions">
          <ChainParts.link_button id="chain-view" navigate={~p"/chains/#{@shown_chain.id}"}>
            View
          </ChainParts.link_button>
        </div>
      </header>

      <Primitives.notice :if={@chain.state == :stale} tone="error">
        The latest changes couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>

      <ChainagentWeb.LiveConnection.offline
        id="chain-edit-offline"
        controls="#chain-edit-page fieldset.chain-form__actions, #chain-edit-page .chain-edit__press, #chain-edit-page fieldset.lookup-deck__choices, #lookup-submit"
      />

      <div :if={@view == :add} id="chain-studio-add" class="chain-editor__view editor-add">
        <Lookup.lookup_form words={@lookup.words} target={@myself} />
        <Lookup.deck
          state={@lookup.state}
          refused={@lookup.refused}
          cards={@cards}
          total={@total}
          said={@deck_said}
          target={@myself}
        />
        <.manual
          forms={@forms}
          said={@said}
          markets={@markets}
          nodes={@nodes}
          ordered={@ordered}
          chain={@shown_chain}
          myself={@myself}
        />
      </div>

      <div :if={@view == :edit} id="chain-studio-edit" class="chain-editor__view editor-edit">
        <.details forms={@forms} said={@said} myself={@myself} />
        <div class="chain-edit__side">
          <.visibility
            chain={@shown_chain}
            previewing?={@previewing?}
            ordered={@ordered}
            nodes={@nodes}
            said={@said}
            myself={@myself}
          />
          <.market_panel
            chain={@shown_chain}
            markets={@markets}
            forms={@forms}
            said={@said}
            myself={@myself}
          />
        </div>
      </div>

      <div
        :if={@view == :timeline}
        id="chain-studio-timeline"
        class="chain-editor__view editor-timeline"
        data-inspecting={to_string(@selected != nil)}
      >
        <section
          id="chain-edit-timeline"
          class="chain-panel editor-timeline__list"
          aria-labelledby="chain-edit-timeline-title"
        >
          <h2 id="chain-edit-timeline-title" class="visually-hidden">Timeline</h2>
          <Primitives.empty_state
            :if={@shown_chain.nodes == []}
            id="chain-edit-empty"
            title="No nodes"
          >
            <:action>
              <.link
                id="chain-edit-empty-add"
                patch={view_path(@shown_chain.id, :add)}
                class="rg-button rg-button--secondary"
              >
                <span class="rg-button__label">Add</span>
              </.link>
            </:action>
          </Primitives.empty_state>
          <ChainParts.timeline
            id="chain-edit-planes"
            planes={@shown_chain.planes}
            nodes={@nodes}
            links={@shown_chain.links}
            select={&node_path(@shown_chain.id, &1)}
            selected={@node_id}
          >
            <:reference :let={node}>
              <.link
                :if={node.referenced_chain}
                navigate={~p"/chains/#{node.referenced_chain_id}"}
                class="chain-reference__claim"
              >
                {node.referenced_chain.claim}
              </.link>
            </:reference>
          </ChainParts.timeline>
        </section>

        <aside
          :if={@selected}
          id="chain-studio-inspector"
          class="chain-inspector editor-inspector"
          aria-labelledby="chain-studio-inspector-title"
        >
          <.inspector
            node={@selected}
            nodes={@nodes}
            links={@shown_chain.links}
            forms={@forms}
            said={@said[{:node, @selected.id}]}
            close={view_path(@shown_chain.id, :timeline)}
            myself={@myself}
          />
        </aside>
      </div>
    </article>
    """
  end

  def render(assigns) do
    ~H"""
    <article id="chain-edit-page" class="account-page">
      <.page_head title="Edit" />
      <Primitives.notice :if={@chain.state == :error} tone="error">
        This C&amp;E Chain couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>
      <Primitives.empty_state :if={@chain.state == :empty} id="chain-edit-gone" title="Not available" />
    </article>
    """
  end

  defp modes, do: @modes
  defp adding, do: @adding
  defp views, do: @views

  # The editor's address in `view`; Add is the editor's own.
  defp view_path(chain_id, :add), do: ~p"/app/chains/#{chain_id}/edit"
  defp view_path(chain_id, view), do: ~p"/app/chains/#{chain_id}/edit?#{[show: view]}"

  defp node_path(chain_id, node_id),
    do: ~p"/app/chains/#{chain_id}/edit?#{[show: :timeline, node: node_id]}"

  attr :forms, :map, required: true
  attr :said, :map, required: true
  attr :myself, :any, required: true

  defp details(assigns) do
    ~H"""
    <section id="chain-details" class="chain-panel" aria-labelledby="chain-details-title">
      <h2 id="chain-details-title">Details</h2>
      <.form
        for={@forms.details}
        id="details-form"
        class="chain-form"
        phx-change="validate"
        phx-submit="submit"
        phx-target={@myself}
      >
        <input type="hidden" name="form" value="details" />
        <.text_field
          form={@forms.details}
          field={:title}
          id="details-title"
          label="Title"
          maxlength="200"
        />
        <.text_field
          form={@forms.details}
          field={:claim}
          id="details-claim"
          label="Claim"
          maxlength="300"
        />
        <Primitives.field
          :let={field}
          id="details-description"
          label="Description"
          errors={FormErrors.messages(@forms.details[:description])}
        >
          <textarea
            id={field.id}
            name={@forms.details[:description].name}
            rows="6"
            maxlength="5000"
            phx-debounce="blur"
            aria-invalid={field.aria_invalid}
            aria-describedby={field.described_by}
          >{@forms.details[:description].value}</textarea>
        </Primitives.field>
        <Primitives.field
          :let={field}
          id="details-mode"
          label="Mode"
          errors={FormErrors.messages(@forms.details[:mode])}
        >
          <select
            id={field.id}
            name={@forms.details[:mode].name}
            aria-describedby={field.described_by}
          >
            <option
              :for={{label, mode} <- modes()}
              value={mode}
              selected={to_string(@forms.details[:mode].value) == to_string(mode)}
            >
              {label}
            </option>
          </select>
        </Primitives.field>
        <.actions id="details" said={@said[:details]} primary>Save</.actions>
      </.form>
    </section>
    """
  end

  attr :chain, Chain, required: true
  attr :previewing?, :boolean, required: true
  attr :ordered, :list, required: true
  attr :nodes, :map, required: true
  attr :said, :map, required: true
  attr :myself, :any, required: true

  defp visibility(assigns) do
    assigns = assign(assigns, :public_good?, Chain.public_good?(assigns.chain))

    ~H"""
    <section id="chain-visibility" class="chain-panel" aria-labelledby="chain-visibility-title">
      <h2 id="chain-visibility-title">Visibility</h2>
      <ChainParts.private_notice :if={@chain.visibility == :private} id="chain-edit-private" />
      <div class="chain-publish">
        <Primitives.status id="chain-visibility-state">
          <%= cond do %>
            <% @public_good? -> %>
              Public good
            <% @chain.visibility == :public -> %>
              Published
            <% true -> %>
              Draft
          <% end %>
        </Primitives.status>
        <span class="chain-publish__revision">
          Revision <Primitives.figure value={ChainagentWeb.Format.int(@chain.revision)} />
        </span>
        <span :if={@public_good?} id="chain-public-good-note" class="chain-publish__revision">
          Stays public automatically
        </span>
        <fieldset class="chain-form__actions">
          <Primitives.button
            :if={@chain.visibility == :private and not @previewing?}
            id="chain-publish"
            type="button"
            variant="secondary"
            phx-click="preview_publish"
            phx-target={@myself}
          >
            Publish
          </Primitives.button>
          <Primitives.button
            :if={@chain.visibility == :public and not @public_good?}
            id="chain-unpublish"
            type="button"
            variant="secondary"
            phx-click="unpublish"
            phx-target={@myself}
            phx-disable-with="Unpublishing…"
          >
            Unpublish
          </Primitives.button>
        </fieldset>
      </div>
      <.publish_preview
        :if={@chain.visibility == :private and @previewing?}
        chain={@chain}
        ordered={@ordered}
        nodes={@nodes}
        myself={@myself}
      />
      <.said id="chain-publish-said" said={@said[:publish]} />
    </section>
    """
  end

  attr :chain, Chain, required: true
  attr :markets, Read, required: true
  attr :forms, :map, required: true
  attr :said, :map, required: true
  attr :myself, :any, required: true

  defp market_panel(assigns) do
    ~H"""
    <section id="chain-market" class="chain-panel" aria-labelledby="chain-market-title">
      <h2 id="chain-market-title">Market</h2>
      <ChainParts.market :if={@chain.market} id="chain-edit-market" market={@chain.market} />
      <p
        :if={@markets.value == [] and is_nil(@chain.market)}
        id="chain-markets-none"
        class="chain-panel__note"
      >
        No markets are listed yet.
      </p>
      <%!-- Untie stays beside Tie, and stays when the tied market has left the list. --%>
      <.form
        :if={@chain.market || @markets.value not in [nil, []]}
        for={@forms.market}
        id="market-form"
        class="chain-form"
        phx-change="validate"
        phx-submit="submit"
        phx-target={@myself}
      >
        <input type="hidden" name="form" value="market" />
        <Primitives.field
          :let={field}
          :if={@markets.value not in [nil, []]}
          id="market-choice"
          label={if @chain.market, do: "Change to", else: "Tie to"}
          errors={FormErrors.messages(@forms.market[:market_id])}
        >
          <select
            id={field.id}
            name={@forms.market[:market_id].name}
            aria-describedby={field.described_by}
          >
            <option
              :for={market <- @markets.value}
              value={market.id}
              selected={to_string(@forms.market[:market_id].value) == market.id}
            >
              {market.name} · {market.outcome}
            </option>
          </select>
        </Primitives.field>
        <fieldset id="market-actions" class="chain-form__actions">
          <Primitives.button
            :if={@markets.value not in [nil, []]}
            type="submit"
            variant="secondary"
            phx-disable-with="Saving…"
          >
            Tie
          </Primitives.button>
          <Primitives.button
            :if={@chain.market}
            id="chain-untie"
            type="button"
            variant="secondary"
            arrow={false}
            phx-click="untie"
            phx-target={@myself}
            phx-disable-with="Untying…"
          >
            Untie
          </Primitives.button>
        </fieldset>
        <.said id="market-said" said={@said[:market]} />
      </.form>
    </section>
    """
  end

  attr :forms, :map, required: true
  attr :said, :map, required: true
  attr :markets, Read, required: true
  attr :nodes, :map, required: true
  attr :ordered, :list, required: true
  attr :chain, Chain, required: true
  attr :myself, :any, required: true

  # The adding forms, folded under the deck until opened; the person's opening
  # stays through every change the page draws.
  defp manual(assigns) do
    ~H"""
    <Primitives.disclosure
      id="chain-manual"
      summary="Manual"
      class="editor-manual"
      phx-mounted={JS.ignore_attributes(["open"])}
    >
      <section id="chain-add" class="editor-manual__body">
        <div id="chain-add-control" phx-update="ignore">
          <Primitives.segmented
            id="chain-add-kind"
            label="Add"
            name="chain-add-kind"
            phx-hook="MotionTravel"
            options={adding()}
            value="evidence"
          />
        </div>
        <div class="chain-add__forms">
          <.form
            for={@forms.evidence}
            id="evidence-form"
            class="chain-form"
            phx-change="validate"
            phx-submit="submit"
            phx-target={@myself}
          >
            <input type="hidden" name="form" value="evidence" />
            <.text_field
              form={@forms.evidence}
              field={:title}
              id="evidence-title"
              label="Title"
              maxlength="300"
            />
            <.text_field
              form={@forms.evidence}
              field={:url}
              id="evidence-url"
              label="Link"
              type="url"
              maxlength="2048"
              errors={link_errors(@forms.evidence)}
            />
            <.text_field
              form={@forms.evidence}
              field={:event_on}
              id="evidence-date"
              label="Date"
              type="date"
            />
            <ChainParts.importance field={@forms.evidence[:importance]} id="evidence-importance" />
            <.comment_field form={@forms.evidence} id="evidence-comment" />
            <.quote_field form={@forms.evidence} id="evidence-quote" />
            <.first_hand form={@forms.evidence} id="evidence-first-hand" />
            <.actions id="evidence" said={@said[:evidence]}>Add</.actions>
          </.form>
          <.form
            for={@forms.point}
            id="point-form"
            class="chain-form"
            phx-change="validate"
            phx-submit="submit"
            phx-target={@myself}
          >
            <input type="hidden" name="form" value="point" />
            <.text_field
              form={@forms.point}
              field={:title}
              id="point-title"
              label="Title"
              maxlength="300"
            />
            <.text_field
              form={@forms.point}
              field={:event_on}
              id="point-date"
              label="Date"
              type="date"
            />
            <ChainParts.importance field={@forms.point[:importance]} id="point-importance" />
            <.comment_field form={@forms.point} id="point-comment" />
            <.actions id="point" said={@said[:point]}>Add</.actions>
          </.form>
          <p :if={@markets.value == []} id="series-markets-none" class="chain-panel__note">
            No markets are listed yet.
          </p>
          <.form
            :if={@markets.value not in [nil, []]}
            for={@forms.series}
            id="series-form"
            class="chain-form"
            phx-change="validate"
            phx-submit="submit"
            phx-target={@myself}
          >
            <input type="hidden" name="form" value="series" />
            <Primitives.field
              :let={field}
              id="series-market"
              label="Market"
              errors={FormErrors.messages(@forms.series[:market_id])}
            >
              <select
                id={field.id}
                name={@forms.series[:market_id].name}
                aria-invalid={field.aria_invalid}
                aria-describedby={field.described_by}
              >
                <option
                  :for={market <- @markets.value}
                  value={market.id}
                  selected={to_string(@forms.series[:market_id].value) == market.id}
                >
                  {market.name} · {market.outcome}
                </option>
              </select>
            </Primitives.field>
            <.text_field
              form={@forms.series}
              field={:title}
              id="series-title"
              label="Title"
              maxlength="300"
            />
            <.text_field
              form={@forms.series}
              field={:event_on}
              id="series-start"
              label="Start"
              type="date"
              max={Date.to_iso8601(Date.utc_today())}
            />
            <.rise field={@forms.series[:rise]} id="series-rise" round={@chain.revision} />
            <ChainParts.importance field={@forms.series[:importance]} id="series-importance" />
            <.comment_field form={@forms.series} id="series-comment" />
            <.actions id="series" said={@said[:series]}>Add</.actions>
          </.form>
          <.form
            for={@forms.link}
            id="link-form"
            class="chain-form"
            phx-change="validate"
            phx-submit="submit"
            phx-target={@myself}
          >
            <input type="hidden" name="form" value="link" />
            <.node_select
              form={@forms.link}
              field={:from_node_id}
              id="link-from"
              label="From"
              nodes={@ordered}
            />
            <%= case @nodes[to_string(@forms.link[:from_node_id].value)] do %>
              <% %{kind: :series} = from -> %>
                <div id="link-relation" class="rg-field">
                  <span class="rg-field__label">Relation</span>
                  <p
                    id="link-relation-reading"
                    class="chain-series__reading chain-form__reading"
                    data-reading={ChainParts.side(from)}
                  >
                    <span class="chain-series__side">{ChainParts.reading(from)}</span>
                  </p>
                  <input type="hidden" name={@forms.link[:relation].name} value="bears_on" />
                  <div class="rg-field-errors"></div>
                </div>
                <.node_select
                  form={@forms.link}
                  field={:to_node_id}
                  id="link-to"
                  label="To"
                  nodes={Enum.filter(@ordered, &(&1.kind == :point))}
                />
              <% _other -> %>
                <Primitives.field
                  :let={field}
                  id="link-relation"
                  label="Relation"
                  errors={FormErrors.messages(@forms.link[:relation])}
                >
                  <select
                    id={field.id}
                    name={@forms.link[:relation].name}
                    aria-describedby={field.described_by}
                  >
                    <option
                      :for={{label, relation} <- ChainParts.relations()}
                      value={relation}
                      selected={to_string(@forms.link[:relation].value) == to_string(relation)}
                    >
                      {label}
                    </option>
                  </select>
                </Primitives.field>
                <.node_select
                  form={@forms.link}
                  field={:to_node_id}
                  id="link-to"
                  label="To"
                  nodes={Enum.reject(@ordered, &(&1.kind == :series))}
                />
            <% end %>
            <.actions id="link" said={@said[:link]}>Add</.actions>
          </.form>
          <.form
            for={@forms.reference}
            id="reference-form"
            class="chain-form"
            phx-submit="submit"
            phx-target={@myself}
          >
            <input type="hidden" name="form" value="reference" />
            <Primitives.field
              :let={field}
              id="reference-address"
              label="Address"
              errors={List.wrap(@said[:reference_address])}
            >
              <input
                id={field.id}
                name={@forms.reference[:address].name}
                value={@forms.reference[:address].value}
                maxlength="2048"
                autocomplete="off"
                aria-invalid={field.aria_invalid}
                aria-describedby={field.described_by}
              />
            </Primitives.field>
            <.actions id="reference" said={@said[:reference]}>Add</.actions>
          </.form>
        </div>
      </section>
    </Primitives.disclosure>
    """
  end

  attr :node, :map, required: true
  attr :nodes, :map, required: true
  attr :links, :list, required: true
  attr :forms, :map, required: true
  attr :said, :string, default: nil
  attr :close, :string, required: true, doc: "the Timeline's address with no node open"
  attr :myself, :any, required: true

  # One node, open to change at once: its own form, its sources and its links,
  # each with Remove, a source to add to evidence, and Remove for the node.
  defp inspector(assigns) do
    assigns = assign(assigns, :offered, offered_date(assigns.node))

    ~H"""
    <div class="chain-inspector__head">
      <Primitives.status>{ChainParts.kind(@node.kind)}</Primitives.status>
      <.link patch={@close} id="chain-studio-inspector-close" class="chain-inspector__close">
        Close
      </.link>
    </div>
    <h2 id="chain-studio-inspector-title" class="chain-inspector__title">
      {ChainParts.label(@node)}
    </h2>
    <.said id={"node-#{@node.id}-said"} said={@said} />

    <.form
      :if={@forms[:node]}
      for={@forms.node}
      id={"node-#{@node.id}-form"}
      class="chain-form"
      phx-change="validate"
      phx-submit="submit"
      phx-target={@myself}
    >
      <input type="hidden" name="form" value="node" />
      <.text_field
        :if={@node.kind != :chain}
        form={@forms.node}
        field={:title}
        id={"node-#{@node.id}-title"}
        label="Title"
        maxlength="300"
      />
      <.text_field
        :if={@node.kind != :series}
        form={@forms.node}
        field={:event_on}
        id={"node-#{@node.id}-date"}
        label="Date"
        type="date"
      />
      <.text_field
        :if={@node.kind == :series}
        form={@forms.node}
        field={:event_on}
        id={"node-#{@node.id}-start"}
        label="Start"
        type="date"
        max={Date.to_iso8601(Date.utc_today())}
      />
      <.rise
        :if={@node.kind == :series}
        field={@forms.node[:rise]}
        id={"node-#{@node.id}-rise"}
        round={@node.rise}
      />
      <p
        :if={@offered && to_string(@forms.node[:event_on].value) == ""}
        id={"node-#{@node.id}-offer"}
        class="chain-node__offer"
      >
        <span>Published {ChainParts.date(@offered)}</span>
        <button
          id={"node-#{@node.id}-use-date"}
          type="button"
          class="chain-edit__press chain-edit__quiet"
          phx-click="use_date"
          phx-value-date={Date.to_iso8601(@offered)}
          phx-target={@myself}
        >
          Use date
        </button>
      </p>
      <ChainParts.importance field={@forms.node[:importance]} id={"node-#{@node.id}-importance"} />
      <.comment_field form={@forms.node} id={"node-#{@node.id}-comment"} />
      <.actions id={"node-#{@node.id}"} answer={false} primary>Save</.actions>
    </.form>

    <section
      :if={@node.kind == :evidence}
      class="editor-inspector__part"
      aria-labelledby={"node-#{@node.id}-sources-title"}
    >
      <h3 id={"node-#{@node.id}-sources-title"}>Sources</h3>
      <ChainParts.sources citations={@node.citations} prefix="inspector-">
        <:source_actions :let={citation}>
          <button
            id={"citation-#{citation.id}-remove"}
            type="button"
            class="chain-edit__press chain-edit__quiet"
            phx-click="remove_source"
            phx-value-node={citation.node_id}
            phx-value-citation={citation.id}
            phx-target={@myself}
          >
            Remove
          </button>
        </:source_actions>
      </ChainParts.sources>
      <.form
        :if={@forms[:source]}
        for={@forms.source}
        id={"node-#{@node.id}-source-form"}
        class="chain-form"
        phx-change="validate"
        phx-submit="submit"
        phx-target={@myself}
      >
        <input type="hidden" name="form" value="source" />
        <.text_field
          form={@forms.source}
          field={:title}
          id={"node-#{@node.id}-source-title"}
          label="Title"
          maxlength="300"
        />
        <.text_field
          form={@forms.source}
          field={:url}
          id={"node-#{@node.id}-source-url"}
          label="Link"
          type="url"
          maxlength="2048"
          errors={link_errors(@forms.source)}
        />
        <.quote_field form={@forms.source} id={"node-#{@node.id}-source-quote"} />
        <.first_hand form={@forms.source} id={"node-#{@node.id}-source-first-hand"} />
        <.actions id={"node-#{@node.id}-source"} answer={false}>Add</.actions>
      </.form>
    </section>

    <section class="editor-inspector__part" aria-labelledby={"node-#{@node.id}-links-title"}>
      <h3 id={"node-#{@node.id}-links-title"}>Links</h3>
      <ChainParts.links node={@node} nodes={@nodes} links={@links}>
        <:link_actions :let={link}>
          <button
            id={"link-#{link.id}-remove"}
            type="button"
            class="chain-edit__press chain-edit__quiet"
            phx-click="remove_link"
            phx-value-link={link.id}
            phx-target={@myself}
          >
            Remove
          </button>
        </:link_actions>
      </ChainParts.links>
    </section>

    <div class="editor-inspector__remove">
      <button
        id={"node-#{@node.id}-remove"}
        type="button"
        class="chain-edit__press chain-edit__quiet"
        phx-click="remove_node"
        phx-value-node={@node.id}
        phx-target={@myself}
        data-confirm="Remove this node and its links?"
        data-confirm-action="Remove"
      >
        Remove node
      </button>
    </div>
    """
  end

  attr :form, :any, required: true
  attr :field, :atom, required: true
  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :type, :string, default: "text"
  attr :errors, :list, default: []
  attr :rest, :global, include: ~w(max maxlength)

  defp text_field(assigns) do
    ~H"""
    <Primitives.field
      :let={field}
      id={@id}
      label={@label}
      errors={Enum.uniq(FormErrors.messages(@form[@field]) ++ @errors)}
    >
      <input
        id={field.id}
        type={@type}
        name={@form[@field].name}
        value={@form[@field].value}
        autocomplete="off"
        phx-debounce="blur"
        aria-invalid={field.aria_invalid}
        aria-describedby={field.described_by}
        {@rest}
      />
    </Primitives.field>
    """
  end

  attr :field, Phoenix.HTML.FormField, required: true, doc: "a Series form's `rise`"
  attr :id, :string, required: true
  attr :round, :any, required: true, doc: "drawn again from `field` each time it changes"

  # Which way a rise in a Series' market's price reads for the claim, the two
  # sides side by side; the person's press stays until `round` changes.
  defp rise(assigns) do
    ~H"""
    <div class="rg-field">
      <span class="rg-field__label" aria-hidden="true">Rise</span>
      <div id={"#{@id}-#{@round}"} phx-update="ignore">
        <Primitives.segmented
          id={@id}
          label="Rise"
          name={@field.name}
          phx-hook="MotionTravel"
          options={ChainParts.rises()}
          value={to_string(@field.value)}
        />
      </div>
      <div id={"#{@id}-errors"} class="rg-field-errors" aria-live="polite">
        <p :for={message <- FormErrors.messages(@field)}>{message}</p>
      </div>
    </div>
    """
  end

  attr :form, :any, required: true
  attr :id, :string, required: true

  defp comment_field(assigns) do
    ~H"""
    <Primitives.field
      :let={field}
      id={@id}
      label="Comment"
      errors={FormErrors.messages(@form[:comment])}
    >
      <textarea
        id={field.id}
        name={@form[:comment].name}
        rows="3"
        maxlength="5000"
        phx-debounce="blur"
        aria-invalid={field.aria_invalid}
        aria-describedby={field.described_by}
      >{@form[:comment].value}</textarea>
    </Primitives.field>
    """
  end

  attr :form, :any, required: true
  attr :id, :string, required: true

  defp quote_field(assigns) do
    ~H"""
    <Primitives.field
      :let={field}
      id={@id}
      label="Quote (optional)"
      errors={FormErrors.messages(@form[:quote])}
    >
      <textarea
        id={field.id}
        name={@form[:quote].name}
        rows="2"
        maxlength="1000"
        placeholder="Paste the exact passage from the source page"
        phx-debounce="blur"
        aria-invalid={field.aria_invalid}
        aria-describedby={field.described_by}
      >{@form[:quote].value}</textarea>
    </Primitives.field>
    """
  end

  attr :form, :any, required: true
  attr :id, :string, required: true

  defp first_hand(assigns) do
    ~H"""
    <label for={@id} class="chain-form__tick">
      <input type="hidden" name={@form[:first_hand].name} value="false" />
      <input
        id={@id}
        type="checkbox"
        name={@form[:first_hand].name}
        value="true"
        checked={to_string(@form[:first_hand].value) == "true"}
      />
      <span>First-hand</span>
    </label>
    """
  end

  attr :form, :any, required: true
  attr :field, :atom, required: true
  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :nodes, :list, required: true

  defp node_select(assigns) do
    ~H"""
    <Primitives.field
      :let={field}
      id={@id}
      label={@label}
      errors={FormErrors.messages(@form[@field])}
    >
      <select
        id={field.id}
        name={@form[@field].name}
        aria-invalid={field.aria_invalid}
        aria-describedby={field.described_by}
      >
        <option value="">Choose</option>
        <option
          :for={node <- @nodes}
          value={node.id}
          selected={to_string(@form[@field].value) == node.id}
        >
          {option(node)}
        </option>
      </select>
    </Primitives.field>
    """
  end

  attr :id, :string, required: true
  attr :said, :string, default: nil
  attr :primary, :boolean, default: false, doc: "whether the button is the view's one primary"

  attr :answer, :boolean,
    default: true,
    doc: "whether the line answering its last press is the form's own"

  slot :inner_block, required: true

  # A form's button, and the line beside it that answers its last press, which
  # keeps its room while empty so nothing under it moves.
  defp actions(assigns) do
    ~H"""
    <fieldset id={"#{@id}-actions"} class="chain-form__actions">
      <Primitives.button
        type="submit"
        variant={if @primary, do: "primary", else: "secondary"}
        phx-disable-with="Saving…"
      >
        {render_slot(@inner_block)}
      </Primitives.button>
    </fieldset>
    <.said :if={@answer} id={"#{@id}-said"} said={@said} />
    """
  end

  attr :chain, Chain, required: true
  attr :ordered, :list, required: true, doc: "its nodes in the Timeline's order"
  attr :nodes, :map, required: true, doc: "its nodes by id"
  attr :myself, :any, required: true

  # What publishing makes public, exactly as the chain is now, with Publish and Cancel.
  defp publish_preview(assigns) do
    assigns = assign(assigns, :used, Enum.filter(assigns.ordered, & &1.referenced_chain))

    ~H"""
    <section
      id="chain-publish-preview"
      class="chain-preview"
      aria-labelledby="chain-publish-preview-title"
    >
      <h3 id="chain-publish-preview-title">Preview</h3>
      <p class="chain-preview__lead">
        Publishing shows all of this to anyone, and its sources join the Lake.
      </p>
      <dl class="chain-preview__list">
        <div>
          <dt>Claim</dt>
          <dd id="chain-preview-claim">{@chain.claim}</dd>
        </div>
        <div>
          <dt>Title</dt>
          <dd>{@chain.title}</dd>
        </div>
        <div :if={@chain.description}>
          <dt>Description</dt>
          <dd>{@chain.description}</dd>
        </div>
        <div :if={@chain.market}>
          <dt>Market</dt>
          <dd id="chain-preview-market">
            {@chain.market.name} · {@chain.market.outcome}
            <span class="chain-preview__publisher">{Market.venue_name(@chain.market.venue)}</span>
          </dd>
        </div>
        <div>
          <dt>Items</dt>
          <dd>
            <span :if={@ordered == []}>None yet</span>
            <ol :if={@ordered != []} class="chain-preview__items">
              <li :for={node <- @ordered} id={"chain-preview-node-#{node.id}"}>
                <span class="chain-preview__item">{ChainParts.label(node)}</span>
                <Primitives.status :if={node.keep} id={"chain-preview-bearing-#{node.id}"}>
                  {ChainParts.bearing(node.keep.bearing)}
                </Primitives.status>
                <ChainParts.series
                  :if={node.kind == :series}
                  id={"chain-preview-series-#{node.id}"}
                  node={node}
                />
                <span :if={node.comment} class="chain-preview__comment">{node.comment}</span>
                <ul :if={node.citations != []} class="chain-preview__sources">
                  <li :for={citation <- node.citations}>
                    {citation.source.title}
                    <span class="chain-preview__publisher">
                      {ChainParts.publisher(citation.source)}
                    </span>
                  </li>
                </ul>
              </li>
            </ol>
          </dd>
        </div>
        <div :if={@chain.links != []}>
          <dt>Links</dt>
          <dd>
            <ul class="chain-preview__items">
              <li :for={link <- @chain.links} id={"chain-preview-link-#{link.id}"}>
                {ChainParts.label(Map.fetch!(@nodes, link.from_node_id))}
                <span class="chain-preview__relation">{ChainParts.leaving(link, @nodes)}</span>
                {ChainParts.label(Map.fetch!(@nodes, link.to_node_id))}
              </li>
            </ul>
          </dd>
        </div>
        <div :if={@used != []}>
          <dt>C&amp;E Chains</dt>
          <dd>
            <ul class="chain-preview__items">
              <li :for={node <- @used} id={"chain-preview-chain-#{node.id}"}>
                {node.referenced_chain.title}
              </li>
            </ul>
          </dd>
        </div>
        <div>
          <dt>History</dt>
          <dd>Each earlier revision, with anything since removed.</dd>
        </div>
        <div :if={Enum.any?(@ordered, & &1.keep)} id="chain-preview-bearings">
          <dt>Bearings</dt>
          <dd>For, Against or Neither on each item your agent placed, as marked above.</dd>
        </div>
        <div id="chain-preview-private">
          <dt>Private</dt>
          <dd>Your keeps’ reasons, and items kept but not placed, stay private.</dd>
        </div>
      </dl>
      <fieldset class="chain-form__actions">
        <Primitives.button
          id="chain-publish-confirm"
          type="button"
          variant="secondary"
          phx-click="publish"
          phx-target={@myself}
          phx-disable-with="Publishing…"
        >
          Publish
        </Primitives.button>
        <Primitives.button
          id="chain-publish-cancel"
          type="button"
          variant="quiet"
          arrow={false}
          phx-click="cancel_publish"
          phx-target={@myself}
        >
          Cancel
        </Primitives.button>
      </fieldset>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :said, :string, default: nil

  defp said(assigns) do
    ~H"""
    <div id={@id} class="rg-field-errors" aria-live="polite">
      <p :if={@said}>{@said}</p>
    </div>
    """
  end

  # The earliest day a node's sources say they were published, while the node has
  # no date of its own; never one the sources do not state.
  defp offered_date(%{event_on: nil, citations: [_ | _] = citations}) do
    citations
    |> Enum.map(& &1.source.published_on)
    |> Enum.reject(&is_nil/1)
    |> Enum.min(Date, fn -> nil end)
  end

  defp offered_date(_node), do: nil

  # A node as a choice: its title, after its date when it has one.
  defp option(%{event_on: nil} = node), do: ChainParts.label(node)
  defp option(node), do: "#{ChainParts.date(node.event_on)} · #{ChainParts.label(node)}"

  defp find(%{assigns: %{chain: %Read{value: chain}}}, list, id),
    do: chain |> Map.fetch!(list) |> Enum.find(&(&1.id == id))

  # The lookup's answer: the cards it deals, or why it found none, in the
  # backend's own words.
  defp found(%{assigns: %{lookup: lookup}} = socket, {:ok, {:ok, %{events: e, streams: s}}}) do
    cards = Lookup.deal(e, s, lookup.asked, lookup.round)

    assign(socket,
      lookup: %{lookup | state: :ready, refused: nil},
      cards: cards,
      total: length(cards),
      deck_said: nil
    )
  end

  defp found(%{assigns: %{lookup: lookup}} = socket, failure) do
    refused =
      case failure do
        {:ok, {:error, %Ash.Error.Invalid{} = error}} -> first_detail(error) || @lookup_failed
        _failed -> @lookup_failed
      end

    assign(socket, :lookup, %{lookup | state: :refused, refused: refused})
  end

  # A card's choice: Skip moves on; any other leaves the deck and waits its turn
  # to be sent, after every choice made before it.
  defp choose(socket, card, "skip"), do: drop(socket, card)

  defp choose(socket, %{kind: kind} = card, choice)
       when (kind == :event and is_map_key(@bearings, choice)) or
              (kind == :stream and is_map_key(@rises, choice)) do
    idle? = socket.assigns.queue == []

    socket =
      socket
      |> change_card(card, &%{&1 | sending?: true})
      |> update(:queue, &(&1 ++ [{card, choice}]))

    if idle?, do: send_next(socket), else: socket
  end

  defp choose(socket, _card, _unknown), do: socket

  # The first choice waiting, sent at the revision the page shows.
  defp send_next(
         %{
           assigns: %{
             queue: [{card, choice} | _later],
             actor: actor,
             chain: %Read{value: %Chain{id: chain_id, revision: revision}}
           }
         } = socket
       ),
       do:
         start_async(socket, {:choice, card.id}, fn ->
           add(card, choice, chain_id, revision, actor)
         end)

  defp send_next(socket), do: socket

  defp add(%{kind: :event, item: event, words: words}, choice, chain_id, revision, actor),
    do:
      Research.keep_found(
        %{
          chain_id: chain_id,
          bearing: Map.fetch!(@bearings, choice),
          reason: words,
          url: event.url,
          page_title: event.page_title,
          publisher: event.publisher,
          title: event.title,
          on: event.on,
          expected_revision: revision
        },
        actor: actor
      )

  defp add(%{kind: :stream, item: stream}, choice, chain_id, revision, actor),
    do:
      Research.add_found_series(
        chain_id,
        %{
          slug: stream.slug,
          outcome: stream.outcome,
          rise: Map.fetch!(@rises, choice),
          expected_revision: revision
        },
        actor: actor
      )

  # A choice's answer: the card goes once it is added, or already was; refused,
  # it comes back to the deck with the reason.
  defp landed(socket, card, choice, {:ok, {:ok, _added}}),
    do: socket |> drop(card) |> assign(:deck_said, "Added as #{Lookup.word(choice)}")

  defp landed(socket, card, _choice, {:ok, {:error, error}}) do
    cond do
      refusal(error) == :conflict ->
        socket |> back(card) |> assign(:deck_said, ChainParts.conflict())

      already_kept?(error) ->
        socket |> drop(card) |> assign(:deck_said, @already_kept)

      true ->
        socket |> back(card) |> assign(:deck_said, sentence(error))
    end
  end

  defp landed(socket, card, _choice, {:exit, _reason}),
    do: socket |> back(card) |> assign(:deck_said, @failed)

  defp drop(socket, %{id: id}),
    do: update(socket, :cards, &Enum.reject(&1, fn card -> card.id == id end))

  # A card back on the deck after its choice was refused, drawn afresh.
  defp back(socket, card),
    do: change_card(socket, card, &%{&1 | sending?: false, back: &1.back + 1})

  defp change_card(socket, %{id: id}, change),
    do:
      update(
        socket,
        :cards,
        &Enum.map(&1, fn card -> if card.id == id, do: change.(card), else: card end)
      )

  defp already_kept?(%Ash.Error.Invalid{errors: errors}),
    do: Enum.any?(errors, &match?(%{field: :owner_id}, &1))

  defp already_kept?(_error), do: false

  # A refusal in the chain's own words, or the first the backend gave.
  defp sentence(error) do
    ChainParts.refusal(refusal(error)) ||
      (match?(%Ash.Error.Invalid{}, error) && first_detail(error)) ||
      @failed
  end

  defp first_detail(error) do
    case FormErrors.details(error) do
      [%{message: message} | _rest] -> message
      [] -> nil
    end
  end

  # Sends one change at the revision the page shows.
  defp write(
         %{assigns: %{actor: actor, chain: %Read{value: %Chain{revision: revision}}}} = socket,
         control,
         change
       ) do
    case change.(%{expected_revision: revision}, actor) do
      {:ok, _changed} -> socket |> said(control, nil) |> reload()
      {:error, error} -> answer(socket, control, refusal(error))
    end
  end

  defp submit(socket, key, params) do
    with %Chain{revision: revision} <- socket.assigns.chain.value,
         {:ok, form} <- Map.fetch(socket.assigns.forms, key) do
      run_submit(socket, key, form, Map.put(params, "expected_revision", revision))
    else
      _stale -> reload(socket)
    end
  end

  defp run_submit(socket, key, form, params) do
    case AshPhoenix.Form.submit(form, params: params) do
      {:ok, _written} ->
        socket
        |> said(control(socket, key), nil)
        |> said(:reference_address, nil)
        |> update(:forms, &Map.delete(&1, key))
        |> reload()

      {:error, form} ->
        socket = update(socket, :forms, &Map.put(&1, key, form))
        answer(socket, key, form |> raw_errors() |> refusal(), form)
    end
  end

  # Where the answer to a press shows: a node's own forms answer on the node.
  defp control(%{assigns: %{node_id: node_id}}, key)
       when key in [:node, :source] and is_binary(node_id),
       do: {:node, node_id}

  defp control(_socket, key), do: key

  defp answer(socket, key, refusal, form \\ nil)

  defp answer(socket, key, :conflict, _form),
    do: socket |> said(control(socket, key), ChainParts.conflict()) |> reload()

  defp answer(socket, :reference, :not_found, _form),
    do: socket |> said(:reference, nil) |> said(:reference_address, @unknown_chain)

  defp answer(socket, :reference, nil, form) do
    if Enum.any?(raw_errors(form), &(Map.get(&1, :field) in [:referenced_chain_id, :address])),
      do: socket |> said(:reference, nil) |> said(:reference_address, @unknown_chain),
      else: said(socket, :reference, @failed)
  end

  defp answer(socket, key, nil, form) do
    shown? =
      form != nil and
        (AshPhoenix.Form.errors(form, for_path: :all) != %{} or link_errors(form) != [])

    said(socket, control(socket, key), if(shown?, do: nil, else: @failed))
  end

  defp answer(socket, key, code, _form),
    do: said(socket, control(socket, key), ChainParts.refusal(code) || @failed)

  defp said(socket, control, words), do: update(socket, :said, &Map.put(&1, control, words))

  # The first of the domain's own refusals among `errors`, at any depth.
  defp refusal(errors) do
    errors
    |> List.wrap()
    |> Enum.find_value(fn
      %Conflict{} -> :conflict
      %Refused{code: code} -> code
      %NoMatchingTransition{} = move -> Refused.moved(move).code
      %Ash.Error.Query.NotFound{} -> :not_found
      %{errors: inner} -> refusal(inner)
      _other -> nil
    end)
  end

  defp raw_errors(form),
    do: form |> AshPhoenix.Form.raw_errors(for_path: :all) |> Map.values() |> List.flatten()

  # Why a source's link was refused, once the form has been sent: the link is
  # checked where the source is found or added, and new evidence without one has
  # no source at all.
  defp link_errors(%Phoenix.HTML.Form{source: %{submitted_once?: true}} = form) do
    for %{field: field, message: message} <-
          FormErrors.details(%Ash.Error.Invalid{errors: raw_errors(form)}),
        field in [:url, :sources],
        uniq: true,
        do: if(field == :sources, do: "Fill this in.", else: message)
  end

  defp link_errors(_form), do: []

  # Reads the chain, then makes each form again on it as it now is, keeping what
  # the person typed into any they changed.
  defp reload(%{assigns: %{actor: nil}} = socket), do: socket

  defp reload(%{assigns: %{actor: actor, chain_id: id}} = socket) do
    socket =
      Read.now(socket, :chain, {id, actor.human_account_id}, fn ->
        Research.get_chain_for_display(id,
          actor: actor,
          load: [nodes: [:keep], market: [:latest_price, :latest_hour]]
        )
      end)
      |> Read.now(:markets, actor.human_account_id, fn -> Research.list_markets(actor: actor) end)

    case socket.assigns.chain.value do
      %Chain{} = chain -> socket |> refresh_forms(chain) |> node_forms() |> ShellLive.cites(chain)
      _gone -> socket
    end
  end

  defp refresh_forms(%{assigns: %{forms: forms, actor: actor}} = socket, chain) do
    details =
      Research.form_to_edit_chain(chain,
        actor: actor,
        as: "details",
        warn_on_unhandled_errors?: false
      )

    forms =
      forms
      |> Map.put(:details, kept(forms[:details], details))
      |> Map.put(:market, kept(forms[:market], market_form(chain, actor)))
      |> Map.put_new_lazy(:evidence, fn -> evidence_form(chain, actor) end)
      |> Map.put_new_lazy(:point, fn -> point_form(chain, actor) end)
      |> Map.put_new_lazy(:series, fn -> series_form(chain, actor) end)
      |> Map.put_new_lazy(:reference, fn -> reference_form(chain, actor) end)
      |> Map.put_new_lazy(:link, fn -> link_form(chain, actor) end)

    assign(socket, :forms, forms)
  end

  # The node open on the Timeline; its forms are made afresh for another.
  defp select(%{assigns: %{node_id: node_id}} = socket, node_id), do: socket

  defp select(socket, node_id) do
    socket
    |> assign(:node_id, node_id)
    |> update(:forms, &Map.drop(&1, [:node, :source]))
    |> node_forms()
  end

  # The open node's forms, made again on the node as it now is: its own, and for
  # evidence, a source to add; none when the node is gone.
  defp node_forms(
         %{assigns: %{node_id: node_id, actor: actor, chain: %Read{value: %Chain{} = chain}}} =
           socket
       )
       when is_binary(node_id) do
    case Enum.find(chain.nodes, &(&1.id == node_id)) do
      nil ->
        update(socket, :forms, &Map.drop(&1, [:node, :source]))

      %{kind: :evidence} = node ->
        update(socket, :forms, fn forms ->
          forms
          |> Map.put(:node, node_form(node, forms[:node], actor))
          |> Map.put(:source, source_form(node, forms[:source], actor))
        end)

      node ->
        update(socket, :forms, &Map.put(&1, :node, node_form(node, &1[:node], actor)))
    end
  end

  defp node_forms(socket), do: socket

  defp node_form(node, typed, actor),
    do:
      kept(
        typed,
        Research.form_to_edit_node(node,
          actor: actor,
          as: "node",
          warn_on_unhandled_errors?: false
        )
      )

  defp source_form(_node, %Phoenix.HTML.Form{} = typed, _actor), do: typed

  defp source_form(node, nil, actor) do
    node.id
    |> Research.form_to_add_citation(actor: actor, as: "source", warn_on_unhandled_errors?: false)
    |> to_form()
  end

  # A form made on the chain or node as it is now, with each field the person
  # changed in the one it replaces; a field they left shows the value it has now.
  defp kept(%Phoenix.HTML.Form{source: %{changed?: true} = typed}, form),
    do: form |> AshPhoenix.Form.validate(typed_changes(typed)) |> to_form()

  defp kept(_untouched, form), do: to_form(form)

  defp typed_changes(%{params: params, data: data}) do
    fields =
      for field <- Map.keys(data), is_atom(field), into: %{}, do: {Atom.to_string(field), field}

    Map.filter(params, fn {key, value} ->
      case Map.fetch(fields, key) do
        {:ok, field} -> value != shown(Map.get(data, field))
        :error -> false
      end
    end)
  end

  defp shown(nil), do: ""
  defp shown(value), do: to_string(value)

  defp market_form(chain, actor),
    do:
      Research.form_to_tie_chain(chain,
        actor: actor,
        as: "market",
        warn_on_unhandled_errors?: false,
        params: %{"market_id" => chain.market_id}
      )

  defp evidence_form(chain, actor) do
    chain.id
    |> Research.form_to_add_node(
      actor: actor,
      as: "evidence",
      warn_on_unhandled_errors?: false,
      prepare_params: fn params, _phase ->
        url = String.trim(params["url"] || "")
        quote_text = String.trim(params["quote"] || "")

        source =
          %{
            "url" => url,
            "title" => params["title"],
            "first_hand" => params["first_hand"] == "true"
          }
          |> then(&if(quote_text == "", do: &1, else: Map.put(&1, "quote", quote_text)))

        params = Map.put(params, "kind", "evidence")

        if url == "",
          do: Map.delete(params, "sources"),
          else: Map.put(params, "sources", [source])
      end
    )
    |> to_form()
  end

  defp point_form(chain, actor) do
    chain.id
    |> Research.form_to_add_node(
      actor: actor,
      as: "point",
      warn_on_unhandled_errors?: false,
      prepare_params: fn params, _phase -> Map.put(params, "kind", "point") end
    )
    |> to_form()
  end

  # A Series starts today and reads a rise as support until the person says otherwise.
  defp series_form(chain, actor) do
    chain.id
    |> Research.form_to_add_node(
      actor: actor,
      as: "series",
      warn_on_unhandled_errors?: false,
      params: %{"event_on" => Date.to_iso8601(Date.utc_today()), "rise" => "supports"},
      prepare_params: fn params, _phase -> Map.put(params, "kind", "series") end
    )
    |> to_form()
  end

  # A chain's address, its page's link or its bare id; the first id in it names
  # the chain, and text with none names nothing.
  defp reference_form(chain, actor) do
    chain.id
    |> Research.form_to_add_node(
      actor: actor,
      as: "reference",
      warn_on_unhandled_errors?: false,
      prepare_params: fn params, _phase ->
        address = params["address"] || ""

        referenced =
          case Regex.run(
                 ~r/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i,
                 address
               ) do
            [id] -> id
            nil -> String.trim(address)
          end

        params
        |> Map.put("kind", "chain")
        |> Map.put("referenced_chain_id", if(referenced == "", do: nil, else: referenced))
      end
    )
    |> to_form()
  end

  defp link_form(chain, actor) do
    chain.id
    |> Research.form_to_add_link(actor: actor, as: "link", warn_on_unhandled_errors?: false)
    |> to_form()
  end
end
