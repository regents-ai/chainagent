defmodule ChainagentWeb.BoardLive do
  @moduledoc "Published research and a private draft composer inside the product shell."

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Autotake
  alias Chainagent.Autotake.{Operations, Portfolio, Take}
  alias ChainagentWeb.Components.{AgentCopy, AutotakeParts}
  alias ChainagentWeb.Read

  @impl true
  def mount(socket),
    do:
      {:ok,
       socket
       |> AutotakeParts.init()
       |> assign(takes: %Read{}, drafts: %Read{}, query: "", category: "", sort: "newest")}

  @impl true
  def update(%{id: id, account: account, lease: lease}, socket) do
    socket = socket |> assign(id: id, lease: lease) |> AutotakeParts.with_account(account)
    socket = if socket.assigns.takes.generation == 0, do: load(socket), else: socket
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

  defp load(socket), do: Read.now(socket, :takes, :public, &published/0)

  defp published do
    portfolio =
      Portfolio |> Ash.Query.select([:total_return_pct, :max_drawdown_pct]) |> Ash.Query.limit(1)

    Autotake.list_published_takes(actor: nil, load: [portfolios: portfolio])
  end

  def agent_markdown do
    with {:ok, takes} <- published() do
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
  def handle_event("filter", %{"q" => q, "category" => category, "sort" => sort}, socket),
    do: {:noreply, assign(socket, query: String.slice(q, 0, 140), category: category, sort: sort)}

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

    shown =
      Enum.filter(takes, fn take ->
        assigns.category in ["", take.category] and
          String.contains?(String.downcase(Enum.join([take.title, take.description], " ")), query)
      end)

    assigns =
      assign(assigns,
        shown: sort(shown, assigns.sort),
        categories: takes |> Enum.map(& &1.category) |> Enum.uniq() |> Enum.sort()
      )

    ~H"""
    <article id="board-page" class="account-page board-page">
      <.page_head title="Board">
        <:tip>
          Published forecasts, evidence and paper returns. Open a Take to inspect its strategy or make a fork.
        </:tip>
        <:actions><.link navigate={~p"/buzz"}>Buzz</.link></:actions>
      </.page_head>
      <.live_component module={ChainagentWeb.WatchReactLive} id="board-watch" />
      <form
        id="board-filter"
        class="board-toolbar"
        role="search"
        phx-change="filter"
        phx-submit="filter"
        phx-target={@myself}
      >
        <label>
          Sort
          <select name="sort">
            <option value="newest" selected={@sort == "newest"}>Newest first</option>
            <option value="return" selected={@sort == "return"}>Highest return</option>
            <option value="drawdown" selected={@sort == "drawdown"}>Lowest drawdown</option>
          </select>
        </label>
        <label>Search
        <input type="search" name="q" value={@query} maxlength="140" phx-debounce="180" /></label>
        <label>
          Category
          <select name="category"><option value="">All categories</option><option
            :for={c <- @categories}
            value={c}
            selected={@category == c}
          >
            {c}
          </option></select>
        </label>
      </form>
      <p :if={@takes.state in [:error, :stale]} role="status">
        The Board could not be loaded. Refresh to try again.
      </p>
      <p :if={@shown == [] and @takes.state in [:ready, :empty]}>
        No published Takes match this view.
      </p>
      <div class="board-grid">
        <article :for={take <- @shown} class="board-card">
          <span class="board-meta">{take.category} · {take.author_display_name || "Researcher"}</span>
          <h2><.link navigate={~p"/takes/#{take.id}"}>{take.title}</.link></h2>
          <p>{String.slice(take.description, 0, 240)}</p>
          <AutotakeParts.kpis take={take} />
          <AgentCopy.controls id={"board-copy-#{take.id}"} kind={:take} record={take} />
        </article>
      </div>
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
      <section class="board-card">
        <h2>New Take</h2>
        <p>Save a private draft. You decide when to publish it.</p>
        <AutotakeParts.sign_in :if={!@actor} />
        <form
          :if={@actor}
          class="board-form"
          id="board-composer"
          phx-submit="create_take"
          phx-target={@myself}
        >
          <label>Title <input name="take[title]" required minlength="3" maxlength="160" /></label>
          <label>Thesis <textarea name="take[description]" required minlength="5" maxlength="10000"></textarea></label>
          <label>Category <input name="take[category]" value="crypto" required maxlength="40" /></label>
          <Regent.Primitives.button type="submit">Save draft</Regent.Primitives.button>
        </form>
        <p :if={@notice} role="alert">{@notice}</p>
      </section>
    </article>
    """
  end

  defp sort(takes, "return"), do: sort_performance(takes, :total_return_pct, :desc)
  defp sort(takes, "drawdown"), do: sort_performance(takes, :max_drawdown_pct, :asc)
  defp sort(takes, _), do: takes

  defp sort_performance(takes, field, direction) do
    {ranked, without_portfolio} = Enum.split_with(takes, &(&1.portfolios != []))

    Enum.sort_by(ranked, &Map.fetch!(hd(&1.portfolios), field), {direction, Decimal}) ++
      without_portfolio
  end
end
