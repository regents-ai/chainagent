defmodule ChainagentWeb.BitcoinDriversLive do
  @moduledoc "A reader’s temporary Bitcoin scenario, separate from the public forecast ledger."
  use ChainagentWeb, :live_component

  alias Chainagent.Actors.Human
  alias Chainagent.Research.{BitcoinDrivers, DriverDecision}
  alias ChainagentWeb.Live.Session

  @nodes BitcoinDrivers.nodes()
  @initial "US spot ETF redemptions"

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(fn s, account ->
       assign(s, actor: Human.for_account(account))
     end)
     |> assign(open?: false, agent: :direct, actor: nil, base: nil, estimate: nil)
     |> clear()}
  end

  @impl true
  def update(assigns, socket) do
    socket = if assigns.actor == socket.assigns.actor, do: socket, else: clear(socket)
    {:ok, socket |> assign(assigns) |> refresh()}
  end

  defp clear(socket) do
    assign(socket,
      selected: @initial,
      inputs: %{},
      message: nil,
      pending: nil,
      generation: make_ref()
    )
  end

  # Rebase on a new published reading only when it actually changes. Never
  # retain a judgment past a change of reader, agent or public baseline.
  defp refresh(socket) do
    %{forecast: forecast, agent: key} = socket.assigns
    agent = Enum.find(forecast.agents, &(&1.key == key))
    base = {key, agent.yes, map_size(agent.changes), socket.assigns.closed?}

    if base == socket.assigns.base do
      socket
    else
      edited? = socket.assigns.inputs != %{} or !is_nil(socket.assigns.pending)

      socket
      |> clear()
      |> assign(
        base: base,
        prior: agent.yes,
        message: if(edited?, do: "The starting forecast changed. Your scenario was cleared.")
      )
      |> calculate()
    end
  end

  defp calculate(socket) do
    %{prior: prior, inputs: inputs} = socket.assigns
    ratios = Map.new(inputs, fn {id, entry} -> {id, entry.ratio} end)
    assign(socket, estimate: prior && BitcoinDrivers.estimate(prior / 100, ratios))
  end

  @impl true
  def handle_event("lens", %{"mode" => mode}, socket),
    do: {:noreply, assign(socket, open?: mode == "drivers")}

  def handle_event("select", %{"driver" => id}, socket) do
    case BitcoinDrivers.get(id) do
      nil -> {:noreply, socket}
      _ -> {:noreply, assign(socket, selected: id, message: nil)}
    end
  end

  def handle_event("agent", %{"agent" => agent}, socket) when agent in ["direct", "context"],
    do: {:noreply, socket |> assign(agent: String.to_existing_atom(agent)) |> refresh()}

  def handle_event("reset", _, socket), do: {:noreply, socket |> clear() |> calculate()}

  def handle_event("remove", %{"driver" => id}, socket) do
    {:noreply,
     socket |> assign(inputs: Map.delete(socket.assigns.inputs, id), message: nil) |> calculate()}
  end

  def handle_event(
        "shift",
        %{"direction" => direction, "driver" => id} = params,
        %{assigns: %{closed?: false, prior: prior, pending: nil}} = socket
      )
      when direction in ["up", "down"] and is_number(prior) do
    strength =
      case params["strength"] do
        amount when is_integer(amount) and amount in 1..20 -> 1 + amount / 100
        _ -> 1.1
      end

    ratio = if direction == "up", do: strength, else: 1 / strength

    case BitcoinDrivers.get(id) do
      nil ->
        {:noreply, socket}

      _ ->
        {:noreply, apply_input(assign(socket, selected: id), id, ratio, "Your assumption", nil)}
    end
  end

  def handle_event(
        "assess",
        %{"private_note" => text, "driver" => id},
        %{
          assigns: %{
            selected: id,
            actor: %Human{} = actor,
            pending: nil,
            prior: prior,
            closed?: false
          }
        } = socket
      )
      when is_binary(text) and is_number(prior) do
    text = String.trim(text)

    fingerprint =
      text
      |> String.downcase()
      |> String.replace(~r/\s+/u, " ")
      |> String.trim_trailing(".")
      |> then(&:crypto.hash(:sha256, &1))

    %{inputs: inputs, points: points, claim: claim, generation: generation} = socket.assigns
    variable = BitcoinDrivers.get(id).name

    cond do
      String.length(text) not in 1..600 ->
        {:noreply, assign(socket, message: "Write up to 600 characters about this variable.")}

      Enum.any?(inputs, fn {_, entry} -> entry.fingerprint == fingerprint end) ->
        {:noreply, assign(socket, message: "That prompt already counts in your scenario.")}

      true ->
        titles = points |> BitcoinDrivers.reports("yes") |> Enum.map(& &1.title) |> Enum.take(-20)

        {:noreply,
         socket
         |> assign(pending: id, message: nil)
         |> start_async({:assess, generation, id, fingerprint}, fn ->
           DriverDecision.ask(actor, claim, variable, titles, text)
         end)}
    end
  end

  def handle_event(event, _, socket) when event in ["shift", "assess"],
    do: {:noreply, assign(socket, message: "The view changed. Select the variable again.")}

  @impl true
  def handle_async({:assess, generation, id, fingerprint}, result, socket) do
    if generation == socket.assigns.generation do
      socket = assign(socket, pending: nil, selected: id)

      case result do
        {:ok, {:ok, {:hold, reason}}} ->
          {:noreply, assign(socket, message: reason)}

        {:ok, {:ok, {ratio, reason}}} ->
          {:noreply, apply_input(socket, id, ratio, reason, fingerprint)}

        {:ok, {:error, message}} ->
          {:noreply, assign(socket, message: message)}

        {:exit, _} ->
          {:noreply, assign(socket, message: "The decision didn’t finish. No change.")}
      end
    else
      {:noreply, socket}
    end
  end

  defp apply_input(socket, id, ratio, reason, fingerprint) do
    entry = %{ratio: ratio, reason: reason, fingerprint: fingerprint}
    before = socket.assigns.estimate.current["yes"]
    updated = socket |> assign(inputs: Map.put(socket.assigns.inputs, id, entry)) |> calculate()
    after_yes = updated.assigns.estimate.current["yes"]

    assign(updated,
      message:
        "#{reason} · #{pct(before)} → #{pct(after_yes)} Yes (#{change(after_yes - before)})"
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <section id={@id} class="bd" data-open={@open? && "yes"} aria-label="Bitcoin scenario">
      <div class="bd-tabs">
        <button
          type="button"
          phx-click="lens"
          phx-value-mode="reports"
          phx-target={@myself}
          aria-pressed={to_string(!@open?)}
        >
          Report tree
        </button>
        <button
          type="button"
          phx-click="lens"
          phx-value-mode="drivers"
          phx-target={@myself}
          aria-pressed={to_string(@open?)}
        >
          Bitcoin drivers <small>100</small>
        </button>
      </div>
      <div :if={@open?} class="bd-body">
        <header>
          <div class="bd-agents">
            <button
              :for={agent <- @forecast.agents}
              type="button"
              phx-click="agent"
              phx-value-agent={agent.key}
              phx-target={@myself}
              aria-pressed={to_string(@agent == agent.key)}
            >
              {String.capitalize(to_string(agent.key))} {if agent.yes,
                do: "#{agent.yes}%",
                else: "pending"}
            </button>
          </div>
          <span :if={@estimate} class="bd-result" aria-live="polite">
            Scenario <strong>{pct(@estimate.current["yes"])} Yes</strong>
            <span>{pct(1 - @estimate.current["yes"])} No</span>
            <b>{change(@estimate.current["yes"] - @prior / 100)}</b>
          </span>
          <button type="button" phx-click="reset" phx-target={@myself}>Reset scenario</button>
        </header>
        <p :if={!@estimate}>
          This agent hasn’t recorded a forecast yet. There is no starting probability to adjust.
        </p>
        <.network :if={@estimate} {assigns} />
      </div>
    </section>
    """
  end

  defp network(assigns) do
    %{estimate: estimate, selected: selected, points: points} = assigns
    target = BitcoinDrivers.get(selected)
    diff = Map.new(@nodes, fn n -> {n.id, estimate.current[n.id] - estimate.baseline[n.id]} end)
    primary = if target.parents in [[], ["yes"]], do: selected, else: hd(target.parents)
    visible = Enum.filter(@nodes, &(primary in &1.parents))
    related = BitcoinDrivers.reports(points, selected)

    assigns =
      assign(assigns,
        nodes: @nodes,
        focus: target,
        moves: diff,
        primary: BitcoinDrivers.get(primary),
        children: visible,
        related: related,
        diagram:
          Jason.encode!(%{
            nodes: @nodes,
            selected: selected,
            moves: diff,
            edits: Map.keys(assigns.inputs),
            yes: pct(estimate.current["yes"])
          })
      )

    ~H"""
    <div class="bd-layout">
      <div class="bd-map">
        <div id="driver-plot" phx-hook="DriverPlot" data-diagram={@diagram}>
          <div class="bd-map-head">
            <span>100 drivers · 10 pressures</span><strong>{@focus.name}</strong>
            <button type="button" data-face>Recenter</button>
          </div>
          <div id="driver-art" phx-update="ignore">
            <svg role="img" aria-label="Bitcoin drivers and their shared pressures"></svg>
            <span data-hint hidden></span>
          </div>
          <div class="bd-map-foot">
            <span>Drag nodes ↑↓ · Drag background to rotate</span><span>Dashed links are shared</span>
          </div>
        </div>
        <div class="bd-list">
          <button type="button" phx-click="select" phx-value-driver={@primary.id} phx-target={@myself}>{@primary.name} ↗</button>
          <div>
            <button
              :for={child <- @children}
              type="button"
              phx-click="select"
              phx-target={@myself}
              phx-value-driver={child.id}
              aria-pressed={to_string(child.id == @selected)}
            >
              {child.name} <small>{change(@moves[child.id])}</small>
            </button>
          </div>
        </div>
      </div>
      <aside>
        <form phx-change="select" phx-target={@myself} id="driver-select">
          <label>
            Inspect a variable
            <select name="driver">
              <option :for={node <- @nodes} value={node.id} selected={node.id == @selected}>
                {node.name}
              </option>
            </select>
          </label>
        </form>
        <h3>{@focus.name}</h3>
        <p>
          {if @selected == "yes",
            do: @claim,
            else: "Scenario chance of a higher reading than expected by the deadline"}
        </p>
        <div class="bd-reading">
          {pct(@estimate.baseline[@selected])} → {pct(@estimate.current[@selected])}
          <b>{change(@moves[@selected])}</b>
        </div>
        <div :if={@focus.parents != []} class="bd-links">
          <small>{if @focus.sign > 0, do: "Moves with", else: "Moves against"}</small>
          <button
            :for={id <- @focus.parents}
            type="button"
            phx-click="select"
            phx-target={@myself}
            phx-value-driver={id}
          >
            {BitcoinDrivers.get(id).name} ↗
          </button>
        </div>
        <p :if={@closed?}>This question is closed.</p>
        <div :if={!@closed?}>
          <div class="bd-manual">
            <button
              :for={{label, dir} <- [{"Lower", "down"}, {"Higher", "up"}]}
              type="button"
              phx-click="shift"
              phx-value-driver={@selected}
              phx-value-direction={dir}
              phx-target={@myself}
              disabled={@pending != nil}
            >{label}</button>
          </div>
          <form
            :if={@actor}
            id={"driver-ask-#{Enum.find_index(@nodes, &(&1.id == @selected))}"}
            phx-submit="assess"
            phx-target={@myself}
            autocomplete="off"
          >
            <input type="hidden" name="driver" value={@selected} />
            <label>
              Ask Jev about this variable <textarea
                name="private_note"
                required
                maxlength="600"
                rows="3"
                placeholder={"What could change #{String.downcase(@focus.name)}?"}
              ></textarea>
            </label>
            <p>
              Only this prompt and public context go to OpenRouter. Leave out confidential information.
            </p>
            <button type="submit" disabled={@pending != nil}>{if @pending,
              do: "Assessing…",
              else: "Update scenario"}</button>
          </form>
          <button :if={!@actor} type="button" data-account-target="sign-in">Sign in to ask Jev</button>
        </div>
        <p :if={@message} role="status">{@message}</p>
        <p>
          Personal to this page. A new input replaces the previous one on that variable. Switching agents or receiving a new starting forecast clears your changes.
        </p>
        <div :for={{id, input} <- @inputs} class="bd-edit">
          <button type="button" phx-click="select" phx-value-driver={id} phx-target={@myself}>
            {if input.ratio > 1, do: "↑", else: "↓"} {BitcoinDrivers.get(id).name}
          </button>
          <button
            type="button"
            phx-click="remove"
            phx-value-driver={id}
            phx-target={@myself}
            aria-label={"Remove " <> BitcoinDrivers.get(id).name}
          >×</button>
          <small>{input.reason} · {Float.round(max(input.ratio, 1 / input.ratio), 2)}× odds</small>
        </div>
        <details :if={@related != []}>
          <summary>Related reports · {length(@related)}</summary>
          <a :for={r <- @related} :if={r.sources != []} href={hd(r.sources).href}>{r.title} ↗</a>
        </details>
      </aside>
    </div>
    <details class="bd-method">
      <summary>How the scenario works · assumed relationships</summary>
      <p>
        The selected agent’s published estimate sets the starting odds. Each driver asks whether a reading will be higher than expected before the deadline. The links express assumptions about shared risk. They do not establish causation. Related reports are shown for context and receive no extra weight.
      </p>
      <p>
        We consider all 1,024 combinations of ten pressures. Given a Yes outcome, each pressure has a 65% chance of being high, against 35% given No. We assume the pressures are independent given the outcome. Each driver follows the same rule with its linked pressure, reversing it for opposing links. Shared drivers average both probabilities.
      </p>
      <p>
        Higher and Lower change the odds of a reading by a factor of 1.1. Drag farther to increase that factor up to 1.2. Jev uses 1.1 for indirect evidence and 1.2 for direct observations. A lower reading divides the odds by the same factor. A repeat or unclear judgment leaves the scenario alone. Different inputs are assumed independent given their variables, so avoid repeating one story across drivers.
      </p>
      <p>
        With weaker links (55/45), Yes is {pct(hd(@estimate.alternatives))}. With stronger links (75/25), it is {pct(
          List.last(@estimate.alternatives)
        )}. These are sensitivity estimates. Historical outcomes have yet to establish how well these assumptions predict Bitcoin.
      </p>
    </details>
    """
  end

  defp pct(n), do: :erlang.float_to_binary(n * 100, decimals: 2) <> "%"
  defp change(n) when abs(n) < 0.0000001, do: "0 pts"
  defp change(n) when abs(n) < 0.00005, do: if(n < 0, do: "↓ <0.01 pt", else: "↑ <0.01 pt")

  defp change(n),
    do: if(n > 0, do: "+", else: "") <> :erlang.float_to_binary(n * 100, decimals: 2) <> " pts"
end
