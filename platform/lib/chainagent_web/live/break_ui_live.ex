defmodule ChainagentWeb.BreakUiLive do
  @moduledoc """
  Local-only Break-UI harness (`/showcase/break-ui`), gated behind `Showcase :lab`
  so it only responds on loopback in development and returns 404 in production.

  Renders each core Chainagent route's real `render/1` function against pure
  in-memory datasets (`Demo`, `Worst case`, `Empty`, `One`, `1,000 rows`)
  without modifying any production component markup or CSS.
  """

  use ChainagentWeb, :live_view

  import ChainagentWeb.Components.Shell

  alias ChainagentWeb.{
    AccountLive,
    AgentsPanel,
    BoardLive,
    BreakUiFixtures,
    BuzzLive,
    ChainEditLive,
    ChainLive,
    FeedLive,
    HomeLive,
    InventoryLive,
    LakeLive,
    MarketLive,
    MyChainsLive,
    PublicDocuments,
    SourceLive,
    TakeLive,
    WatchlistAlertsLive,
    YoursLive
  }

  @modes [
    {"demo", "Demo"},
    {"worst", "Worst case"},
    {"empty", "Empty"},
    {"one", "One"},
    {"huge", "1,000 rows"}
  ]

  @mode_atoms %{
    "demo" => :demo,
    "worst" => :worst,
    "empty" => :empty,
    "one" => :one,
    "huge" => :huge
  }

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(PublicDocuments.page("/showcase/break-ui"))
     |> assign(
       route: "home",
       data: "demo",
       dir: "ltr",
       view: "list",
       tab: "everyone",
       modes: @modes,
       routes: BreakUiFixtures.routes(),
       shell_assigns: BreakUiFixtures.shell_assigns("home", :demo),
       target_assigns: BreakUiFixtures.route_assigns("home", :demo)
     ), layout: false}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    valid? = Enum.any?(BreakUiFixtures.routes(), &(elem(&1, 0) == params["route"]))
    route = if valid?, do: params["route"], else: "home"
    data = if Map.has_key?(@mode_atoms, params["data"]), do: params["data"], else: "demo"
    dir = if params["dir"] == "rtl", do: "rtl", else: "ltr"
    view = params["view"] || default_view(route)
    tab = params["tab"] || "everyone"
    mode_atom = Map.fetch!(@mode_atoms, data)

    {:noreply,
     assign(socket,
       route: route,
       data: data,
       dir: dir,
       view: view,
       tab: tab,
       shell_assigns: BreakUiFixtures.shell_assigns(route, mode_atom),
       target_assigns: BreakUiFixtures.route_assigns(route, mode_atom, view: view, tab: tab)
     )}
  end

  @impl true
  def handle_event("set_data", %{"data" => data}, socket) do
    {:noreply, push_patch(socket, to: build_path(socket.assigns, data: data))}
  end

  def handle_event("select_route", %{"route" => route}, socket) do
    {:noreply,
     push_patch(socket, to: build_path(socket.assigns, route: route, view: default_view(route)))}
  end

  def handle_event("select_subview", params, socket) do
    updates =
      []
      |> maybe_put(:view, params["view"])
      |> maybe_put(:tab, params["tab"])

    {:noreply, push_patch(socket, to: build_path(socket.assigns, updates))}
  end

  def handle_event("toggle_dir", _params, socket) do
    next = if socket.assigns.dir == "rtl", do: "ltr", else: "rtl"
    {:noreply, push_patch(socket, to: build_path(socket.assigns, dir: next))}
  end

  def handle_event(_ignored, _params, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <div id="break-ui-stage" dir={@dir} data-break-route={@route} data-break-data={@data}>
      <%= if @route == "home" do %>
        {HomeLive.render(@target_assigns)}
      <% else %>
        <.shell
          route_spec={@shell_assigns.route_spec}
          account_control={@shell_assigns.account_control}
          shell_instance={@shell_assigns.shell_instance}
          unread={@shell_assigns.unread}
          healthy={@shell_assigns.healthy}
          search={@shell_assigns.search}
        >
          <:agents>
            <p class="board-meta">Break-UI lab agents menu</p>
          </:agents>
          <:pairing_panel>
            <p class="board-meta">Break-UI lab pairing panel</p>
          </:pairing_panel>
          <:content>
            {render_route(@route, @target_assigns)}
          </:content>
        </.shell>
      <% end %>
    </div>

    <aside
      id="break-ui-bar"
      dir="ltr"
      aria-label="Break-UI dev toggle"
      style="position:fixed;bottom:14px;left:50%;transform:translateX(-50%);z-index:2147483000;display:flex;flex-wrap:wrap;align-items:center;justify-content:center;gap:6px;max-width:calc(100vw - 16px);padding:6px 8px;border-radius:12px;background:rgba(24,24,27,0.94);color:#fafafa;border:1px solid rgba(255,255,255,0.16);box-shadow:0 8px 28px rgba(0,0,0,0.35);font-family:system-ui,-apple-system,sans-serif;font-size:12px;line-height:1.2;"
    >
      <form phx-change="select_route" style="margin:0;display:flex;align-items:center;gap:4px;">
        <select
          id="break-ui-route-select"
          name="route"
          aria-label="Route"
          style="background:#27272a;color:#fafafa;border:1px solid rgba(255,255,255,0.18);border-radius:7px;padding:4px 6px;font-size:12px;max-width:165px;"
        >
          <option :for={{key, label} <- @routes} value={key} selected={@route == key}>{label}</option>
        </select>
      </form>

      <div
        role="group"
        aria-label="Dataset mode"
        style="display:inline-flex;align-items:center;gap:2px;background:#27272a;padding:2px;border-radius:8px;"
      >
        <button
          :for={{key, label} <- @modes}
          id={"break-ui-mode-#{key}"}
          type="button"
          phx-click="set_data"
          phx-value-data={key}
          aria-pressed={to_string(@data == key)}
          style={segment_style(@data == key)}
        >
          {label}
        </button>
      </div>

      <form
        :if={subview_options(@route) != []}
        phx-change="select_subview"
        style="margin:0;display:flex;align-items:center;gap:4px;"
      >
        <select
          id="break-ui-subview-select"
          name="view"
          aria-label="Sub-view"
          style="background:#27272a;color:#fafafa;border:1px solid rgba(255,255,255,0.18);border-radius:7px;padding:4px 6px;font-size:12px;"
        >
          <option
            :for={{val, label} <- subview_options(@route)}
            value={val}
            selected={@view == val}
          >
            {label}
          </option>
        </select>
      </form>

      <form
        :if={@route == "feed"}
        phx-change="select_subview"
        style="margin:0;display:flex;align-items:center;gap:4px;"
      >
        <select
          id="break-ui-tab-select"
          name="tab"
          aria-label="Feed tab"
          style="background:#27272a;color:#fafafa;border:1px solid rgba(255,255,255,0.18);border-radius:7px;padding:4px 6px;font-size:12px;"
        >
          <option
            :for={
              {val, label} <- [
                {"everyone", "Everyone"},
                {"signals", "Daily Signals"},
                {"following", "Following"},
                {"top", "Top"}
              ]
            }
            value={val}
            selected={@tab == val}
          >
            {label}
          </option>
        </select>
      </form>

      <button
        id="break-ui-dir-toggle"
        type="button"
        phx-click="toggle_dir"
        style="background:#27272a;color:#fafafa;border:1px solid rgba(255,255,255,0.18);border-radius:7px;padding:4px 7px;font-size:11px;font-weight:600;cursor:pointer;"
      >
        {String.upcase(@dir)}
      </button>
    </aside>
    """
  end

  defp render_route("feed", assigns), do: FeedLive.render(assigns)
  defp render_route("yours", assigns), do: YoursLive.render(assigns)
  defp render_route("lake", assigns), do: LakeLive.render(assigns)
  defp render_route("inventory", assigns), do: InventoryLive.render(assigns)
  defp render_route("my_chains", assigns), do: MyChainsLive.render(assigns)
  defp render_route("chain", assigns), do: ChainLive.render(assigns)
  defp render_route("chain_edit", assigns), do: ChainEditLive.render(assigns)
  defp render_route("board", assigns), do: BoardLive.render(assigns)
  defp render_route("take", assigns), do: TakeLive.render(assigns)
  defp render_route("buzz", assigns), do: BuzzLive.render(assigns)
  defp render_route("market", assigns), do: MarketLive.render(assigns)
  defp render_route("source", assigns), do: SourceLive.render(assigns)
  defp render_route("account", assigns), do: render_account(assigns)

  defp render_account(assigns) do
    ~H"""
    <div id="break-account-stack" style="display:grid;gap:2.5rem;">
      <AccountLive.profile
        account={@account}
        account_control={@account_control}
      />
      <section :if={@account} class="account-page">
        <h2 style="margin-bottom:0.75rem;">Account Agents &amp; Heartbeats</h2>
        {AgentsPanel.render(@agents_assigns)}
      </section>
      <section :if={@account} class="account-page">
        <h2 style="margin-bottom:0.75rem;">Watchlist, Alerts &amp; Push</h2>
        {WatchlistAlertsLive.render(@watchlist_assigns)}
      </section>
      <AccountLive.connections
        account={@account}
        verified_connections={@verified_connections}
        verified_connections_notice={@verified_connections_notice}
      />
    </div>
    """
  end

  defp segment_style(true),
    do:
      "background:#ffffff;color:#111827;border:0;border-radius:6px;padding:4px 8px;font-size:12px;font-weight:600;cursor:pointer;white-space:nowrap;"

  defp segment_style(false),
    do:
      "background:transparent;color:#d4d4d8;border:0;border-radius:6px;padding:4px 8px;font-size:12px;font-weight:500;cursor:pointer;white-space:nowrap;"

  defp subview_options("feed"),
    do: [{"list", "List"}, {"edition", "Edition"}, {"canvas", "Canvas"}, {"river", "River"}]

  defp subview_options("yours"),
    do: [{"list", "List"}, {"edition", "Edition"}, {"canvas", "Canvas"}, {"river", "River"}]

  defp subview_options("inventory"),
    do: [{"all", "All"}, {"private", "Private"}, {"items", "Items"}]

  defp subview_options("chain"), do: [{"timeline", "Timeline"}, {"canvas", "Canvas"}]

  defp subview_options("chain_edit"),
    do: [{"add", "Add"}, {"edit", "Edit"}, {"timeline", "Timeline"}]

  defp subview_options(_), do: []

  defp default_view("chain"), do: "timeline"
  defp default_view("chain_edit"), do: "add"
  defp default_view("inventory"), do: "all"
  defp default_view("home"), do: "simple"
  defp default_view(_), do: "list"

  defp build_path(assigns, overrides) do
    params =
      %{
        "route" => Keyword.get(overrides, :route, assigns.route),
        "data" => Keyword.get(overrides, :data, assigns.data),
        "dir" => Keyword.get(overrides, :dir, assigns.dir),
        "view" => Keyword.get(overrides, :view, assigns.view),
        "tab" => Keyword.get(overrides, :tab, assigns.tab)
      }

    "/showcase/break-ui?" <> URI.encode_query(params)
  end

  defp maybe_put(list, _key, nil), do: list
  defp maybe_put(list, key, val), do: Keyword.put(list, key, val)
end
