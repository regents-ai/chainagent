defmodule ChainagentWeb.ChainDisputeLive do
  @moduledoc """
  Dispute, in a chain's inspector (`ChainagentWeb.ChainLive`): what a signed-in
  reader who cannot edit the chain puts to it about the node or link open there
  (`Chainagent.Research.Dispute`): a source that contradicts it and one line of
  reason. Nothing changes on the chain until its owner answers.

  The press is answered on the line under the button, which keeps its room, so
  nothing under it moves.
  """

  use ChainagentWeb, :live_component

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.Refused
  alias ChainagentWeb.FormErrors
  alias ChainagentWeb.Live.Session
  alias Regent.Primitives

  @sent "Sent. The owner answers."
  @failed "That couldn’t be sent. Try again."
  @refusals %{not_in_chain: "That was removed from the chain."}

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(actor: nil, shown: nil, form: nil, said: nil)}
  end

  # The form is made again only for a different person, node or link.
  @impl true
  def update(%{id: id, lease: lease, account: account, chain: chain, target: target}, socket) do
    socket =
      assign(socket,
        id: id,
        lease: lease,
        actor: Human.for_account(account),
        chain: chain,
        target: target
      )

    shown = {account.id, named(target)}

    if socket.assigns.shown == shown,
      do: {:ok, socket},
      else: {:ok, assign(socket, shown: shown, said: nil, form: form(socket))}
  end

  @impl true
  def handle_event("validate", %{"dispute" => typed}, socket),
    do:
      {:noreply,
       update(socket, :form, &AshPhoenix.Form.validate(&1, sent(typed, socket.assigns.target)))}

  def handle_event("submit", %{"dispute" => typed}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.form, params: sent(typed, socket.assigns.target)) do
      {:ok, _dispute} -> {:noreply, assign(socket, form: form(socket), said: @sent)}
      {:error, form} -> {:noreply, assign(socket, form: form, said: answer(form))}
    end
  end

  # The account as it reads now, before each event (`Session.check_component_lease/2`).
  defp take_account(socket, account), do: assign(socket, :actor, Human.for_account(account))

  @impl true
  def render(assigns) do
    ~H"""
    <section id={@id} class="chain-suggest" aria-labelledby={"#{@id}-title"}>
      <h3 id={"#{@id}-title"}>Dispute</h3>
      <.form
        for={@form}
        id={"#{@id}-form"}
        class="chain-form"
        phx-change="validate"
        phx-submit="submit"
        phx-target={@myself}
      >
        <.text
          form={@form}
          field={:url}
          id={"#{@id}-url"}
          label="Source"
          type="url"
          errors={url_errors(@form)}
        />
        <.text form={@form} field={:title} id={"#{@id}-title-field"} label="Title" />
        <.text form={@form} field={:reason} id={"#{@id}-reason"} label="Reason" max="300" />
        <fieldset id={"#{@id}-actions"} class="chain-form__actions">
          <Primitives.button type="submit" phx-disable-with="Sending…">Send</Primitives.button>
        </fieldset>
        <div id={"#{@id}-said"} class="rg-field-errors" aria-live="polite">
          <p :if={@said}>{@said}</p>
        </div>
      </.form>
    </section>
    """
  end

  attr :form, :any, required: true
  attr :field, :atom, required: true
  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :type, :string, default: "text"
  attr :max, :string, default: nil
  attr :errors, :list, default: [], doc: "what the form says of the field besides its own errors"

  defp text(assigns) do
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
        maxlength={@max}
        autocomplete="off"
        phx-debounce="blur"
        aria-invalid={field.aria_invalid}
        aria-describedby={field.described_by}
      />
    </Primitives.field>
    """
  end

  defp form(%{assigns: %{chain: chain, actor: actor}}),
    do: chain.id |> Research.form_to_dispute(actor: actor, as: "dispute") |> to_form()

  # What the form sends besides what was typed: the node or link it disputes.
  defp sent(typed, {:node, node}), do: Map.put(typed, "node_id", node.id)
  defp sent(typed, {:link, link}), do: Map.put(typed, "link_id", link.id)

  defp named({_kind, %{id: id}}), do: id

  # Why a link was refused, once the form has been sent: the link is checked
  # where its source is found.
  defp url_errors(%Phoenix.HTML.Form{source: %{submitted_once?: true}} = form) do
    for %{field: :url, message: message} <-
          FormErrors.details(%Ash.Error.Invalid{errors: raw_errors(form)}),
        uniq: true,
        do: message
  end

  defp url_errors(_form), do: []

  # A refusal in the page's own words; a field to fix is said beside the field.
  defp answer(form) do
    case refusal(raw_errors(form)) do
      nil ->
        if AshPhoenix.Form.errors(form, for_path: :all) != %{} or url_errors(form) != [],
          do: nil,
          else: @failed

      code ->
        Map.get(@refusals, code, @failed)
    end
  end

  defp raw_errors(form),
    do: form |> AshPhoenix.Form.raw_errors(for_path: :all) |> Map.values() |> List.flatten()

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
end
