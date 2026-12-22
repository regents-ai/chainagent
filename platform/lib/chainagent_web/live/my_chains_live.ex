defmodule ChainagentWeb.MyChainsLive do
  @moduledoc """
  New Cause & Effect Chain Studio: write any Take in plain English to scaffold a
  Cause & Effect Chain, affected predictions, affected onchain tokens, and watching
  data feeds, save it in one click, or enter title and claim manually. Below it,
  the signed-in person's own C&E Chains, most recently updated first.
  """

  use ChainagentWeb, :live_component

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.TakeScaffold
  alias ChainagentWeb.ChainDraft
  alias ChainagentWeb.Components.{ChainParts, TakeWorkbench}
  alias ChainagentWeb.FormErrors
  alias ChainagentWeb.Live.Session
  alias ChainagentWeb.Read
  alias Regent.Primitives

  @page 24
  @tile [:first_on, :last_on, :source_count, :supporting_count, :disputing_count]

  @impl true
  def mount(socket) do
    default_take = hd(TakeScaffold.starters()).take

    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(
       actor: nil,
       shown: :nobody,
       chains: %Read{},
       form: nil,
       take_text: default_take,
       scaffold: TakeScaffold.draft(default_take),
       excluded_steps: MapSet.new(),
       save_notice: nil
     )}
  end

  @impl true
  def update(%{chains_changed: true}, socket),
    do: {:ok, socket |> Read.clear(:chains) |> read(nil)}

  def update(%{id: id, lease: lease, account: account, question: question}, socket) do
    actor = account && Human.for_account(account)
    socket = assign(socket, id: id, lease: lease, actor: actor)

    socket =
      if question != "" and socket.assigns[:question] != question do
        assign(socket,
          question: question,
          take_text: question,
          scaffold: TakeScaffold.draft(question),
          excluded_steps: MapSet.new()
        )
      else
        assign(socket, :question, question)
      end

    if socket.assigns.shown == actor,
      do: {:ok, socket},
      else:
        {:ok, socket |> assign(:shown, actor) |> Read.clear(:chains) |> read(nil) |> new_form()}
  end

  @impl true
  def handle_event("type_take", %{"take" => text}, socket) do
    clean = String.slice(text, 0, 1000)
    {:noreply, assign(socket, take_text: clean, save_notice: nil)}
  end

  def handle_event("scaffold_take", %{"take" => text}, socket) do
    clean = String.slice(text, 0, 1000)

    if TakeScaffold.normalized_length(clean) < 5 do
      {:noreply,
       assign(socket,
         take_text: clean,
         save_notice: "Write at least a short sentence (5+ characters) to create a C&E Chain."
       )}
    else
      scaffold = TakeScaffold.draft(clean)

      {:noreply,
       socket
       |> assign(
         take_text: clean,
         scaffold: scaffold,
         excluded_steps: MapSet.new(),
         save_notice: nil
       )
       |> push_event("workbench-created", %{id: "studio-workbench"})}
    end
  end

  def handle_event("reset_scaffold_steps", _params, socket),
    do: {:noreply, assign(socket, :excluded_steps, MapSet.new())}

  def handle_event("pick_starter", %{"id" => id}, socket) do
    text = TakeScaffold.starter_text(id)
    scaffold = TakeScaffold.draft(text)

    {:noreply,
     assign(socket,
       take_text: text,
       scaffold: scaffold,
       excluded_steps: MapSet.new(),
       save_notice: nil
     )}
  end

  def handle_event("change_step", %{"operation" => action} = change, socket)
      when action in ["branch", "edit"] do
    draft = TakeScaffold.change_step(socket.assigns.scaffold, change)

    if draft == socket.assigns.scaffold do
      {:noreply, assign(socket, save_notice: "Give the step a title.")}
    else
      {:noreply, assign(socket, scaffold: draft, save_notice: nil)}
    end
  end

  def handle_event("toggle_scaffold_step", %{"id" => id}, socket) do
    excluded = socket.assigns.excluded_steps

    next =
      if MapSet.member?(excluded, id),
        do: MapSet.delete(excluded, id),
        else: MapSet.put(excluded, id)

    {:noreply, assign(socket, :excluded_steps, next)}
  end

  def handle_event("restore_pending_take", %{"take" => text} = pending, socket)
      when is_binary(text) do
    clean = text |> String.trim() |> String.slice(0, 1000)

    if clean == "" do
      {:noreply, socket}
    else
      initial = TakeScaffold.draft(clean)
      scaffold = Enum.reduce(pending["changes"] || [], initial, &TakeScaffold.change_step(&2, &1))

      {:noreply,
       assign(socket,
         take_text: clean,
         scaffold: scaffold,
         excluded_steps: MapSet.new(pending["excluded"] || []),
         save_notice: nil
       )}
    end
  end

  def handle_event("save_scaffold_chain", _params, %{assigns: %{actor: nil}} = socket) do
    {:noreply, assign(socket, :save_notice, "Sign in to save this Cause & Effect Chain.")}
  end

  def handle_event("save_scaffold_chain", _params, %{assigns: %{actor: actor}} = socket) do
    view = TakeScaffold.apply_exclusions(socket.assigns.scaffold, socket.assigns.excluded_steps)

    cond do
      not TakeScaffold.same_input?(socket.assigns.take_text, socket.assigns.scaffold) ->
        {:noreply,
         assign(socket, :save_notice, "Click Create and view first to build this C&E Chain.")}

      view.active_steps == 0 ->
        {:noreply,
         assign(socket, :save_notice, "Keep at least one causal step active before saving.")}

      true ->
        case TakeScaffold.persist_chain(
               socket.assigns.scaffold,
               actor,
               socket.assigns.excluded_steps
             ) do
          {:ok, chain} ->
            {:noreply, push_navigate(socket, to: ~p"/chains/#{chain.id}")}

          {:error, _reason} ->
            {:noreply,
             assign(socket, :save_notice, "That C&E Chain could not be saved. Try again.")}
        end
    end
  end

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

  defp take_account(socket, account), do: assign(socket, :actor, Human.for_account(account))

  @impl true
  def render(assigns) do
    {shown, more} = assigns.chains.value || {[], nil}
    scaffold_view = TakeScaffold.apply_exclusions(assigns.scaffold, assigns.excluded_steps)

    assigns =
      assign(assigns,
        shown: shown,
        more: more,
        scaffold_view: scaffold_view
      )

    ~H"""
    <article
      id="my-chains-page"
      class="account-page board-page chain-studio-page"
      phx-hook=".StudioPendingTake"
      phx-target={@myself}
    >
      <header class="studio-head">
        <div>
          <h1>Build a chain</h1>
        </div>
        <nav aria-label="Research tools">
          <.link navigate={~p"/feed?tab=deck"}>Signal Deck ↗</.link>
          <.link navigate={~p"/watching"}>Watching ↗</.link>
        </nav>
      </header>

      <section id="chain-new" aria-label="Plain-English C&E Chain composer">
        <TakeWorkbench.workbench
          id="studio-workbench"
          studio?
          take_text={@take_text}
          scaffold={@scaffold_view}
          signed_in?={not is_nil(@actor)}
          target={@myself}
          notice={@save_notice}
        />
      </section>

      <details
        :if={@actor}
        id="chain-manual-entry"
        class="jit-drawer"
        phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["open"])}
      >
        <summary>Or enter a title and claim directly</summary>
        <.form
          for={@form}
          id="chain-new-form"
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
          <div :if={@actor && @actor.admin?} id="chain-new-public-good" class="chain-form__check">
            <input type="hidden" name={@form[:public_good].name} value="false" />
            <label>
              <input
                type="checkbox"
                id="chain-new-public-good-input"
                name={@form[:public_good].name}
                value="true"
                checked={public_good_checked?(@form)}
              /> Site public good (publishes automatically and always stays public)
            </label>
          </div>
          <ChainagentWeb.LiveConnection.offline id="chain-new-offline" controls="#chain-new-actions" />
          <fieldset id="chain-new-actions" class="chain-form__actions">
            <Primitives.button type="submit" phx-disable-with="Creating…">Create</Primitives.button>
          </fieldset>
        </.form>
      </details>

      <section id="my-chains" class="chain-section" aria-labelledby="my-chains-title">
        <h2 id="my-chains-title">Your C&amp;E Chains</h2>
        <div :if={is_nil(@actor)} class="my-chains-signed-out">
          <p>Sign in to see your saved C&amp;E Chains.</p>
          <Primitives.button type="button" variant="secondary" data-account-target="sign-in">
            Sign in
          </Primitives.button>
        </div>
        <Primitives.notice :if={not is_nil(@actor) and @chains.state in [:error, :stale]} tone="error">
          Saved C&amp;E Chains could not be loaded. Refresh the page to try again.
        </Primitives.notice>
        <Primitives.empty_state
          :if={not is_nil(@actor) and @chains.state == :ready and @shown == []}
          id="my-chains-empty"
          title="No saved C&E Chains yet"
        >
          Write a Take above and click Save C&amp;E Chain to start your first one.
        </Primitives.empty_state>
        <ul :if={not is_nil(@actor) and @shown != []} id="my-chains-list" class="chain-tiles">
          <li :for={chain <- @shown}>
            <ChainParts.tile id={"mine-#{chain.id}"} chain={chain} href={~p"/chains/#{chain.id}"}>
              <:meta>
                <Primitives.status>{chain_visibility(chain)}</Primitives.status>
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

      <script :type={Phoenix.LiveView.ColocatedHook} name=".StudioPendingTake">
        export default {
          mounted() {
            const key = "chainagent:pending-take"
            try {
              const raw = sessionStorage.getItem(key)
              if (!raw) return
              sessionStorage.removeItem(key)
              const pending = JSON.parse(raw)
              if (pending && pending.take && Date.now() - pending.at < 30 * 60 * 1000) {
                this.pushEventTo(this.el, "restore_pending_take", pending)
              }
            } catch {}
          }
        }
      </script>
    </article>
    """
  end

  defp chain_visibility(chain) do
    if Chainagent.Research.Chain.public_good?(chain),
      do: "Public good",
      else: visibility(chain.visibility)
  end

  defp public_good_checked?(form) do
    case form[:public_good].value do
      true -> true
      "true" -> true
      false -> false
      "false" -> false
      _ -> to_string(form[:mode].value) in ["prediction", "thesis"]
    end
  end

  defp visibility(:private), do: "Draft"
  defp visibility(:public), do: "Published"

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
