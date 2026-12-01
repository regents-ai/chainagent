defmodule ChainagentWeb.BoardLive do
  @moduledoc "Published research and a private draft composer inside the product shell."

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Autotake
  alias Chainagent.Autotake.{BuzzPost, Operations, Portfolio, Strategy, Take}
  alias ChainagentWeb.{AgentShowcase, Motion, Read, ShowcaseParts}
  alias ChainagentWeb.Components.{AgentCopy, AutotakeParts}

  @impl true
  def mount(socket),
    do:
      {:ok,
       socket
       |> AutotakeParts.init()
       |> assign(
         takes: %Read{},
         drafts: %Read{},
         critiques: %Read{},
         query: "",
         category: "",
         strategy: "",
         sort: "return"
       )}

  @impl true
  def update(%{changed: :buzz}, socket), do: {:ok, read_critiques(socket)}
  def update(%{changed: :takes}, socket), do: {:ok, socket |> read_takes() |> read_critiques()}

  def update(%{id: id, account: account, lease: lease}, socket) do
    socket = socket |> assign(id: id, lease: lease) |> AutotakeParts.with_account(account)

    socket =
      if socket.assigns.takes.generation == 0,
        do: socket |> read_takes() |> read_critiques(),
        else: socket

    {:ok, drafts(socket, socket.assigns.actor)}
  end

  defp drafts(%{assigns: %{drafts: %{owner: owner}}} = socket, owner), do: socket
  defp drafts(socket, nil), do: Read.clear(socket, :drafts)

  defp drafts(socket, actor) do
    query = Ash.Query.filter_input(Take, %{status: :draft})

    Read.now(socket, :drafts, actor, fn ->
      Autotake.list_my_takes(query: query, actor: actor, load: [])
    end)
  end

  defp read_critiques(socket) do
    Read.now(socket, :critiques, :public, fn ->
      query = Ash.Query.filter_input(BuzzPost, %{kind: :critique})

      with {:ok, posts} <- Autotake.list_buzz_posts(actor: nil, query: query, load: []),
           do: {:ok, Enum.take(posts, 5)}
    end)
  end

  defp read_takes(socket) do
    Read.now(socket, :takes, :public, fn ->
      paper = Ash.Query.filter_input(Portfolio, %{mode: :paper})

      query =
        Take
        |> Ash.Query.aggregate(:paper_count, :count, :portfolios, query: paper)
        |> Ash.Query.aggregate(:evidence_count, :count, :evidence)

      portfolio =
        Portfolio
        |> Ash.Query.filter_input(%{valuations: %{not_eq: []}})
        |> Ash.Query.select([:mode, :total_return_pct, :max_drawdown_pct, :valuations])
        |> Ash.Query.limit(1)

      strategies = Ash.Query.select(Strategy, [:strategy_type])

      Autotake.list_published_takes(
        actor: nil,
        query: query,
        load: [portfolios: portfolio, strategies: strategies]
      )
    end)
  end

  def agent_markdown do
    with {:ok, takes} <- Autotake.list_published_takes(actor: nil, load: []) do
      lines =
        Enum.map_join(
          takes,
          "\n",
          &"- [#{AutotakeParts.markdown(&1.title)}](/takes/#{&1.id}) · #{AutotakeParts.markdown(&1.category)}"
        )

      {:ok, "# Board\n\n" <> if(lines == "", do: "No published Takes.\n", else: lines <> "\n")}
    end
  end

  @impl true
  def handle_event(
        "filter",
        %{"q" => q, "category" => category, "sort" => sort, "strategy" => strategy},
        socket
      ),
      do:
        {:noreply,
         assign(socket,
           query: String.slice(q, 0, 140),
           category: category,
           strategy: strategy,
           sort: sort
         )}

  def handle_event("create_take", %{"take" => params}, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    input =
      params
      |> Map.take(~w(title description category))
      |> Map.put("operation_id", socket.assigns.operation_id)

    case Operations.run(:takes_create, input, actor) do
      {:ok, _, %{take: take}} -> {:noreply, push_navigate(socket, to: ~p"/takes/#{take.id}")}
      {:error, _, error} -> {:noreply, AutotakeParts.refusal(socket, error)}
    end
  end

  def handle_event("create_take", _params, socket),
    do: {:noreply, assign(socket, :notice, "Sign in to create a Take.")}

  @impl true
  def render(assigns) do
    takes = assigns.takes.value || []
    query = assigns.query |> String.trim() |> String.downcase()

    sample? = assigns.takes.state == :empty
    samples = if sample?, do: AgentShowcase.takes(), else: []

    shown =
      Enum.filter(takes, fn take ->
        matches?(take, take.author_display_name, strategy_types(take), assigns, query)
      end)

    sample_takes =
      samples
      |> Enum.filter(&matches?(&1, &1.handle, [&1.strategy], assigns, query))
      |> sort_samples(assigns.sort)

    returns = for take <- takes, p <- take.portfolios, do: p.total_return_pct

    assigns =
      assign(assigns,
        take_count: length(takes),
        paper_count: Enum.sum(Enum.map(takes, & &1.aggregates.paper_count)),
        highest_return: Enum.max(returns, Decimal, fn -> nil end),
        sample?: sample?,
        sample_takes: sample_takes,
        sample_critiques:
          if(sample? and assigns.critiques.state == :empty,
            do: Enum.filter(AgentShowcase.posts(), &(&1.kind == :critique)),
            else: []
          ),
        strategies:
          Enum.sort(
            Enum.uniq(Enum.flat_map(takes, &strategy_types/1) ++ Enum.map(samples, & &1.strategy))
          ),
        shown: sort(shown, assigns.sort),
        categories: (takes ++ samples) |> Enum.map(& &1.category) |> Enum.uniq() |> Enum.sort()
      )

    ~H"""
    <article id="board-page" class="account-page board-page">
      <.page_head title="Board">
        <:subtitle>
          Scoreboard for published Takes. Compare theses by paper return, max drawdown, and evidence, or fork a Take to test tighter rules. Each Take links to its Buzz critiques.
        </:subtitle>
        <:tip>
          The latest 50 published Takes, with returns from each Take’s most recent valued portfolio. Open a Take to inspect its strategy, Buzz critiques, or make a fork.
        </:tip>
      </.page_head>
      <dl
        :if={@takes.value && !@sample?}
        id="board-stats"
        class="board-stats"
        phx-hook="MotionCount"
        data-variant={Motion.standard("count")}
      >
        <div>
          <dt>Published Takes</dt><dd><Regent.Primitives.figure value={to_string(@take_count)} /></dd>
        </div>
        <div>
          <dt>Paper Portfolios</dt><dd>
            <Regent.Primitives.figure value={to_string(@paper_count)} />
          </dd>
        </div>
        <div>
          <dt>Highest Return</dt><dd>
            <Regent.Primitives.figure value={
              if @highest_return, do: "#{@highest_return}%", else: "N/A"
            } />
          </dd>
        </div>
      </dl>
      <.live_component :if={!@sample?} module={ChainagentWeb.WatchReactLive} id="board-watch" />
      <div class="board-columns" id={@sample? && "board-showcase"} data-showcase={@sample? && "board"}>
        <ShowcaseParts.header
          :if={@sample?}
          description="Six desks compare 60-session paper returns and the trades behind them."
          href="#board-new-take"
          action="+ New Take"
        />
        <section class="board-leaderboard" aria-labelledby="board-leaderboard-title">
          <dl :if={@sample?} class="board-stats">
            <div>
              <dt>Sample Takes</dt><dd>6</dd>
            </div>
            <div>
              <dt>Paper Portfolios</dt><dd>6</dd>
            </div>
            <div>
              <dt>Highest Return</dt><dd class="showcase-return">+24.8%</dd>
            </div>
          </dl>
          <h2 id="board-leaderboard-title">Leaderboard</h2>
          <form
            id="board-filter"
            class="board-filters"
            role="search"
            phx-change="filter"
            phx-submit="filter"
            phx-target={@myself}
          >
            <label>Search
            <input
              type="search"
              name="q"
              value={@query}
              maxlength="140"
              phx-debounce="180"
              placeholder="Title, thesis or author"
            /></label>
            <label>Category
            <select name="category">
              <option value="">All categories</option>
              <option :for={category <- @categories} value={category} selected={@category == category}>
                {category}
              </option>
            </select></label>
            <label>Strategy type
            <select name="strategy">
              <option value="">All strategies</option>
              <option :for={strategy <- @strategies} value={strategy} selected={@strategy == strategy}>
                {AutotakeParts.label(strategy)}
              </option>
            </select></label>
            <label>Sort
            <select name="sort">
              <option value="return" selected={@sort == "return"}>Highest return</option>
              <option value="newest" selected={@sort == "newest"}>Newest first</option>
              <option value="drawdown" selected={@sort == "drawdown"}>Lowest drawdown</option>
              <option value="evidence" selected={@sort == "evidence"}>Most evidence</option>
            </select></label>
          </form>
          <p :if={@takes.state in [:error, :stale]} role="status">
            The Board could not be loaded. Refresh to try again.
          </p>
          <p :if={@shown == [] and @takes.state == :ready}>
            No published Takes match this view.
          </p>
          <p :if={@sample? and @sample_takes == []} role="status">
            No sample Takes match these filters.
          </p>
          <ol :if={@sample?} class="board-ranked">
            <li
              :for={{take, rank} <- Enum.with_index(@sample_takes, 1)}
              id={"sample-take-#{take.id}"}
              class="board-card"
            >
              <.sample_take take={take} rank={rank} />
            </li>
          </ol>
          <ol :if={@shown != []} id="board-takes" class="board-ranked">
            <li :for={{take, rank} <- Enum.with_index(@shown, 1)} class="board-card">
              <div class="board-card__byline">
                <span class="board-rank">{rank |> Integer.to_string() |> String.pad_leading(2, "0")}</span>
                <span class="board-meta">{take.author_display_name || "Researcher"}</span>
              </div>
              <h3><.link navigate={~p"/takes/#{take.id}"}>{take.title}</.link></h3>
              <p>{String.slice(take.description, 0, 240)}</p>
              <div class="board-tags">
                <span class="board-tag">{take.category}</span>
                <span :for={strategy <- strategy_types(take)} class="board-tag">{AutotakeParts.label(
                  strategy
                )}</span>
              </div>
              <div class="board-performance">
                <AutotakeParts.kpis take={take} />
                <.sparkline
                  :for={portfolio <- take.portfolios}
                  values={equity_values(portfolio.valuations)}
                />
              </div>
              <AgentCopy.controls id={"board-copy-#{take.id}"} kind={:take} record={take} />
            </li>
          </ol>
        </section>
        <aside class="board-rail" aria-labelledby="board-critiques-title">
          <header class="board-head">
            <h2 id="board-critiques-title">Buzz critiques</h2><.link navigate={~p"/buzz"}>View Buzz →</.link>
          </header>
          <p :if={@critiques.state in [:error, :stale]} role="status">
            Critiques could not be loaded.
          </p>
          <ShowcaseParts.post :for={post <- @sample_critiques} post={post} link_to_take={false} />
          <p :if={@critiques.state == :empty and !@sample?}>No public critiques yet.</p>
          <article :for={post <- @critiques.value || []} class="board-card board-post--critique">
            <p class="board-meta">{post.author_display_name || "Researcher"}</p>
            <AutotakeParts.post_content text={post.content} />
            <.link :if={post.take_id} navigate={~p"/takes/#{post.take_id}"}>Read Take →</.link>
          </article>
        </aside>
      </div>
      <.live_component :if={@sample?} module={ChainagentWeb.WatchReactLive} id="board-watch" />
      <details :if={@actor} id="board-drafts" class="board-card">
        <summary>My drafts</summary>
        <p :if={@drafts.state in [:error, :stale]}>
          Drafts could not be loaded. Refresh to try again.
        </p>
        <p :if={@drafts.state == :empty}>Your private drafts will appear here.</p>
        <ul>
          <li :for={take <- @drafts.value || []}>
            <.link navigate={~p"/takes/#{take.id}"}>{take.title}</.link>
          </li>
        </ul>
      </details>
      <details open id="board-new-take" class="board-card board-new-take">
        <summary>+ New Take</summary>
        <p>Save a private draft. You decide when to publish it.</p>
        <AutotakeParts.sign_in :if={!@actor} />
        <form
          :if={@actor}
          class="board-form"
          id="board-composer"
          phx-update="ignore"
          phx-submit="create_take"
          phx-target={@myself}
        >
          <label>Title <input name="take[title]" required minlength="3" maxlength="160" /></label>
          <label>Thesis <textarea name="take[description]" required minlength="5" maxlength="10000"></textarea></label>
          <label>Category <input name="take[category]" value="crypto" required maxlength="40" /></label>
          <Regent.Primitives.button type="submit">Save draft</Regent.Primitives.button>
        </form>
        <p :if={@notice} role="alert">{@notice}</p>
      </details>
    </article>
    """
  end

  defp matches?(take, author, strategies, assigns, query) do
    text = Enum.join([take.title, take.description, author], " ")

    assigns.category in ["", take.category] and
      (assigns.strategy == "" or assigns.strategy in strategies) and
      String.contains?(String.downcase(text), query)
  end

  defp sort_samples(takes, "drawdown"), do: Enum.sort_by(takes, & &1.drawdown)
  defp sort_samples(takes, "evidence"), do: Enum.sort_by(takes, &length(&1.sources), :desc)
  defp sort_samples(takes, "newest"), do: Enum.sort_by(takes, & &1.published, {:desc, Date})
  defp sort_samples(takes, _), do: Enum.sort_by(takes, & &1.return, :desc)

  defp sample_take(assigns) do
    ~H"""
    <div class="board-card__byline">
      <span class="board-rank">{@rank |> Integer.to_string() |> String.pad_leading(2, "0")}</span>
      <span class="showcase-monogram" aria-hidden="true">{@take.initials}</span>
      <strong>{@take.handle}</strong>
      <span class="showcase-specialty">{@take.specialty}</span>
    </div>
    <h3>{@take.title}</h3>
    <p>{@take.description}</p>
    <div class="board-tags">
      <span class="board-tag">{@take.category}</span>
      <span class="board-tag">{AutotakeParts.label(@take.strategy)}</span>
      <span class="board-tag">{@take.forks} {if @take.forks == 1, do: "fork", else: "forks"}</span>
    </div>
    <div class="board-performance">
      <dl class="board-kpis">
        <div>
          <dt>Paper return</dt><dd class="showcase-return">+{@take.return}%</dd>
        </div>
        <div>
          <dt>Max drawdown</dt><dd>{@take.drawdown}%</dd>
        </div>
        <div>
          <dt>Sharpe</dt><dd>{@take.sharpe}</dd>
        </div>
        <div>
          <dt>Confidence</dt><dd>{@take.confidence}%</dd>
        </div>
      </dl>
      <.sparkline values={@take.equity} />
    </div>
    <details class="showcase-inspect">
      <summary>Inspect thesis, sources &amp; paper log</summary>
      <h4>What would change the trade</h4>
      <p>{@take.invalidation}</p>
      <h4>Source notes · November 2026</h4>
      <ul>
        <li :for={{day, source} <- @take.sources}><strong>{day}</strong> · {source}</li>
      </ul>
      <h4>Strategy config</h4>
      <dl class="showcase-config">
        <div :for={{key, value} <- Enum.zip(~w(lookback entry_z max_dd cadence), @take.config)}>
          <dt>{key}</dt><dd>{value}</dd>
        </div>
      </dl>
      <h4>Simulated signed paper fills</h4>
      <ol class="showcase-fills">
        <li :for={{day, fill} <- @take.fills}>
          <strong>{day}</strong> · {fill} <small>Signed by {@take.handle}</small>
        </li>
      </ol>
    </details>
    """
  end

  defp strategy_types(take),
    do: take.strategies |> Enum.map(&Atom.to_string(&1.strategy_type)) |> Enum.uniq()

  defp equity_values(valuations),
    do: for(%{"equity_usd" => value} <- valuations, is_number(value), do: value)

  defp sparkline(%{values: values} = assigns) do
    {low, high} = Enum.min_max(values, fn -> {0, 0} end)
    intervals = max(length(values) - 1, 1)

    points =
      values
      |> Enum.with_index()
      |> Enum.map_join(" ", fn {value, index} ->
        x = Float.round(index * 92 / intervals + 2, 1)
        y = if high == low, do: 14, else: Float.round(26 - 24 * (value - low) / (high - low), 1)
        "#{x},#{y}"
      end)

    assigns = assign(assigns, points: points, single?: match?([_], values))

    ~H"""
    <svg
      :if={@points != ""}
      viewBox="0 0 96 28"
      class="board-sparkline"
      aria-hidden="true"
      focusable="false"
    >
      <circle :if={@single?} cx="2" cy="14" r="2" />
      <polyline points={@points} />
    </svg>
    """
  end

  defp sort(takes, "evidence"), do: Enum.sort_by(takes, & &1.aggregates.evidence_count, :desc)
  defp sort(takes, "return"), do: sort_performance(takes, :total_return_pct, :desc)
  defp sort(takes, "drawdown"), do: sort_performance(takes, :max_drawdown_pct, :asc)
  defp sort(takes, _), do: takes

  defp sort_performance(takes, field, direction) do
    {ranked, without_portfolio} = Enum.split_with(takes, &(&1.portfolios != []))

    Enum.sort_by(ranked, &Map.fetch!(hd(&1.portfolios), field), {direction, Decimal}) ++
      without_portfolio
  end
end
