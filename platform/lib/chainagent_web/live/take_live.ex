defmodule ChainagentWeb.TakeLive do
  @moduledoc "A published Take or the reader's own draft, with evidence and paper performance."

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Autotake
  alias Chainagent.Autotake.{Evidence, Operations}
  alias Chainagent.Research.DataCatalog
  alias ChainagentWeb.AutotakeJSON
  alias ChainagentWeb.Components.{AgentCopy, AutotakeParts}
  alias ChainagentWeb.{Format, Read}

  @impl true
  def mount(socket),
    do:
      {:ok,
       socket
       |> AutotakeParts.init()
       |> assign(
         detail: %Read{},
         critique_reset: 0,
         evidence_limit: 20,
         receipts_limit: 25,
         posts_limit: 20
       )}

  @impl true
  def update(%{id: id, account: account, lease: lease, take: take}, socket) do
    socket =
      socket
      |> assign(id: id, lease: lease)
      |> AutotakeParts.with_account(account)

    owner = {take.id, take.version, socket.assigns.actor}

    if socket.assigns.detail.owner == owner,
      do: {:ok, socket},
      else:
        {:ok,
         socket |> assign(notice: nil, operation_id: Ecto.UUID.generate()) |> load(take, owner)}
  end

  defp load(socket, take, owner) do
    actor = socket.assigns.actor

    if take.status != :published and
         (is_nil(actor) or take.human_account_id != actor.human_account_id) do
      raise ChainagentWeb.NotFoundError
    end

    Read.now(socket, :detail, owner, fn -> detail(take, actor) end)
  end

  defp detail(take, actor) do
    portfolio = List.first(take.portfolios)

    with {:ok, receipts} <- receipts(portfolio, actor),
         {:ok, parent} <- public_parent(take.parent_take_id),
         {:ok, posts} <- public_thread(take) do
      {:ok, %{take: take, portfolio: portfolio, receipts: receipts, parent: parent, posts: posts}}
    end
  end

  defp get_take(id, actor) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> Autotake.get_take(uuid, actor: actor, load: Autotake.take_loads())
      :error -> {:ok, nil}
    end
  end

  defp receipts(nil, _actor), do: {:ok, []}
  defp receipts(%{last_execution_id: nil}, _actor), do: {:ok, []}

  defp receipts(portfolio, actor),
    do: Autotake.list_execution_receipts(portfolio.id, portfolio.last_execution_id, actor: actor)

  defp public_thread(%{status: :published, id: id}),
    do: Autotake.list_take_buzz_posts(id, actor: nil, load: [])

  defp public_thread(_draft), do: {:ok, []}

  defp public_parent(nil), do: {:ok, nil}
  defp public_parent(id), do: Autotake.get_take(id, actor: nil, load: [:portfolios])

  def agent_markdown(id) do
    with {:ok, take} when not is_nil(take) <- get_take(id, nil),
         {:ok, data} <- detail(take, nil) do
      {:ok, markdown_detail(data)}
    else
      {:ok, nil} -> {:error, :not_found}
      error -> error
    end
  end

  defp markdown_detail(data) do
    %{take: take, portfolio: portfolio} = data

    strategies =
      Enum.map(take.strategies, fn strategy ->
        "- #{AutotakeParts.markdown(strategy.name)} · #{strategy.strategy_type} · #{Enum.join(strategy.universe, ", ")}"
      end)

    evidence =
      Enum.map(take.evidence, fn item ->
        source =
          if Evidence.web_url?(item.url), do: " · #{AutotakeParts.markdown(item.url)}", else: ""

        "- #{AutotakeParts.markdown(item.content)}#{source}"
      end)

    receipts =
      Enum.map(data.receipts, fn receipt ->
        "- #{DateTime.to_date(receipt.executed_at)} · #{receipt.action} #{receipt.quantity} #{receipt.asset} at $#{receipt.price} · fee $#{receipt.fee} · #{receipt.content_hash}"
      end)

    sections = [
      "# #{AutotakeParts.markdown(take.title)}",
      AutotakeParts.markdown(take.description),
      "Category · #{AutotakeParts.markdown(take.category)}",
      take.forecast_value && "Forecast · #{AutotakeParts.markdown(take.forecast_value)}",
      data.parent && "[Parent Take](/takes/#{data.parent.id})",
      markdown_portfolio(portfolio),
      markdown_list("Strategies", strategies),
      markdown_list("Evidence", evidence),
      markdown_list("Trade receipts", receipts),
      markdown_list(
        "Buzz",
        Enum.map(data.posts, &("- #{&1.kind} · " <> AutotakeParts.markdown(&1.content)))
      ),
      "[Board](/board) · [Buzz](/buzz)"
    ]

    Enum.join(Enum.reject(sections, &is_nil/1), "\n\n") <> "\n"
  end

  defp markdown_portfolio(nil), do: "Forecast only. No paper portfolio."

  defp markdown_portfolio(p) do
    "## Paper portfolio\n\n#{p.mode} · Equity $#{p.equity_usd} · Return #{p.total_return_pct}% · Drawdown #{p.max_drawdown_pct}% · Benchmark #{p.benchmark_return_pct}%\n\n[Valuations and receipts](/api/v1/portfolios/#{p.id}/performance)"
  end

  defp markdown_list(_title, []), do: nil
  defp markdown_list(title, rows), do: "## #{title}\n\n" <> Enum.join(rows, "\n")

  @impl true
  def handle_event(
        event,
        params,
        %{assigns: %{actor: actor, detail: %{value: %{take: take}}}} = socket
      )
      when not is_nil(actor) and
             event in [
               "fork_take",
               "publish_take",
               "resolve_take",
               "critique",
               "edit",
               "evidence",
               "simulate"
             ] do
    if allowed_action?(event, take, actor) do
      run_action(event, params, take, actor, socket)
    else
      {:noreply, assign(socket, :notice, "This action is unavailable on this Take.")}
    end
  end

  def handle_event("show_more_take", %{"section" => "evidence"}, socket),
    do: {:noreply, update(socket, :evidence_limit, &(&1 + 20))}

  def handle_event("show_more_take", %{"section" => "receipts"}, socket),
    do: {:noreply, update(socket, :receipts_limit, &(&1 + 25))}

  def handle_event("show_more_take", %{"section" => "posts"}, socket),
    do: {:noreply, update(socket, :posts_limit, &(&1 + 20))}

  def handle_event(_event, _params, socket),
    do: {:noreply, assign(socket, :notice, "Sign in to act on this Take.")}

  defp allowed_action?(event, take, _) when event in ["fork_take", "critique"],
    do: take.status == :published

  defp allowed_action?(event, take, actor) when event in ["edit", "publish_take"],
    do: take.status == :draft and owner?(take, actor)

  defp allowed_action?(_, take, actor), do: owner?(take, actor)

  defp owner?(take, actor), do: actor != nil and actor.human_account_id == take.human_account_id

  defp run_action(event, params, take, actor, socket) do
    {tool, input} = action(event, take.id, socket.assigns.operation_id, params)

    case Operations.run(tool, input, actor) do
      {:ok, _, %{take: fork}} when tool == :takes_fork ->
        {:noreply, push_navigate(socket, to: ~p"/takes/#{fork.id}")}

      {:ok, _, _} when tool == :buzz_post ->
        {:noreply,
         socket
         |> assign(
           operation_id: Ecto.UUID.generate(),
           critique_reset: socket.assigns.critique_reset + 1,
           notice: "Critique posted to Buzz."
         )
         |> load(take, socket.assigns.detail.owner)}

      {:ok, _, _} ->
        {:noreply, push_navigate(socket, to: ~p"/takes/#{take.id}")}

      {:error, _, error} ->
        {:noreply, AutotakeParts.refusal(socket, error)}
    end
  end

  defp action("edit", id, _, params),
    do: {:takes_update, Map.put(Map.take(params, ~w(title description category)), "id", id)}

  defp action("evidence", id, _, params) do
    fields = params |> Map.take(~w(content url kind)) |> Map.reject(fn {_k, v} -> v == "" end)

    metadata =
      case DataCatalog.fetch(params["catalog_key"]) do
        {:ok, feed} ->
          bearing = if params["bearing"] in ["supports", "contradicts"], do: params["bearing"]
          %{"catalog_key" => feed.key, "bearing" => bearing}

        :error ->
          %{}
      end

    {:takes_add_evidence, Map.merge(fields, %{"id" => id, "metadata" => metadata})}
  end

  defp action("simulate", id, operation_id, params) do
    input = %{
      "take_id" => id,
      "operation_id" => operation_id,
      "type" => params["type"],
      "universe" => [params["asset"]],
      "days" => 60,
      "sandbox" => true
    }

    {:strategies_run, input}
  end

  defp action("fork_take", id, operation_id, _),
    do: {:takes_fork, %{"id" => id, "operation_id" => operation_id}}

  defp action("publish_take", id, _, _), do: {:takes_publish, %{"id" => id}}

  defp action("resolve_take", id, _, params),
    do:
      {:takes_resolve,
       %{
         "id" => id,
         "forecast_outcome" => params["forecast_outcome"],
         "forecast_resolved_value" => params["forecast_resolved_value"]
       }}

  defp action("critique", id, operation_id, params),
    do:
      {:buzz_post,
       %{
         "take_id" => id,
         "kind" => "critique",
         "content" => params["content"],
         "operation_id" => operation_id
       }}

  @impl true
  def render(assigns) do
    ~H"""
    <article id="take-page" class="account-page board-page">
      <p :if={@detail.state in [:error, :stale]} role="status">
        This Take could not be loaded. Refresh to try again.
      </p>
      <.article
        :if={@detail.value}
        detail={@detail.value}
        take={@detail.value.take}
        actor={@actor}
        myself={@myself}
        critique_reset={@critique_reset}
        evidence_limit={Map.get(assigns, :evidence_limit, 20)}
        receipts_limit={Map.get(assigns, :receipts_limit, 25)}
        posts_limit={Map.get(assigns, :posts_limit, 20)}
      />
      <p :if={@notice} role="status">{@notice}</p>
    </article>
    """
  end

  defp article(assigns) do
    evidence_shown = Enum.take(assigns.take.evidence, assigns.evidence_limit)
    evidence_more = max(length(assigns.take.evidence) - assigns.evidence_limit, 0)
    receipts_shown = Enum.take(assigns.detail.receipts, assigns.receipts_limit)
    receipts_more = max(length(assigns.detail.receipts) - assigns.receipts_limit, 0)
    posts_shown = Enum.take(assigns.detail.posts, assigns.posts_limit)
    posts_more = max(length(assigns.detail.posts) - assigns.posts_limit, 0)

    assigns =
      assign(assigns,
        evidence_shown: evidence_shown,
        evidence_more: evidence_more,
        receipts_shown: receipts_shown,
        receipts_more: receipts_more,
        posts_shown: posts_shown,
        posts_more: posts_more
      )

    ~H"""
    <section>
      <.page_head title={@take.title} />
      <section class="board-card">
        <p class="board-meta">
          {Format.status_label(@take.status)} · {@take.category} · {@take.author_display_name ||
            "Researcher"}
        </p>
        <p class="take-prose">{@take.description}</p>
        <p :if={@take.forecast_value || @take.forecast_date || @take.forecast_outcome != :pending}>
          Forecast <span :if={@take.forecast_value}> · {@take.forecast_value}</span>
          <span :if={@take.forecast_date}>
            · <time datetime={Date.to_iso8601(@take.forecast_date)}>{@take.forecast_date}</time>
          </span>
          <span
            :if={@take.forecast_outcome in [:confirmed, :falsified]}
            id="take-forecast-outcome"
          >
            · {String.capitalize(to_string(@take.forecast_outcome))}{if @take.forecast_resolved_value,
              do: " (#{@take.forecast_resolved_value})"}
          </span>
          <span
            :if={
              @take.forecast_outcome == :pending && @take.forecast_date &&
                Date.before?(@take.forecast_date, Date.utc_today())
            }
            id="take-forecast-past-due"
          >
            · Past target date · awaiting resolution
          </span>
        </p>
        <AutotakeParts.kpis take={@take} />
        <.link patch={~p"/desk?take=#{@take.id}"} class="take-desk-link">
          Open in Strategy Desk
        </.link>
        <.link :if={@detail.parent} navigate={~p"/takes/#{@detail.parent.id}"}>Parent · {@detail.parent.title}</.link>
        <AgentCopy.controls
          :if={@take.status == :published}
          id={"take-copy-#{@take.id}"}
          kind={:take}
          record={@take}
        />
      </section>
      <.chart
        :if={@detail.portfolio && @detail.portfolio.valuations != []}
        portfolio={@detail.portfolio}
        parent={@detail.parent}
        receipts={@detail.receipts}
      />
      <section :for={strategy <- @take.strategies} class="board-card">
        <h2>{strategy.name}</h2>
        <p>{Enum.join(strategy.universe, " · ")}</p>
        <details>
          <summary>Strategy rules</summary><pre class="take-strategy-json" tabindex="0"><code>{Jason.encode!(AutotakeJSON.strategy(strategy), pretty: true)}</code></pre>
        </details>
      </section>
      <section :if={@take.evidence != []} class="board-card">
        <h2>Evidence</h2>
        <ul class="take-evidence-list">
          <li :for={item <- @evidence_shown}>
            <span class="take-prose">{item.content}</span>
            <span :if={Evidence.web_url?(item.url)}>
              ·
              <.link
                href={item.url}
                title={item.url}
                rel="noopener noreferrer nofollow ugc"
                class="take-evidence__url"
              >
                {Format.short_url(item.url)}
              </.link>
            </span>
          </li>
        </ul>
        <div :if={@evidence_more > 0} class="chain-more">
          <Regent.Primitives.button
            type="button"
            variant="secondary"
            phx-click="show_more_take"
            phx-value-section="evidence"
            phx-target={@myself}
          >
            Show more ({Format.int(@evidence_more)} remaining)
          </Regent.Primitives.button>
        </div>
      </section>
      <details :if={@detail.receipts != []} class="board-card">
        <summary>Trade receipts ({Format.int(length(@detail.receipts))})</summary>
        <ol class="take-receipts">
          <li :for={receipt <- @receipts_shown}>
            {DateTime.to_date(receipt.executed_at)} · {receipt.action} {Format.decimal(
              receipt.quantity
            )} {receipt.asset} at ${Format.decimal(receipt.price)}
          </li>
        </ol>
        <div :if={@receipts_more > 0} class="chain-more">
          <Regent.Primitives.button
            type="button"
            variant="secondary"
            phx-click="show_more_take"
            phx-value-section="receipts"
            phx-target={@myself}
          >
            Show more ({Format.int(@receipts_more)} remaining)
          </Regent.Primitives.button>
        </div>
      </details>
      <.owner_tools :if={owner?(@take, @actor)} take={@take} myself={@myself} />
      <section :if={@take.status == :published} id="take-buzz" class="board-card">
        <h2>Buzz on this Take</h2>
        <p :if={@detail.posts == []}>No posts yet.</p>
        <article
          :for={post <- @posts_shown}
          id={"take-post-#{post.id}"}
          class={["board-post", post.kind == :critique && "board-post--critique"]}
        >
          <p class="board-meta">
            {post.author_display_name || "Researcher"} · {AutotakeParts.label(
              Atom.to_string(post.kind)
            )}
          </p>
          <h3 :if={post.subject} class="board-thread__subject">{post.subject}</h3>
          <AutotakeParts.post_content text={post.content} />
          <AgentCopy.controls id={"take-buzz-copy-#{post.id}"} kind={:buzz} record={post} />
        </article>
        <div :if={@posts_more > 0} class="chain-more">
          <Regent.Primitives.button
            type="button"
            variant="secondary"
            phx-click="show_more_take"
            phx-value-section="posts"
            phx-target={@myself}
          >
            Show more ({Format.int(@posts_more)} remaining)
          </Regent.Primitives.button>
        </div>
      </section>
      <section class="board-card">
        <h2>Research actions</h2>
        <AutotakeParts.sign_in :if={!@actor} />
        <Regent.Primitives.button
          :if={@actor && @take.status == :published}
          type="button"
          phx-click="fork_take"
          phx-target={@myself}
        >Fork Take</Regent.Primitives.button>
        <Regent.Primitives.button
          :if={@actor && @take.status == :draft && @actor.human_account_id == @take.human_account_id}
          type="button"
          phx-click="publish_take"
          phx-target={@myself}
        >Publish Take</Regent.Primitives.button>
        <form
          :if={@actor && @take.status == :published}
          id={"take-critique-#{@critique_reset}"}
          class="board-form"
          phx-update="ignore"
          phx-submit="critique"
          phx-target={@myself}
        >
          <label>Critique <textarea name="content" required minlength="2" maxlength="4000"></textarea></label>
          <Regent.Primitives.button type="submit" variant="secondary">Post critique</Regent.Primitives.button>
        </form>
      </section>
    </section>
    """
  end

  defp owner_tools(assigns) do
    has_sim? = Enum.any?(assigns.take.portfolios, &(&1.valuations != []))
    assigns = assign(assigns, :has_sim?, has_sim?)

    ~H"""
    <section class="board-card">
      <div :if={@take.status == :draft} id="take-draft-guide" class="take-draft-guide">
        <h2>Build your Autotake</h2>
        <p class="board-meta">
          {if @has_sim?,
            do:
              "Paper strategy simulated. Add any remaining evidence below, then click Publish Take.",
            else:
              "Attach dated evidence below, open Paper strategy to run a 60-day simulation, then click Publish Take."}
        </p>
      </div>
      <details :if={@take.status == :draft}>
        <summary>Edit draft</summary>
        <form
          id="take-edit"
          class="board-form"
          phx-update="ignore"
          phx-submit="edit"
          phx-target={@myself}
        >
          <label>Title
          <input name="title" value={@take.title} minlength="3" maxlength="160" required /></label>
          <label>Thesis <textarea name="description" minlength="5" maxlength="10000" required>{@take.description}</textarea></label>
          <label>Category <input name="category" value={@take.category} maxlength="40" required /></label>
          <Regent.Primitives.button type="submit" variant="secondary">Save changes</Regent.Primitives.button>
        </form>
      </details>
      <details>
        <summary>Add evidence</summary>
        <form
          id="take-evidence"
          class="board-form"
          phx-update="ignore"
          phx-submit="evidence"
          phx-target={@myself}
        >
          <label>Kind
          <select name="kind"><option value="link">Source link</option><option value="rationale">
            Rationale
          </option><option value="market_data">Market data</option><option value="forecast_update">
            Forecast update
          </option></select></label>
          <label>Evidence <textarea name="content" minlength="2" maxlength="4000" required></textarea></label>
          <label>Source URL <input type="url" name="url" maxlength="2048" /></label>
          <label>
            Inventory input
            <select name="catalog_key">
              <option value="">No catalog input</option>
              <option :for={feed <- DataCatalog.list()} value={feed.key}>{feed.name}</option>
            </select>
          </label>
          <label>
            Effect on this Take in Inventory
            <select name="bearing">
              <option value="">No change</option>
              <option value="supports">Supports</option>
              <option value="contradicts">Challenges</option>
            </select>
          </label>
          <Regent.Primitives.button type="submit" variant="secondary">Add evidence</Regent.Primitives.button>
        </form>
      </details>
      <details
        :if={@take.forecast_outcome == :pending}
        id="take-resolve-panel"
        phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["open"])}
      >
        <summary>Resolve forecast</summary>
        <p>Record the actual outcome once the forecast date or event passes.</p>
        <form
          id="take-resolve-form"
          class="board-form"
          phx-submit="resolve_take"
          phx-target={@myself}
        >
          <label>
            Outcome
            <select name="forecast_outcome" required>
              <option value="confirmed">Confirmed</option>
              <option value="falsified">Falsified</option>
            </select>
          </label>
          <label>
            Actual result
            <input
              name="forecast_resolved_value"
              placeholder="e.g. Opened at $174M domestic, below $400M target"
              maxlength="240"
            />
          </label>
          <Regent.Primitives.button type="submit" variant="secondary">Record outcome</Regent.Primitives.button>
        </form>
      </details>
      <details>
        <summary>Paper strategy</summary>
        <p>
          Run a 60-day paper strategy using synthetic daily prices. Results and trade receipts stay with this Take.
        </p>
        <form
          id="take-simulate"
          class="board-form"
          phx-update="ignore"
          phx-submit="simulate"
          phx-target={@myself}
        >
          <label>Strategy
          <select name="type"><option value="buy_and_hold">Buy and hold</option><option value="dca">
            Dollar-cost averaging
          </option><option value="momentum">Momentum</option></select></label>
          <label>Trading pair
          <input name="asset" placeholder="BTC-USD" value="BTC-USD" maxlength="28" required /></label>
          <Regent.Primitives.button type="submit" variant="secondary">Run simulation</Regent.Primitives.button>
        </form>
      </details>
    </section>
    """
  end

  defp chart(assigns) do
    parent = assigns.parent && List.first(assigns.parent.portfolios)
    parent_points = if parent, do: parent.valuations, else: []

    turnover =
      Enum.reduce(assigns.receipts, %{}, fn receipt, totals ->
        date = receipt.executed_at |> DateTime.to_date() |> Date.to_iso8601()
        notional = receipt.price |> Decimal.mult(receipt.quantity) |> Decimal.to_float()
        Map.update(totals, date, notional, &(&1 + notional))
      end)

    data = %{
      points: assigns.portfolio.valuations,
      start: Decimal.to_float(assigns.portfolio.starting_cash_usd),
      parent: parent_points,
      parentStart: parent && Decimal.to_float(parent.starting_cash_usd),
      turnover: turnover
    }

    assigns = assign(assigns, :data, Jason.encode!(data))

    ~H"""
    <section
      id={"take-chart-#{@portfolio.id}"}
      class="board-card board-chart"
      phx-hook="AutotakeChart"
      phx-update="ignore"
      data-chart={@data}
    >
      <h2>Paper equity</h2>
      <p data-legend>Recorded daily equity in US dollars.</p>
      <svg
        width="100%"
        height="190"
        viewBox="0 0 600 180"
        preserveAspectRatio="none"
        role="img"
        aria-label="Paper equity and risk comparison"
      >
        <path
          data-comparison
          fill="none"
          stroke="#ad8640"
          stroke-width="2"
          vector-effect="non-scaling-stroke"
        >
        </path>
        <path
          data-take
          fill="none"
          stroke="#168b80"
          stroke-width="2.5"
          vector-effect="non-scaling-stroke"
        >
        </path>
        <path
          data-scenario
          fill="none"
          stroke="#8782ee"
          stroke-dasharray="5 4"
          stroke-width="2"
          vector-effect="non-scaling-stroke"
        >
        </path>
        <line
          data-cursor
          x1="0"
          x2="0"
          y1="2"
          y2="178"
          stroke="currentColor"
          stroke-opacity="0.45"
          vector-effect="non-scaling-stroke"
        >
        </line>
      </svg>
      <label>Valuation date
      <input
        type="range"
        data-scrub
        min="0"
        step="1"
        aria-describedby={"take-point-#{@portfolio.id}"}
      /></label>
      <p id={"take-point-#{@portfolio.id}"} data-tooltip role="status"></p>
      <fieldset class="board-form">
        <legend>Risk scenario</legend>
        <p>
          The cap sets the share invested in this Take. The rest stays in cash. Extra fees apply to recorded trade volume. A stop moves the position to cash after that day’s close.
        </p>
        <label>Drawdown stop (%)
        <input type="range" data-risk="stop" min="1" max="100" value="100" /><output>100</output></label>
        <label>Position cap (%)
        <input type="range" data-risk="cap" min="0" max="100" value="100" /><output>100</output></label>
        <label>Extra fee (bps)
        <input type="range" data-risk="fee" min="0" max="100" value="0" /><output>0</output></label>
      </fieldset>
      <p data-kpis aria-live="polite"></p>
    </section>
    """
  end
end
