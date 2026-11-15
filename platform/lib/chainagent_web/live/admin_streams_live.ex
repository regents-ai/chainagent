defmodule ChainagentWeb.AdminStreamsLive do
  @moduledoc """
  The Streams (`Chainagent.Research.Stream`): the RSS, Atom and JSON feeds the
  site collects into the Lake, for the site's admins only. The route sits behind
  the same check as the saved errors and the team's messages (`RegentPrivy.Owners`
  reading `ChainagentWeb.ErrorsAdmin`), `ErrorsAdmin` hands the page its admin
  actor, and every action's own policy asks again (`RegentAgents.Checks.Admin`).

  An admin adds a Stream by its name and feed address, pauses, resumes or removes
  one. Each shows, in plain words, when it last collected, how many items it
  brought and why its last read failed, if it did. Removing a Stream keeps its
  items in the Lake. Above them, what Jev's answers cost today, in UTC
  (`Chainagent.Research.Lake.jev_cost/2`).
  """

  use ChainagentWeb, :live_view

  alias Chainagent.Research
  alias Chainagent.Research.{Lake, Slice}
  alias ChainagentWeb.{FormErrors, Read}
  alias Regent.Primitives

  @failures %{
    not_secure: "Only secure addresses are read.",
    private_address: "The address leads to a private network.",
    not_found: "The site has no feed at this address.",
    refused: "The site turned the visit away.",
    site_error: "The site had a problem answering.",
    timed_out: "The site took too long to answer.",
    unreachable: "The site couldn’t be reached.",
    too_large: "The feed is too large to read.",
    too_many_redirects: "The address sends visitors on too many times.",
    unreadable: "The feed is broken and couldn’t be read.",
    not_a_feed: "The address isn’t a feed."
  }
  @not_changed "That Stream couldn’t be changed. Refresh the page and try again."

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: "Streams",
       page_description: "The feeds the site collects into the Lake.",
       stream_list: %Read{},
       jev_cost: %Read{},
       said: nil
     )
     |> fresh_form()
     |> read_streams()
     |> read_jev_cost()}
  end

  @impl true
  def handle_event("validate", %{"form" => typed}, socket),
    do: {:noreply, update(socket, :form, &AshPhoenix.Form.validate(&1, typed))}

  def handle_event("add", %{"form" => typed}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.form, params: typed) do
      {:ok, _stream} -> {:noreply, socket |> assign(:said, nil) |> fresh_form() |> read_streams()}
      {:error, form} -> {:noreply, assign(socket, :form, form)}
    end
  end

  def handle_event(change, %{"id" => id}, socket) when change in ["pause", "resume", "remove"] do
    admin = socket.assigns.admin

    result =
      with {:ok, stream} <- Research.get_stream(id, actor: admin) do
        case change do
          "pause" -> Research.pause_stream(stream, actor: admin)
          "resume" -> Research.resume_stream(stream, actor: admin)
          "remove" -> Research.remove_stream(stream, actor: admin)
        end
      end

    case result do
      {:error, _error} -> {:noreply, socket |> assign(:said, @not_changed) |> read_streams()}
      _changed -> {:noreply, socket |> assign(:said, nil) |> read_streams()}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="rl-root legal-root rg-sheet rg-frame admin-streams">
      <main class="legal-page">
        <h1>Streams</h1>

        <section id="streams-jev" aria-labelledby="streams-jev-title">
          <h2 id="streams-jev-title">Jev</h2>
          <Primitives.notice :if={@jev_cost.state in [:error, :stale]} tone="error">
            Jev’s cost couldn’t be read. Refresh the page to try again.
          </Primitives.notice>
          <dl :if={@jev_cost.value} class="admin-messages__meta">
            <div>
              <dt>Today, UTC</dt>
              <dd id="streams-jev-today">
                <Primitives.figure value={dollars(@jev_cost.value)} />
              </dd>
            </div>
          </dl>
        </section>

        <section id="streams-add" class="admin-streams__add" aria-labelledby="streams-add-title">
          <h2 id="streams-add-title">Add</h2>
          <.form
            for={@form}
            id="streams-form"
            class="admin-streams__form"
            phx-change="validate"
            phx-submit="add"
          >
            <Primitives.field
              :let={field}
              id="streams-name"
              label="Name"
              errors={FormErrors.messages(@form[:name])}
            >
              <input
                id={field.id}
                type="text"
                name={@form[:name].name}
                value={@form[:name].value}
                maxlength="80"
                autocomplete="off"
                aria-invalid={field.aria_invalid}
                aria-describedby={field.described_by}
              />
            </Primitives.field>
            <Primitives.field
              :let={field}
              id="streams-url"
              label="Feed"
              errors={FormErrors.messages(@form[:url])}
            >
              <input
                id={field.id}
                type="url"
                name={@form[:url].name}
                value={@form[:url].value}
                placeholder="https://example.com/feed.xml"
                inputmode="url"
                autocomplete="off"
                spellcheck="false"
                aria-invalid={field.aria_invalid}
                aria-describedby={field.described_by}
              />
            </Primitives.field>
            <div class="admin-streams__submit">
              <Primitives.button type="submit" phx-disable-with="Adding…">Add</Primitives.button>
            </div>
          </.form>
        </section>

        <section id="streams-list" aria-labelledby="streams-list-title">
          <h2 id="streams-list-title">Streams</h2>
          <div id="streams-said" class="rg-field-errors" aria-live="polite">
            <p :if={@said}>{@said}</p>
          </div>
          <Primitives.notice :if={@stream_list.state in [:error, :stale]} tone="error">
            The Streams couldn’t be read. Refresh the page to try again.
          </Primitives.notice>
          <Primitives.empty_state
            :if={@stream_list.state in [:ready, :empty] and @stream_list.value in [nil, []]}
            id="streams-empty"
            title="No Streams"
          >
            Add a feed above to start collecting.
          </Primitives.empty_state>
          <ol :if={@stream_list.value not in [nil, []]} id="streams" class="admin-messages__list">
            <li :for={stream <- @stream_list.value} id={"stream-#{stream.id}"} class="admin-stream">
              <div class="admin-stream__head">
                <h3>{stream.name}</h3>
                <Primitives.status
                  id={"stream-#{stream.id}-state"}
                  tone={if stream.state == :active, do: "success", else: "neutral"}
                >
                  {if stream.state == :active, do: "Active", else: "Paused"}
                </Primitives.status>
              </div>
              <p class="admin-stream__url"><bdi>{stream.url}</bdi></p>
              <dl class="admin-messages__meta">
                <div>
                  <dt>Collected</dt>
                  <dd id={"stream-#{stream.id}-collected"}>{collected(stream.collected_at)}</dd>
                </div>
                <div>
                  <dt>Items</dt>
                  <dd id={"stream-#{stream.id}-items"}>
                    <Primitives.figure value={Integer.to_string(stream.item_count)} />
                  </dd>
                </div>
                <div>
                  <dt>Problem</dt>
                  <dd id={"stream-#{stream.id}-failure"}>{failure(stream.failure)}</dd>
                </div>
              </dl>
              <div class="admin-stream__actions">
                <Primitives.button
                  :if={stream.state == :active}
                  id={"stream-#{stream.id}-pause"}
                  type="button"
                  variant="secondary"
                  phx-click="pause"
                  phx-value-id={stream.id}
                >
                  Pause
                </Primitives.button>
                <Primitives.button
                  :if={stream.state == :paused}
                  id={"stream-#{stream.id}-resume"}
                  type="button"
                  variant="secondary"
                  phx-click="resume"
                  phx-value-id={stream.id}
                >
                  Resume
                </Primitives.button>
                <Primitives.button
                  id={"stream-#{stream.id}-remove"}
                  type="button"
                  variant="quiet"
                  phx-click="remove"
                  phx-value-id={stream.id}
                >
                  Remove
                </Primitives.button>
              </div>
            </li>
          </ol>
        </section>
      </main>
    </div>
    """
  end

  defp collected(nil), do: "Not yet"
  defp collected(at), do: Calendar.strftime(at, "%-d %b %Y, %H:%M UTC")

  defp failure(nil), do: "None"
  defp failure(reason), do: Map.fetch!(@failures, reason)

  defp fresh_form(socket),
    do:
      assign(socket, :form, Research.form_to_add_stream(actor: socket.assigns.admin) |> to_form())

  defp dollars(cost), do: "$" <> (cost |> Decimal.round(4) |> Decimal.to_string(:normal))

  defp read_jev_cost(socket) do
    Read.now(socket, :jev_cost, :admin, fn ->
      Lake.jev_cost(Slice.at(:day, DateTime.utc_now()), socket.assigns.admin)
    end)
  end

  defp read_streams(socket) do
    Read.now(socket, :stream_list, :admin, fn ->
      Research.list_streams(load: [:item_count], actor: socket.assigns.admin)
    end)
  end
end
