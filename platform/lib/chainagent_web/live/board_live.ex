defmodule ChainagentWeb.BoardLive do
  @moduledoc "Published research and a private draft composer inside the product shell."

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.{Autotake, Research}
  alias Chainagent.Autotake.{BoardSnapshot, Operations, Portfolio, Strategy, Take}
  alias Chainagent.Research.TakeScaffold
  alias ChainagentWeb.{AgentShowcase, Read, ShowcaseParts}
  alias ChainagentWeb.Components.{AgentCopy, AutotakeParts, BoardThreads, Tour}

  @tour [
    %{
      target: "#board-new-take-cta",
      title: "New Take",
      text: "Write a Take in plain English and preview affected onchain tokens before saving."
    },
    %{
      target: "#board-new-take",
      title: "Take composer",
      text: "Draft a private Take or open C&E Chain Studio to map the full causal steps."
    },
    %{
      target: "#board-filter",
      title: "Rank & filter",
      text: "Filter published Takes by category, strategy type, or 60-day paper return."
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
         preview_take_text: hd(TakeScaffold.starters()).take,
         preview_title: "Cryptography & Blockchain Security",
         preview_thesis: hd(TakeScaffold.starters()).take,
         preview_category: "security",
         preview_strategy: "momentum",
         preview_asset: "BTC-USD",
         query: "",
         category: "",
         strategy: "",
         sort: "return",
         reply_to_id: nil,
         form_reset: 0,
         buzz_notice: nil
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

  def handle_event("preview_take", %{"take_text" => text}, socket) do
    clean = String.slice(text, 0, 1000)

    {:noreply,
     assign(socket,
       preview_take_text: clean,
       preview_thesis: clean
     )}
  end

  def handle_event("preview_take", fields, socket) do
    {:noreply,
     assign(socket,
       preview_title: String.slice(fields["title"] || socket.assigns.preview_title, 0, 160),
       preview_thesis: String.slice(fields["thesis"] || socket.assigns.preview_thesis, 0, 4000),
       preview_category:
         String.slice(fields["category"] || socket.assigns.preview_category, 0, 40),
       preview_strategy: fields["strategy"] || socket.assigns.preview_strategy,
       preview_asset: String.slice(fields["asset"] || socket.assigns.preview_asset, 0, 32)
     )}
  end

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

    takes_by_id = Map.new(takes, &{&1.id, &1})
    chains_by_id = Map.new(chains, &{&1.id, &1})
    reply_to = Enum.find(posts, &(&1.id == assigns.reply_to_id))

    assigns =
      assign(assigns,
        sample?: sample?,
        sample_takes: sample_takes,
        live_threads: live_threads,
        sample_threads: sample_threads,
        takes_list: takes,
        chains_list: chains,
        takes_by_id: takes_by_id,
        chains_by_id: chains_by_id,
        reply_to: reply_to,
        buzz_kinds: @buzz_kinds,
        strategies:
          Enum.sort(
            Enum.uniq(Enum.flat_map(takes, &strategy_types/1) ++ Enum.map(samples, & &1.strategy))
          ),
        shown: sort(shown, assigns.sort),
        categories: (takes ++ samples) |> Enum.map(& &1.category) |> Enum.uniq() |> Enum.sort(),
        preview_scaffold:
          assigns.preview_take_text
          |> TakeScaffold.build()
          |> TakeScaffold.apply_exclusions(),
        tour: @tour
      )

    ~H"""
    <article id="board-page" class="account-page board-page explore-page">
      <.page_head title="Board">
        <:subtitle>
          Published Takes ranked by 60-day paper performance beside live discussion.
        </:subtitle>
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
            <Regent.Icons.icon name="plus" />New Take
          </button>
        </:actions>
      </.page_head>

      <details
        :if={@composer_open? or not is_nil(@actor)}
        open={@composer_open? or not is_nil(@actor)}
        id="board-new-take"
        class="board-card board-new-take"
      >
        <summary>Write a Take in plain English</summary>
        <div :if={!@actor} class="autotake-preview">
          <form
            id="board-preview-form"
            class="board-form"
            phx-change="preview_take"
            phx-target={@myself}
          >
            <label>
              Your Take <textarea
                name="take_text"
                rows="2"
                maxlength="1000"
                placeholder="Describe any event or situation in plain English..."
                phx-debounce="200"
              >{@preview_take_text}</textarea>
            </label>
          </form>
          <p class="board-meta">
            <strong>{@preview_scaffold.title}</strong>
            · Down: {Enum.map_join(Enum.take(@preview_scaffold.tokens_down, 3), ", ", & &1.symbol)} · Up: {Enum.map_join(
              Enum.take(@preview_scaffold.tokens_up, 3),
              ", ",
              & &1.symbol
            )}
          </p>
          <div class="autotake-preview__actions">
            <Regent.Primitives.button type="button" data-account-target="sign-in">
              Sign in to save &amp; backtest
            </Regent.Primitives.button>
            <.link navigate={~p"/app/chains"} class="home-text-link">
              Open C&amp;E Chain Studio →
            </.link>
          </div>
        </div>
        <div :if={@actor}>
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
                placeholder="Write your Take in plain English: what happens, why it transmits, and which tokens move"
              ></textarea>
            </label>
            <Regent.Primitives.button type="submit">Save draft</Regent.Primitives.button>
          </form>
        </div>
        <p :if={@notice} role="alert">{@notice}</p>
      </details>

      <details
        :if={@actor}
        id="board-drafts"
        class="board-card"
        phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["open"])}
      >
        <summary>
          My drafts
          <span :if={(@drafts.value || []) != []} class="board-tag">{length(@drafts.value)}</span>
        </summary>
        <p :if={@drafts.state in [:error, :stale]}>
          Drafts could not be loaded. Refresh to try again.
        </p>
        <p :if={@drafts.state == :empty}>
          Your unpublished drafts will appear here.
        </p>
        <ul>
          <li :for={take <- @drafts.value || []}>
            <.link navigate={~p"/takes/#{take.id}"}>{take.title}</.link>
          </li>
        </ul>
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
              {"all", "All"},
              {"takes", "Takes"},
              {"discussion", "Discussion"}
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
      <div
        class={["board-columns", @mode != "all" && "board-columns--single"]}
        id={@sample? && "board-showcase"}
        data-showcase={@sample? && "board"}
      >
        <ShowcaseParts.header
          :if={@sample?}
          description="Sample paper Takes and live discussions."
          href="/board?new=1#board-new-take"
          action="New Take"
        />
        <section
          :if={@mode in ["all", "takes"]}
          class="board-leaderboard"
          aria-labelledby="board-leaderboard-title"
        >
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
      <Tour.tour id="board-tour" name="board" steps={@tour} />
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
