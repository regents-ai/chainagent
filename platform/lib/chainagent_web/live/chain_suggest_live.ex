defmodule ChainagentWeb.ChainSuggestLive do
  @moduledoc """
  Suggest, in a chain's inspector (`ChainagentWeb.ChainLive`): what a signed-in
  reader puts to the chain about the node open there, for its owner to decide on
  (`Chainagent.Research.Suggestion`): new evidence placed on the node, a further
  source for it when it is evidence, or a link from it to another node. Nothing
  changes on the chain until its owner accepts.

  One control shows one form at a time, in one place as tall as the tallest, so a
  choice never moves what is under it. A link the chain already cites is marked
  Already here as it is typed, on a line that keeps its room. Each press is
  answered on the line under the button, which keeps its room too.
  """

  use ChainagentWeb, :live_component

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.{Refused, SourceUrl}
  alias ChainagentWeb.Components.ChainParts
  alias ChainagentWeb.FormErrors
  alias ChainagentWeb.Live.Session
  alias Regent.Primitives

  @forms %{"evidence" => :evidence, "source" => :source, "link" => :link}
  @sent "Sent. The owner decides."
  @failed "That couldn’t be sent. Try again."

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(actor: nil, shown: nil, forms: %{}, said: %{}, here: %{})}
  end

  # The forms are made again only for a different person or node.
  @impl true
  def update(%{id: id, lease: lease, account: account, chain: chain, node: node}, socket) do
    socket =
      assign(socket,
        id: id,
        lease: lease,
        actor: Human.for_account(account),
        chain: chain,
        node: node
      )

    if socket.assigns.shown == {account.id, node.id},
      do: {:ok, socket},
      else:
        {:ok,
         socket
         |> assign(shown: {account.id, node.id}, said: %{}, here: %{})
         |> assign(:forms, Map.new(kinds(node), &{&1, form(&1, socket)}))}
  end

  @impl true
  def handle_event("validate", %{"form" => name} = params, socket) do
    key = Map.fetch!(@forms, name)
    typed = Map.get(params, name, %{})

    {:noreply,
     socket
     |> update(:forms, fn forms ->
       Map.update!(forms, key, &AshPhoenix.Form.validate(&1, sent(key, typed, socket)))
     end)
     |> update(:here, &Map.put(&1, key, cited?(socket.assigns.chain, typed["url"])))}
  end

  def handle_event("submit", %{"form" => name} = params, socket) do
    key = Map.fetch!(@forms, name)
    typed = Map.get(params, name, %{})
    form = Map.fetch!(socket.assigns.forms, key)

    case AshPhoenix.Form.submit(form, params: sent(key, typed, socket)) do
      {:ok, _suggestion} ->
        {:noreply,
         socket
         |> update(:forms, &Map.put(&1, key, form(key, socket)))
         |> update(:here, &Map.delete(&1, key))
         |> said(key, @sent)}

      {:error, form} ->
        {:noreply, socket |> update(:forms, &Map.put(&1, key, form)) |> said(key, answer(form))}
    end
  end

  # The account as it reads now, before each event (`Session.check_component_lease/2`).
  defp take_account(socket, account), do: assign(socket, :actor, Human.for_account(account))

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns, :others, Enum.reject(assigns.chain.nodes, &(&1.id == assigns.node.id)))

    ~H"""
    <section id={@id} class="chain-suggest" aria-labelledby={"#{@id}-title"}>
      <h3 id={"#{@id}-title"}>Suggest</h3>
      <div id={"#{@id}-control-#{@node.id}"} phx-update="ignore">
        <Primitives.segmented
          id={"#{@id}-kind"}
          label="Suggest"
          name={"#{@id}-kind"}
          phx-hook="MotionTravel"
          options={options(@node)}
          value="evidence"
        />
      </div>
      <div class="chain-add__forms">
        <.form
          for={@forms.evidence}
          id={"#{@id}-evidence"}
          class="chain-form"
          data-kind="evidence"
          phx-change="validate"
          phx-submit="submit"
          phx-target={@myself}
        >
          <input type="hidden" name="form" value="evidence" />
          <.text form={@forms.evidence} field={:title} id={"#{@id}-evidence-title"} label="Title" />
          <.link_field form={@forms.evidence} id={"#{@id}-evidence-url"} here={@here[:evidence]} />
          <.text
            form={@forms.evidence}
            field={:event_on}
            id={"#{@id}-evidence-date"}
            label="Date"
            type="date"
          />
          <Primitives.field
            :let={field}
            id={"#{@id}-evidence-relation"}
            label="Relation"
            errors={FormErrors.messages(@forms.evidence[:relation])}
          >
            <select
              id={field.id}
              name={@forms.evidence[:relation].name}
              aria-describedby={field.described_by}
            >
              <option value="">None</option>
              <option
                :for={{label, relation} <- ChainParts.relations()}
                value={relation}
                selected={to_string(@forms.evidence[:relation].value) == to_string(relation)}
              >
                {label}
              </option>
            </select>
          </Primitives.field>
          <Primitives.field
            :let={field}
            id={"#{@id}-evidence-comment"}
            label="Comment"
            errors={FormErrors.messages(@forms.evidence[:comment])}
          >
            <textarea
              id={field.id}
              name={@forms.evidence[:comment].name}
              rows="2"
              maxlength="5000"
              phx-debounce="blur"
              aria-invalid={field.aria_invalid}
              aria-describedby={field.described_by}
            >{@forms.evidence[:comment].value}</textarea>
          </Primitives.field>
          <.first_hand form={@forms.evidence} id={"#{@id}-evidence-first-hand"} />
          <.reason form={@forms.evidence} id={"#{@id}-evidence-reason"} />
          <.actions id={"#{@id}-evidence"} said={@said[:evidence]} />
        </.form>

        <.form
          :if={@forms[:source]}
          for={@forms.source}
          id={"#{@id}-source"}
          class="chain-form"
          data-kind="source"
          phx-change="validate"
          phx-submit="submit"
          phx-target={@myself}
        >
          <input type="hidden" name="form" value="source" />
          <.text form={@forms.source} field={:title} id={"#{@id}-source-title"} label="Title" />
          <.link_field form={@forms.source} id={"#{@id}-source-url"} here={@here[:source]} />
          <.first_hand form={@forms.source} id={"#{@id}-source-first-hand"} />
          <.reason form={@forms.source} id={"#{@id}-source-reason"} />
          <.actions id={"#{@id}-source"} said={@said[:source]} />
        </.form>

        <.form
          for={@forms.link}
          id={"#{@id}-link"}
          class="chain-form"
          data-kind="link"
          phx-change="validate"
          phx-submit="submit"
          phx-target={@myself}
        >
          <input type="hidden" name="form" value="link" />
          <Primitives.field
            :let={field}
            id={"#{@id}-link-relation"}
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
          <Primitives.field
            :let={field}
            id={"#{@id}-link-to"}
            label="To"
            errors={FormErrors.messages(@forms.link[:to_node_id])}
          >
            <select
              id={field.id}
              name={@forms.link[:to_node_id].name}
              aria-describedby={field.described_by}
            >
              <option value="">Choose</option>
              <option
                :for={node <- @others}
                value={node.id}
                selected={to_string(@forms.link[:to_node_id].value) == node.id}
              >
                {ChainParts.label(node)}
              </option>
            </select>
          </Primitives.field>
          <.reason form={@forms.link} id={"#{@id}-link-reason"} />
          <.actions id={"#{@id}-link"} said={@said[:link]} />
        </.form>
      </div>
    </section>
    """
  end

  attr :form, :any, required: true
  attr :field, :atom, required: true
  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :type, :string, default: "text"

  defp text(assigns) do
    ~H"""
    <Primitives.field
      :let={field}
      id={@id}
      label={@label}
      errors={FormErrors.messages(@form[@field])}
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
      />
    </Primitives.field>
    """
  end

  attr :form, :any, required: true
  attr :id, :string, required: true
  attr :here, :boolean, default: false

  # A source's link, with Already here under it while the chain cites it already.
  defp link_field(assigns) do
    ~H"""
    <Primitives.field
      :let={field}
      id={@id}
      label="Link"
      errors={Enum.uniq(FormErrors.messages(@form[:url]) ++ url_errors(@form))}
    >
      <input
        id={field.id}
        type="url"
        name={@form[:url].name}
        value={@form[:url].value}
        autocomplete="off"
        phx-debounce="300"
        aria-invalid={field.aria_invalid}
        aria-describedby={field.described_by}
      />
      <:hint>
        <span class="chain-suggest__here">{if @here, do: "Already here"}</span>
      </:hint>
    </Primitives.field>
    """
  end

  attr :form, :any, required: true
  attr :id, :string, required: true

  defp reason(assigns) do
    ~H"""
    <Primitives.field
      :let={field}
      id={@id}
      label="Reason"
      errors={FormErrors.messages(@form[:reason])}
    >
      <input
        id={field.id}
        name={@form[:reason].name}
        value={@form[:reason].value}
        maxlength="300"
        autocomplete="off"
        phx-debounce="blur"
        aria-invalid={field.aria_invalid}
        aria-describedby={field.described_by}
      />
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

  attr :id, :string, required: true
  attr :said, :string, default: nil

  defp actions(assigns) do
    ~H"""
    <fieldset id={"#{@id}-actions"} class="chain-form__actions">
      <Primitives.button type="submit" phx-disable-with="Sending…">Send</Primitives.button>
    </fieldset>
    <div id={"#{@id}-said"} class="rg-field-errors" aria-live="polite">
      <p :if={@said}>{@said}</p>
    </div>
    """
  end

  # A further source is put only to evidence.
  defp kinds(%{kind: :evidence}), do: [:evidence, :source, :link]
  defp kinds(_node), do: [:evidence, :link]

  defp options(node) do
    for kind <- kinds(node) do
      name = Atom.to_string(kind)
      %{value: name, label: String.capitalize(name)}
    end
  end

  defp form(kind, %{assigns: %{chain: chain, actor: actor}}) do
    chain.id
    |> Research.form_to_suggest(actor: actor, as: Atom.to_string(kind))
    |> to_form()
  end

  # What each form sends besides what was typed: its kind and the node open in
  # the inspector, as where new evidence goes when it has a relation, the node a
  # further source is for, or where a link starts.
  defp sent(:evidence, typed, %{assigns: %{node: node}}) do
    placed = if typed["relation"] in [nil, ""], do: nil, else: node.id
    Map.merge(typed, %{"kind" => "evidence", "to_node_id" => placed})
  end

  defp sent(:source, typed, %{assigns: %{node: node}}),
    do: Map.merge(typed, %{"kind" => "source", "node_id" => node.id})

  defp sent(:link, typed, %{assigns: %{node: node}}),
    do: Map.merge(typed, %{"kind" => "link", "from_node_id" => node.id})

  # Whether the chain cites `url` already, under the link's one spelling.
  defp cited?(chain, url) when is_binary(url) do
    case SourceUrl.normalize(url) do
      {:ok, url} ->
        Enum.any?(chain.nodes, &Enum.any?(&1.citations, fn c -> c.source.url == url end))

      :error ->
        false
    end
  end

  defp cited?(_chain, _url), do: false

  # Why a link was refused, once the form has been sent: the link is checked
  # where its source is found.
  defp url_errors(%Phoenix.HTML.Form{source: %{submitted_once?: true}} = form) do
    for %{field: :url, message: message} <-
          FormErrors.details(%Ash.Error.Invalid{errors: raw_errors(form)}),
        uniq: true,
        do: message
  end

  defp url_errors(_form), do: []

  # A refusal from the chain's rules in its own words; a field to fix is said
  # beside the field instead.
  defp answer(form) do
    case refusal(raw_errors(form)) do
      nil ->
        if AshPhoenix.Form.errors(form, for_path: :all) != %{} or url_errors(form) != [],
          do: nil,
          else: @failed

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

  defp said(socket, key, words), do: update(socket, :said, &Map.put(&1, key, words))
end
