defmodule ChainagentWeb.AgentsPanel do
  @moduledoc """
  The agents a person has paired with their account (`RegentAgents`), on the
  Agents page, in the shared agents list (`Regent.Account.agents`), with Pair
  New Agent opening the pairing window (`ChainagentWeb.PairingBox`),
  and a larger view of one agent with where it has been active across the Regent
  sites, a line for each site and day (`Chainagent.Agents.ActivityReading`), its
  name, which the person may change, and Unpair.

  Pairing immediately lets an agent do what `ChainagentWeb.Capabilities.may/0`
  lists, which the list's tip and the agent's view show the person. Beside each agent is this
  site's own part of it, if it has one (`ChainagentWeb.AccountSite`). World ID is optional. It never touches their wallet (`ChainagentWeb.Plugs.AgentWallet`).
  Pairing is shared by every Regent site, so an agent paired on another one is
  listed here too.

  The parent passes `account` (the signed-in account), its `session_lease` as
  `lease` and `id`, and sends `agents_changed: true` when an agent pairs, checks
  in or is unpaired anywhere, and `site_changed: true` when this site's part of
  them changes.
  """
  use ChainagentWeb, :live_component

  require Logger

  alias Chainagent.Actors.Human
  alias Chainagent.Agents.ActivityReading
  alias Chainagent.Research
  alias ChainagentWeb.{AccountSite, Capabilities, Format, PublicDocuments}
  alias ChainagentWeb.Live.Session
  alias Regent.Primitives, as: P
  alias RegentAgents.{Harness, HumanBacking, PairedAgent, Person}

  @name_refused "That name can’t be used. Use 1 to 80 characters with no hidden characters."

  @impl true
  def mount(socket),
    do:
      {:ok,
       socket
       |> Session.check_component_lease(&take_account/2)
       |> assign(
         detail: nil,
         notice: nil,
         name_error: nil,
         heartbeats: [],
         agents_limit: 25,
         heartbeats_limit: 25
       )}

  @impl true
  def update(%{agents_changed: true}, socket), do: {:ok, read_agents(socket)}

  def update(%{site_changed: true}, socket),
    do: {:ok, assign(socket, site: site(socket.assigns.account, socket.assigns.agents))}

  def update(%{account: account, id: id, lease: lease}, socket) do
    {:ok,
     socket
     |> assign(id: id, lease: lease)
     |> take_account(account)
     |> read_agents()}
  end

  # The account as the page gave it, or as it reads now before each event and
  # each background result (`Session.check_component_lease/2`).
  defp take_account(socket, account),
    do:
      assign(socket,
        account: account,
        person: %Person{privy_user_id: account.privy_user_id}
      )

  @impl true
  def handle_event("open_agent", %{"id" => id}, socket),
    do: {:noreply, socket |> assign(notice: nil, name_error: nil) |> show_agent(id)}

  def handle_event("close_agent", _params, socket),
    do: {:noreply, assign(socket, detail: nil, notice: nil, name_error: nil)}

  def handle_event("show_more_agents", _params, socket),
    do: {:noreply, update(socket, :agents_limit, &(&1 + 25))}

  def handle_event("show_more_heartbeats", _params, socket),
    do: {:noreply, update(socket, :heartbeats_limit, &(&1 + 25))}

  # A name the shared rule refuses (blank, over 80 characters or holding a hidden
  # character) is said beside the field; the agent keeps its name.
  def handle_event("rename_agent", %{"agent_id" => id, "name" => name}, socket) do
    actor = socket.assigns.person

    renamed =
      with {:ok, id} <- Ecto.UUID.cast(id),
           {:ok, %PairedAgent{} = agent} <- RegentAgents.get_my_agent(id, actor: actor) do
        RegentAgents.rename_agent(agent, name, actor: actor)
      end

    {notice, name_error} =
      case renamed do
        {:ok, %PairedAgent{name: name}} ->
          {{:status, "Saved. This agent is now called #{name} on every Regent site."}, nil}

        {:ok, nil} ->
          {{:alert, "This agent is no longer paired with your account. Nothing changed."}, nil}

        {:error, %Ash.Error.Invalid{errors: errors}} ->
          if Enum.any?(errors, &match?(%{field: :name}, &1)),
            do: {nil, @name_refused},
            else: {failed_notice(), nil}

        _failed ->
          {failed_notice(), nil}
      end

    {:noreply, socket |> read_agents() |> assign(notice: notice, name_error: name_error)}
  end

  def handle_event("unpair_agent", %{"id" => id}, socket) do
    actor = socket.assigns.person

    notice =
      with {:ok, id} <- Ecto.UUID.cast(id),
           {:ok, %PairedAgent{} = agent} <- RegentAgents.get_my_agent(id, actor: actor),
           :ok <- RegentAgents.unpair_agent(agent, actor: actor) do
        {:status, "#{agent.name} is unpaired. It will need a new code to pair again."}
      else
        {:ok, nil} ->
          {:alert, "This agent is no longer paired with your account. Nothing changed."}

        _failed ->
          failed_notice()
      end

    {:noreply, socket |> read_agents() |> assign(notice: notice)}
  end

  defp failed_notice,
    do: {:alert, "Your agents couldn’t be updated just now. Nothing changed. Try again."}

  # Where the open agent has been active and its registry listing, landing only
  # while that agent is still open.
  @impl true
  def handle_async({:agent_activity, id}, result, socket) do
    case socket.assigns.detail do
      %{agent: %{id: ^id}} = detail ->
        {:noreply, assign(socket, detail: activity_read(detail, result))}

      _moved_on ->
        {:noreply, socket}
    end
  end

  defp activity_read(detail, {:ok, {:ok, reading}}),
    do: %{detail | activity: reading.days, listing: reading.listing}

  defp activity_read(detail, _failed), do: %{detail | activity: :unavailable}

  @impl true
  def render(assigns) do
    agents_limit = Map.get(assigns, :agents_limit, 25)
    heartbeats_limit = Map.get(assigns, :heartbeats_limit, 25)

    {agents_shown, agents_more} =
      if is_list(assigns.agents),
        do:
          {Enum.take(assigns.agents, agents_limit), max(length(assigns.agents) - agents_limit, 0)},
        else: {assigns.agents, 0}

    heartbeats_shown = Enum.take(assigns.heartbeats, heartbeats_limit)
    heartbeats_more = max(length(assigns.heartbeats) - heartbeats_limit, 0)

    assigns =
      assign(assigns,
        agents_shown: agents_shown,
        agents_more: agents_more,
        heartbeats_shown: heartbeats_shown,
        heartbeats_more: heartbeats_more
      )

    ~H"""
    <div class="account-agents">
      <Regent.Account.agents
        id={@id}
        agents={rows(@agents_shown, @now)}
        notice={if is_nil(@detail), do: notice_text(@notice)}
      >
        <:about>Once paired, an agent may: {may_words()}.</:about>
        <:actions :let={agent}>
          <AccountSite.agent id={"#{@id}-site-#{agent.id}"} part={@site[agent.wallet]} />
          <P.button
            type="button"
            variant="quiet"
            phx-click="open_agent"
            phx-value-id={agent.id}
            phx-target={@myself}
            aria-label={"See #{agent.name}’s actions"}
          >
            See Actions
          </P.button>
          <P.button
            type="button"
            variant="quiet"
            phx-click="unpair_agent"
            phx-value-id={agent.id}
            phx-target={@myself}
            aria-label={"Unpair #{agent.name}"}
            data-confirm={"Unpair #{agent.name}? It will need a new code to pair again."}
            data-confirm-action="Unpair"
          >
            Unpair
          </P.button>
        </:actions>
        <:footer>
          <P.button
            :if={@agents_more > 0}
            type="button"
            variant="secondary"
            phx-click="show_more_agents"
            phx-target={@myself}
          >
            Show more ({Format.int(@agents_more)} remaining)
          </P.button>
          <P.button
            type="button"
            variant="secondary"
            arrow={false}
            aria-haspopup="dialog"
            aria-controls="shell-pairing"
            data-pair-open
          >
            Pair New Agent
          </P.button>

          <Regent.Account.agent_detail
            :if={@detail}
            id="account-agent-dialog"
            agent={detail_agent(@detail, @now)}
            verified={HumanBacking.describe(@detail.agent).human_backed}
            same_person_count={HumanBacking.describe(@detail.agent).same_person_agent_count}
            same_person={same_person(@agents, @detail.agent)}
            may={Capabilities.may()}
            activity={activity(@detail.activity)}
            notice={@notice}
            target={@myself}
            open_event="open_agent"
            rename_event="rename_agent"
            name_error={@name_error}
            phx-hook="InfoDialog"
            data-open
            data-close-event="close_agent"
          >
            <:actions>
              <P.button
                type="button"
                variant="secondary"
                phx-click="unpair_agent"
                phx-value-id={@detail.agent.id}
                phx-target={@myself}
                data-confirm={"Unpair #{@detail.agent.name}? It will need a new code to pair again."}
                data-confirm-action="Unpair"
              >
                Unpair
              </P.button>
            </:actions>
          </Regent.Account.agent_detail>
        </:footer>
      </Regent.Account.agents>

      <section
        id={"#{@id}-heartbeats"}
        class="account-panel agent-heartbeats"
        aria-labelledby={"#{@id}-heartbeats-title"}
      >
        <header class="agent-heartbeats__head">
          <div>
            <h2 id={"#{@id}-heartbeats-title"}>Agent Heartbeats (30 to 120 min)</h2>
            <p class="board-meta">
              Paired agents call <code>stream_heartbeat_checkin</code>
              every 30 to 120 minutes to match new Hyperliquid, Polymarket, and Lake signals against your watchlist and C&amp;E Chains.
            </p>
          </div>
          <P.copy_button
            id={"#{@id}-heartbeat-copy"}
            variant="secondary"
            text={heartbeat_setup_prompt()}
          >
            Copy 30m Heartbeat prompt
          </P.copy_button>
        </header>

        <p :if={@heartbeats == []} class="board-meta">
          No heartbeat check-ins recorded yet. Paste the prompt above into Claude Code, Codex, OpenClaw, or cron, or read the <a href="/.well-known/agent-skills/chainagent-heartbeat/SKILL.md">Heartbeat skill</a>.
        </p>

        <ul :if={@heartbeats != []} class="agent-heartbeats__list">
          <li :for={hb <- @heartbeats_shown} id={"#{@id}-hb-#{hb.id}"} class="agent-heartbeat">
            <div class="agent-heartbeat__main">
              <strong>{hb.client_name || "Paired agent"}</strong>
              <span class="agent-heartbeat__cadence">Every {hb.cadence_minutes}m</span>
              <span class="board-meta">
                {Format.count(hb.check_in_count, "check-in", "check-ins")} · {Format.int(
                  hb.signals_seen
                )} seen · {Format.int(hb.signals_routed)} routed
              </span>
            </div>
            <div class="agent-heartbeat__times">
              <span>Last: {RegentFormat.relative_time(hb.last_checked_at, @now)}</span>
              <span>Next due: {RegentFormat.relative_time(hb.next_due_at, @now)}</span>
            </div>
          </li>
        </ul>
        <div :if={@heartbeats_more > 0} class="chain-more">
          <P.button
            type="button"
            variant="secondary"
            phx-click="show_more_heartbeats"
            phx-target={@myself}
          >
            Show more ({Format.int(@heartbeats_more)} remaining)
          </P.button>
        </div>
      </section>
    </div>
    """
  end

  # Each agent as the shared list shows it, newest first as the account reads them.
  defp rows(:unavailable, _now), do: :unavailable

  defp rows(agents, now) do
    Enum.map(agents, fn agent ->
      %{
        id: agent.id,
        name: agent.name,
        kind: to_string(agent.harness),
        harness: Harness.label(agent.harness),
        wallet: agent.wallet,
        backed: HumanBacking.describe(agent).human_backed,
        last_contact_iso: DateTime.to_iso8601(agent.last_contact_at),
        last_contact: RegentFormat.relative_time(agent.last_contact_at, now),
        light: nil,
        light_label: nil
      }
    end)
  end

  # The tip's one sentence: each line, lower-cased, apart by semicolons since
  # some lines hold commas of their own.
  defp may_words,
    do:
      Enum.map_join(
        Capabilities.may(),
        "; ",
        &(String.downcase(String.first(&1)) <> String.slice(&1, 1..-1//1))
      )

  defp notice_text({_role, text}), do: text
  defp notice_text(nil), do: nil

  # The person's other agents paired with this account, grouped by the World ID
  # person saved behind each.
  defp same_person(agents, %{id: id, human_id: human_id})
       when is_list(agents) and is_binary(human_id),
       do: Enum.filter(agents, &(&1.human_id == human_id and &1.id != id))

  defp same_person(_agents, _agent), do: []

  defp detail_agent(%{agent: agent, listing: listing}, now) do
    %{
      id: agent.id,
      name: agent.name,
      kind: to_string(agent.harness),
      harness: Harness.label(agent.harness),
      wallet: agent.wallet,
      wallet_label: RegentFormat.short_address(agent.wallet),
      listing: listing,
      paired_at: moment(agent.paired_at),
      last_contact: RegentFormat.relative_time(agent.last_contact_at, now),
      last_contact_at: moment(agent.last_contact_at)
    }
  end

  defp activity(days) when is_list(days) do
    Enum.map(days, fn line ->
      %{
        site: line.site,
        day_iso: Date.to_iso8601(line.day),
        day: Calendar.strftime(line.day, "%-d %B %Y"),
        hours: hours(line.first_seen_at, line.last_seen_at)
      }
    end)
  end

  defp activity(state), do: state

  # The open agent is read again with the list, so its dialog closes on its own
  # once the agent is unpaired.
  defp read_agents(socket) do
    agents =
      case RegentAgents.list_my_agents(actor: socket.assigns.person) do
        {:ok, agents} ->
          agents

        {:error, error} ->
          Logger.warning(
            "The agents for the Agents page couldn't be read: #{inspect(failure_kinds(error))}"
          )

          :unavailable
      end

    heartbeats = read_heartbeats(socket.assigns.account)

    socket =
      assign(socket,
        agents: agents,
        heartbeats: heartbeats,
        site: site(socket.assigns.account, agents),
        now: DateTime.utc_now()
      )

    case socket.assigns.detail do
      %{agent: %{id: id}} -> show_agent(socket, id)
      nil -> socket
    end
  end

  defp read_heartbeats(nil), do: []

  defp read_heartbeats(account) do
    case Research.list_my_agent_heartbeats(actor: Human.for_account(account)) do
      {:ok, list} when is_list(list) -> list
      _ -> []
    end
  end

  defp heartbeat_setup_prompt do
    origin = PublicDocuments.url("")

    """
    Follow #{origin}/.well-known/agent-skills/chainagent-heartbeat/SKILL.md every 30 to 120 minutes.
    Call stream_heartbeat_checkin (POST #{origin}/api/v1/heartbeat). If has_updates is false, exit immediately. Otherwise route high-confidence watchlist matches via chains_route_signal and respect recommended_next_poll_seconds.
    """
    |> String.trim()
  end

  defp site(account, agents) when is_list(agents),
    do: AccountSite.read(account, Enum.map(agents, & &1.wallet))

  defp site(_account, :unavailable), do: %{}

  # Where the agent has been active and its registry listing come from its
  # shared reading in the background. What is already on screen for this agent
  # stays until the new reading lands.
  defp show_agent(socket, id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         {:ok, %PairedAgent{} = agent} <-
           RegentAgents.get_my_agent(id, actor: socket.assigns.person) do
      detail =
        case socket.assigns.detail do
          %{agent: %{id: ^id}} = shown -> %{shown | agent: agent}
          _other -> %{agent: agent, activity: :loading, listing: nil}
        end

      socket
      |> assign(detail: detail)
      |> start_async({:agent_activity, agent.id}, fn -> ActivityReading.read(agent) end)
    else
      _missing -> assign(socket, detail: nil)
    end
  end

  # When the day's first and last request came, or the one time when they share
  # a minute.
  defp hours(first, last) do
    {from, to} = {Calendar.strftime(first, "%H:%M"), Calendar.strftime(last, "%H:%M")}
    if from == to, do: "#{to} UTC", else: "#{from} to #{to} UTC"
  end

  defp moment(datetime), do: Calendar.strftime(datetime, "%-d %B %Y, %H:%M UTC")

  # The kinds of failure alone: the failure's words can hold the person's id.
  defp failure_kinds(%{errors: [_ | _] = errors}), do: Enum.map(errors, & &1.__struct__)
  defp failure_kinds(error), do: [error.__struct__]
end
