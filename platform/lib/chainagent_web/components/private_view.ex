defmodule ChainagentWeb.Components.PrivateView do
  @moduledoc "An account's own inputs, only read while the private view is open."
  use ChainagentWeb, :html

  alias Chainagent.Research
  alias Chainagent.Research.SignalFilter
  alias ChainagentWeb.{Format, Read}

  def reset(socket) do
    socket |> assign(personal?: false, editing: nil, input_error: nil) |> Read.clear(:personal)
  end

  def refresh(
        %{
          assigns: %{
            personal?: true,
            actor: actor,
            chain: %{value: %{visibility: :public, id: id}}
          }
        } = socket
      )
      when not is_nil(actor) do
    Read.now(socket, :personal, {actor.human_account_id, id}, fn ->
      with {:ok, inputs} <- Research.list_private_inputs(id, actor: actor),
           {:ok, feeds} <- Research.list_my_user_feeds(actor: actor),
           {:ok, items} <- entries(inputs, feeds, actor) do
        {:ok, balance(inputs, feeds, items)}
      end
    end)
  end

  def refresh(socket), do: reset(socket)

  # Read the same account-scoped balance for Watching, without copying notes into briefs.
  def balances(actor) do
    with {:ok, inputs} <-
           Research.list_my_private_inputs(
             actor: actor,
             query: [select: [:id, :chain_id, :kind, :feed_id, :side, :weight]]
           ),
         {:ok, feeds} <- Research.list_my_user_feeds(actor: actor),
         {:ok, items} <- entries(inputs, feeds, actor) do
      groups =
        inputs
        |> Enum.group_by(& &1.chain_id)
        |> Map.new(fn {id, rows} ->
          data = balance(rows, feeds, items)
          latest = data.rows |> Enum.map(& &1.latest) |> Enum.reject(&is_nil/1)
          {id, %{yes: data.yes, no: data.no, latest: latest}}
        end)

      {:ok, groups}
    end
  end

  defp balance(inputs, feeds, items) do
    rows = Enum.map(inputs, &row(&1, feeds, items))
    linked = MapSet.new(inputs, & &1.feed_id)
    available = Enum.reject(feeds, &MapSet.member?(linked, &1.id))
    %{rows: rows, feeds: available, yes: total(rows, :yes), no: total(rows, :no)}
  end

  defp entries(inputs, feeds, actor) do
    # Limit each feed independently so a busy feed cannot hide another's latest match.
    ids = MapSet.new(inputs, & &1.feed_id)
    linked = Enum.filter(feeds, &MapSet.member?(ids, &1.id))
    items = Ash.Query.for_read(Research.UserFeedItem, :mine, %{}, actor: actor)

    with {:ok, loaded} <- Ash.load(linked, [items: items], actor: actor) do
      {:ok, Map.new(loaded, &{&1.id, &1.items})}
    end
  end

  defp row(%{kind: :stream} = input, feeds, items) do
    feed = Enum.find(feeds, &(&1.id == input.feed_id))

    latest =
      if feed && feed.state == :active do
        Enum.find(
          items[feed.id],
          &SignalFilter.passes_shaping?(&1, feed.include_keywords, feed.exclude_keywords)
        )
      end

    label = if feed, do: feed.name, else: "Disconnected feed"
    %{input: input, name: label, latest: latest, weight: if(latest, do: input.weight, else: 0)}
  end

  defp row(input, _feeds, _items) do
    name = if input.kind == :fact, do: "Observation", else: "Judgment"
    %{input: input, name: name, latest: nil, weight: input.weight}
  end

  defp total(rows, side),
    do: for(row <- rows, row.input.side == side, do: row.weight) |> Enum.sum()

  def event("toggle", _, %{assigns: %{personal?: true}} = socket), do: reset(socket)
  def event("toggle", _, socket), do: socket |> assign(personal?: true) |> refresh()

  def event(action, params, %{assigns: %{personal: %{value: data}, personal?: true}} = socket)
      when not is_nil(data) do
    a = socket.assigns
    input = Enum.find_value(data.rows, &(&1.input.id == params["input_id"] && &1.input))

    case {action, input} do
      {"edit", record} ->
        assign(socket, editing: record, input_error: nil)

      {"remove", record} when not is_nil(record) ->
        after_save(socket, Research.remove_private_input(record, actor: a.actor))

      {"save", record} when not is_nil(record) ->
        after_save(socket, Research.edit_private_input(record, fields(params), actor: a.actor))

      {"save", nil} when not is_map_key(params, "input_id") ->
        selection = params["kind"]
        feed = Enum.find(data.feeds, &(&1.id == selection))

        attrs =
          Map.merge(fields(params), %{
            chain_id: a.chain_id,
            kind: if(feed, do: :stream, else: selection),
            feed_id: feed && feed.id
          })

        after_save(socket, Research.add_private_input(attrs, actor: a.actor))

      _ ->
        refresh(socket)
    end
  end

  def event(_, _, socket), do: reset(socket)
  defp fields(p), do: %{note: p["private_note"], side: p["side"], weight: p["weight"]}

  defp after_save(socket, {:error, _}) do
    assign(socket,
      input_error: "Couldn’t save this input. Check the note and feed, then try again."
    )
  end

  defp after_save(socket, _) do
    socket |> assign(editing: nil, input_error: nil) |> refresh()
  end

  def overlay(graph, nil), do: graph

  def overlay(graph, data) do
    points =
      for row <- data.rows do
        i = row.input
        side = if i.side == :yes, do: "Yes", else: "No"

        %{
          id: "personal-" <> i.id,
          personal: true,
          title: Format.truncate(i.note, 66),
          kind: "Private · " <> row.name,
          date: Date.to_iso8601(DateTime.to_date(i.updated_at)),
          detail: if(String.length(i.note) > 66, do: i.note),
          agent: false,
          href: nil,
          tone: tone(row),
          sources:
            [%{by: "Your weighting", title: "#{side} · #{row.weight} / 5", href: nil}] ++
              if(row.latest, do: [%{by: row.name, title: row.latest.title, href: nil}], else: [])
        }
      end

    %{graph | points: graph.points ++ points}
  end

  defp tone(%{weight: 0}), do: "fact"
  defp tone(%{input: %{side: :yes}}), do: "support"
  defp tone(_), do: "dispute"

  def panel(assigns) do
    ~H"""
    <section class="rd-personal" aria-label="Private inputs">
      <div class="rd-between">
        <h2>Your view</h2>
        <span :if={@data} class="rd-tally" aria-live="polite">
          <span class="rd-up">Yes {@data.yes}</span>
          <span class="rd-down">No {@data.no}</span>
          <strong>{lean(@data)}</strong>
        </span>
      </div>
      <p :if={!@data} role="status">Your inputs are unavailable.</p>
      <%= if @data do %>
        <p>
          Your weights change this view only. Everyone else sees the public graph.
        </p>
        <div :for={r <- @data.rows} class="pi-row" id={"my-input-#{r.input.id}"}>
          <div>
            <small>{r.name}</small>
            <p>{r.input.note}</p>
            <a :if={r.latest} class="rd-link" href="/inventory?show=pulls">{r.latest.title} ↗</a>
            <span :if={r.input.kind == :stream && !r.latest}>No active match · excluded</span>
          </div>
          <span class={if r.input.side == :yes, do: "rd-up", else: "rd-down"}>{if r.input.side == :yes,
            do: "Yes",
            else: "No"} · {r.weight}</span>
          <button
            type="button"
            phx-click="input:edit"
            phx-value-input_id={r.input.id}
            phx-target={@target}
          >Edit</button>
          <button
            type="button"
            phx-click="input:remove"
            phx-value-input_id={r.input.id}
            phx-target={@target}
          >Remove</button>
        </div>
        <form
          id={"private-input-#{if @edit, do: @edit.id, else: length(@data.rows)}"}
          phx-submit="input:save"
          phx-target={@target}
          autocomplete="off"
        >
          <input :if={@edit} type="hidden" name="input_id" value={@edit.id} />
          <label :if={!@edit}>
            Input
            <select name="kind">
              <option value="fact">Observation</option>
              <option value="judgment">Judgment</option>
              <option :for={feed <- @data.feeds} value={feed.id}>Feed · {feed.name}</option>
            </select>
          </label>
          <label class="pi-note">
            {if @edit, do: "Edit your reasoning", else: "Your reasoning"}
            <input
              name="private_note"
              maxlength="800"
              value={@edit && @edit.note}
              placeholder="What changes your mind?"
              required
            />
          </label>
          <label>
            Leans
            <select name="side">
              <option value="yes">Yes</option>
              <option value="no" selected={@edit && @edit.side == :no}>No</option>
            </select>
          </label>
          <label>
            Weight
            <select name="weight">
              <option :for={w <- 1..5} selected={w == if(@edit, do: @edit.weight, else: 3)}>
                {w}
              </option>
            </select>
          </label>
          <button type="submit" class="rd-action rd-main" phx-disable-with="Saving…">
            {if @edit, do: "Save changes", else: "Add to my view"}
          </button>
          <button :if={@edit} type="button" phx-click="input:edit" phx-target={@target}>Cancel</button>
        </form>
        <p :if={@error} role="alert">{@error}</p>
        <p>
          A feed counts once while it has a matching item.
          <a class="rd-link" href="/inventory?add=1">Connect a feed ↗</a>
        </p>
      <% end %>
    </section>
    """
  end

  defp lean(%{yes: y, no: n}) when y > n, do: "Yes +#{y - n}"
  defp lean(%{yes: y, no: n}) when n > y, do: "No +#{n - y}"
  defp lean(_), do: "Even"
end
