defmodule ChainagentWeb.ChainAttachLive do
  @moduledoc """
  Attach, on a public chain's page (`ChainagentWeb.ChainLive`): a signed-in
  reader puts one of their own public chains with a node beside it, with their
  stance on its claim (`Chainagent.Research.Attachment`). Nothing changes on the
  chain it is attached to.

  Attach opens the form under the section's title, or as a sheet risen from the
  bottom edge on a phone. The reader's chains are read each time it opens and
  after each attach, so a chain attached already is not offered again; a reader
  with no such chain finds the way to start one. Each press is answered on the
  line under the button, which keeps its room.
  """

  use ChainagentWeb, :live_component

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.Refused
  alias ChainagentWeb.Components.ChainParts
  alias ChainagentWeb.FormErrors
  alias ChainagentWeb.Live.Session
  alias ChainagentWeb.Read
  alias Regent.Primitives

  @attached "Attached."
  @failed "That couldn’t be attached. Try again."

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(open?: false, chains: %Read{}, form: nil, round: 0, said: nil)}
  end

  @impl true
  def update(%{id: id, lease: lease, account: account, chain: chain}, socket) do
    {:ok,
     assign(socket,
       id: id,
       lease: lease,
       actor: Human.for_account(account),
       chain: chain
     )}
  end

  @impl true
  def handle_event("open", _params, socket),
    do: {:noreply, socket |> assign(open?: true, said: nil) |> fresh()}

  def handle_event("close", _params, socket), do: {:noreply, assign(socket, :open?, false)}

  def handle_event("validate", %{"form" => typed}, socket),
    do: {:noreply, update(socket, :form, &AshPhoenix.Form.validate(&1, typed))}

  def handle_event("submit", %{"form" => typed}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.form, params: typed) do
      {:ok, _attachment} ->
        {:noreply, socket |> assign(:said, @attached) |> fresh()}

      {:error, form} ->
        {:noreply, assign(socket, form: form, said: answer(form))}
    end
  end

  # The account as it reads now, before each event (`Session.check_component_lease/2`).
  defp take_account(socket, account), do: assign(socket, :actor, Human.for_account(account))

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :refused?, assigns.said not in [nil, @attached])

    ~H"""
    <div id={@id} class="chain-attach">
      <Primitives.button
        id={"#{@id}-open"}
        type="button"
        variant="secondary"
        arrow={false}
        phx-click={if @open?, do: "close", else: "open"}
        phx-target={@myself}
        aria-expanded={to_string(@open?)}
        aria-controls={"#{@id}-panel"}
      >
        Attach
      </Primitives.button>

      <div
        :if={@open?}
        id={"#{@id}-panel"}
        class="chain-attach__panel"
        role="region"
        aria-labelledby={"#{@id}-title"}
      >
        <div class="chain-attach__head">
          <h3 id={"#{@id}-title"}>Attach</h3>
          <button
            id={"#{@id}-close"}
            type="button"
            class="chain-edit__quiet"
            phx-click="close"
            phx-target={@myself}
          >
            Close
          </button>
        </div>

        <Primitives.notice :if={@chains.state == :error} tone="error">
          Saved C&amp;E Chains couldn’t be loaded. Close and try again.
        </Primitives.notice>

        <div :if={@chains.state == :empty} id={"#{@id}-none"} class="chain-attach__none">
          <p>No public C&amp;E Chain with a node yet.</p>
          <ChainParts.link_button id={"#{@id}-new"} navigate={~p"/app/chains#chain-new"}>
            New C&amp;E Chain
          </ChainParts.link_button>
        </div>

        <.form
          :if={@chains.state in [:ready, :stale]}
          for={@form}
          id={"#{@id}-form"}
          class="chain-form"
          phx-change="validate"
          phx-submit="submit"
          phx-target={@myself}
        >
          <Primitives.field
            :let={field}
            id={"#{@id}-chain"}
            label="C&E Chain"
            errors={FormErrors.messages(@form[:attached_chain_id])}
          >
            <select
              id={field.id}
              name={@form[:attached_chain_id].name}
              aria-invalid={field.aria_invalid}
              aria-describedby={field.described_by}
            >
              <option value="">Choose</option>
              <option
                :for={chain <- @chains.value}
                value={chain.id}
                selected={to_string(@form[:attached_chain_id].value) == chain.id}
              >
                {chain.claim}
              </option>
            </select>
          </Primitives.field>
          <div class="rg-field">
            <span class="rg-field__label" aria-hidden="true">Stance</span>
            <div id={"#{@id}-stance-#{@round}"} phx-update="ignore">
              <Primitives.segmented
                id={"#{@id}-stance"}
                label="Stance"
                name={@form[:stance].name}
                phx-hook="MotionTravel"
                options={ChainParts.stances()}
                value="none"
              />
            </div>
          </div>
          <fieldset id={"#{@id}-actions"} class="chain-form__actions">
            <Primitives.button type="submit" phx-disable-with="Attaching…">Attach</Primitives.button>
          </fieldset>
        </.form>

        <div
          id={"#{@id}-said"}
          class="rg-field-errors"
          aria-live="polite"
          phx-hook="MotionRefusal"
          data-refused={@refused?}
        >
          <p :if={@said}>{@said}</p>
        </div>
      </div>
    </div>
    """
  end

  # The reader's chains they may attach now, and a new form for them; the stance
  # control is made again with it, on Neither.
  defp fresh(%{assigns: %{chain: chain, actor: actor}} = socket) do
    socket
    |> Read.now(:chains, {chain.id, actor.human_account_id}, fn ->
      Research.list_attachable_chains(chain.id, actor: actor)
    end)
    |> assign(:form, chain.id |> Research.form_to_attach_chain(actor: actor) |> to_form())
    |> update(:round, &(&1 + 1))
  end

  # A refusal from the attaching rules in their own words; a field to fix is
  # said beside the field instead.
  defp answer(form) do
    case refusal(raw_errors(form)) do
      nil ->
        if AshPhoenix.Form.errors(form, for_path: :all) != %{}, do: nil, else: @failed

      code ->
        ChainParts.refusal(code) || @failed
    end
  end

  # The first of the domain's own refusals among `errors`, at any depth.
  defp refusal(errors) do
    errors
    |> List.wrap()
    |> Enum.find_value(fn
      %Refused{code: code} -> code
      %{errors: inner} -> refusal(inner)
      _other -> nil
    end)
  end

  defp raw_errors(form),
    do: form |> AshPhoenix.Form.raw_errors(for_path: :all) |> Map.values() |> List.flatten()
end
