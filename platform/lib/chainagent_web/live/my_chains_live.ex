defmodule ChainagentWeb.MyChainsLive do
  @moduledoc """
  Chains: the signed-in person's own chains (`Chainagent.Research`), private and
  public, most recently changed first, each with its editor and its Inbox and how
  many suggestions wait there, how many attached chains support and dispute its
  claim, and the form that starts a new one, which then
  opens in its editor. The list is read once for the person, and "More" adds
  the next page under the ones on screen.
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias ChainagentWeb.Components.ChainParts
  alias ChainagentWeb.FormErrors
  alias ChainagentWeb.Live.Session
  alias ChainagentWeb.Read
  alias Regent.Primitives

  @page 24
  @tile [
    :first_on,
    :last_on,
    :source_count,
    :open_suggestion_count,
    :supporting_count,
    :disputing_count
  ]

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(actor: nil, shown: :nobody, chains: %Read{}, form: nil)}
  end

  # The shell renders this with every update of its own, so the list and the
  # form are made again only for a different person.
  @impl true
  def update(%{id: id, lease: lease, account: account}, socket) do
    actor = account && Human.for_account(account)
    socket = assign(socket, id: id, lease: lease, actor: actor)

    if socket.assigns.shown == actor,
      do: {:ok, socket},
      else:
        {:ok, socket |> assign(:shown, actor) |> Read.clear(:chains) |> read(nil) |> new_form()}
  end

  @impl true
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
    assigns = assign(assigns, shown: shown, more: more)

    ~H"""
    <article id="my-chains-page" class="account-page">
      <.page_head title="Chains" />

      <.signed_out :if={is_nil(@actor)} id="my-chains-signed-out">
        Sign in to start a chain.
      </.signed_out>

      <section :if={@actor} id="chain-new" class="account-panel" aria-labelledby="chain-new-title">
        <h2 id="chain-new-title">New</h2>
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
          <ChainagentWeb.LiveConnection.offline id="chain-new-offline" controls="#chain-new-actions" />
          <fieldset id="chain-new-actions" class="chain-form__actions">
            <Primitives.button type="submit" phx-disable-with="Creating…">Create</Primitives.button>
          </fieldset>
        </.form>
      </section>

      <section :if={@actor} id="my-chains" class="account-panel" aria-labelledby="my-chains-title">
        <h2 id="my-chains-title">Yours</h2>
        <Primitives.notice :if={@chains.state in [:error, :stale]} tone="error">
          Your chains couldn’t be loaded. Refresh the page to try again.
        </Primitives.notice>
        <Primitives.empty_state
          :if={@chains.state == :ready and @shown == []}
          id="my-chains-empty"
          title="No chains"
        />
        <ul :if={@shown != []} id="my-chains-list" class="chain-tiles">
          <li :for={chain <- @shown}>
            <ChainParts.tile id={"mine-#{chain.id}"} chain={chain} href={~p"/chains/#{chain.id}"}>
              <:meta>
                <Primitives.status>{visibility(chain.visibility)}</Primitives.status>
                <ChainParts.standing id={"mine-#{chain.id}"} chain={chain} />
                <.link navigate={~p"/app/chains/#{chain.id}/edit"} class="chain-tile__edit">
                  Edit
                </.link>
                <.link
                  id={"mine-#{chain.id}-inbox"}
                  navigate={~p"/app/chains/#{chain.id}/inbox"}
                  class="chain-tile__edit"
                >
                  Inbox <Primitives.figure value={Integer.to_string(chain.open_suggestion_count)} />
                </.link>
              </:meta>
            </ChainParts.tile>
          </li>
        </ul>
        <div :if={@more} class="chain-more">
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
    </article>
    """
  end

  defp visibility(:private), do: "Private"
  defp visibility(:public), do: "Public"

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
