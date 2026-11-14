defmodule ChainagentWeb.ChainInboxLive do
  @moduledoc """
  A chain's Inbox, for its owner alone (`Chainagent.Research`): the suggestions
  waiting on the chain, then its open disputes, oldest first, to work through top
  to bottom. Each suggestion says what it would add and where, who sent it and
  why, and whether the chain already cites its source or a node it names was
  removed. Each is accepted as sent, accepted after adjusting an evidence
  suggestion's title, date and placement, or dismissed with an optional reason.
  Each dispute says what it disputes, its source, who sent it and why; it is
  accepted, its source landing as evidence against what it disputes with the
  title and date given here, or replied to with a line and, if the owner likes,
  an evidence node of the chain that answers it.

  An answer is sent at the revision the page shows. One the chain's rules refuse,
  or that meets a newer revision, is answered beside the item, which stays; one
  already answered elsewhere leaves. An answered item leaves the list and the
  keyboard's place moves to the one that took its place: J and K move between
  items, A accepts, D opens the dismissing reason and R the reply (`.InboxKeys`).

  The chain, its suggestions and its disputes are read for the page, after each
  answer, and each time the shell says the chain changed anywhere
  (`Chainagent.Research.Chain.topic/1`).
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.{Chain, Conflict, Refused, Settled}
  alias ChainagentWeb.Components.{ChainParts, Shell}
  alias ChainagentWeb.FormErrors
  alias ChainagentWeb.Live.Session
  alias ChainagentWeb.Read
  alias Regent.Primitives

  @load [:source, :suggester, :already_here, :target_removed]
  @dispute_load [:source, :disputer]
  @kinds %{evidence: "Evidence", source: "Source", link: "Link"}
  @forms %{"adjust" => :adjust, "dismiss" => :dismiss, "accept" => :accept, "reply" => :reply}
  @settled "Already answered."
  @failed "That couldn’t be saved. Try again."

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(
       actor: nil,
       chain_id: nil,
       shown: :nobody,
       chain: %Read{},
       suggestions: %Read{},
       disputes: %Read{},
       # The item whose own form is open: `{suggestion_id, :adjust | :dismiss}`
       # or `{dispute_id, :accept | :reply}`.
       open: nil,
       form: nil,
       # What the page answered each item's last press with.
       said: %{}
     )}
  end

  @impl true
  def update(%{changed: true}, socket), do: {:ok, reload(socket)}

  # The shell renders this with every update of its own, so the chain is read
  # again only for a different person or chain.
  def update(%{id: id, lease: lease, account: account, chain_id: chain_id}, socket) do
    actor = account && Human.for_account(account)
    socket = assign(socket, id: id, lease: lease, actor: actor, chain_id: chain_id)

    if socket.assigns.shown == {actor, chain_id},
      do: {:ok, socket},
      else:
        {:ok,
         socket
         |> assign(shown: {actor, chain_id}, open: nil, form: nil, said: %{})
         |> reload()}
  end

  # A press on an item that left the list since the page last drew it, answered
  # elsewhere, finds nothing to answer.
  @impl true
  def handle_event("accept", %{"id" => id}, socket) do
    case find(socket, id) do
      nil ->
        {:noreply, socket}

      suggestion ->
        {:noreply, answer(socket, id, &Research.accept_suggestion(suggestion, &1, actor: &2))}
    end
  end

  def handle_event("open", %{"id" => id, "form" => form}, socket) do
    what = Map.fetch!(@forms, form)

    case find(socket, id) do
      nil ->
        {:noreply, socket}

      item ->
        {:noreply,
         socket
         |> assign(open: {id, what}, form: form(what, item, socket.assigns.actor))
         |> said(id, nil)}
    end
  end

  def handle_event("close", _params, socket),
    do: {:noreply, assign(socket, open: nil, form: nil)}

  def handle_event("validate", %{"answer" => params}, %{assigns: %{open: {_id, what}}} = socket),
    do:
      {:noreply,
       assign(
         socket,
         :form,
         AshPhoenix.Form.validate(socket.assigns.form, sent(what, params, socket))
       )}

  def handle_event("submit", %{"answer" => params}, %{assigns: %{open: {id, what}}} = socket) do
    case AshPhoenix.Form.submit(socket.assigns.form, params: sent(what, params, socket)) do
      {:ok, _answered} ->
        {:noreply, socket |> assign(open: nil, form: nil) |> said(id, nil) |> reload()}

      {:error, form} ->
        socket = assign(socket, :form, form)
        {:noreply, refused(socket, id, form |> raw_errors() |> refusal(), form)}
    end
  end

  # The account as it reads now, before each event (`Session.check_component_lease/2`).
  defp take_account(socket, account), do: assign(socket, :actor, Human.for_account(account))

  @impl true
  def render(%{actor: nil} = assigns) do
    ~H"""
    <article id="chain-inbox-page" class="account-page">
      <.page_head title="Inbox" />
      <.signed_out id="chain-inbox-signed-out">Sign in to answer suggestions.</.signed_out>
    </article>
    """
  end

  def render(%{chain: %Read{value: %Chain{} = chain}} = assigns) do
    assigns =
      assign(assigns,
        shown_chain: chain,
        nodes: Map.new(chain.nodes, &{&1.id, &1}),
        ordered: for(plane <- chain.planes, id <- plane.node_ids, do: id),
        listed: assigns.suggestions.value || []
      )

    ~H"""
    <article id="chain-inbox-page" class="chain-edit chain-inbox">
      <script :type={Phoenix.LiveView.ColocatedHook} name=".InboxKeys">
        // The Inbox by keyboard: J and K move between items, A accepts the one
        // in focus, D opens its reason for dismissing and Escape closes an item's
        // open form. A and D act only on an item in focus. Other keys typed into
        // a field, or held with a modifier, are left alone. An item that leaves while the focus is on it gives its place
        // to the one now there, or to the last.
        const items = el => [...el.querySelectorAll("[data-inbox-item]")]
        export default {
          mounted() {
            this.at = 0
            this.el.addEventListener("focusin", event => {
              const item = event.target.closest("[data-inbox-item]")
              if (item) this.at = items(this.el).indexOf(item)
            })
            this.onKey = event => {
              if (event.metaKey || event.ctrlKey || event.altKey || event.defaultPrevented) return
              const all = items(this.el)
              const current = all.indexOf(document.activeElement?.closest("[data-inbox-item]"))
              if (event.key === "Escape" && current !== -1) {
                all[current].querySelector("[data-inbox-cancel]")?.click()
                all[current].focus()
                return
              }
              if (all.length === 0 || event.target.closest("input, textarea, select, [contenteditable]")) return
              const here = current === -1 ? Math.min(this.at, all.length - 1) : current
              const press = name => all[current].querySelector(`[data-inbox-${name}]`)?.click()
              const key = event.key.toLowerCase()
              if (key === "j") this.focus(all, current === -1 ? here : here + 1)
              else if (key === "k") this.focus(all, current === -1 ? here : here - 1)
              else if (key === "a" && current !== -1) press("accept")
              else if (key === "d" && current !== -1) press("dismiss")
              else return
              event.preventDefault()
            }
            window.addEventListener("keydown", this.onKey)
          },
          beforeUpdate() {
            this.inside = this.el.contains(document.activeElement)
          },
          updated() {
            const all = items(this.el)
            if (this.inside && all.length > 0 && !this.el.contains(document.activeElement))
              this.focus(all, this.at)
          },
          destroyed() {
            window.removeEventListener("keydown", this.onKey)
          },
          focus(all, index) {
            this.at = Math.max(0, Math.min(index, all.length - 1))
            all[this.at].focus({preventScroll: true})
            all[this.at].scrollIntoView({block: "nearest"})
          }
        }
      </script>

      <.page_head title="Inbox">
        <:actions>
          <ChainParts.link_button
            id="chain-inbox-edit"
            navigate={~p"/app/chains/#{@shown_chain.id}/edit"}
          >
            Edit
          </ChainParts.link_button>
        </:actions>
      </.page_head>

      <p class="chain-meta">
        <.link navigate={~p"/chains/#{@shown_chain.id}"} class="chain-meta__title">
          {@shown_chain.title}
        </.link>
        <Primitives.status :if={@shown_chain.visibility == :private}>Private</Primitives.status>
        <span>Revision <Primitives.figure value={Integer.to_string(@shown_chain.revision)} /></span>
      </p>

      <Primitives.notice
        :if={@chain.state == :stale or @suggestions.state in [:error, :stale]}
        tone="error"
      >
        The latest suggestions couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>

      <ChainagentWeb.LiveConnection.offline
        id="chain-inbox-offline"
        controls="#chain-inbox-page fieldset.chain-form__actions"
      />

      <section id="chain-suggestions" class="chain-panel" aria-labelledby="chain-suggestions-title">
        <div class="inbox-head">
          <h2 id="chain-suggestions-title">Suggestions</h2>
          <Primitives.figure
            id="chain-suggestions-count"
            value={Integer.to_string(@shown_chain.open_suggestion_count)}
          />
        </div>
        <p :if={@listed != []} class="inbox-keys" aria-hidden="true">
          <kbd>J</kbd> <kbd>K</kbd> Move <kbd>A</kbd> Accept <kbd>D</kbd> Dismiss
        </p>
        <Primitives.empty_state
          :if={@suggestions.state == :empty}
          id="chain-suggestions-empty"
          title="Nothing waiting"
        />
        <ol id="inbox-suggestions" class="inbox-list" phx-hook=".InboxKeys">
          <li
            :for={suggestion <- @listed}
            id={"suggestion-#{suggestion.id}"}
            class="inbox-item"
            tabindex="-1"
            data-inbox-item
            aria-labelledby={"suggestion-#{suggestion.id}-title"}
          >
            <.item
              suggestion={suggestion}
              nodes={@nodes}
              ordered={@ordered}
              open={open_on(@open, suggestion.id)}
              form={@form}
              said={@said[suggestion.id]}
              myself={@myself}
            />
          </li>
        </ol>
      </section>
    </article>
    """
  end

  def render(assigns) do
    ~H"""
    <article id="chain-inbox-page" class="account-page">
      <.page_head title="Inbox" />
      <Primitives.notice :if={@chain.state == :error} tone="error">
        This chain couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>
      <Primitives.empty_state
        :if={@chain.state == :empty}
        id="chain-inbox-gone"
        title="Not available"
      />
    </article>
    """
  end

  attr :suggestion, :map, required: true
  attr :nodes, :map, required: true
  attr :ordered, :list, required: true
  attr :open, :atom, required: true, doc: "the item's own form open now: :adjust, :dismiss or nil"
  attr :form, :any, required: true
  attr :said, :string, required: true
  attr :myself, :any, required: true

  # One suggestion: what it would add and where, why and from whom, and its answers.
  defp item(assigns) do
    ~H"""
    <div class="inbox-item__head">
      <Primitives.status>{Map.fetch!(kinds(), @suggestion.kind)}</Primitives.status>
      <Primitives.status :if={@suggestion.already_here} tone="info">Already here</Primitives.status>
      <Primitives.status :if={@suggestion.target_removed} tone="warning">Removed</Primitives.status>
    </div>
    <h3 id={"suggestion-#{@suggestion.id}-title"} class="inbox-item__title">
      {title(@suggestion, @nodes)}
    </h3>
    <dl class="chain-facts inbox-item__facts">
      <div :if={@suggestion.kind == :evidence and @suggestion.event_on}>
        <dt>Date</dt>
        <dd>{ChainParts.date(@suggestion.event_on)}</dd>
      </div>
      <div :if={@suggestion.kind == :source}>
        <dt>For</dt>
        <dd>{node_name(@nodes, @suggestion.node_id)}</dd>
      </div>
      <div :if={@suggestion.kind == :evidence and @suggestion.to_node_id}>
        <dt>{ChainParts.leaving(@suggestion.relation)}</dt>
        <dd>{node_name(@nodes, @suggestion.to_node_id)}</dd>
      </div>
    </dl>
    <p :if={@suggestion.source} class="chain-source">
      <a href={@suggestion.source.url} target="_blank" rel="noopener noreferrer">
        {@suggestion.source.title}
      </a>
      <span class="chain-source__note">{ChainParts.publisher(@suggestion.source)}</span>
      <Primitives.status :if={@suggestion.first_hand} tone="info">First-hand</Primitives.status>
    </p>
    <p :if={@suggestion.comment} class="chain-node__comment">{@suggestion.comment}</p>
    <blockquote class="inbox-item__reason">{@suggestion.reason}</blockquote>
    <p class="inbox-item__from">
      <span class="chain-owner">
        <Shell.person_name id={"suggestion-#{@suggestion.id}-from"} person={@suggestion.suggester} />
      </span>
      <span>{ChainParts.date(DateTime.to_date(@suggestion.inserted_at))}</span>
    </p>

    <fieldset
      :if={is_nil(@open)}
      id={"suggestion-#{@suggestion.id}-actions"}
      class="chain-form__actions"
    >
      <Primitives.button
        :if={not @suggestion.target_removed}
        type="button"
        data-inbox-accept
        phx-click="accept"
        phx-value-id={@suggestion.id}
        phx-target={@myself}
        phx-disable-with="Accepting…"
      >
        Accept
      </Primitives.button>
      <Primitives.button
        :if={@suggestion.kind == :evidence and not @suggestion.target_removed}
        type="button"
        variant="secondary"
        arrow={false}
        phx-click="open"
        phx-value-id={@suggestion.id}
        phx-value-form="adjust"
        phx-target={@myself}
      >
        Adjust
      </Primitives.button>
      <Primitives.button
        type="button"
        variant="quiet"
        arrow={false}
        data-inbox-dismiss
        phx-click="open"
        phx-value-id={@suggestion.id}
        phx-value-form="dismiss"
        phx-target={@myself}
      >
        Dismiss
      </Primitives.button>
    </fieldset>

    <.form
      :if={@open == :adjust}
      for={@form}
      id={"suggestion-#{@suggestion.id}-adjust"}
      class="chain-form inbox-item__form"
      phx-change="validate"
      phx-submit="submit"
      phx-target={@myself}
    >
      <.field
        form={@form}
        field={:title}
        id={"suggestion-#{@suggestion.id}-title-field"}
        label="Title"
      />
      <.field
        form={@form}
        field={:event_on}
        id={"suggestion-#{@suggestion.id}-date"}
        label="Date"
        type="date"
      />
      <Primitives.field
        :let={field}
        id={"suggestion-#{@suggestion.id}-place"}
        label="Links to"
        errors={FormErrors.messages(@form[:to_node_id])}
      >
        <select id={field.id} name={@form[:to_node_id].name} aria-describedby={field.described_by}>
          <option value="">None</option>
          <option
            :for={id <- @ordered}
            value={id}
            selected={to_string(@form[:to_node_id].value) == id}
          >
            {node_name(@nodes, id)}
          </option>
        </select>
      </Primitives.field>
      <Primitives.field
        :let={field}
        id={"suggestion-#{@suggestion.id}-relation"}
        label="Relation"
        errors={FormErrors.messages(@form[:relation])}
      >
        <select id={field.id} name={@form[:relation].name} aria-describedby={field.described_by}>
          <option
            :for={{label, relation} <- ChainParts.relations()}
            value={relation}
            selected={to_string(@form[:relation].value) == to_string(relation)}
          >
            {label}
          </option>
        </select>
      </Primitives.field>
      <fieldset class="chain-form__actions">
        <Primitives.button type="submit" data-inbox-accept phx-disable-with="Accepting…">
          Accept
        </Primitives.button>
        <Primitives.button
          type="button"
          variant="quiet"
          arrow={false}
          data-inbox-cancel
          phx-click="close"
          phx-target={@myself}
        >
          Cancel
        </Primitives.button>
      </fieldset>
    </.form>

    <.form
      :if={@open == :dismiss}
      for={@form}
      id={"suggestion-#{@suggestion.id}-dismiss"}
      class="chain-form inbox-item__form"
      phx-change="validate"
      phx-submit="submit"
      phx-target={@myself}
    >
      <Primitives.field
        :let={field}
        id={"suggestion-#{@suggestion.id}-answer"}
        label="Reason"
        errors={FormErrors.messages(@form[:answer])}
      >
        <input
          id={field.id}
          name={@form[:answer].name}
          value={@form[:answer].value}
          maxlength="300"
          autocomplete="off"
          phx-mounted={JS.focus()}
          aria-invalid={field.aria_invalid}
          aria-describedby={field.described_by}
        />
      </Primitives.field>
      <fieldset class="chain-form__actions">
        <Primitives.button type="submit" phx-disable-with="Dismissing…">Dismiss</Primitives.button>
        <Primitives.button
          type="button"
          variant="quiet"
          arrow={false}
          data-inbox-cancel
          phx-click="close"
          phx-target={@myself}
        >
          Cancel
        </Primitives.button>
      </fieldset>
    </.form>

    <div id={"suggestion-#{@suggestion.id}-said"} class="rg-field-errors" aria-live="polite">
      <p :if={@said}>{@said}</p>
    </div>
    """
  end

  attr :form, :any, required: true
  attr :field, :atom, required: true
  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :type, :string, default: "text"

  defp field(assigns) do
    ~H"""
    <Primitives.field :let={field} id={@id} label={@label} errors={FormErrors.messages(@form[@field])}>
      <input
        id={field.id}
        type={@type}
        name={@form[@field].name}
        value={@form[@field].value}
        autocomplete="off"
        phx-debounce="blur"
        aria-invalid={field.aria_invalid}
        aria-describedby={field.described_by}
      />
    </Primitives.field>
    """
  end

  defp kinds, do: @kinds

  defp open_on({id, what}, id), do: what
  defp open_on(_open, _id), do: nil

  # What a suggestion would add, in a line.
  defp title(%{kind: :link} = suggestion, nodes),
    do:
      "#{node_name(nodes, suggestion.from_node_id)} · #{ChainParts.leaving(suggestion.relation)} · " <>
        node_name(nodes, suggestion.to_node_id)

  defp title(suggestion, _nodes), do: suggestion.title

  defp node_name(nodes, id) do
    case Map.fetch(nodes, id) do
      {:ok, node} -> ChainParts.label(node)
      :error -> "Removed"
    end
  end

  defp find(%{assigns: %{suggestions: %Read{value: suggestions}}}, id),
    do: Enum.find(List.wrap(suggestions), &(&1.id == id))

  defp form(:adjust, suggestion, actor),
    do: to_form(Research.form_to_accept_suggestion(suggestion, actor: actor, as: "answer"))

  defp form(:dismiss, suggestion, actor),
    do: to_form(Research.form_to_dismiss_suggestion(suggestion, actor: actor, as: "answer"))

  # An adjusted accept is sent at the revision the page shows; no node to link to
  # takes no relation either.
  defp sent(:adjust, params, %{assigns: %{chain: %Read{value: %Chain{revision: revision}}}}) do
    params = Map.put(params, "expected_revision", revision)

    if params["to_node_id"] == "", do: Map.put(params, "relation", ""), else: params
  end

  defp sent(:dismiss, params, _socket), do: params

  # Sends one answer at the revision the page shows.
  defp answer(
         %{assigns: %{actor: actor, chain: %Read{value: %Chain{revision: revision}}}} = socket,
         id,
         send
       ) do
    case send.(%{expected_revision: revision}, actor) do
      {:ok, _answered} -> socket |> said(id, nil) |> reload()
      {:error, error} -> refused(socket, id, refusal(error))
    end
  end

  defp refused(socket, id, refusal, form \\ nil)

  defp refused(socket, id, :conflict, _form),
    do: socket |> said(id, ChainParts.conflict()) |> reload()

  defp refused(socket, id, :settled, _form), do: socket |> said(id, @settled) |> reload()

  defp refused(socket, id, nil, form) do
    shown? = form != nil and AshPhoenix.Form.errors(form, for_path: :all) != %{}
    said(socket, id, if(shown?, do: nil, else: @failed))
  end

  defp refused(socket, id, code, _form), do: said(socket, id, ChainParts.refusal(code) || @failed)

  defp said(socket, id, words), do: update(socket, :said, &Map.put(&1, id, words))

  # The first of the domain's own refusals among `errors`, at any depth.
  defp refusal(errors) do
    errors
    |> List.wrap()
    |> Enum.find_value(fn
      %Conflict{} -> :conflict
      %Settled{} -> :settled
      %Refused{code: code} -> code
      %{errors: inner} -> refusal(inner)
      _other -> nil
    end)
  end

  defp raw_errors(form),
    do: form |> AshPhoenix.Form.raw_errors(for_path: :all) |> Map.values() |> List.flatten()

  # Reads the chain and its open suggestions; an item whose own form is open
  # keeps it while it is still there.
  defp reload(%{assigns: %{actor: nil}} = socket), do: socket

  defp reload(%{assigns: %{actor: actor, chain_id: id}} = socket) do
    owner = {id, actor.human_account_id}

    socket
    |> Read.now(:chain, owner, fn ->
      Research.get_chain_for_display(id, actor: actor, load: [:open_suggestion_count])
    end)
    |> Read.now(:suggestions, owner, fn ->
      with {:ok, page} <-
             Research.list_open_suggestions(id, actor: actor, page: [limit: 50], load: @load),
           do: {:ok, page.results}
    end)
    |> keep_open()
  end

  defp keep_open(
         %{assigns: %{open: {id, _what}, suggestions: %Read{value: [_ | _] = listed}}} = socket
       ) do
    if Enum.any?(listed, &(&1.id == id)), do: socket, else: assign(socket, open: nil, form: nil)
  end

  defp keep_open(socket), do: assign(socket, open: nil, form: nil)
end
