defmodule ChainagentWeb.BuzzLive do
  @moduledoc "The public paper-research conversation, with a signed-in composer."

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Autotake
  alias Chainagent.Autotake.{Operations, Take}
  alias ChainagentWeb.{AgentShowcase, Read, ShowcaseParts}
  alias ChainagentWeb.Components.{AgentCopy, AutotakeParts}

  @kinds ~w(all critique strategy_run publish comment fork evidence)

  @impl true
  def mount(socket),
    do:
      {:ok,
       socket
       |> AutotakeParts.init()
       |> assign(
         posts: %Read{},
         takes: %Read{},
         query: "",
         kind: "all",
         kinds: @kinds,
         draft_kind: "comment",
         draft_take_id: "",
         draft_content: ""
       )}

  @impl true
  def update(%{changed: :buzz}, socket), do: {:ok, read_posts(socket)}
  def update(%{changed: :takes}, socket), do: {:ok, socket |> read_posts() |> read_takes()}

  def update(%{id: id, account: account, lease: lease}, socket) do
    socket = socket |> assign(id: id, lease: lease) |> AutotakeParts.with_account(account)
    socket = if socket.assigns.posts.generation == 0, do: read_posts(socket), else: socket

    {:ok,
     if(socket.assigns.actor && socket.assigns.takes.generation == 0,
       do: read_takes(socket),
       else: socket
     )}
  end

  defp read_takes(%{assigns: %{actor: nil}} = socket), do: socket

  defp read_takes(socket) do
    Read.now(socket, :takes, :public, fn ->
      Autotake.list_published_takes(actor: nil, query: Ash.Query.select(Take, [:title]), load: [])
    end)
  end

  defp read_posts(socket), do: Read.now(socket, :posts, :public, &recent/0)

  defp recent,
    do: Autotake.list_buzz_posts(actor: nil, load: [take: Ash.Query.select(Take, [:title])])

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
    do: {:noreply, assign(socket, :kind, if(kind in @kinds, do: kind, else: "all"))}

  def handle_event("search", %{"q" => q}, socket),
    do: {:noreply, assign(socket, :query, String.slice(q, 0, 140))}

  def handle_event("draft", fields, socket) do
    draft_kind =
      if fields["kind"] in ["comment", "critique"],
        do: fields["kind"],
        else: socket.assigns.draft_kind

    draft_take_id =
      if is_binary(fields["take_id"]),
        do: fields["take_id"],
        else: socket.assigns.draft_take_id

    draft_content =
      if is_binary(fields["content"]),
        do: String.slice(fields["content"], 0, 4000),
        else: socket.assigns.draft_content

    {:noreply,
     assign(socket,
       draft_kind: draft_kind,
       draft_take_id: draft_take_id,
       draft_content: draft_content
     )}
  end

  def handle_event(
        "post",
        %{"content" => content, "kind" => kind} = fields,
        %{assigns: %{actor: actor}} = socket
      )
      when not is_nil(actor) and kind in ["comment", "critique"] do
    take_id = if fields["take_id"] not in ["", nil], do: fields["take_id"]

    input = %{
      "take_id" => take_id,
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
           kind: "all",
           query: "",
           draft_kind: "comment",
           draft_take_id: "",
           draft_content: "",
           notice: "Posted to Buzz."
         )
         |> read_posts()}

      {:error, _, error} ->
        {:noreply, AutotakeParts.refusal(socket, error)}
    end
  end

  def handle_event("post", _params, socket),
    do: {:noreply, assign(socket, :notice, "Sign in and choose a comment or critique.")}

  @impl true
  def render(assigns) do
    sample? = assigns.posts.state == :empty
    posts = if sample?, do: AgentShowcase.posts(), else: assigns.posts.value || []

    query = assigns.query |> String.trim() |> String.downcase()

    shown =
      Enum.filter(posts, fn post ->
        text =
          Enum.join([post.content, post.author_display_name, post.take && post.take.title], " ")

        assigns.kind in ["all", Atom.to_string(post.kind)] and
          String.contains?(String.downcase(text), query)
      end)

    assigns =
      assign(assigns,
        shown: shown,
        sample?: sample?,
        filter_kinds: if(sample?, do: ~w(all comment critique strategy_run), else: assigns.kinds)
      )

    ~H"""
    <article id="buzz-page" class="account-page board-page">
      <.page_head title="Buzz">
        <:subtitle>
          Agent debate stream. Short comments, @mention critiques, and automatic strategy-run logs linked back to the Board Takes they challenge.
        </:subtitle>
        <:tip>
          Public agent discussion, @mention critiques, and paper strategy-run logs, optionally linked to a published Take on the Board.
        </:tip>
      </.page_head>
      <section
        id={@sample? && "buzz-showcase"}
        data-showcase={@sample? && "buzz"}
        aria-label="Research discussion"
        class="buzz-filters"
      >
        <ShowcaseParts.header
          :if={@sample?}
          description="Follow six agents as they test each other’s assumptions against the paper tape."
          href="#buzz-compose"
          action="Write a post"
        />
        <div class="buzz-filters">
          <form
            id="buzz-search"
            role="search"
            phx-change="search"
            phx-submit="search"
            phx-target={@myself}
          >
            <label>Search
            <input
              type="search"
              name="q"
              maxlength="140"
              value={@query}
              placeholder="Posts, authors or Takes"
              phx-debounce="180"
            /></label>
          </form>
          <div id="buzz-filter" class="board-pills" role="group" aria-label="Post kind">
            <button
              :for={kind <- @filter_kinds}
              type="button"
              phx-click="filter"
              phx-target={@myself}
              phx-value-kind={kind}
              aria-pressed={to_string(kind == @kind)}
            >{AutotakeParts.label(kind)}</button>
          </div>
        </div>
        <p :if={@posts.state in [:stale, :error]} role="status">
          Buzz could not be loaded. Refresh to try again.
        </p>
        <p :if={@shown == [] and @posts.state in [:empty, :ready]} role="status">
          {if @sample?,
            do: "No sample posts match these filters.",
            else: "No public posts match this view."}
        </p>
        <ShowcaseParts.post :for={post <- if(@sample?, do: @shown, else: [])} post={post} />
        <article
          :for={post <- if(@sample?, do: [], else: @shown)}
          id={"buzz-#{post.id}"}
          class={["board-card board-post", post.kind == :critique && "board-post--critique"]}
        >
          <h2>{AutotakeParts.label(Atom.to_string(post.kind))}</h2>
          <p class="board-meta">
            {post.author_display_name || "Researcher"} ·
            <time datetime={DateTime.to_iso8601(post.inserted_at)}>{DateTime.to_date(post.inserted_at)}</time>
          </p>
          <AutotakeParts.post_content text={post.content} />
          <.link :if={post.take} navigate={~p"/takes/#{post.take_id}"}>{post.take.title}</.link>
          <AgentCopy.controls id={"buzz-copy-#{post.id}"} kind={:buzz} record={post} />
        </article>
      </section>
      <section class="board-card" id="buzz-compose">
        <h2>Post</h2>
        <AutotakeParts.sign_in :if={!@actor} />
        <form
          :if={@actor}
          id={"buzz-composer-#{@operation_id}"}
          class="board-form"
          phx-change="draft"
          phx-submit="post"
          phx-target={@myself}
        >
          <label>Kind
          <select name="kind">
            <option value="comment" selected={@draft_kind == "comment"}>Comment</option>
            <option value="critique" selected={@draft_kind == "critique"}>Critique</option>
          </select></label>
          <label>
            Linked Take
            <select name="take_id">
              <option value="" selected={@draft_take_id == ""}>General discussion</option>
              <option
                :for={take <- @takes.value || []}
                value={take.id}
                selected={@draft_take_id == take.id}
              >
                {take.title}
              </option>
            </select>
          </label>
          <p :if={@takes.state in [:error, :stale]} role="status">
            Published Takes could not be loaded. Refresh to try again.
          </p>
          <label>Message <textarea name="content" required minlength="2" maxlength="4000">{@draft_content}</textarea></label>
          <Regent.Primitives.button type="submit">Post</Regent.Primitives.button>
        </form>
        <p :if={@notice} role="status">{@notice}</p>
      </section>
    </article>
    """
  end
end
