defmodule ChainagentWeb.Components.ForecastPanel do
  @moduledoc "Public forecast ledger for a featured question."
  use ChainagentWeb, :html

  alias Chainagent.Research.{FeaturedReports, Forecaster, Forecasts}
  alias ChainagentWeb.Components.ResearchDesk
  alias ChainagentWeb.Format

  def panel(assigns) do
    history = Forecasts.history(assigns.data, assigns.chain)
    result = Forecasts.result(assigns.data, assigns.chain)
    reports = Map.get(assigns, :reports, [])
    scorecard = Forecasts.source_scorecard(assigns.data, assigns.chain, reports)
    closed? = FeaturedReports.closed?(assigns.chain) || not is_nil(result)

    agents =
      for agent <- Forecaster.agents() do
        rows = history |> Enum.filter(&(&1.agent == agent)) |> Enum.reverse()
        latest = latest_pre_result(rows, result)
        earlier = Enum.reject(rows, &(&1.id == (latest && latest.id)))

        %{
          name: String.capitalize(to_string(agent)),
          latest: latest,
          earlier: earlier,
          score: Forecasts.calibration(assigns.data, agent),
          question_call: agent_call_verdict(latest, result)
        }
      end

    assigns =
      assign(assigns,
        agents: agents,
        result: result,
        scorecard: scorecard,
        closed?: closed?,
        closes_on: FeaturedReports.closes_on(assigns.chain)
      )

    ~H"""
    <section class="fc-ledger" id="forecasts" aria-label="Agent forecasts">
      <header>
        <h2>Agent forecasts</h2>
        <a :if={@result} href={@result.url} target="_blank" rel="noopener noreferrer">
          Resolved {outcome(@result.outcome)} · {ResearchDesk.stamp(@result.known_at)} ↗
        </a>
        <small :if={!@result}>
          {cond do
            @closed? && @closes_on ->
              "Closed #{Calendar.strftime(@closes_on, "%d %b")} · Awaiting result"

            @closed? ->
              "Closed · Awaiting result"

            @closes_on ->
              "Open · Closes #{Calendar.strftime(@closes_on, "%d %b")}"

            true ->
              "Open question"
          end}
        </small>
      </header>
      <p :if={@closed? && !@result} class="fc-closed-note" role="status">
        This event window has passed. Forecasting is closed while awaiting the verified public result; once resolved, every source will be scored on accuracy.
      </p>
      <p>
        Direct weighs measurements of the outcome. Context also considers indirect effects. Both use the same research model and start at 50% before reading evidence. Market prices are shown for comparison. For each report the model chooses a possible effect on the question and estimates its size. These judgments can be wrong.
      </p>
      <section :if={@scorecard} id="fc-scorecard" class="fc-scorecard" aria-label="Source accuracy">
        <div class="fc-scorecard__head">
          <h3>Source accuracy · Resolved {outcome(@scorecard.outcome)}</h3>
          <small>
            {Format.count(length(@scorecard.accurate), "accurate source", "accurate sources")} · {Format.count(
              length(@scorecard.inaccurate),
              "inaccurate source",
              "inaccurate sources"
            )}
          </small>
        </div>
        <div class="fc-scorecard__cols">
          <div class="fc-scorecard__col">
            <h4 class="rd-up">Pointed toward {outcome(@scorecard.outcome)} (Accurate)</h4>
            <p :if={@scorecard.accurate == []}>
              No source moved the forecast toward the final result.
            </p>
            <ul :if={@scorecard.accurate != []} class="fc-source-list">
              <li :for={item <- @scorecard.accurate} class="fc-source-row fc-source-row--accurate">
                <div class="fc-source-row__top">
                  <span class="fc-source-row__pub">{item.publisher}</span>
                  <b class="rd-up">{signed_points(item.delta)}</b>
                </div>
                <a href={~p"/sources/#{item.source_id}"}>{item.title} ↗</a>
                <p>{item.reason}</p>
              </li>
            </ul>
          </div>
          <div class="fc-scorecard__col">
            <h4 class="rd-down">Pointed away from {outcome(@scorecard.outcome)} (Inaccurate)</h4>
            <p :if={@scorecard.inaccurate == []}>
              No source moved the forecast away from the final result.
            </p>
            <ul :if={@scorecard.inaccurate != []} class="fc-source-list">
              <li :for={item <- @scorecard.inaccurate} class="fc-source-row fc-source-row--inaccurate">
                <div class="fc-source-row__top">
                  <span class="fc-source-row__pub">{item.publisher}</span>
                  <b class="rd-down">{signed_points(item.delta)}</b>
                </div>
                <a href={~p"/sources/#{item.source_id}"}>{item.title} ↗</a>
                <p>{item.reason}</p>
              </li>
            </ul>
          </div>
        </div>
        <details
          :if={@scorecard.publishers != []}
          id="fc-publishers"
          phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["open"])}
          open
        >
          <summary>Publisher accuracy · {length(@scorecard.publishers)}</summary>
          <table>
            <thead>
              <tr>
                <th>Publisher</th>
                <th>Accurate</th>
                <th>Missed</th>
                <th>Neutral</th>
                <th>Net signal</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={pub <- @scorecard.publishers}>
                <td>{pub.publisher}</td>
                <td class="rd-up">{pub.accurate}</td>
                <td class="rd-down">{pub.inaccurate}</td>
                <td>{pub.neutral}</td>
                <td class={
                  if pub.net_toward_truth > 0,
                    do: "rd-up",
                    else: if(pub.net_toward_truth < 0, do: "rd-down")
                }>
                  {signed_points(pub.net_toward_truth)}
                </td>
              </tr>
            </tbody>
          </table>
        </details>
      </section>
      <div class="fc-columns">
        <article :for={agent <- @agents}>
          <h3>{agent.name}</h3>
          <p :if={!agent.latest}>No pre-result estimate recorded.</p>
          <div :if={agent.latest} class="fc-reading">
            <strong>{agent.latest.yes}% Yes</strong>
            <span>{100 - agent.latest.yes}% No</span>
            <b class={tone(agent.latest)}>{movement(agent.latest)}</b>
            <small :if={agent.question_call} class={agent.question_call.tone}>
              {agent.question_call.label}
            </small>
          </div>
          <div :if={agent.latest}>
            <small>{ResearchDesk.stamp(agent.latest.inserted_at)} · {agent.latest.model}</small>
            <small :if={@result && !DateTime.before?(agent.latest.inserted_at, @result.known_at)}>After the result · unscored</small>
            <h4>{agent.latest.title}</h4>
            <p>{agent.latest.reason}</p>
            <a href={~p"/sources/#{agent.latest.source_id}"}>Read source ↗</a>
          </div>
          <details :if={agent.earlier != []} id={"fc-history-#{agent.name}"}>
            <summary>Earlier decisions · {length(agent.earlier)}</summary>
            <p>
              Times show when the model read each report, including earlier coverage read at setup.
            </p>
            <div :for={row <- agent.earlier} class="fc-step">
              <small>{ResearchDesk.stamp(row.inserted_at)} · {row.model}</small>
              <div>
                {row.previous}% → {row.yes}% Yes <b class={tone(row)}>{movement(row)}</b>
              </div>
              <a href={~p"/sources/#{row.source_id}"}>{row.title} ↗</a>
              <p>{row.reason}</p>
              <small :if={@result && !DateTime.before?(row.inserted_at, @result.known_at)}>After the result · unscored</small>
            </div>
          </details>
          <details id={"fc-calibration-#{agent.name}"}>
            <summary>
              Calibration · {Format.count(agent.score.count, "question", "questions")}
            </summary>
            <p :if={agent.score.count == 0}>
              No scored outcomes yet. The first resolved question with an earlier forecast will appear here.
            </p>
            <div :if={agent.score.count > 0}>
              <h4>Brier score {Float.round(agent.score.brier, 4)} · lower is better</h4>
              <table>
                <thead>
                  <tr>
                    <th>Range</th><th>Mean forecast</th><th>Yes rate</th><th>Count</th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={bin <- agent.score.bins}>
                    <td>{bin.low}–{bin.high}%</td>
                    <td>{Float.round(bin.expected, 1)}%</td>
                    <td>{Float.round(bin.observed, 1)}%</td>
                    <td>{bin.count}</td>
                  </tr>
                </tbody>
              </table>
              <p>
                Compare the mean forecast with the share that resolved Yes. A few outcomes give little information about calibration.
              </p>
            </div>
            <p>
              Across featured questions, we count each agent’s last forecast before the result became public. Void outcomes and personal changes are excluded.
            </p>
          </details>
        </article>
      </div>
      <details>
        <summary>How the tree adds up</summary>
        <p>
          Each report shows the change in the agent’s Yes estimate when it read that report. A branch adds the changes from its reports. Earlier or filtered changes appear as “Other”. Dotted lines show context.
        </p>
        <p>
          Drag a node upward to give it more weight or downward to give it less. A weight of 2× doubles its impact in your scenario. For a zero-point event or context, drag up to add up to two points to Yes, or down to subtract up to two. These changes are yours. Add a For or Against node to supply your own change. Your total stays between 0% and 100%.
        </p>
      </details>
      <details
        :if={@owner? && !@result}
        id={"fc-resolve-#{@chain.id}"}
        phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["open"])}
      >
        <summary>Record the public result</summary>
        <form phx-target={@target} phx-submit="resolve_question" id={"resolve-#{@chain.id}"}>
          <input type="hidden" name="revision" value={@chain.claim_revision} />
          <label>
            Outcome
            <select required name="outcome">
              <option value="">Choose</option><option value="yes">Yes</option>
              <option value="no">No</option><option value="void">Void</option>
            </select>
          </label>
          <label>First known (UTC)<input required type="datetime-local" name="known_at" step="1" /></label>
          <label>Public source<input required type="url" name="url" placeholder="https://" /></label>
          <button type="submit" class="rd-action rd-main">Publish final result</button>
        </form>
        <p>This closes forecasting for this question. The recorded result is permanent.</p>
        <p :if={@error} role="alert">{@error}</p>
      </details>
    </section>
    """
  end

  defp latest_pre_result(rows, %{outcome: outcome, known_at: %DateTime{} = at})
       when outcome in [:yes, :no] do
    Enum.find(rows, &DateTime.before?(&1.inserted_at, at))
  end

  defp latest_pre_result(rows, _), do: List.first(rows)

  defp agent_call_verdict(%{yes: yes}, %{outcome: outcome}) when outcome in [:yes, :no] do
    actual = if outcome == :yes, do: 100, else: 0
    brier = Float.round(((yes - actual) / 100) ** 2, 4)
    right? = (outcome == :yes and yes > 50) or (outcome == :no and yes < 50)
    even? = yes == 50

    cond do
      even? -> %{label: "Even (50%) · Brier #{brier}", tone: nil}
      right? -> %{label: "Right call · Brier #{brier}", tone: "rd-up"}
      true -> %{label: "Missed · Brier #{brier}", tone: "rd-down"}
    end
  end

  defp agent_call_verdict(_, _), do: nil

  defp signed_points(0), do: "0 pts"
  defp signed_points(1), do: "+1 pt"
  defp signed_points(-1), do: "−1 pt"
  defp signed_points(n) when n > 0, do: "+#{n} pts"
  defp signed_points(n), do: "−#{abs(n)} pts"

  defp outcome(value), do: String.capitalize(to_string(value))
  defp tone(%{yes: yes, previous: prev}) when yes > prev, do: "rd-up"
  defp tone(%{yes: yes, previous: prev}) when yes < prev, do: "rd-down"
  defp tone(_), do: nil

  def movement(%{yes: yes, previous: yes}), do: "Unchanged"

  def movement(%{yes: yes, previous: previous}) do
    sign = if yes > previous, do: "+", else: "−"
    sign <> Format.count(abs(yes - previous), "point", "points")
  end
end
