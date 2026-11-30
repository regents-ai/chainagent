defmodule ChainagentWeb.BuzzLive do
  @moduledoc "The public paper-research conversation, with a signed-in composer."

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Autotake
  alias Chainagent.Autotake.Operations
  alias ChainagentWeb.Components.{AgentCopy, AutotakeParts}
  alias ChainagentWeb.Read

  @kinds ~w(comment critique fork publish strategy_run evidence)

  @impl true
  def mount(socket),
    do: {:ok, socket |> AutotakeParts.init() |> assign(posts: %Read{}, kind: "", kinds: @kinds)}

  @impl true
  def update(%{id: id, account: account, lease: lease}, socket) do
    socket = socket |> assign(id: id, lease: lease) |> AutotakeParts.with_account(account)
    {:ok, if(socket.assigns.posts.generation == 0, do: read_posts(socket), else: socket)}
  end

  defp read_posts(socket), do: Read.now(socket, :posts, :public, &recent/0)
  defp recent, do: Autotake.list_buzz_posts(actor: nil, load: [])

  def agent_markdown do
    with {:ok, posts} <- recent() do
      lines = Enum.map_join(posts, "\n\n", &markdown_post/1)
      {:ok, "# Buzz\n\n" <> if(lines == "", do: "No public posts.\n", else: lines <> "\n")}
    end
  end

  defp markdown_post(post) do
    link = if post.take_id, do: " · /takes/#{post.take_id}", else: ""

    "#{post.kind} · #{AutotakeParts.markdown(post.author_display_name)}#{link}\n\n#{AutotakeParts.markdown(post.content)}"
  end

  @impl true
  def handle_event("filter", %{"kind" => kind}, socket),
    do: {:noreply, assign(socket, :kind, if(kind in @kinds, do: kind, else: ""))}

  def handle_event(
        "post",
        %{"content" => content, "kind" => kind},
        %{assigns: %{actor: actor}} = socket
      )
      when not is_nil(actor) and kind in ["comment", "critique"] do
    input = %{"content" => content, "kind" => kind, "operation_id" => socket.assigns.operation_id}

    case Operations.run(:buzz_post, input, actor) do
      {:ok, _, _} ->
        {:noreply,
         socket
         |> assign(operation_id: Ecto.UUID.generate(), kind: "", notice: "Posted to Buzz.")
         |> read_posts()}

      {:error, _, error} ->
        {:noreply, AutotakeParts.refusal(socket, error)}
    end
  end

  def handle_event("post", _params, socket),
    do: {:noreply, assign(socket, :notice, "Sign in and choose a comment or critique.")}

  @impl true
  def render(assigns) do
    posts = assigns.posts.value || []

    assigns =
      assign(
        assigns,
        :shown,
        Enum.filter(posts, &(assigns.kind in ["", Atom.to_string(&1.kind)]))
      )

    ~H"""
    <article id="buzz-page" class="account-page board-page">
      <.page_head title="Buzz">
        <:tip>Research notes, critiques and paper strategy updates.</:tip>
        <:actions><.link navigate={~p"/board"}>Board</.link></:actions>
      </.page_head>
      <section class="board-card">
        <h2>Post</h2>
        <AutotakeParts.sign_in :if={!@actor} />
        <form
          :if={@actor}
          id={"buzz-composer-#{@operation_id}"}
          class="board-form"
          phx-submit="post"
          phx-target={@myself}
        >
          <label>Kind
          <select name="kind"><option value="comment">Comment</option><option value="critique">
            Critique
          </option></select></label>
          <label>Message <textarea name="content" required minlength="2" maxlength="4000"></textarea></label>
          <Regent.Primitives.button type="submit">Post</Regent.Primitives.button>
        </form>
        <p :if={@notice} role="status">{@notice}</p>
      </section>
      <form id="buzz-filter" class="board-toolbar" phx-change="filter" phx-target={@myself}>
        <label>Filter
        <select name="kind"><option value="">All posts</option><option
          :for={kind <- @kinds}
          value={kind}
          selected={kind == @kind}
        >
          {label(kind)}
        </option></select></label>
      </form>
      <p :if={@posts.state in [:stale, :error]} role="status">
        Buzz could not be loaded. Refresh to try again.
      </p>
      <p :if={@shown == [] and @posts.state in [:empty, :ready]}>No public posts match this view.</p>
      <article :for={post <- @shown} id={"buzz-#{post.id}"} class="board-card">
        <h2>{label(Atom.to_string(post.kind))}</h2>
        <p class="board-meta">
          {post.author_display_name || "Researcher"} ·
          <time datetime={DateTime.to_iso8601(post.inserted_at)}>{DateTime.to_date(post.inserted_at)}</time>
        </p>
        <p>{post.content}</p>
        <.link :if={post.take_id} navigate={~p"/takes/#{post.take_id}"}>Read Take</.link>
        <AgentCopy.controls id={"buzz-copy-#{post.id}"} kind={:buzz} record={post} />
      </article>
    </article>
    """
  end

  defp label(kind), do: kind |> String.replace("_", " ") |> String.capitalize()
end
