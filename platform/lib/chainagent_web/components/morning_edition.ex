defmodule ChainagentWeb.Components.MorningEdition do
  @moduledoc "The last day in Watching, with a source trail for every decision."
  use ChainagentWeb, :html

  alias Chainagent.Research.MorningBrief
  alias ChainagentWeb.Components.{ChainParts, ResearchDesk}
  alias ChainagentWeb.{Format, PublicDocuments}

  def briefing(assigns) do
    edition = assigns.edition
    rows = if assigns.expanded?, do: edition.updates, else: Enum.take(edition.updates, 3)
    active = Enum.find(rows, List.first(rows), &(&1.id == assigns.selected))
    hour = edition.hours[assigns.selected]

    assigns =
      assign(assigns, rows: rows, active: active, hour: hour, count: length(edition.updates))

    ~H"""
    <section id="morning" aria-labelledby="morning-title">
      <header class="mb-dawn">
        <div>
          <small class="rd-gold">
            {Calendar.strftime(@edition.at, "%A · %d %B")}
            <span> / {if @edition.sample?, do: "Public preview", else: "Your last 24 hours"}</span>
          </small>
          <h1 id="morning-title">Morning <em>briefing</em></h1>
          <p :if={@edition.sample? && @edition.questions > 0}>
            The last 24 hours across {Format.count(
              @edition.questions,
              "public question",
              "public questions"
            )}.
            Watch a chain to make this yours.
          </p>
          <p :if={@edition.sample? && @edition.questions == 0}>
            Follow a question to start your daily briefing.
          </p>
          <p :if={!@edition.sample? && @count > 0}>
            {Format.count(@count, "update", "updates")} from your research. {summary(@edition)}
          </p>
          <p :if={!@edition.sample? && @count == 0}>
            Your questions are quiet. No new activity in the past 24 hours.
          </p>
          <div class="rd-actions">
            <span>As of {Calendar.strftime(@edition.at, "%H:%M UTC")}</span>
            <button type="button" phx-click="refresh_brief" phx-target={@target}>Refresh ↻</button>
          </div>
        </div>
        <.sunrise edition={@edition} selected={@selected} target={@target} />
      </header>
      <div :if={@count > 0} class="mb-reading">
        <div class="mb-queue">
          <div class="rd-between">
            <h2>{if @expanded?, do: "All updates", else: "Up first"}</h2>
            <small>{Format.count(@count, "update", "updates")}</small>
          </div>
          <button
            :for={{row, number} <- Enum.with_index(@rows, 1)}
            type="button"
            id={"brief-row-#{row.id}"}
            class="mb-row"
            aria-pressed={to_string(!@hour and @active.id == row.id)}
            aria-controls="brief-focus"
            phx-click="open_update"
            phx-target={@target}
            phx-value-id={row.id}
          >
            <span class="mb-num">{pad(number)}</span>
            <span>
              <small>{reason(row)}</small>
              <strong>{Format.truncate(row.claim, 125)}</strong>
            </span>
            <span :if={row.movement} class={["mb-delta", tone(row.movement.change)]}>
              {delta(row.movement.change)}<small>pts</small>
            </span>
            <span :if={!row.movement} class="mb-next">→</span>
          </button>
          <button
            :if={@count > 3}
            type="button"
            class="mb-more"
            phx-click="expand_updates"
            phx-target={@target}
            aria-expanded={to_string(@expanded?)}
          >
            {if @expanded?, do: "Show top three ↑", else: "See all #{@count} updates ↓"}
          </button>
        </div>
        <section
          :if={@hour}
          id="brief-focus"
          class="mb-focus"
          tabindex="-1"
          aria-label="Decisions this hour"
        >
          <div class="rd-between">
            <small class="rd-gold">Jev · {Format.count(length(@hour), "source", "sources")}</small>
            <button
              class="mb-return"
              type="button"
              phx-click="open_update"
              phx-value-id={@active.id}
              phx-target={@target}
            >Back to top story ↗</button>
          </div>
          <h2 aria-live="polite">{interval(@edition.at, @selected)}</h2>
          <.source :for={source <- @hour} source={source} node={nil} />
          <a href="#morning" class="mb-back rd-link">↑ Back to hours</a>
        </section>
        <.focus
          :if={!@hour}
          row={@active}
          sample?={@edition.sample?}
          target={@target}
          account={@account}
          lease={@lease}
        />
      </div>
      <div :if={@count == 0} class="mb-empty rd-between">
        <h2>What would change your mind?</h2>
        <div class="rd-actions">
          <a href="/" class="rd-action">Explore Pulse ↗</a><a
            href="#watch-brief"
            class="rd-action rd-main"
          >Track a question ↓</a>
        </div>
      </div>
    </section>
    """
  end

  defp sunrise(assigns) do
    peak = assigns.edition.hours |> Map.values() |> Enum.map(&length/1) |> Enum.max(fn -> 1 end)
    assigns = assign(assigns, peak: peak)

    ~H"""
    <figure class="mb-horizon">
      <div class="mb-sky" aria-hidden="true">
        <svg aria-hidden="true" viewBox="0 0 600 150" class="mb-sun">
          <circle
            :for={r <- 1..11}
            cx="320"
            cy="123"
            r={96 + r * 10}
            fill="currentColor"
            opacity=".015"
          />
          <path
            :for={i <- 0..30}
            d={sun_band(i)}
            stroke="currentColor"
            stroke-width={max(1, 5 - i * 0.16)}
          />
        </svg>
        <svg aria-hidden="true" class="mb-lines" viewBox="0 0 600 150" preserveAspectRatio="none">
          <path
            :for={n <- 0..14}
            d={"M-5 #{59 + n*6} C126 #{51+n*6} 191 #{142-n*2} 326 #{124+n*2} S517 #{69+n*6} 611 #{78+n*5}"}
          />
          <path :for={n <- 0..9} d={"M-5 #{114+n*5} Q138 #{25+n*12} 297 #{135+n*3} T611 #{42+n*7}"} />
        </svg>
      </div>
      <div
        class="mb-bars"
        role="group"
        aria-label="Jev classifications by hour. Select a bar to review sources."
      >
        <%= for i <- 0..23 do %>
          <% id = "hour-#{i}" %>
          <% n = length(Map.get(@edition.hours, id, [])) %>
          <span :if={n == 0} aria-hidden="true"></span>
          <button
            :if={n > 0}
            type="button"
            title={"#{interval(@edition.at, id)} · #{Format.count(n, "classification", "classifications")}"}
            aria-pressed={to_string(id == @selected)}
            aria-controls="brief-focus"
            phx-click="open_update"
            phx-value-id={id}
            phx-target={@target}
          >
            <svg aria-hidden="true" viewBox="0 0 24 78" preserveAspectRatio="none">
              <path d={"M12 78v-#{2 + round(n * 68 / @peak)}"} />
            </svg>
          </button>
        <% end %>
      </div>
      <figcaption>
        <small>−24h</small><small>Jev · {Format.count(
          @edition.labels,
          "classification",
          "classifications"
        )}{if @edition.labels > 0, do: " · Pick an hour"}</small><small>Now</small>
      </figcaption>
    </figure>
    """
  end

  defp sun_band(i) do
    y = i * 4 + 28
    half = :math.sqrt(96 * 96 - (123 - y) * (123 - y)) |> Float.round(1)
    "M#{320 - half} #{y} H#{320 + half}"
  end

  defp focus(assigns) do
    row = assigns.row
    subject = if row.chain, do: ~p"/chains/#{row.id}", else: ~p"/sources/#{hd(row.evidence).id}"

    sources =
      if row.movement, do: List.delete(row.evidence, row.movement.source), else: row.evidence

    assigns =
      assign(assigns,
        subject: subject,
        prompt: follow_up(row),
        movement: row.movement,
        sources: sources
      )

    ~H"""
    <section id="brief-focus" class="mb-focus" tabindex="-1" aria-label="Selected update">
      <div class="rd-between">
        <small class="rd-gold">{@row.title}</small>
        <small>{ResearchDesk.stamp(@row.changed_at)}</small>
      </div>
      <h2 aria-live="polite">{@row.claim}</h2>
      <div :if={@movement} class="mb-price">
        <div>
          <small>Yes · Polymarket</small>
          <div class="mb-quote">
            {@movement.odds}
            <span class={tone(@movement.change)}>{delta(@movement.change)} pts / 24h</span>
          </div>
          <p>Observed {ResearchDesk.stamp(@movement.source.inserted_at)}</p>
          <a class="rd-link mb-quote-source" href={~p"/sources/#{@movement.source.id}"}>Jev · Signal / Market move ↗</a>
        </div>
        <div :if={@row.balance} class="mb-lean">
          <small>Your private weights</small>
          <strong><span class="rd-up">Yes {@row.balance.yes}</span>
          · <span class="rd-down">No {@row.balance.no}</span></strong>
        </div>
      </div>
      <p :if={@row.keep} class="mb-reason">{@row.keep.reason}</p>
      <p :if={@row.keep && @row.keep.chain}>
        {bearing(@row.keep.bearing)}
        <a class="rd-link" href={~p"/chains/#{@row.keep.chain.id}"}>{@row.keep.chain.claim} ↗</a>
      </p>
      <p :if={@row.balance && !@movement}>
        Your private weights · Yes {@row.balance.yes} · No {@row.balance.no}
      </p>
      <p :if={MorningBrief.against_view?(@row)} class="mb-reason">
        Your private view leans {if @row.balance.yes > @row.balance.no, do: "Yes", else: "No"}.
        The market moved the other way. Check whether independent evidence changed too.
      </p>
      <a :for={feed <- @row.feeds} class="mb-source" href="/inventory?show=pulls">
        <small>Private feed · {ResearchDesk.stamp(feed.inserted_at)}</small>
        <span>{feed.title} ↗</span>
      </a>
      <a
        :for={node <- Enum.filter(@row.nodes, &(&1.via_agent_id || &1.citations == []))}
        class="mb-source"
        href={~p"/chains/#{@row.id}?#{[node: node.id]}"}
      >
        <small>{if node.via_agent_id, do: "Agent added", else: "Chain addition"} · {ResearchDesk.stamp(
          node.inserted_at
        )}</small>
        <span>{node.title || "Chain reference"} ↗</span>
      </a>
      <.source :for={s <- Enum.take(@sources, 1)} source={s} node={event(@row.chain, s)} />
      <details :if={length(@sources) > 1} id={"evidence-#{@row.id}"}>
        <summary>{Format.count(length(@sources) - 1, "more source", "more sources")}</summary>
        <.source :for={s <- Enum.drop(@sources, 1)} source={s} node={event(@row.chain, s)} />
      </details>
      <div class="rd-actions">
        <a class="rd-action rd-main" href={@subject}>{if @row.chain,
          do: "Open chain",
          else: "Inspect source"} ↗</a>
        <ResearchDesk.watch
          :if={@sample? && @row.chain && !@account}
          id={"morning-watch-#{@row.id}"}
          chain={@row.id}
        />
        <.live_component
          :if={@sample? && @row.chain && @account}
          module={ChainagentWeb.WatchChainLive}
          id={"morning-follow-#{@row.id}"}
          notify={@target}
          chain_id={@row.id}
          account={@account}
          lease={@lease}
        />
        <ResearchDesk.copy :if={@prompt} id={"morning-copy-#{@row.id}"} text={@prompt}>
          Copy follow-up
        </ResearchDesk.copy>
      </div>
      <a href={"#brief-row-#{@row.id}"} class="rd-link mb-back">↑ Back to updates</a>
      <details :if={@prompt} class="mb-prompt" id={"assignment-#{@row.id}"}>
        <summary>Preview agent assignment</summary>
        <p>{@prompt}</p>
      </details>
    </section>
    """
  end

  defp event(nil, _), do: nil

  defp event(chain, source) do
    Enum.find(chain.nodes, fn n -> Enum.any?(n.citations, &(&1.source_id == source.id)) end)
  end

  defp source(assigns) do
    ~H"""
    <a class="mb-source" href={~p"/sources/#{@source.id}"}>
      <small :if={@source.label}>
        <b>Jev · {elem(ChainParts.label_mark(@source.label), 0)}</b>
        / {ChainParts.label_reason(@source.label_reason)} · {ResearchDesk.stamp(@source.labelled_at)}
      </small>
      <small :if={!@source.label}>Source · No Jev label yet</small>
      <span>{(@node && @node.title) || @source.title || @source.url} ↗</span>
      <p :if={@node && @node.comment}>{Format.truncate(@node.comment, 215)}</p>
      <span :if={@source.label_basis == :supplied} class="mb-supplied">Based on the supplied title only</span>
    </a>
    """
  end

  # A follow-up is portable. Only public links and the public question may leave Watching.
  defp follow_up(%{chain: %{visibility: :public} = chain, evidence: sources}) do
    links = Enum.map_join(Enum.take(sources, 3), " ", &PublicDocuments.url("/sources/#{&1.id}"))

    ResearchDesk.brief(chain.claim,
      subject:
        "Start at #{PublicDocuments.url("/chains/#{chain.id}")}. Review the last 24 hours. #{links}",
      trigger:
        if(sources != [] && Enum.any?(sources, &(&1.label_reason == :market_move)),
          do: "Independent evidence challenges the latest market move.",
          else: "A new source changes the case for either outcome."
        )
    )
  end

  defp follow_up(%{chain: nil, keep: nil, evidence: [source]}) do
    ResearchDesk.brief("What has changed since this report?",
      subject: "Start at #{PublicDocuments.url("/sources/#{source.id}")}."
    )
  end

  defp follow_up(_), do: nil

  defp reason(row) do
    cond do
      MorningBrief.against_view?(row) -> "Against your view"
      row.keep -> "Your agent saved this"
      row.feeds != [] -> "Private feed match"
      Enum.any?(row.nodes, & &1.via_agent_id) -> "Agent addition"
      row.movement -> "Market move"
      !row.chain -> "Watchlist match"
      row.labels != [] -> "Jev reviewed"
      true -> "New evidence"
    end
  end

  defp summary(%{opposing: 1}), do: "One market moved against your private view."
  defp summary(%{opposing: n}) when n > 1, do: "#{n} markets moved against your private views."

  defp summary(%{kept: n}) when n > 0,
    do: "Your agent saved #{Format.count(n, "source", "sources")}."

  defp summary(%{private_matches: n}) when n > 0,
    do: "#{Format.count(n, "match", "matches")} from your private feeds."

  defp summary(%{updates: [%{title: title, movement: %{change: move, odds: odds}} | _]})
       when move != 0 do
    direction = if move > 0, do: "rose", else: "fell"
    units = if abs(move) == 1, do: "point", else: "points"

    "The Yes price for “#{Format.truncate(title, 54)}” #{direction} #{abs(move)} #{units} to #{odds}."
  end

  defp summary(%{additions: n}) when n > 0,
    do: "#{Format.count(n, "event", "events")} added to your chains."

  defp summary(_), do: "Review the evidence behind each change."

  defp bearing(:supports), do: "Supports"
  defp bearing(:contradicts), do: "Challenges"
  defp bearing(_), do: "Related to"

  defp tone(n) when n > 0, do: "rd-up"
  defp tone(n) when n < 0, do: "rd-down"
  defp tone(_), do: ""
  defp delta(n) when n > 0, do: "+#{n}"
  defp delta(n), do: to_string(n)
  defp pad(n), do: String.pad_leading(Integer.to_string(n), 2, "0")

  defp interval(at, "hour-" <> n) do
    offset = String.to_integer(n) - 24
    "#{hour(at, offset)} – #{hour(at, offset + 1)} UTC"
  end

  defp hour(at, n), do: at |> DateTime.add(n, :hour) |> Calendar.strftime("%H:%M")
end
