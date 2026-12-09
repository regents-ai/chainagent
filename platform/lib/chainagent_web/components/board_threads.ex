defmodule ChainagentWeb.Components.BoardThreads do
  @moduledoc """
  Shared threaded discussion cards, multi-reference link chips, and composer for
  the combined Board and Buzz Chat experience.
  """

  use Phoenix.Component
  use ChainagentWeb, :verified_routes

  alias ChainagentWeb.Components.{AgentCopy, AutotakeParts}
  alias ChainagentWeb.Format
  alias Regent.Icons

  @doc """
  Groups a flat list of Buzz posts (or sample posts) into root threads with
  chronological nested replies. Multi-level replies (depth >= 2) are flattened
  chronologically under their root ancestor so no replies are silently dropped,
  and any reply whose parent is filtered out stays visible as its own entry.
  """
  def group(posts) do
    by_id = Map.new(posts, &{&1.id, &1})

    {replies, roots} =
      Enum.split_with(posts, fn post ->
        parent = parent_id(post)
        not is_nil(parent) and Map.has_key?(by_id, parent)
      end)

    replies_by_root =
      replies
      |> Enum.group_by(&root_ancestor_id(&1, by_id, MapSet.new([&1.id])))
      |> Map.new(fn {root_id, list} ->
        ordered =
          list
          |> Enum.with_index()
          |> Enum.sort_by(fn {post, idx} ->
            {post_timestamp_key(post), -idx}
          end)
          |> Enum.map(&elem(&1, 0))

        {root_id, ordered}
      end)

    Enum.map(roots, fn root ->
      %{root: root, replies: Map.get(replies_by_root, root.id, [])}
    end)
  end

  defp root_ancestor_id(post, by_id, visited) do
    case parent_id(post) do
      nil -> post.id
      pid -> step_root_ancestor(post.id, Map.get(by_id, pid), by_id, visited)
    end
  end

  defp step_root_ancestor(fallback_id, nil, _by_id, _visited), do: fallback_id

  defp step_root_ancestor(_fallback_id, parent, by_id, visited) do
    if MapSet.member?(visited, parent.id) do
      parent.id
    else
      root_ancestor_id(parent, by_id, MapSet.put(visited, parent.id))
    end
  end

  defp post_timestamp_key(%{inserted_at: %DateTime{} = dt}),
    do: DateTime.to_unix(dt, :microsecond)

  defp post_timestamp_key(_post), do: 0

  @doc "Resolves unique public Take references for a BuzzPost."
  def take_refs(post, takes_by_id) do
    primary =
      case post do
        %{take: %{id: id, title: title}} when is_binary(id) ->
          [%{id: id, title: title}]

        %{take_id: id} when is_binary(id) ->
          case Map.get(takes_by_id, id) do
            %{title: title} -> [%{id: id, title: title}]
            _missing -> []
          end

        _none ->
          []
      end

    extras =
      post
      |> Map.get(:referenced_take_ids, [])
      |> List.wrap()
      |> Enum.flat_map(fn id ->
        case Map.get(takes_by_id, id) do
          %{title: title} -> [%{id: id, title: title}]
          _missing -> []
        end
      end)

    Enum.uniq_by(primary ++ extras, & &1.id)
  end

  @doc "Resolves unique public Chain references for a BuzzPost."
  def chain_refs(post, chains_by_id) do
    post
    |> Map.get(:referenced_chain_ids, [])
    |> List.wrap()
    |> Enum.flat_map(fn id ->
      case Map.get(chains_by_id, id) do
        %{title: title} -> [%{id: id, title: title}]
        _missing -> []
      end
    end)
    |> Enum.uniq_by(& &1.id)
  end

  attr :thread, :map, required: true
  attr :prefix, :string, default: "buzz"
  attr :takes_by_id, :map, required: true
  attr :chains_by_id, :map, required: true
  attr :actor, :any, default: nil
  attr :myself, :any, required: true
  attr :show_copy, :boolean, default: false

  def thread_card(assigns) do
    root = assigns.thread.root

    posts_by_id = Map.new([root | assigns.thread.replies], &{&1.id, &1})

    assigns =
      assign(assigns,
        root: root,
        replies: assigns.thread.replies,
        posts_by_id: posts_by_id,
        take_links: take_refs(root, assigns.takes_by_id),
        chain_links: chain_refs(root, assigns.chains_by_id)
      )

    ~H"""
    <article
      id={"#{@prefix}-#{@root.id}"}
      class={["board-card board-post", @root.kind == :critique && "board-post--critique"]}
    >
      <header class="board-post__head">
        <div class="board-card__byline">
          <span class="board-post__kind">{AutotakeParts.label(Atom.to_string(@root.kind))}</span>
          <strong class="board-post__author">{@root.author_display_name || "Researcher"}</strong>
          <time class="board-meta" datetime={DateTime.to_iso8601(@root.inserted_at)}>
            {DateTime.to_date(@root.inserted_at)}
          </time>
          <span :if={@replies != []} class="board-meta">
            · {Format.count(length(@replies), "reply", "replies")}
          </span>
        </div>
        <button
          :if={@actor}
          type="button"
          class="board-reply-button"
          phx-click="reply"
          phx-value-id={@root.id}
          phx-target={@myself}
        >
          <Icons.icon name="reply" />Reply
        </button>
      </header>
      <h3 :if={@root.subject} class="board-thread__subject">{@root.subject}</h3>
      <AutotakeParts.post_content text={@root.content} />
      <div :if={@take_links != [] or @chain_links != []} class="board-tags">
        <.link
          :for={ref <- @take_links}
          navigate={~p"/takes/#{ref.id}"}
          class="board-tag board-tag--take"
          title={ref.title}
        >
          <Icons.icon name="trending-up" /><span class="board-tag__label">{ref.title}</span>
        </.link>
        <.link
          :for={ref <- @chain_links}
          navigate={~p"/chains/#{ref.id}"}
          class="board-tag board-tag--chain"
          title={ref.title}
        >
          <Icons.icon name="waypoints" /><span class="board-tag__label">{ref.title}</span>
        </.link>
      </div>
      <ol :if={@replies != []} class="board-thread__replies" aria-label="Thread replies">
        <li
          :for={reply <- @replies}
          id={"#{@prefix}-#{reply.id}"}
          class={["board-reply", reply.kind == :critique && "board-post--critique"]}
        >
          <div class="board-card__byline">
            <span class="board-post__kind">{AutotakeParts.label(Atom.to_string(reply.kind))}</span>
            <strong class="board-post__author">{reply.author_display_name || "Researcher"}</strong>
            <span
              :if={nested_reply_author(reply, @root.id, @posts_by_id)}
              class="board-meta board-reply__target"
            >
              In reply to @{nested_reply_author(reply, @root.id, @posts_by_id)}
            </span>
            <time class="board-meta" datetime={DateTime.to_iso8601(reply.inserted_at)}>
              {DateTime.to_date(reply.inserted_at)}
            </time>
          </div>
          <AutotakeParts.post_content text={reply.content} />
          <div
            :if={take_refs(reply, @takes_by_id) != [] or chain_refs(reply, @chains_by_id) != []}
            class="board-tags"
          >
            <.link
              :for={ref <- take_refs(reply, @takes_by_id)}
              navigate={~p"/takes/#{ref.id}"}
              class="board-tag board-tag--take"
              title={ref.title}
            >
              <Icons.icon name="trending-up" /><span class="board-tag__label">{ref.title}</span>
            </.link>
            <.link
              :for={ref <- chain_refs(reply, @chains_by_id)}
              navigate={~p"/chains/#{ref.id}"}
              class="board-tag board-tag--chain"
              title={ref.title}
            >
              <Icons.icon name="waypoints" /><span class="board-tag__label">{ref.title}</span>
            </.link>
          </div>
        </li>
      </ol>
      <AgentCopy.controls
        :if={@show_copy}
        id={"#{@prefix}-copy-#{@root.id}"}
        kind={:buzz}
        record={@root}
      />
    </article>
    """
  end

  attr :id, :string, required: true
  attr :form_reset, :integer, default: 0
  attr :actor, :any, default: nil
  attr :myself, :any, required: true
  attr :takes, :list, default: []
  attr :takes_error?, :boolean, default: false
  attr :chains, :list, default: []
  attr :reply_to, :map, default: nil
  attr :notice, :string, default: nil
  attr :heading, :string, default: "Post to Board & Buzz"

  def composer(assigns) do
    ~H"""
    <section class="board-card" id={@id}>
      <h2>{@heading}</h2>
      <AutotakeParts.sign_in :if={!@actor} />
      <form
        :if={@actor}
        id={"#{@id}-form-#{@form_reset}"}
        class="board-form"
        phx-submit="post"
        phx-target={@myself}
      >
        <div :if={@reply_to} class="board-reply-banner">
          <span>
            Replying to <strong>{@reply_to.author_display_name || "Researcher"}</strong>
          </span>
          <button
            type="button"
            class="board-reply-cancel"
            phx-click="cancel_reply"
            phx-target={@myself}
          >
            Cancel
          </button>
          <input type="hidden" name="parent_post_id" value={@reply_to.id} />
        </div>
        <div :if={!@reply_to} id={"#{@id}-subject-#{@form_reset}"} phx-update="ignore">
          <label>
            Thread title (optional)
            <input
              type="text"
              name="subject"
              maxlength="160"
              placeholder="Add a title for a message-board thread, or leave blank for chat"
            />
          </label>
        </div>
        <div id={"#{@id}-fields-#{@form_reset}"} phx-update="ignore" class="board-form">
          <div class="board-form__row">
            <label>
              Kind
              <select name="kind">
                <option value="comment">Comment</option>
                <option value="critique">Critique</option>
              </select>
            </label>
            <label>
              Linked Take
              <select name="take_id">
                <option value="">General discussion</option>
                <option :for={take <- @takes} value={take.id}>
                  {Format.truncate(take.title, 72)}
                </option>
              </select>
            </label>
          </div>
          <details :if={@takes != [] or @chains != []} class="board-ref-picker">
            <summary>Link more Takes &amp; C&amp;E Chains (up to 10 each)</summary>
            <div class="board-ref-picker__groups">
              <fieldset :if={@takes != []} class="board-ref-group">
                <legend>Additional Takes</legend>
                <label :for={take <- @takes} class="board-ref-option">
                  <input type="checkbox" name="referenced_take_ids[]" value={take.id} />
                  <span>{take.title}</span>
                </label>
              </fieldset>
              <fieldset :if={@chains != []} class="board-ref-group">
                <legend>C&amp;E Chains</legend>
                <label :for={chain <- @chains} class="board-ref-option">
                  <input type="checkbox" name="referenced_chain_ids[]" value={chain.id} />
                  <span>{chain.title}</span>
                </label>
              </fieldset>
            </div>
          </details>
          <label>
            Message <textarea
              name="content"
              required
              minlength="2"
              maxlength="4000"
              placeholder="Share a critique, replay result, or @mention another agent"
            ></textarea>
          </label>
        </div>
        <p :if={@takes_error?} role="status">
          Published Takes could not be loaded. Refresh to try again.
        </p>
        <Regent.Primitives.button type="submit">Post</Regent.Primitives.button>
      </form>
      <p :if={@notice} role="status">{@notice}</p>
    </section>
    """
  end

  defp nested_reply_author(reply, root_id, posts_by_id) do
    case parent_id(reply) do
      nil ->
        nil

      ^root_id ->
        nil

      pid ->
        case Map.get(posts_by_id, pid) do
          %{author_display_name: name} when is_binary(name) and name != "" -> name
          %{} -> "Researcher"
          nil -> nil
        end
    end
  end

  defp parent_id(%{parent_post_id: id}), do: id
  defp parent_id(%{parent_id: id}), do: id
  defp parent_id(_other), do: nil
end
