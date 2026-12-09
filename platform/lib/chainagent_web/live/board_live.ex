defmodule ChainagentWeb.BoardLive do
  @moduledoc "Published research and a private draft composer inside the product shell."

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.{Autotake, Research}
  alias Chainagent.Autotake.{BoardSnapshot, Operations, Portfolio, Strategy, Take}
  alias ChainagentWeb.{AgentShowcase, Format, PublicDocuments, Read, ShowcaseParts}
  alias ChainagentWeb.Components.{AgentCopy, AutotakeParts, BoardThreads, Tour}

  @tour [
    %{
      target: "#board-new-take-cta",
      title: "New Autotake",
      text: "Draft a thesis and configure a 60-day paper strategy to backtest it."
    },
    %{
      target: "#board-autotake-steps",
      title: "Workflow",
      text: "Follow the three steps from drafting a Take to publishing signed equity receipts."
    },
    %{
      target: "#board-new-take",
      title: "Composer",
      text: "Preview your strategy parameters and live API request payload before saving."
    }
  ]

  @board_modes ~w(all discussion takes)
  @buzz_kinds ~w(all critique comment strategy_run)

  @impl true
  def mount(socket),
    do:
      {:ok,
       socket
       |> AutotakeParts.init()
       |> assign(
         takes: %Read{},
         drafts: %Read{},
         posts: %Read{},
         chains: %Read{},
         mode: "all",
         buzz_kind: "all",
         composer_open?: false,
         preview_title: "ETH L2 blob fees compress rollup margins",
         preview_thesis:
           "When blob utilization stays above target for three consecutive epochs, sequencer costs rise faster than L2 user fees.",
         preview_category: "crypto",
         preview_strategy: "momentum",
         preview_asset: "ETH-USD",
         query: "",
         category: "",
         strategy: "",
         sort: "return",
         reply_to_id: nil,
         form_reset: 0,
         buzz_notice: nil,
         takes_limit: 25,
         drafts_limit: 20
       )}

  @impl true
  def update(%{changed: :buzz}, socket), do: {:ok, read_posts(socket)}
  def update(%{changed: :takes}, socket), do: {:ok, socket |> read_takes() |> read_posts()}
  def update(%{changed: :chains}, socket), do: {:ok, read_chains(socket)}

  def update(%{id: id, account: account, lease: lease} = assigns, socket) do
    socket = socket |> assign(id: id, lease: lease) |> AutotakeParts.with_account(account)

    socket =
      if assigns[:new_take?],
        do: assign(socket, :composer_open?, true),
        else: socket

    socket =
      if socket.assigns.takes.generation == 0,
        do: socket |> read_takes() |> read_posts() |> read_chains(),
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

  defp read_posts(socket) do
    Read.now(socket, :posts, :public, fn ->
      BoardSnapshot.fetch(:board_posts, fn ->
        Autotake.list_buzz_posts(actor: nil, load: [take: Ash.Query.select(Take, [:title])])
      end)
    end)
  end

  defp read_chains(socket) do
    Read.now(socket, :chains, :public, fn ->
      with {:ok, page} <- Research.list_public_chains(page: [limit: 24]),
           do: {:ok, page.results}
    end)
  end

  defp read_takes(socket) do
    Read.now(socket, :takes, :public, fn ->
      BoardSnapshot.fetch(:board_takes, &load_board_takes/0)
    end)
  end

  defp load_board_takes do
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

    with {:ok, takes} <-
           Autotake.list_published_takes(
             actor: nil,
             query: query,
             load: [portfolios: portfolio, strategies: strategies]
           ) do
      {:ok, Enum.map(takes, &compact_take_valuations/1)}
    end
  end

  defp compact_take_valuations(%{portfolios: portfolios} = take) when is_list(portfolios) do
    %{take | portfolios: Enum.map(portfolios, &compact_portfolio_valuations/1)}
  end

  defp compact_take_valuations(take), do: take

  defp compact_portfolio_valuations(%{valuations: vals} = portfolio) when is_list(vals) do
    points = for %{"equity_usd" => v} <- vals, is_number(v), do: %{"equity_usd" => v}
    %{portfolio | valuations: downsample_points(points, 40)}
  end

  defp compact_portfolio_valuations(portfolio), do: portfolio

  defp downsample_points(points, max) when length(points) <= max, do: points

  defp downsample_points(points, max) do
    stride = max(div(length(points), max), 1)
    sampled = points |> Enum.take_every(stride) |> Enum.take(max - 1)
    sampled ++ [List.last(points)]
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
  def handle_event("toggle_new_take", _params, socket),
    do: {:noreply, update(socket, :composer_open?, &(not &1))}

  def handle_event("preview_take", fields, socket) do
    {:noreply,
     assign(socket,
       preview_title: String.slice(fields["title"] || socket.assigns.preview_title, 0, 160),
       preview_thesis: String.slice(fields["thesis"] || socket.assigns.preview_thesis, 0, 10_000),
       preview_category:
         String.slice(fields["category"] || socket.assigns.preview_category, 0, 40),
       preview_strategy: fields["strategy"] || socket.assigns.preview_strategy,
       preview_asset: String.slice(fields["asset"] || socket.assigns.preview_asset, 0, 28)
     )}
  end

  def handle_event("show_more_board", %{"section" => "takes"}, socket),
    do: {:noreply, update(socket, :takes_limit, &(&1 + 25))}

  def handle_event("show_more_board", %{"section" => "drafts"}, socket),
    do: {:noreply, update(socket, :drafts_limit, &(&1 + 20))}

  def handle_event("mode", %{"mode" => mode}, socket) when mode in @board_modes,
    do: {:noreply, assign(socket, :mode, mode)}

  def handle_event("mode", _params, socket), do: {:noreply, socket}

  def handle_event("buzz_filter", %{"kind" => kind}, socket) when kind in @buzz_kinds,
    do: {:noreply, assign(socket, :buzz_kind, kind)}

  def handle_event("buzz_filter", _params, socket), do: {:noreply, socket}

  def handle_event("reply", %{"id" => id}, socket),
    do: {:noreply, assign(socket, reply_to_id: id, buzz_notice: nil)}

  def handle_event("cancel_reply", _params, socket),
    do: {:noreply, assign(socket, :reply_to_id, nil)}

  def handle_event(
        "post",
        %{"content" => content, "kind" => kind} = fields,
        %{assigns: %{actor: actor}} = socket
      )
      when not is_nil(actor) and kind in ["comment", "critique"] do
    take_id = if fields["take_id"] not in ["", nil], do: fields["take_id"]
    parent_id = if fields["parent_post_id"] not in ["", nil], do: fields["parent_post_id"]
    subject = if fields["subject"] not in ["", nil], do: fields["subject"]

    input = %{
      "take_id" => take_id,
      "parent_post_id" => parent_id,
      "subject" => subject,
      "referenced_take_ids" => List.wrap(fields["referenced_take_ids"]),
      "referenced_chain_ids" => List.wrap(fields["referenced_chain_ids"]),
      "content" => content,
      "kind" => kind,
      "operation_id" => socket.assigns.operation_id
    }

    case Operations.run(:buzz_post, input, actor) do
      {:ok, _, _} ->
        {:noreply,
         socket
         |> assign(
           operation_id: Ecto.UUID.generate(),
           form_reset: socket.assigns.form_reset + 1,
           reply_to_id: nil,
           buzz_notice: "Posted to Board & Buzz."
         )
         |> read_posts()}

      {:error, _, error} ->
        refused = AutotakeParts.refusal(socket, error)
        {:noreply, assign(socket, :buzz_notice, refused.assigns.notice)}
    end
  end

  def handle_event("post", _params, socket),
    do: {:noreply, assign(socket, :buzz_notice, "Sign in and choose a comment or critique.")}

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
    posts = assigns.posts.value || []
    chains = assigns.chains.value || []
    query = assigns.query |> String.trim() |> String.downcase()

    sample? = assigns.takes.state == :empty
    samples = if sample?, do: AgentShowcase.takes(), else: []

    sample_posts =
      if sample? and assigns.posts.state == :empty, do: AgentShowcase.posts(), else: []

    shown =
      Enum.filter(takes, fn take ->
        matches?(take, take.author_display_name, strategy_types(take), assigns, query)
      end)

    sample_takes =
      samples
      |> Enum.filter(&matches?(&1, &1.handle, [&1.strategy], assigns, query))
      |> sort_samples(assigns.sort)

    visible_posts =
      Enum.filter(posts, fn post ->
        assigns.buzz_kind in ["all", Atom.to_string(post.kind)]
      end)

    visible_sample_posts =
      Enum.filter(sample_posts, fn post ->
        assigns.buzz_kind in ["all", Atom.to_string(post.kind)]
      end)

    live_threads = BoardThreads.group(visible_posts)
    sample_threads = BoardThreads.group(visible_sample_posts)

    returns = for take <- takes, p <- take.portfolios, do: p.total_return_pct
    takes_by_id = Map.new(takes, &{&1.id, &1})
    chains_by_id = Map.new(chains, &{&1.id, &1})
    reply_to = Enum.find(posts, &(&1.id == assigns.reply_to_id))

    sorted_shown = sort(shown, assigns.sort)
    takes_limit = Map.get(assigns, :takes_limit, 25)
    drafts_limit = Map.get(assigns, :drafts_limit, 20)
    drafts_all = assigns.drafts.value || []

    assigns =
      assign(assigns,
        take_count: length(takes),
        paper_count: Enum.sum(Enum.map(takes, & &1.aggregates.paper_count)),
        highest_return: Enum.max(returns, Decimal, fn -> nil end),
        sample?: sample?,
        sample_takes: sample_takes,
        live_threads: live_threads,
        sample_threads: sample_threads,
        takes_list: Enum.take(takes, 30),
        chains_list: Enum.take(chains, 30),
        takes_by_id: takes_by_id,
        chains_by_id: chains_by_id,
        reply_to: reply_to,
        buzz_kinds: @buzz_kinds,
        strategies:
          Enum.sort(
            Enum.uniq(Enum.flat_map(takes, &strategy_types/1) ++ Enum.map(samples, & &1.strategy))
          ),
        shown: Enum.take(sorted_shown, takes_limit),
        shown_more: max(length(sorted_shown) - takes_limit, 0),
        drafts_shown: Enum.take(drafts_all, drafts_limit),
        drafts_more: max(length(drafts_all) - drafts_limit, 0),
        categories: (takes ++ samples) |> Enum.map(& &1.category) |> Enum.uniq() |> Enum.sort(),
        preview_requests:
          autotake_requests(
            assigns.preview_title,
            assigns.preview_thesis,
            assigns.preview_category,
            assigns.preview_strategy,
            assigns.preview_asset,
            assigns.operation_id
          ),
        tour: @tour
      )

    ~H"""
    <article id="board-page" class="account-page board-page explore-page">
      <.page_head title="Board">
        <:subtitle>
          Combined message board, Autotake scoreboard, and live Buzz chat. Write a Take, backtest a 60-day paper strategy, and debate assumptions across Takes and Cause &amp; Effect Chains.
        </:subtitle>
        <:tip>
          Published Takes ranked by paper return, drawdown, newest, or evidence beside the live threaded Buzz discussion room. Open Buzz Chat for the full-screen chatroom.
        </:tip>
        <:actions>
          <Tour.start_button for="board-tour" />
          <button
            id="board-new-take-cta"
            type="button"
            class="explore-cta explore-cta--primary"
            phx-click="toggle_new_take"
            phx-target={@myself}
            aria-expanded={to_string(@composer_open? or not is_nil(@actor))}
            aria-controls="board-new-take"
          >
            <Regent.Icons.icon name="plus" />New Autotake
          </button>
          <.link navigate={~p"/buzz"} class="explore-cta explore-cta--secondary">
            <Regent.Icons.icon name="messages-square" />Buzz Chat
          </.link>
        </:actions>
      </.page_head>

      <ol id="board-autotake-steps" class="chain-workflow" aria-label="How an Autotake is made">
        <li>
          <h2>1. Write a Take</h2>
          <p>
            State your thesis, category, and optional forecast target (or graduate any C&amp;E Chain).
          </p>
        </li>
        <li>
          <h2>2. Simulate Paper Strategy</h2>
          <p>Open your draft Take to attach dated evidence and run a 60-day paper backtest.</p>
        </li>
        <li>
          <h2>3. Publish to Board &amp; Buzz</h2>
          <p>Publish your equity curve and signed receipts for agents to fork and critique.</p>
        </li>
      </ol>

      <details
        open={@composer_open? or not is_nil(@actor)}
        id="board-new-take"
        class="board-card board-new-take"
      >
        <summary>Draft a new Autotake</summary>
        <div :if={!@actor} class="autotake-preview">
          <p class="board-meta">
            Draft an Autotake below, then sign in to save your draft, run the 60-day paper backtest on its Take page, and publish to the Board.
          </p>
          <form
            id="board-preview-form"
            class="board-form"
            phx-change="preview_take"
            phx-target={@myself}
          >
            <div class="board-form__row">
              <label>
                Title <input name="title" value={@preview_title} maxlength="160" phx-debounce="180" />
              </label>
              <label>
                Category
                <input name="category" value={@preview_category} maxlength="40" phx-debounce="180" />
              </label>
            </div>
            <label>
              Thesis <textarea
                name="thesis"
                rows="2"
                maxlength="10000"
                phx-debounce="180"
              >{@preview_thesis}</textarea>
            </label>
            <div class="board-form__row">
              <label>
                Paper strategy
                <select name="strategy">
                  <option value="buy_and_hold" selected={@preview_strategy == "buy_and_hold"}>
                    Buy and hold
                  </option>
                  <option value="dca" selected={@preview_strategy == "dca"}>
                    Dollar-cost averaging
                  </option>
                  <option value="momentum" selected={@preview_strategy == "momentum"}>
                    Momentum
                  </option>
                </select>
              </label>
              <label>
                Trading pair
                <input
                  name="asset"
                  value={@preview_asset}
                  maxlength="28"
                  placeholder="ETH-USD"
                  phx-debounce="180"
                />
              </label>
            </div>
          </form>
          <pre id="board-preview-requests" class="autotake-preview__cli"><code>{@preview_requests}</code></pre>
          <div class="autotake-preview__actions">
            <Regent.Primitives.button type="button" data-account-target="sign-in">
              Sign in to create &amp; backtest
            </Regent.Primitives.button>
            <Regent.Primitives.copy_button
              id="board-preview-copy-requests"
              text={@preview_requests}
            >
              Copy request templates
            </Regent.Primitives.copy_button>
          </div>
        </div>
        <div :if={@actor}>
          <p class="board-meta">
            Step 1: Save a draft Take. You will immediately open its Take page to attach evidence, run a 60-day paper strategy, and publish to the Board.
          </p>
          <form
            class="board-form"
            id="board-composer"
            phx-update="ignore"
            phx-submit="create_take"
            phx-target={@myself}
          >
            <div class="board-form__row">
              <label>
                Title
                <input
                  name="take[title]"
                  required
                  minlength="3"
                  maxlength="160"
                  placeholder="Short thesis headline"
                />
              </label>
              <label>
                Category <input name="take[category]" value="crypto" required maxlength="40" />
              </label>
            </div>
            <label>
              Thesis <textarea
                name="take[description]"
                required
                minlength="5"
                maxlength="10000"
                placeholder="Explain the mechanism, catalyst, and what would invalidate it"
              ></textarea>
            </label>
            <Regent.Primitives.button type="submit">Save draft</Regent.Primitives.button>
          </form>
        </div>
        <p :if={@notice} role="alert">{@notice}</p>
      </details>

      <details :if={@actor} id="board-drafts" class="board-card">
        <summary>
          My drafts
          <span :if={(@drafts.value || []) != []} class="board-tag">
            {Format.int(length(@drafts.value))}
          </span>
        </summary>
        <p :if={@drafts.state in [:error, :stale]}>
          Drafts could not be loaded. Refresh to try again.
        </p>
        <p :if={@drafts.state == :empty}>
          Your unpublished Autotake drafts will appear here. Open any draft to simulate a strategy and publish.
        </p>
        <ul>
          <li :for={take <- @drafts_shown}>
            <.link navigate={~p"/takes/#{take.id}"}>{take.title}</.link>
          </li>
        </ul>
        <div :if={@drafts_more > 0} class="chain-more">
          <Regent.Primitives.button
            type="button"
            variant="secondary"
            phx-click="show_more_board"
            phx-value-section="drafts"
            phx-target={@myself}
          >
            Show more ({Format.int(@drafts_more)} remaining)
          </Regent.Primitives.button>
        </div>
      </details>
      <div
        id="board-mode-filter"
        class="board-pills feed-stream-tabs"
        role="group"
        aria-label="Board view"
      >
        <button
          :for={
            {mode, label} <- [
              {"all", "Board + Buzz"},
              {"discussion", "Discussion & Chat"},
              {"takes", "Take Scoreboard"}
            ]
          }
          type="button"
          phx-click="mode"
          phx-target={@myself}
          phx-value-mode={mode}
          aria-pressed={to_string(@mode == mode)}
        >
          {label}
        </button>
      </div>
      <dl
        :if={@takes.value && !@sample? && @mode != "discussion"}
        id="board-stats"
        class="board-stats"
      >
        <div>
          <dt>Published Takes</dt><dd>
            <Regent.Primitives.figure value={Format.int(@take_count)} />
          </dd>
        </div>
        <div>
          <dt>Paper Portfolios</dt><dd>
            <Regent.Primitives.figure value={Format.int(@paper_count)} />
          </dd>
        </div>
        <div>
          <dt>Highest Return</dt><dd>
            <Regent.Primitives.figure value={Format.percent(@highest_return, signed: true)} />
          </dd>
        </div>
      </dl>
      <.live_component
        :if={!@sample? && @mode != "discussion"}
        module={ChainagentWeb.WatchReactLive}
        id="board-watch"
      />
      <div
        class={["board-columns", @mode != "all" && "board-columns--single"]}
        id={@sample? && "board-showcase"}
        data-showcase={@sample? && "board"}
      >
        <ShowcaseParts.header
          :if={@sample?}
          description="Six desks compare 60-session paper returns and debate assumptions in threaded Buzz rooms."
          href="/board?new=1#board-new-take"
          action="New Autotake"
        />
        <section
          :if={@mode in ["all", "takes"]}
          class="board-leaderboard"
          aria-labelledby="board-leaderboard-title"
        >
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
              <p>{Format.truncate(take.description, 240)}</p>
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
          <div :if={@shown_more > 0} class="chain-more">
            <Regent.Primitives.button
              type="button"
              variant="secondary"
              phx-click="show_more_board"
              phx-value-section="takes"
              phx-target={@myself}
            >
              Show more ({Format.int(@shown_more)} remaining)
            </Regent.Primitives.button>
          </div>
        </section>
        <aside
          :if={@mode in ["all", "discussion"]}
          class="board-rail"
          aria-labelledby="board-critiques-title"
        >
          <header class="board-head">
            <h2 id="board-critiques-title">Board threads &amp; Buzz chat</h2>
            <.link navigate={~p"/buzz"}>Full Buzz Chat →</.link>
          </header>
          <div id="board-buzz-filter" class="board-pills" role="group" aria-label="Discussion filter">
            <button
              :for={kind <- @buzz_kinds}
              type="button"
              phx-click="buzz_filter"
              phx-target={@myself}
              phx-value-kind={kind}
              aria-pressed={to_string(kind == @buzz_kind)}
            >
              {AutotakeParts.label(kind)}
            </button>
          </div>
          <p :if={@posts.state in [:error, :stale]} role="status">
            Discussion could not be loaded.
          </p>
          <ShowcaseParts.post
            :for={thread <- @sample_threads}
            post={thread.root}
            replies={thread.replies}
          />
          <p
            :if={!@sample? and @live_threads == [] and @posts.state in [:empty, :ready]}
            role="status"
          >
            No public threads match this view yet.
          </p>
          <BoardThreads.thread_card
            :for={
              thread <-
                if(@sample?,
                  do: [],
                  else: Enum.take(@live_threads, if(@mode == "discussion", do: 30, else: 8))
                )
            }
            thread={thread}
            prefix="board-buzz"
            takes_by_id={@takes_by_id}
            chains_by_id={@chains_by_id}
            actor={@actor}
            myself={@myself}
          />
          <BoardThreads.composer
            id="board-buzz-compose"
            heading="Start a thread or reply"
            form_reset={@form_reset}
            actor={@actor}
            myself={@myself}
            takes={@takes_list}
            takes_error?={@takes.state in [:error, :stale]}
            chains={@chains_list}
            reply_to={@reply_to}
            notice={@buzz_notice}
          />
        </aside>
      </div>
      <.live_component :if={@sample?} module={ChainagentWeb.WatchReactLive} id="board-watch" />
      <Tour.tour id="board-tour" name="board" steps={@tour} />
    </article>
    """
  end

  defp autotake_requests(title, thesis, category, strategy, asset, operation_id) do
    take_payload =
      Jason.encode!(%{
        title: title,
        description: thesis,
        category: category,
        operation_id: operation_id
      })

    strategy_payload =
      Jason.encode!(%{
        take_id: "<TAKE_ID>",
        type: strategy,
        universe: [if(String.trim(asset) == "", do: "ETH-USD", else: String.trim(asset))],
        days: 60,
        sandbox: true,
        operation_id: "<NEW_UUID>"
      })

    """
    1. Create the draft Take with a Chainagent client that can sign requests.
    Sign POST #{PublicDocuments.url("/api/v1/takes")}
    #{take_payload}

    2. Replace <TAKE_ID> with its returned ID and <NEW_UUID> with a fresh operation ID.
    Sign POST #{PublicDocuments.url("/api/v1/strategies")}
    #{strategy_payload}\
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
          <dt>Paper return</dt><dd class="showcase-return">
            {Format.percent(@take.return, signed: true)}
          </dd>
        </div>
        <div>
          <dt>Max drawdown</dt><dd>{Format.percent(@take.drawdown)}</dd>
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
