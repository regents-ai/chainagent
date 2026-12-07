defmodule ChainagentWeb.MyChainsLive do
  @moduledoc """
  Chains: the signed-in person's own chains (`Chainagent.Research`), private and
  public, most recently changed first, each with its editor and how many
  attached chains support and dispute its claim, and the form that starts a new
  one, which then opens in its editor. The list is read once for the person, and
  "More" adds the next page under the ones on screen.
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias ChainagentWeb.ChainDraft
  alias ChainagentWeb.Components.ChainParts
  alias ChainagentWeb.FormErrors
  alias ChainagentWeb.Live.Session
  alias ChainagentWeb.Read
  alias Regent.Primitives

  @page 24
  @tile [:first_on, :last_on, :source_count, :supporting_count, :disputing_count]

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(
       actor: nil,
       shown: :nobody,
       chains: %Read{},
       form: nil,
       draft: ChainDraft.start("eth"),
       composer_version: 0
     )}
  end

  # The person or a paired agent created or changed a chain: reload from page 1.
  @impl true
  def update(%{chains_changed: true}, socket),
    do: {:ok, socket |> Read.clear(:chains) |> read(nil)}

  # The shell renders this with every update of its own, so the list and the
  # form are made again only for a different person.
  def update(%{id: id, lease: lease, account: account}, socket) do
    actor = account && Human.for_account(account)
    socket = assign(socket, id: id, lease: lease, actor: actor)

    if socket.assigns.shown == actor,
      do: {:ok, socket},
      else:
        {:ok, socket |> assign(:shown, actor) |> Read.clear(:chains) |> read(nil) |> new_form()}
  end

  @impl true
  def handle_event("template", %{"template" => id}, socket)
      when id in ["eth", "rates", "blank"] do
    {:noreply,
     socket |> assign(:draft, ChainDraft.start(id)) |> update(:composer_version, &(&1 + 1))}
  end

  def handle_event("draft", %{"draft" => fields}, socket),
    do: {:noreply, update(socket, :draft, &ChainDraft.edit(&1, fields))}

  def handle_event("add_node", %{"node" => fields}, socket),
    do:
      {:noreply,
       socket
       |> update(:draft, &ChainDraft.add(&1, fields))
       |> update(:composer_version, &(&1 + 1))}

  def handle_event("toggle_node", %{"id" => id}, socket),
    do: {:noreply, update(socket, :draft, &ChainDraft.toggle(&1, id))}

  def handle_event(event, _params, %{assigns: %{actor: nil}} = socket)
      when event in ["validate", "create"], do: {:noreply, socket}

  def handle_event("validate", %{"chain" => params}, socket),
    do: {:noreply, assign(socket, :form, AshPhoenix.Form.validate(socket.assigns.form, params))}

  def handle_event("create", %{"chain" => params}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.form, params: params) do
      {:ok, chain} -> {:noreply, push_patch(socket, to: ~p"/app/chains/#{chain.id}/edit")}
      {:error, form} -> {:noreply, assign(socket, :form, form)}
    end
  end

  def handle_event("more", _params, %{assigns: %{chains: %Read{value: {_shown, more}}}} = socket),
    do: {:noreply, read(socket, more)}

  # The account as it reads now, before each event (`Session.check_component_lease/2`).
  defp take_account(socket, account), do: assign(socket, :actor, Human.for_account(account))

  @impl true
  def render(assigns) do
    {shown, more} = assigns.chains.value || {[], nil}
    assigns = assign(assigns, shown: shown, more: more, fields: ChainDraft.fields(assigns.draft))

    ~H"""
    <article id="my-chains-page" class="account-page board-page chain-studio-page">
      <.page_head title="New Cause & Effect Chain" />
      <ol class="chain-workflow" aria-label="Cause & Effect Chain workflow">
        <li>
          <h2>1. Claim &amp; Evidence</h2>
          <p>
            Collect links from the Input Lake or add facts, signals and priors.
          </p>
        </li>
        <li>
          <h2>2. Cause &amp; Effect Chain</h2>
          <p>Link the evidence on a dated timeline, then publish a C&amp;E Chain page.</p>
        </li>
        <li>
          <h2>3. Board &amp; Buzz</h2>
          <p>
            Graduate to a paper Take on <.link navigate={~p"/board"}>Board</.link>
            and debate forks on <.link navigate={~p"/buzz"}>Buzz</.link>.
          </p>
        </li>
      </ol>

      <section :if={is_nil(@actor)} id="chain-new" class="chain-studio" aria-labelledby="studio-title">
        <div class="chain-studio__edit">
          <h2 id="studio-title">Draft a Cause &amp; Effect Chain</h2>
          <fieldset class="chain-studio__templates">
            <legend>Starter templates</legend>
            <button
              :for={{id, label} <- ChainDraft.templates()}
              type="button"
              phx-click="template"
              phx-value-template={id}
              phx-target={@myself}
              aria-pressed={to_string(@draft.template == id)}
            >{label}</button>
          </fieldset>
          <form
            id="chain-draft-form"
            class="chain-form"
            phx-change="draft"
            phx-submit="draft"
            phx-target={@myself}
          >
            <div class="chain-studio__fields">
              <Primitives.field :let={field} id="draft-title" label="Title">
                <input
                  id={field.id}
                  name="draft[title]"
                  value={@draft.title}
                  maxlength="200"
                  placeholder="Name your C&E Chain"
                />
              </Primitives.field>
              <Primitives.field :let={field} id="draft-mode" label="Mode">
                <select name="draft[mode]" id={field.id}>
                  <option
                    :for={mode <- ChainDraft.modes()}
                    value={mode}
                    selected={mode == @draft.mode}
                  >
                    {String.capitalize(mode)}
                  </option>
                </select>
              </Primitives.field>
            </div>
            <Primitives.field :let={field} id="draft-claim" label="Claim">
              <input
                id={field.id}
                name="draft[claim]"
                value={@draft.claim}
                maxlength="300"
                placeholder="What do you think the evidence shows?"
              />
            </Primitives.field>
          </form>
          <section class="chain-studio__evidence" aria-labelledby="draft-evidence">
            <header class="chain-studio__evidence-head">
              <h3 id="draft-evidence">Evidence outline</h3>
              <.link navigate={~p"/lake"}>Input Lake</.link>
            </header>
            <ul :if={@draft.nodes != []} class="chain-studio__nodes">
              <li :for={node <- @draft.nodes}>
                <button
                  id={"draft-node-#{node.id}"}
                  type="button"
                  aria-pressed={to_string(node.included)}
                  phx-click="toggle_node"
                  phx-value-id={node.id}
                  phx-target={@myself}
                >
                  <span class="chain-studio__kind">{node.kind}</span>
                  <span>{node.text}</span>
                  <span aria-hidden="true">{if node.included, do: "✓", else: "+"}</span>
                </button>
              </li>
            </ul>
            <form
              :if={!ChainDraft.full?(@draft)}
              id={"draft-node-form-#{@composer_version}"}
              class="chain-studio__composer"
              phx-submit="add_node"
              phx-target={@myself}
            >
              <select name="node[kind]" aria-label="Evidence kind">
                <option :for={kind <- ChainDraft.kinds()} value={kind}>{kind}</option>
              </select>
              <input
                name="node[text]"
                aria-label="New evidence note"
                maxlength="180"
                required
                placeholder="Add an evidence note"
              />
              <Primitives.button type="submit" variant="secondary" arrow={false}>Add</Primitives.button>
            </form>
            <p :if={ChainDraft.full?(@draft)}>This outline holds 20 notes.</p>
          </section>
        </div>
        <aside id="chain-draft-preview" class="draft-preview" aria-labelledby="preview-title">
          <header>
            <h2 id="preview-title">Destination preview</h2>
            <.link navigate={~p"/explore"}>Public C&amp;E Chains</.link>
          </header>
          <article class="draft-preview__card">
            <p class="draft-preview__mode">{String.capitalize(@draft.mode)}</p>
            <h3 class="chain-tile__claim">
              {if String.trim(@draft.claim) == "", do: "Your claim appears here", else: @draft.claim}
            </h3>
            <p class="chain-tile__title">
              {if String.trim(@draft.title) == "", do: "Untitled C&E Chain", else: @draft.title}
            </p>
            <p class="draft-preview__path">After publishing · <code>/chains/:id</code></p>
          </article>
          <details :if={@fields["description"] != ""} class="draft-preview__outline">
            <summary>{Enum.count(@draft.nodes, & &1.included)} included in the outline</summary>
            <p>{@fields["description"]}</p>
          </details>
          <div class="draft-preview__destinations">
            <.link navigate={~p"/board"}><span>Board</span> Publish a paper Take</.link>
            <.link navigate={~p"/buzz"}><span>Buzz</span> Discuss a competing claim</.link>
          </div>
          <div class="draft-preview__save">
            <Primitives.button
              id="draft-sign-in"
              type="button"
              data-account-target="sign-in"
              phx-hook=".DraftHandoff"
              data-outline={@fields["description"]}
            >
              Sign in to save &amp; publish
            </Primitives.button>
            <fieldset
              class="draft-preview__copy"
              disabled={String.trim(@draft.title) == "" or String.trim(@draft.claim) == ""}
            >
              <Primitives.copy_button
                id="draft-copy-request"
                aria-describedby="draft-request-support"
                text={ChainDraft.request_template(@fields, @draft.operation_id)}
              >
                Copy request template
              </Primitives.copy_button>
            </fieldset>
          </div>
          <p class="draft-preview__note">
            Included notes carry into your draft C&amp;E Chain when you sign in.
            <span id="draft-request-support">Give the template to a Chainagent client that can sign the request.</span>
          </p>
        </aside>
      </section>

      <section :if={@actor} id="chain-new" class="account-panel" aria-labelledby="chain-new-title">
        <h2 id="chain-new-title">Create a Cause &amp; Effect Chain</h2>
        <.form
          for={@form}
          id="chain-new-form"
          phx-hook=".DraftHandoff"
          class="chain-form"
          phx-change="validate"
          phx-submit="create"
          phx-target={@myself}
        >
          <Primitives.field
            :let={field}
            id="chain-new-title-field"
            label="Title"
            errors={FormErrors.messages(@form[:title])}
          >
            <input
              id={field.id}
              name={@form[:title].name}
              value={@form[:title].value}
              maxlength="200"
              autocomplete="off"
              phx-debounce="blur"
              aria-invalid={field.aria_invalid}
              aria-describedby={field.described_by}
            />
          </Primitives.field>
          <Primitives.field
            :let={field}
            id="chain-new-claim"
            label="Claim"
            errors={FormErrors.messages(@form[:claim])}
          >
            <input
              id={field.id}
              name={@form[:claim].name}
              value={@form[:claim].value}
              maxlength="300"
              autocomplete="off"
              phx-debounce="blur"
              aria-invalid={field.aria_invalid}
              aria-describedby={field.described_by}
            />
          </Primitives.field>
          <Primitives.field :let={field} id="chain-new-mode" label="Mode">
            <select name={@form[:mode].name} id={field.id}>
              <option
                :for={mode <- ChainDraft.modes()}
                value={mode}
                selected={mode == to_string(@form[:mode].value || "reporting")}
              >
                {String.capitalize(mode)}
              </option>
            </select>
          </Primitives.field>
          <Primitives.field
            :let={field}
            :if={@form[:description].value not in [nil, ""]}
            id="chain-new-outline"
            label="Evidence outline"
          >
            <textarea id={field.id} name={@form[:description].name} maxlength="5000" rows="3">{@form[:description].value}</textarea>
          </Primitives.field>
          <ChainagentWeb.LiveConnection.offline id="chain-new-offline" controls="#chain-new-actions" />
          <fieldset id="chain-new-actions" class="chain-form__actions">
            <Primitives.button type="submit" phx-disable-with="Creating…">Create</Primitives.button>
          </fieldset>
        </.form>
      </section>

      <section id="my-chains" class="chain-section" aria-labelledby="my-chains-title">
        <h2 id="my-chains-title">Edit Existing C&amp;E Chains</h2>
        <section :if={is_nil(@actor)} class="board-card my-chains-signed-out">
          <p>Sign in to open and edit Cause &amp; Effect Chains you have already started.</p>
          <div class="private-preview__actions">
            <Primitives.button type="button" data-account-target="sign-in">Sign in</Primitives.button>
            <.link navigate={~p"/explore"}>Back to Explore</.link>
          </div>
        </section>
        <Primitives.notice :if={not is_nil(@actor) and @chains.state in [:error, :stale]} tone="error">
          Saved C&amp;E Chains couldn’t be loaded. Refresh the page to try again.
        </Primitives.notice>
        <Primitives.empty_state
          :if={not is_nil(@actor) and @chains.state == :ready and @shown == []}
          id="my-chains-empty"
          title="No C&E Chains"
        />
        <ul :if={not is_nil(@actor) and @shown != []} id="my-chains-list" class="chain-tiles">
          <li :for={chain <- @shown}>
            <ChainParts.tile id={"mine-#{chain.id}"} chain={chain} href={~p"/chains/#{chain.id}"}>
              <:meta>
                <Primitives.status>{visibility(chain.visibility)}</Primitives.status>
                <ChainParts.standing id={"mine-#{chain.id}"} chain={chain} />
                <.link navigate={~p"/app/chains/#{chain.id}/edit"} class="chain-tile__edit">
                  Edit
                </.link>
              </:meta>
            </ChainParts.tile>
          </li>
        </ul>
        <div :if={not is_nil(@actor) and not is_nil(@more)} class="chain-more">
          <Primitives.button
            id="my-chains-more"
            type="button"
            variant="secondary"
            phx-click="more"
            phx-target={@myself}
            phx-disable-with="Loading…"
          >
            More
          </Primitives.button>
        </div>
      </section>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".DraftHandoff">
        export default {
          mounted() {
            const key = "chainagent:pending-chain"
            if (this.el.id === "draft-sign-in") {
              this.el.addEventListener("click", () => {
                const draft = new FormData(document.getElementById("chain-draft-form"))
                const chain = {title: draft.get("draft[title]"), claim: draft.get("draft[claim]"),
                  mode: draft.get("draft[mode]"), description: this.el.dataset.outline}
                try { sessionStorage.setItem(key, JSON.stringify({chain, at: Date.now()})) } catch {}
              })
            } else {
              try {
                const pending = JSON.parse(sessionStorage.getItem(key))
                sessionStorage.removeItem(key)
                if (pending && Date.now() - pending.at < 30 * 60 * 1000) {
                  this.pushEventTo(this.el, "validate", {chain: pending.chain})
                }
              } catch {}
            }
          }
        }
      </script>
    </article>
    """
  end

  defp visibility(:private), do: "Draft"
  defp visibility(:public), do: "Published"

  # The person's chains on screen and where the next page starts, nil after the last.
  defp read(%{assigns: %{actor: nil}} = socket, _after), do: socket

  defp read(%{assigns: %{actor: actor}} = socket, after_keyset) do
    {shown, _more} = socket.assigns.chains.value || {[], nil}
    page = if after_keyset, do: [limit: @page, after: after_keyset], else: [limit: @page]

    Read.now(socket, :chains, actor.human_account_id, fn ->
      with {:ok, page} <-
             Research.list_chains_by_owner(actor.human_account_id,
               actor: actor,
               page: page,
               load: @tile
             ) do
        more = if page.more?, do: List.last(page.results).__metadata__.keyset
        {:ok, {shown ++ page.results, more}}
      end
    end)
  end

  defp new_form(%{assigns: %{actor: nil}} = socket), do: assign(socket, :form, nil)

  defp new_form(%{assigns: %{actor: actor}} = socket),
    do: assign(socket, :form, to_form(Research.form_to_create_chain(actor: actor, as: "chain")))
end
