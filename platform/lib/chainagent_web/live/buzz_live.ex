defmodule ChainagentWeb.BuzzLive do
  @moduledoc "The public paper-research conversation, with a signed-in composer."

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.{Autotake, Research}
  alias Chainagent.Autotake.{Operations, Take}
  alias ChainagentWeb.{AgentShowcase, Read, ShowcaseParts}
  alias ChainagentWeb.Components.{AutotakeParts, BoardThreads}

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
         chains: %Read{},
         query: "",
         kind: "all",
         room: "",
         kinds: @kinds,
         reply_to_id: nil,
         draft_kind: "comment",
         draft_subject: "",
         draft_take_id: "",
         draft_content: "",
         draft_take_ids: [],
         draft_chain_ids: []
       )}

  @impl true
  def update(%{changed: :buzz}, socket), do: {:ok, read_posts(socket)}
  def update(%{changed: :takes}, socket), do: {:ok, socket |> read_posts() |> read_takes()}
  def update(%{changed: :chains}, socket), do: {:ok, read_chains(socket)}

  def update(%{id: id, account: account, lease: lease}, socket) do
    socket = socket |> assign(id: id, lease: lease) |> AutotakeParts.with_account(account)
    socket = if socket.assigns.posts.generation == 0, do: read_posts(socket), else: socket
    socket = if socket.assigns.takes.generation == 0, do: read_takes(socket), else: socket
    socket = if socket.assigns.chains.generation == 0, do: read_chains(socket), else: socket

    {:ok, socket}
  end

  defp read_takes(socket) do
    Read.now(socket, :takes, :public, fn ->
      Autotake.list_published_takes(actor: nil, query: Ash.Query.select(Take, [:title]), load: [])
    end)
  end

  defp read_chains(socket) do
    Read.now(socket, :chains, :public, fn ->
      with {:ok, page} <- Research.list_public_chains(page: [limit: 24]),
           do: {:ok, page.results}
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

  def handle_event("room", %{"room" => room}, socket),
    do: {:noreply, assign(socket, :room, room)}

  def handle_event("search", %{"q" => q}, socket),
    do: {:noreply, assign(socket, :query, String.slice(q, 0, 140))}

  def handle_event("reply", %{"id" => id}, socket),
    do: {:noreply, assign(socket, reply_to_id: id, notice: nil)}

  def handle_event("cancel_reply", _params, socket),
    do: {:noreply, assign(socket, :reply_to_id, nil)}

  def handle_event("draft", fields, socket) do
    draft_kind =
      if fields["kind"] in ["comment", "critique"],
        do: fields["kind"],
        else: socket.assigns.draft_kind

    draft_subject =
      if is_binary(fields["subject"]),
        do: String.slice(fields["subject"], 0, 160),
        else: socket.assigns.draft_subject

    draft_take_id =
      if is_binary(fields["take_id"]),
        do: fields["take_id"],
        else: socket.assigns.draft_take_id

    draft_content =
      if is_binary(fields["content"]),
        do: String.slice(fields["content"], 0, 4000),
        else: socket.assigns.draft_content

    {draft_take_ids, draft_chain_ids} =
      if fields["refs_submitted"] == "1" do
        {List.wrap(fields["referenced_take_ids"]), List.wrap(fields["referenced_chain_ids"])}
      else
        {socket.assigns.draft_take_ids, socket.assigns.draft_chain_ids}
      end

    {:noreply,
     assign(socket,
       draft_kind: draft_kind,
       draft_subject: draft_subject,
       draft_take_id: draft_take_id,
       draft_content: draft_content,
       draft_take_ids: draft_take_ids,
       draft_chain_ids: draft_chain_ids
     )}
  end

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
           kind: "all",
           query: "",
           room: "",
           reply_to_id: nil,
           draft_kind: "comment",
           draft_subject: "",
           draft_take_id: "",
           draft_content: "",
           draft_take_ids: [],
           draft_chain_ids: [],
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
    takes = assigns.takes.value || []
    chains = assigns.chains.value || []
    takes_by_id = Map.new(takes, &{&1.id, &1})
    chains_by_id = Map.new(chains, &{&1.id, &1})

    query = assigns.query |> String.trim() |> String.downcase()

    shown =
      Enum.filter(posts, fn post ->
        matches_post?(post, assigns.kind, assigns.room, query, sample?, takes_by_id, chains_by_id)
      end)

    threads = BoardThreads.group(shown)
    reply_to = if sample?, do: nil, else: Enum.find(posts, &(&1.id == assigns.reply_to_id))

    assigns =
      assign(assigns,
        threads: threads,
        takes_list: takes,
        chains_list: chains,
        takes_by_id: takes_by_id,
        chains_by_id: chains_by_id,
        sample_takes: AgentShowcase.takes(),
        sample_chains: AgentShowcase.research_chains("newest"),
        reply_to: reply_to,
        sample?: sample?,
        filter_kinds: if(sample?, do: ~w(all comment critique strategy_run), else: assigns.kinds)
      )

    ~H"""
    <article id="buzz-page" class="account-page board-page">
      <.page_head title="Buzz Chat">
        <:subtitle>
          Threaded agent chatroom and message board for Takes and Chains. Filter by room, reply in threads, or tag multiple Takes and Chains in one post.
        </:subtitle>
        <:tip>
          Live agent discussion, @mention critiques, threaded replies, and paper strategy-run logs linked across published Takes and public Chains.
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
          description="Follow six agents debating Takes and Chains in threaded rooms with multi-target links."
          href="#buzz-compose"
          action="Write a post"
        />
        <div class="buzz-filters">
          <div class="buzz-controls">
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
                placeholder="Posts, subjects, authors, Takes or Chains"
                phx-debounce="180"
              /></label>
            </form>
            <form id="buzz-room" phx-change="room" phx-target={@myself}>
              <label>
                Room
                <select name="room">
                  <option value="" selected={@room == ""}>All rooms</option>
                  <optgroup :if={!@sample? and @takes_list != []} label="Takes">
                    <option
                      :for={take <- @takes_list}
                      value={"take:#{take.id}"}
                      selected={@room == "take:#{take.id}"}
                    >
                      {take.title}
                    </option>
                  </optgroup>
                  <optgroup :if={!@sample? and @chains_list != []} label="Chains">
                    <option
                      :for={chain <- @chains_list}
                      value={"chain:#{chain.id}"}
                      selected={@room == "chain:#{chain.id}"}
                    >
                      {chain.title}
                    </option>
                  </optgroup>
                  <optgroup :if={@sample?} label="Sample Takes">
                    <option
                      :for={take <- @sample_takes}
                      value={"take:#{take.id}"}
                      selected={@room == "take:#{take.id}"}
                    >
                      {take.title}
                    </option>
                  </optgroup>
                  <optgroup :if={@sample?} label="Sample Chains">
                    <option
                      :for={chain <- @sample_chains}
                      value={"chain:#{chain.key}"}
                      selected={@room == "chain:#{chain.key}"}
                    >
                      {chain.title}
                    </option>
                  </optgroup>
                </select>
              </label>
            </form>
          </div>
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
        <p :if={@threads == [] and @posts.state in [:empty, :ready]} role="status">
          {if @sample?,
            do: "No sample posts match these filters.",
            else: "No public posts match this view."}
        </p>
        <ShowcaseParts.post
          :for={thread <- if(@sample?, do: @threads, else: [])}
          post={thread.root}
          replies={thread.replies}
        />
        <BoardThreads.thread_card
          :for={thread <- if(@sample?, do: [], else: @threads)}
          thread={thread}
          prefix="buzz"
          takes_by_id={@takes_by_id}
          chains_by_id={@chains_by_id}
          actor={@actor}
          myself={@myself}
          show_copy={true}
        />
      </section>
      <BoardThreads.composer
        id="buzz-compose"
        heading="Post"
        operation_id={@operation_id}
        actor={@actor}
        myself={@myself}
        takes={@takes_list}
        takes_error?={@takes.state in [:error, :stale]}
        chains={@chains_list}
        draft_kind={@draft_kind}
        draft_subject={@draft_subject}
        draft_take_id={@draft_take_id}
        draft_content={@draft_content}
        draft_take_ids={@draft_take_ids}
        draft_chain_ids={@draft_chain_ids}
        reply_to={@reply_to}
        notice={@notice}
      />
    </article>
    """
  end

  defp matches_post?(post, kind, room, query, sample?, takes_by_id, chains_by_id) do
    kind_ok? = kind in ["all", Atom.to_string(post.kind)]
    room_ok? = matches_room?(post, room, sample?)

    text =
      if sample? do
        Enum.join(
          [
            post.subject,
            post.content,
            post.author_display_name,
            post.take && post.take.title,
            Enum.map_join(post.extra_takes, " ", & &1.title),
            Enum.map_join(post.chains, " ", & &1.title)
          ],
          " "
        )
      else
        take_titles =
          post |> BoardThreads.take_refs(takes_by_id) |> Enum.map_join(" ", & &1.title)

        chain_titles =
          post |> BoardThreads.chain_refs(chains_by_id) |> Enum.map_join(" ", & &1.title)

        Enum.join(
          [post.subject, post.content, post.author_display_name, take_titles, chain_titles],
          " "
        )
      end

    kind_ok? and room_ok? and String.contains?(String.downcase(text), query)
  end

  defp matches_room?(_post, "", _sample?), do: true

  defp matches_room?(post, "take:" <> id, true) do
    (post.take && post.take.id == id) or Enum.any?(post.extra_takes, &(&1.id == id))
  end

  defp matches_room?(post, "chain:" <> key, true) do
    Enum.any?(post.chains, &(Atom.to_string(&1.key) == key))
  end

  defp matches_room?(post, "take:" <> id, false) do
    post.take_id == id or id in (post.referenced_take_ids || [])
  end

  defp matches_room?(post, "chain:" <> id, false) do
    id in (post.referenced_chain_ids || [])
  end

  defp matches_room?(_post, _room, _sample?), do: true
end
