defmodule ChainagentWeb.InventoryLive do
  @moduledoc """
  Data Inventory: select from 18 curated public data feeds, one-click starter decks,
  or connect your own private RSS, Atom, JSON, GitHub Releases, or article-listing feeds.

  Signed-in users save public feed selections and private feeds to Postgres
  (`Chainagent.Research.UserFeed`), discover feed endpoints automatically, pull
  entries on demand or on the background `:stream_reads` schedule, and inspect
  their latest pulled items (`Chainagent.Research.UserFeedItem`). Entries pulled
  from private feeds stay strictly scoped to their owner and never enter the
  Public Lake.
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.{DataCatalog, DeckCodec, SignalFilter, UserFeed}
  alias Chainagent.Research.Stream.Discover
  alias ChainagentWeb.Components.InventoryScope
  alias ChainagentWeb.{Format, Read}
  alias ChainagentWeb.Live.Session
  alias Regent.{Icons, Primitives}

  @views [
    {"all", "All"},
    {"public", "Public Catalog"},
    {"private", "My Private Feeds"},
    {"items", "Pulled Items"}
  ]

  @kinds [
    {"feed", "RSS / Atom / JSON Feed"},
    {"github_releases", "GitHub Releases"},
    {"web_page", "Article Listing Page"}
  ]

  @kind_atoms %{
    "feed" => :feed,
    "github_releases" => :github_releases,
    "web_page" => :web_page
  }

  @private_categories [
    {"private", "Private / Custom"},
    {"crypto", "Crypto & Onchain"},
    {"macro", "Macro & Markets"},
    {"ai", "AI & Research"},
    {"engineering", "Engineering & Releases"}
  ]

  @failures %{
    not_secure: "Only secure https:// addresses are pulled.",
    private_address: "The address points to a private network and cannot be pulled.",
    not_found: "No feed was found at that address.",
    refused: "The remote host rate-limited or declined the pull.",
    site_error: "The remote host returned a server error.",
    timed_out: "The remote host took too long to respond.",
    unreachable: "The remote host could not be reached.",
    too_large: "The feed exceeded the 2 MB size limit.",
    too_many_redirects: "The address redirected too many times.",
    unreadable: "The feed could not be parsed.",
    not_a_feed: "The address did not return an RSS, Atom, or JSON feed.",
    no_feed_found: "No RSS, Atom, JSON feed, or article listing was found at that link."
  }

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(
       scope_mode: nil,
       scope_take: "demo",
       scope_takes: %Read{},
       impacts: %Read{},
       arrivals: %Read{},
       scope_pending?: false,
       actor: nil,
       shown_actor: :nobody,
       time_zone: "Etc/UTC",
       view: "all",
       category: "all",
       query: "",
       drawer_open?: false,
       feeds: %Read{},
       items: %Read{},
       preview_keys: MapSet.new(DataCatalog.starter_keys()),
       private_name: "",
       private_url: "",
       private_kind: "feed",
       private_category: "private",
       discovering?: false,
       discover_round: 0,
       pulling_ids: MapSet.new(),
       pulling_all?: false,
       pull_all_gen: 0,
       deck_import_draft: "",
       deck_import_error: nil,
       last_deck_param: nil,
       items_show_all?: false,
       discover_notice: nil,
       form_notice: nil,
       action_notice: nil,
       private_feeds_limit: 24,
       items_limit: 24
     )}
  end

  @impl true
  def update(%{scope_changed: change}, socket) do
    active = socket.assigns.scope_mode == change || change == "pulls"

    if active and not socket.assigns.scope_pending?,
      do: send_update_after(__MODULE__, [id: socket.assigns.id, reload_scope: true], 700)

    {:ok, assign(socket, :scope_pending?, active or socket.assigns.scope_pending?)}
  end

  def update(%{reload_scope: true}, socket) do
    {:ok, socket |> assign(:scope_pending?, false) |> refresh_scope()}
  end

  def update(%{id: id, lease: lease, account: account, time_zone: zone} = assigns, socket) do
    actor = account && Human.for_account(account)

    socket =
      socket
      |> assign(id: id, lease: lease, actor: actor, time_zone: zone)
      |> maybe_open_drawer(assigns[:add_feed?])
      |> maybe_apply_deck_param(assigns[:deck_param])

    mode =
      case assigns[:show] do
        "lake" -> "lake"
        "pulls" when not is_nil(actor) -> "pulls"
        _ -> "riders"
      end

    socket =
      if socket.assigns.scope_mode == mode,
        do: socket,
        else: socket |> assign(:scope_mode, mode) |> InventoryScope.read(mode)

    if socket.assigns.shown_actor == actor do
      {:ok, socket}
    else
      {:ok,
       socket
       |> assign(
         shown_actor: actor,
         discovering?: false,
         discover_round: socket.assigns.discover_round + 1,
         pulling_ids: MapSet.new(),
         pulling_all?: false,
         pull_all_gen: socket.assigns.pull_all_gen + 1,
         action_notice: nil,
         form_notice: nil
       )
       |> read_inventory(actor)}
    end
  end

  defp refresh_scope(socket) do
    socket
    |> read_inventory(socket.assigns.actor)
    |> InventoryScope.read(socket.assigns.scope_mode)
  end

  defp maybe_open_drawer(socket, true), do: assign(socket, :drawer_open?, true)
  defp maybe_open_drawer(socket, _), do: socket

  defp take_account(socket, account), do: assign(socket, :actor, Human.for_account(account))

  defp read_inventory(socket, nil),
    do: socket |> Read.clear(:feeds) |> Read.clear(:items)

  defp read_inventory(socket, actor) do
    socket
    |> Read.now(:feeds, actor, fn ->
      Research.list_my_user_feeds(load: [:item_count], actor: actor)
    end)
    |> Read.now(:items, actor, fn ->
      Research.list_my_user_feed_items(load: [:user_feed], actor: actor)
    end)
  end

  @impl true
  def handle_event("scope_take", %{"take_id" => id}, socket),
    do: {:noreply, InventoryScope.choose(socket, id)}

  def handle_event("scope_refresh", _params, socket), do: {:noreply, refresh_scope(socket)}

  def handle_event("toggle_drawer", _params, socket),
    do: {:noreply, update(socket, :drawer_open?, &(not &1))}

  def handle_event("view", %{"view" => view}, socket) do
    valid = Enum.map(@views, &elem(&1, 0))
    {:noreply, assign(socket, :view, if(view in valid, do: view, else: "all"))}
  end

  def handle_event("category", %{"category" => category}, socket) do
    valid = Enum.map(DataCatalog.categories(), &elem(&1, 0))
    {:noreply, assign(socket, :category, if(category in valid, do: category, else: "all"))}
  end

  def handle_event("search", %{"q" => q}, socket),
    do: {:noreply, assign(socket, :query, String.slice(q, 0, 120))}

  def handle_event("private_draft", params, socket) do
    new_url = String.slice(params["url"] || socket.assigns.private_url, 0, 2048)
    url_changed? = new_url != socket.assigns.private_url

    {:noreply,
     assign(socket,
       private_name: String.slice(params["name"] || socket.assigns.private_name, 0, 80),
       private_url: new_url,
       private_kind:
         if(Map.has_key?(@kind_atoms, params["kind"]),
           do: params["kind"],
           else: socket.assigns.private_kind
         ),
       private_category:
         String.slice(params["category"] || socket.assigns.private_category, 0, 40),
       discovering?: if(url_changed?, do: false, else: socket.assigns.discovering?),
       discover_round:
         if(url_changed?,
           do: socket.assigns.discover_round + 1,
           else: socket.assigns.discover_round
         ),
       discover_notice: nil
     )}
  end

  def handle_event("discover_private", _params, %{assigns: %{actor: nil}} = socket),
    do:
      {:noreply, assign(socket, :discover_notice, "Sign in to discover and pull private feeds.")}

  def handle_event("discover_private", _params, socket) do
    url = String.trim(socket.assigns.private_url)

    if url == "" do
      {:noreply,
       assign(
         socket,
         :discover_notice,
         "Paste an https:// feed or site URL first, then click Discover."
       )}
    else
      round = socket.assigns.discover_round + 1

      {:noreply,
       socket
       |> assign(discovering?: true, discover_round: round, discover_notice: nil)
       |> start_async({:discover_private, round}, fn -> Discover.discover(url) end)}
    end
  end

  def handle_event("add_private", params, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    attrs = %{
      name: String.trim(params["name"] || socket.assigns.private_name),
      url: String.trim(params["url"] || socket.assigns.private_url),
      kind: Map.get(@kind_atoms, params["kind"] || socket.assigns.private_kind, :feed),
      category: params["category"] || socket.assigns.private_category,
      visibility: :private
    }

    case Research.add_user_feed(attrs, actor: actor) do
      {:ok, feed} ->
        {:noreply,
         socket
         |> assign(
           private_name: "",
           private_url: "",
           private_kind: "feed",
           private_category: "private",
           discover_notice: nil,
           form_notice: nil,
           action_notice:
             "Added private feed \"#{feed.name}\". It will pull on schedule, or click Pull now."
         )
         |> read_inventory(actor)}

      {:error, error} ->
        {:noreply, assign(socket, :form_notice, format_error(error))}
    end
  end

  def handle_event("add_private", _params, socket),
    do: {:noreply, assign(socket, :form_notice, "Sign in to save private data feeds.")}

  def handle_event("toggle_catalog", %{"key" => key}, %{assigns: %{actor: nil}} = socket) do
    preview =
      if MapSet.member?(socket.assigns.preview_keys, key),
        do: MapSet.delete(socket.assigns.preview_keys, key),
        else: MapSet.put(socket.assigns.preview_keys, key)

    {:noreply, assign(socket, :preview_keys, preview)}
  end

  def handle_event("toggle_catalog", %{"key" => key}, %{assigns: %{actor: actor}} = socket) do
    case DataCatalog.fetch(key) do
      {:ok, entry} -> {:noreply, toggle_saved_catalog(socket, entry, actor)}
      :error -> {:noreply, socket}
    end
  end

  def handle_event("select_starter", _params, %{assigns: %{actor: nil}} = socket),
    do: {:noreply, assign(socket, :preview_keys, MapSet.new(DataCatalog.starter_keys()))}

  def handle_event("select_starter", _params, %{assigns: %{actor: actor}} = socket) do
    existing = selected_by_key(socket.assigns.feeds.value || [])

    added =
      for key <- DataCatalog.starter_keys(),
          not Map.has_key?(existing, key),
          {:ok, entry} <- [DataCatalog.fetch(key)],
          {:ok, _feed} <- [add_catalog_feed(entry, actor)],
          do: entry.name

    notice =
      if added == [],
        do: "All 4 starter feeds are already active in your Data Inventory.",
        else:
          "Added #{Format.count(length(added), "starter feed", "starter feeds")} to your Data Inventory."

    {:noreply, socket |> assign(:action_notice, notice) |> read_inventory(actor)}
  end

  def handle_event("activate_deck", %{"key" => deck_key}, socket) do
    case DataCatalog.fetch_deck(deck_key) do
      {:ok, starter} ->
        deck = DeckCodec.from_starter_deck(starter)
        {:noreply, apply_imported_deck(socket, deck)}

      :error ->
        {:noreply, socket}
    end
  end

  def handle_event("import_deck", %{"payload" => payload}, socket) do
    case DeckCodec.decode(payload) do
      {:ok, deck} ->
        {:noreply,
         socket
         |> assign(deck_import_draft: "", deck_import_error: nil)
         |> apply_imported_deck(deck)}

      {:error, reason} ->
        {:noreply,
         assign(socket,
           deck_import_draft: String.slice(payload, 0, 2000),
           deck_import_error: DeckCodec.error_message(reason)
         )}
    end
  end

  def handle_event("pull_all_feeds", _params, %{assigns: %{pulling_all?: true}} = socket),
    do: {:noreply, socket}

  def handle_event("pull_all_feeds", _params, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    active =
      (socket.assigns.feeds.value || [])
      |> Enum.filter(&(&1.state == :active))
      |> Enum.take(12)

    {:noreply, start_pull_all(socket, active, actor)}
  end

  def handle_event("pull_all_feeds", _params, socket), do: {:noreply, socket}

  def handle_event("toggle_pin", %{"id" => id}, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    with {:ok, %UserFeed{} = feed} <- Research.get_user_feed(id, actor: actor),
         {:ok, updated} <-
           Research.shape_user_feed(feed, %{pinned: not feed.pinned}, actor: actor) do
      verb = if updated.pinned, do: "Pinned", else: "Unpinned"

      {:noreply,
       socket
       |> assign(:action_notice, "#{verb} \"#{updated.name}\".")
       |> read_inventory(actor)}
    else
      {:ok, nil} -> {:noreply, assign(socket, :action_notice, "That feed could not be found.")}
      _err -> {:noreply, assign(socket, :action_notice, "Could not update pin state.")}
    end
  end

  def handle_event(
        "save_feed_shaping",
        %{"feed_id" => id} = params,
        %{assigns: %{actor: actor}} = socket
      )
      when not is_nil(actor) do
    attrs = %{
      include_keywords: SignalFilter.normalize_keywords(params["include_keywords"]),
      exclude_keywords: SignalFilter.normalize_keywords(params["exclude_keywords"]),
      highlight_keywords: SignalFilter.normalize_keywords(params["highlight_keywords"])
    }

    with {:ok, %UserFeed{} = feed} <- Research.get_user_feed(id, actor: actor),
         {:ok, updated} <- Research.shape_user_feed(feed, attrs, actor: actor) do
      {:noreply,
       socket
       |> assign(:action_notice, "Saved keyword rules for \"#{updated.name}\".")
       |> read_inventory(actor)}
    else
      {:ok, nil} -> {:noreply, assign(socket, :action_notice, "That feed could not be found.")}
      _err -> {:noreply, assign(socket, :action_notice, "Could not save keyword rules.")}
    end
  end

  def handle_event("clear_feed_shaping", %{"id" => id}, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    cleared = %{include_keywords: "", exclude_keywords: "", highlight_keywords: ""}

    case Research.get_user_feed(id, actor: actor) do
      {:ok, %UserFeed{} = feed} ->
        _ = Research.shape_user_feed(feed, cleared, actor: actor)

        {:noreply,
         socket
         |> assign(:action_notice, "Cleared keyword rules for \"#{feed.name}\".")
         |> read_inventory(actor)}

      _missing ->
        {:noreply, socket}
    end
  end

  def handle_event("toggle_items_shaping", _params, socket),
    do: {:noreply, update(socket, :items_show_all?, &(not &1))}

  def handle_event("clear_public", _params, %{assigns: %{actor: nil}} = socket),
    do: {:noreply, assign(socket, :preview_keys, MapSet.new())}

  def handle_event("clear_public", _params, %{assigns: %{actor: actor}} = socket) do
    for feed <- socket.assigns.feeds.value || [], feed.visibility == :public do
      _ = Research.remove_user_feed(feed, actor: actor)
    end

    {:noreply,
     socket
     |> assign(:action_notice, "Cleared public catalog selections.")
     |> read_inventory(actor)}
  end

  def handle_event(action, %{"id" => id}, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) and
             action in ["pause_feed", "resume_feed", "remove_feed", "pull_feed"] do
    {:noreply, run_feed_action(socket, action, id, actor)}
  end

  def handle_event("show_more_inventory", %{"section" => "private"}, socket),
    do: {:noreply, update(socket, :private_feeds_limit, &(&1 + 24))}

  def handle_event("show_more_inventory", %{"section" => "items"}, socket),
    do: {:noreply, update(socket, :items_limit, &(&1 + 24))}

  def handle_event(_action, _params, socket), do: {:noreply, socket}

  defp toggle_saved_catalog(socket, entry, actor) do
    existing = selected_by_key(socket.assigns.feeds.value || [])

    case Map.get(existing, entry.key) do
      %UserFeed{} = feed ->
        case Research.remove_user_feed(feed, actor: actor) do
          :ok ->
            socket
            |> assign(:action_notice, "Removed \"#{entry.name}\" from your Data Inventory.")
            |> read_inventory(actor)

          {:error, _err} ->
            assign(
              socket,
              :action_notice,
              "Could not update \"#{entry.name}\". Please try again."
            )
        end

      nil ->
        case add_catalog_feed(entry, actor) do
          {:ok, _feed} ->
            socket
            |> assign(:action_notice, "Selected \"#{entry.name}\" into your Data Inventory.")
            |> read_inventory(actor)

          {:error, error} ->
            assign(socket, :action_notice, format_error(error))
        end
    end
  end

  defp add_catalog_feed(entry, actor, extra \\ %{}) do
    attrs =
      Map.merge(
        %{
          name: entry.name,
          url: entry.url,
          visibility: :public,
          catalog_key: entry.key,
          category: entry.category,
          kind: entry.kind
        },
        extra
      )

    Research.add_user_feed(attrs, actor: actor)
  end

  defp start_pull_all(socket, [], _actor),
    do: assign(socket, :action_notice, "No active feeds to pull.")

  defp start_pull_all(socket, active, actor) do
    gen = socket.assigns.pull_all_gen + 1

    socket
    |> assign(pulling_all?: true, pull_all_gen: gen, action_notice: nil)
    |> start_async({:pull_all_feeds, gen, actor}, fn ->
      {Enum.count(active, &collect_ok?(&1, actor)), length(active)}
    end)
  end

  defp collect_ok?(feed, actor),
    do: match?({:ok, %{failure: nil}}, Research.collect_user_feed(feed, actor: actor))

  defp maybe_apply_deck_param(%{assigns: %{last_deck_param: same}} = socket, same), do: socket

  defp maybe_apply_deck_param(socket, deck_param) do
    socket = assign(socket, :last_deck_param, deck_param)

    if is_binary(deck_param) and String.trim(deck_param) != "" do
      decode_route_deck(socket, deck_param)
    else
      socket
    end
  end

  defp decode_route_deck(socket, deck_param) do
    case DeckCodec.decode(deck_param) do
      {:ok, deck} ->
        keys = Enum.map(deck.columns, & &1.catalog_key) |> MapSet.new()

        assign(socket,
          preview_keys: keys,
          action_notice:
            "Loaded shared deck \"#{deck.name}\" (#{Format.count(length(deck.columns), "feed", "feeds")})."
        )

      {:error, reason} ->
        assign(socket, :deck_import_error, DeckCodec.error_message(reason))
    end
  end

  defp apply_imported_deck(%{assigns: %{actor: nil}} = socket, deck) do
    keys = Enum.map(deck.columns, & &1.catalog_key) |> MapSet.new()

    assign(socket,
      preview_keys: keys,
      action_notice:
        "Previewing \"#{deck.name}\" (#{Format.count(length(deck.columns), "feed", "feeds")}). Sign in to save and pull automatically."
    )
  end

  defp apply_imported_deck(%{assigns: %{actor: actor}} = socket, deck) do
    existing = selected_by_key(socket.assigns.feeds.value || [])

    {added, updated} =
      Enum.reduce(deck.columns, {0, 0}, &apply_deck_column(&1, &2, existing, actor))

    socket
    |> assign(:action_notice, deck_activation_notice(deck.name, added, updated))
    |> read_inventory(actor)
  end

  defp apply_deck_column(spec, {add_n, upd_n}, existing, actor) do
    shaping = Map.take(spec, [:include_keywords, :exclude_keywords, :highlight_keywords, :pinned])

    case {Map.get(existing, spec.catalog_key), DataCatalog.fetch(spec.catalog_key)} do
      {%UserFeed{} = feed, {:ok, _entry}} ->
        maybe_apply_default_shaping(feed, spec, shaping, actor, add_n, upd_n)

      {nil, {:ok, entry}} ->
        if match?({:ok, _}, add_catalog_feed(entry, actor, shaping)),
          do: {add_n + 1, upd_n},
          else: {add_n, upd_n}

      _other ->
        {add_n, upd_n}
    end
  end

  defp maybe_apply_default_shaping(feed, spec, shaping, actor, add_n, upd_n) do
    if has_shaping?(spec) and not has_shaping?(feed) do
      _ = Research.shape_user_feed(feed, shaping, actor: actor)
      {add_n, upd_n + 1}
    else
      {add_n, upd_n}
    end
  end

  defp deck_activation_notice(name, added, _updated) when added > 0,
    do:
      "Activated \"#{name}\": added #{Format.count(added, "feed", "feeds")} to your Data Inventory."

  defp deck_activation_notice(name, 0, updated) when updated > 0,
    do: "Updated keyword rules for #{Format.count(updated, "feed", "feeds")} from \"#{name}\"."

  defp deck_activation_notice(name, 0, 0),
    do: "All feeds in \"#{name}\" are already active in your Data Inventory."

  defp has_shaping?(%{include_keywords: inc, exclude_keywords: exc, highlight_keywords: hl}) do
    inc != "" or exc != "" or hl != ""
  end

  defp run_feed_action(socket, action, id, actor) do
    case Research.get_user_feed(id, actor: actor) do
      {:ok, %UserFeed{} = feed} ->
        apply_feed_action(socket, action, feed, actor)

      _missing ->
        socket
        |> assign(:action_notice, "That feed could not be found.")
        |> read_inventory(actor)
    end
  end

  defp apply_feed_action(socket, "pause_feed", feed, actor) do
    _ = Research.pause_user_feed(feed, actor: actor)
    socket |> assign(:action_notice, "Paused \"#{feed.name}\".") |> read_inventory(actor)
  end

  defp apply_feed_action(socket, "resume_feed", feed, actor) do
    _ = Research.resume_user_feed(feed, actor: actor)
    socket |> assign(:action_notice, "Resumed \"#{feed.name}\".") |> read_inventory(actor)
  end

  defp apply_feed_action(socket, "remove_feed", feed, actor) do
    _ = Research.remove_user_feed(feed, actor: actor)
    socket |> assign(:action_notice, "Removed \"#{feed.name}\".") |> read_inventory(actor)
  end

  defp apply_feed_action(socket, "pull_feed", feed, actor) do
    if MapSet.member?(socket.assigns.pulling_ids, feed.id) do
      socket
    else
      socket
      |> assign(
        pulling_ids: MapSet.put(socket.assigns.pulling_ids, feed.id),
        action_notice: nil
      )
      |> start_async({:pull_feed, feed.id, feed.name, actor}, fn ->
        Research.collect_user_feed(feed, actor: actor)
      end)
    end
  end

  @impl true
  def handle_async(
        {:discover_private, round},
        {:ok, {:ok, found}},
        %{assigns: %{discover_round: round}} = socket
      ) do
    {:noreply,
     assign(socket,
       discovering?: false,
       private_name: found.name,
       private_url: found.url,
       private_kind: Atom.to_string(found.kind),
       discover_notice:
         "Found #{kind_label(found.kind)} (#{Format.count(found.entries, "item", "items")}). Click Add private feed to start pulling."
     )}
  end

  def handle_async(
        {:discover_private, round},
        {:ok, {:error, reason}},
        %{assigns: %{discover_round: round}} = socket
      ) do
    {:noreply, assign(socket, discovering?: false, discover_notice: failure_label(reason))}
  end

  def handle_async(
        {:discover_private, round},
        {:exit, _reason},
        %{assigns: %{discover_round: round}} = socket
      ) do
    {:noreply, assign(socket, discovering?: false, discover_notice: failure_label(:unreadable))}
  end

  def handle_async({:discover_private, _stale}, _result, socket), do: {:noreply, socket}

  def handle_async({:pull_feed, feed_id, feed_name, actor}, result, socket) do
    socket = assign(socket, :pulling_ids, MapSet.delete(socket.assigns.pulling_ids, feed_id))

    if socket.assigns.actor == actor do
      notice =
        case result do
          {:ok, {:ok, updated}} -> pull_summary(updated)
          _failed -> "Pull failed for \"#{feed_name}\"."
        end

      {:noreply, socket |> assign(:action_notice, notice) |> read_inventory(actor)}
    else
      {:noreply, socket}
    end
  end

  def handle_async(
        {:pull_all_feeds, gen, actor},
        result,
        %{assigns: %{pull_all_gen: gen, actor: actor}} = socket
      ) do
    notice =
      case result do
        {:ok, {ok_count, total}} ->
          "Pulled #{Format.int(ok_count)} of #{Format.count(total, "active feed", "active feeds")}."

        _failed ->
          "Bulk pull did not complete. Try again."
      end

    {:noreply,
     socket
     |> assign(pulling_all?: false, action_notice: notice)
     |> read_inventory(actor)}
  end

  def handle_async({:pull_all_feeds, _stale, _actor}, _result, socket),
    do: {:noreply, assign(socket, :pulling_all?, false)}

  defp pull_summary(%{name: name, last_status: :ok}),
    do: "Pulled fresh entries from \"#{name}\"."

  defp pull_summary(%{name: name, last_status: status})
       when status in [:not_modified, :unchanged],
       do: "Checked \"#{name}\": already up to date."

  defp pull_summary(%{name: name, failure: reason}) when not is_nil(reason),
    do: "\"#{name}\": #{failure_label(reason)}"

  defp pull_summary(%{name: name}), do: "Checked \"#{name}\"."

  @impl true
  def render(assigns) do
    assigns = assign(assigns, render_state(assigns))

    ~H"""
    <article id="inventory-page" class="account-page board-page explore-page inventory-page">
      <.page_head title="Data Inventory">
        <:subtitle>
          Choose public data feeds to pull into your research pipeline, or connect your own private RSS, Atom, JSON, or GitHub feeds. Private feeds stay scoped to your account and paired agents.
        </:subtitle>
        <:tip>
          Curated public feeds plus your own private data feeds pulled automatically on schedule or on demand. Private entries never enter the Public Lake.
        </:tip>
        <:actions>
          <button
            id="inventory-add-private-cta"
            type="button"
            class="explore-cta explore-cta--primary"
            phx-click="toggle_drawer"
            phx-target={@myself}
            aria-expanded={to_string(@drawer_open?)}
            aria-controls="inventory-private-drawer"
          >
            <Icons.icon name="plus" />Add Private Feed
          </button>
          <.link navigate={~p"/feed?tab=deck"} class="explore-cta explore-cta--secondary">
            <Icons.icon name="layers" />Signal Deck
          </.link>
          <.link navigate={~p"/lake"} class="explore-cta explore-cta--secondary">
            <Icons.icon name="inbox" />Public Lake
          </.link>
        </:actions>
      </.page_head>

      <InventoryScope.scope
        scope_mode={@scope_mode}
        scope_take={@scope_take}
        scope_takes={@scope_takes}
        impacts={@impacts}
        arrivals={@arrivals}
        items={@items}
        actor={@actor}
        target={@myself}
      />

      <dl id="inventory-stats" class="board-stats">
        <div>
          <dt>Public Catalog</dt>
          <dd><Primitives.figure value={Format.int(@catalog_count)} /></dd>
        </div>
        <div>
          <dt>Selected Public</dt>
          <dd><Primitives.figure value={Format.int(@selected_public_count)} /></dd>
        </div>
        <div>
          <dt>Private Feeds</dt>
          <dd><Primitives.figure value={Format.int(length(@private_feeds))} /></dd>
        </div>
        <div>
          <dt>Pulled Items</dt>
          <dd><Primitives.figure value={Format.int(@total_items)} /></dd>
        </div>
      </dl>

      <details
        open={@drawer_open?}
        id="inventory-private-drawer"
        class="board-card board-new-take inventory-drawer"
      >
        <summary>Connect a private data feed</summary>
        <p class="board-meta">
          Pull any private HTTPS RSS 2.0, Atom, JSON Feed, GitHub Releases feed, or article listing page. Entries pulled from private feeds remain private to your account and never appear in the Public Lake.
        </p>
        <form
          id={if @actor, do: "inventory-private-form", else: "inventory-private-preview"}
          class="board-form"
          phx-change="private_draft"
          phx-submit={if @actor, do: "add_private"}
          phx-target={@myself}
        >
          <div class="inventory-url-row">
            <label class="inventory-url-row__field">
              Feed or site URL
              <input
                type="url"
                name="url"
                value={@private_url}
                required
                maxlength="2048"
                placeholder="https://internal.example.com/feed.xml or https://github.com/org/repo"
                inputmode="url"
                autocomplete="off"
                spellcheck="false"
                phx-debounce="200"
              />
            </label>
            <button
              :if={@actor}
              id="inventory-discover"
              type="button"
              class="inventory-discover-btn"
              phx-click="discover_private"
              phx-target={@myself}
              disabled={@discovering?}
              aria-busy={to_string(@discovering?)}
            >
              {if @discovering?, do: "Checking…", else: "Discover"}
            </button>
          </div>
          <div class="board-form__row">
            <label>
              Feed name
              <input
                type="text"
                name="name"
                value={@private_name}
                required
                maxlength="80"
                placeholder="Desk Macro Wire"
                autocomplete="off"
                phx-debounce="200"
              />
            </label>
            <label>
              Feed type
              <select name="kind">
                <option
                  :for={{value, label} <- @kinds}
                  value={value}
                  selected={@private_kind == value}
                >
                  {label}
                </option>
              </select>
            </label>
          </div>
          <div class="board-form__row">
            <label>
              Category
              <select name="category">
                <option
                  :for={{value, label} <- @private_categories}
                  value={value}
                  selected={@private_category == value}
                >
                  {label}
                </option>
              </select>
            </label>
            <div class="inventory-drawer__submit">
              <Primitives.button :if={@actor} type="submit" phx-disable-with="Adding…">
                Add private feed
              </Primitives.button>
              <Primitives.button :if={!@actor} type="button" data-account-target="sign-in">
                Sign in to save &amp; pull
              </Primitives.button>
            </div>
          </div>
        </form>
        <p :if={@discover_notice} id="inventory-discover-notice" class="board-meta" role="status">
          {@discover_notice}
        </p>
        <p :if={@form_notice} id="inventory-form-notice" role="alert">{@form_notice}</p>
      </details>

      <Primitives.notice :if={@action_notice} id="inventory-action-notice" tone="info">
        {@action_notice}
      </Primitives.notice>

      <div
        id="inventory-view-tabs"
        class="board-pills feed-stream-tabs"
        role="group"
        aria-label="Data Inventory view"
      >
        <button
          :for={{value, label} <- @views}
          type="button"
          phx-click="view"
          phx-target={@myself}
          phx-value-view={value}
          aria-pressed={to_string(@view == value)}
        >
          {view_label(value, label, @catalog_count, length(@private_feeds), length(@items_list))}
        </button>
      </div>

      <section
        :if={@view in ["all", "public"]}
        id="inventory-catalog"
        class="inventory-section"
        aria-labelledby="inventory-catalog-title"
      >
        <div class="inventory-section__head">
          <div>
            <h2 id="inventory-catalog-title">Public Data Feeds</h2>
            <p class="board-meta">
              Select from {@catalog_count} curated RSS, Atom, and GitHub Release feeds to pull automatically into your inventory.
            </p>
          </div>
          <div class="inventory-bulk-actions">
            <div
              id="inventory-agent-export"
              class="board-copy"
              role="group"
              aria-label="Copy feeds for your agent"
            >
              <Primitives.copy_button
                id="inventory-copy-md"
                text={@export_markdown}
                variant="quiet"
                aria-label="Copy selected feeds as Markdown"
              >
                Copy MD
              </Primitives.copy_button>
              <Primitives.copy_button
                id="inventory-copy-json"
                text={@export_json}
                variant="quiet"
                aria-label="Copy selected feeds as JSON"
              >
                Copy JSON
              </Primitives.copy_button>
              <Primitives.copy_button
                id="inventory-copy-curl"
                text={@export_curl}
                variant="quiet"
                aria-label="Copy Markdown curl command"
              >
                curl
              </Primitives.copy_button>
            </div>
            <button
              :if={@actor && @has_active_feeds?}
              id="inventory-pull-all"
              type="button"
              class="inventory-chip-btn"
              phx-click="pull_all_feeds"
              phx-target={@myself}
              disabled={@pulling_all?}
              aria-busy={to_string(@pulling_all?)}
            >
              <Icons.icon name="rotate-ccw" />
              {if @pulling_all?, do: "Pulling all…", else: "Pull all"}
            </button>
            <details id="inventory-deck-share" class="signal-deck__share">
              <summary class="inventory-chip-btn">Share / Import Deck</summary>
              <div class="signal-deck__share-panel">
                <p class="board-meta">
                  Share selected public catalog feeds and keyword rules as a link or JSON. Private feeds are omitted.
                </p>
                <div class="signal-deck__share-copy">
                  <Primitives.copy_button
                    id="inventory-copy-deck-link"
                    text={@deck_share_url}
                    variant="quiet"
                    aria-label="Copy shareable Signal Deck link"
                  >
                    Copy deck link
                  </Primitives.copy_button>
                  <Primitives.copy_button
                    id="inventory-copy-deck-json"
                    text={@deck_share_json}
                    variant="quiet"
                    aria-label="Copy Signal Deck JSON"
                  >
                    Copy deck JSON
                  </Primitives.copy_button>
                </div>
                <form
                  id="inventory-deck-import-form"
                  class="signal-deck__import-form"
                  phx-submit="import_deck"
                  phx-target={@myself}
                >
                  <label for="inventory-deck-import-input" class="board-meta">
                    Import deck link or JSON
                  </label>
                  <textarea
                    id="inventory-deck-import-input"
                    name="payload"
                    rows="2"
                    placeholder="Paste a shared deck link or deck JSON"
                  >{@deck_import_draft}</textarea>
                  <p
                    :if={@deck_import_error}
                    id="inventory-deck-import-error"
                    role="alert"
                    class="board-meta"
                  >
                    {@deck_import_error}
                  </p>
                  <div class="signal-deck__import-actions">
                    <button type="submit" class="inventory-chip-btn">Import deck</button>
                  </div>
                </form>
              </div>
            </details>
            <button
              id="inventory-select-starter"
              type="button"
              class="inventory-chip-btn"
              phx-click="select_starter"
              phx-target={@myself}
            >
              Select starter pack (4)
            </button>
            <button
              :if={@selected_public_count > 0}
              id="inventory-clear-public"
              type="button"
              class="inventory-chip-btn inventory-chip-btn--quiet"
              phx-click="clear_public"
              phx-target={@myself}
            >
              Clear
            </button>
          </div>
        </div>

        <div :if={!@actor} class="inventory-preview-bar" role="status">
          <span>
            Previewing <strong>{@selected_public_count}</strong>
            selected public {if @selected_public_count == 1, do: "feed", else: "feeds"}. Sign in to save your Data Inventory and pull live entries automatically.
          </span>
          <Primitives.button type="button" variant="secondary" data-account-target="sign-in">
            Sign in
          </Primitives.button>
        </div>

        <div id="inventory-starter-decks" class="inventory-decks" aria-label="Starter Decks">
          <article
            :for={deck <- @starter_decks}
            id={"inventory-deck-#{deck.key}"}
            class="board-card inventory-deck-card"
          >
            <h3>{deck.name}</h3>
            <p>{deck.description}</p>
            <div class="inventory-deck-card__foot">
              <span class="board-meta">{Format.count(length(deck.columns), "feed", "feeds")}</span>
              <button
                id={"inventory-activate-deck-#{deck.key}"}
                type="button"
                class="inventory-chip-btn"
                phx-click="activate_deck"
                phx-value-key={deck.key}
                phx-target={@myself}
              >
                {if @actor, do: "Activate deck", else: "Preview deck"}
              </button>
            </div>
          </article>
        </div>

        <div class="inventory-controls">
          <div id="inventory-categories" class="board-pills" role="group" aria-label="Feed category">
            <button
              :for={{value, label} <- @categories}
              type="button"
              phx-click="category"
              phx-target={@myself}
              phx-value-category={value}
              aria-pressed={to_string(@category == value)}
            >
              {label}
            </button>
          </div>
          <form
            id="inventory-search"
            role="search"
            phx-change="search"
            phx-submit="search"
            phx-target={@myself}
          >
            <label>
              <span class="visually-hidden">Search public feeds</span>
              <input
                type="search"
                name="q"
                value={@query}
                maxlength="120"
                phx-debounce="150"
                placeholder="Search feeds, publishers, or topics"
              />
            </label>
          </form>
        </div>

        <p :if={@filtered_catalog == []} role="status" class="board-meta">
          No public data feeds match that filter.
        </p>

        <div :if={@filtered_catalog != []} id="inventory-grid" class="inventory-grid">
          <.catalog_card
            :for={entry <- @filtered_catalog}
            entry={entry}
            saved={Map.get(@saved_by_key, entry.key)}
            selected?={MapSet.member?(@selected_keys, entry.key)}
            pulling?={
              case Map.get(@saved_by_key, entry.key) do
                %{id: id} -> MapSet.member?(@pulling_ids, id)
                _none -> false
              end
            }
            myself={@myself}
          />
        </div>
      </section>

      <section
        :if={@view in ["all", "private"]}
        id="inventory-private"
        class="inventory-section"
        aria-labelledby="inventory-private-title"
      >
        <div class="inventory-section__head">
          <div>
            <h2 id="inventory-private-title">My Private Data Feeds</h2>
            <p class="board-meta">
              Custom HTTPS feeds pulled exclusively for your account and paired agents.
            </p>
          </div>
          <button
            type="button"
            class="inventory-chip-btn"
            phx-click="toggle_drawer"
            phx-target={@myself}
          >
            <Icons.icon name="plus" />Add private feed
          </button>
        </div>

        <div
          :if={@private_feeds == []}
          id="inventory-private-empty"
          class="board-card inventory-empty"
        >
          <h3>No private data feeds connected yet</h3>
          <p class="board-meta">
            Add any private RSS, Atom, JSON Feed, GitHub Releases URL, or article listing page. Chainagent pulls it with conditional GET headers and keeps every pulled entry private to your account.
          </p>
        </div>

        <ol :if={@private_feeds != []} id="inventory-private-list" class="inventory-private-list">
          <li
            :for={feed <- @private_feeds_shown}
            id={"private-feed-#{feed.id}"}
            class="board-card inventory-private-card"
          >
            <div class="inventory-private-card__head">
              <div class="board-card__byline">
                <span class="inventory-lock-pill"><Icons.icon name="lock" />Private</span>
                <span class="board-tag">{DataCatalog.category_label(feed.category)}</span>
                <span class="inventory-card__format">{kind_label(feed.kind)}</span>
                <Primitives.status tone={if feed.state == :active, do: "success", else: "neutral"}>
                  {if feed.state == :active, do: "Active", else: "Paused"}
                </Primitives.status>
              </div>
              <div class="inventory-card__actions">
                <% pulling? = MapSet.member?(@pulling_ids, feed.id) %>
                <button
                  id={"private-pin-#{feed.id}"}
                  type="button"
                  class={["inventory-chip-btn", !feed.pinned && "inventory-chip-btn--quiet"]}
                  aria-pressed={to_string(feed.pinned == true)}
                  phx-click="toggle_pin"
                  phx-value-id={feed.id}
                  phx-target={@myself}
                >
                  <Icons.icon name="arrow-up" />{if feed.pinned, do: "Pinned", else: "Pin"}
                </button>
                <button
                  id={"private-pull-#{feed.id}"}
                  type="button"
                  class="inventory-chip-btn"
                  phx-click="pull_feed"
                  phx-value-id={feed.id}
                  phx-target={@myself}
                  disabled={pulling?}
                  aria-busy={to_string(pulling?)}
                >
                  <Icons.icon name="rotate-ccw" />{if pulling?, do: "Pulling…", else: "Pull now"}
                </button>
                <button
                  :if={feed.state == :active}
                  id={"private-pause-#{feed.id}"}
                  type="button"
                  class="inventory-chip-btn inventory-chip-btn--quiet"
                  phx-click="pause_feed"
                  phx-value-id={feed.id}
                  phx-target={@myself}
                >
                  Pause
                </button>
                <button
                  :if={feed.state == :paused}
                  id={"private-resume-#{feed.id}"}
                  type="button"
                  class="inventory-chip-btn"
                  phx-click="resume_feed"
                  phx-value-id={feed.id}
                  phx-target={@myself}
                >
                  Resume
                </button>
                <button
                  id={"private-remove-#{feed.id}"}
                  type="button"
                  class="inventory-chip-btn inventory-chip-btn--quiet"
                  phx-click="remove_feed"
                  phx-value-id={feed.id}
                  phx-target={@myself}
                >
                  <Icons.icon name="trash-2" />Remove
                </button>
              </div>
            </div>
            <h3>{feed.name}</h3>
            <p class="inventory-card__url"><bdi>{feed.url}</bdi></p>
            <dl class="inventory-private-card__meta">
              <div>
                <dt>Last pulled</dt>
                <dd>{format_timestamp(feed.collected_at)}</dd>
              </div>
              <div>
                <dt>Items</dt>
                <dd>{Format.int(feed.item_count)}</dd>
              </div>
              <div>
                <dt>Status</dt>
                <dd>{feed_status(feed)}</dd>
              </div>
            </dl>
            <.feed_shaping_drawer id={"private-shape-#{feed.id}"} feed={feed} myself={@myself} />
          </li>
        </ol>
        <div :if={@private_feeds_more > 0} class="chain-more">
          <Primitives.button
            type="button"
            variant="secondary"
            phx-click="show_more_inventory"
            phx-value-section="private"
            phx-target={@myself}
          >
            Show more ({Format.int(@private_feeds_more)} remaining)
          </Primitives.button>
        </div>
      </section>

      <section
        :if={@view in ["all", "items"]}
        id="inventory-items"
        class="inventory-section"
        aria-labelledby="inventory-items-title"
      >
        <div class="inventory-section__head">
          <div>
            <h2 id="inventory-items-title">Latest Pulled Items</h2>
            <p class="board-meta">
              Recent entries pulled from your selected public feeds and private data feeds.
            </p>
          </div>
          <div class="inventory-card__actions">
            <button
              :if={@hidden_items_count > 0}
              id="inventory-toggle-shaped"
              type="button"
              class="inventory-chip-btn inventory-chip-btn--quiet"
              phx-click="toggle_items_shaping"
              phx-target={@myself}
            >
              {if @items_show_all?,
                do: "Apply keyword filters",
                else: "Show #{Format.int(@hidden_items_count)} filtered out"}
            </button>
            <.link navigate={~p"/feed?tab=deck"} class="inventory-chip-btn">
              <Icons.icon name="layers" />Open Signal Deck
            </.link>
            <.link navigate={~p"/yours"} class="inventory-chip-btn">
              <Icons.icon name="lock" />Open Private Lake
            </.link>
          </div>
        </div>

        <div :if={@items_list == []} class="board-card inventory-empty">
          <h3>No pulled entries yet</h3>
          <p class="board-meta">
            {if @actor,
              do:
                "Select any public feed or add a private feed above, then click Pull now (or wait for the next 15-minute background sweep).",
              else:
                "Sign in to save your feed selections and pull live entries into your private inventory."}
          </p>
        </div>

        <p
          :if={@items_list != [] and @items_shown == []}
          id="inventory-items-filtered-empty"
          class="board-meta"
          role="status"
        >
          All pulled items are hidden by your keyword rules.
        </p>

        <ol :if={@items_shown != []} id="inventory-items-list" class="inventory-items-list">
          <li
            :for={entry <- @items_shown}
            id={"inventory-item-#{entry.item.id}"}
            class={["board-card inventory-item", entry.highlighted? && "signal-card--watched"]}
          >
            <div class="board-card__byline">
              <span
                :if={entry.item.user_feed && entry.item.user_feed.visibility == :private}
                class="inventory-lock-pill"
              >
                <Icons.icon name="lock" />Private
              </span>
              <span
                :if={entry.item.user_feed && entry.item.user_feed.visibility == :public}
                class="board-tag"
              >
                Public
              </span>
              <strong>{(entry.item.user_feed && entry.item.user_feed.name) || entry.item.publisher ||
                "Feed"}</strong>
              <span :if={entry.matched_keywords != []} class="signal-card__watch-tag">
                Matched: {Enum.join(entry.matched_keywords, " · ")}
              </span>
              <time
                :if={entry.item.published_at || entry.item.inserted_at}
                class="board-meta"
                datetime={DateTime.to_iso8601(entry.item.published_at || entry.item.inserted_at)}
              >
                {DateTime.to_date(entry.item.published_at || entry.item.inserted_at)}
              </time>
            </div>
            <h3>
              <a href={entry.item.url} target="_blank" rel="noopener noreferrer nofollow ugc">
                {entry.item.title}
              </a>
            </h3>
            <p :if={entry.item.summary} class="board-meta">
              {Format.truncate(entry.item.summary, 260)}
            </p>
          </li>
        </ol>
        <div :if={@items_more > 0} class="chain-more">
          <Primitives.button
            type="button"
            variant="secondary"
            phx-click="show_more_inventory"
            phx-value-section="items"
            phx-target={@myself}
          >
            Show more ({Format.int(@items_more)} remaining)
          </Primitives.button>
        </div>
      </section>
    </article>
    """
  end

  defp catalog_card(assigns) do
    ~H"""
    <article
      id={"catalog-feed-#{@entry.key}"}
      class={["board-card inventory-card", @selected? && "inventory-card--selected"]}
    >
      <div class="inventory-card__meta">
        <span class="board-tag">{DataCatalog.category_label(@entry.category)}</span>
        <span class="inventory-card__format">{@entry.format}</span>
        <span class="board-meta">{@entry.cadence}</span>
      </div>
      <h3>{@entry.name}</h3>
      <p class="inventory-card__publisher">{@entry.publisher}</p>
      <p class="inventory-card__desc">{@entry.description}</p>
      <a
        class="inventory-card__url"
        href={@entry.url}
        target="_blank"
        rel="noopener noreferrer nofollow"
      >
        <span>{short_url(@entry.url)}</span>
        <Icons.icon name="arrow-up-right" />
      </a>
      <div class="inventory-card__foot">
        <span :if={@saved} class="inventory-card__status">
          {feed_status(@saved)}
        </span>
        <div class="inventory-card__actions">
          <button
            :if={@saved}
            id={"catalog-pin-#{@entry.key}"}
            type="button"
            class={["inventory-chip-btn", !@saved.pinned && "inventory-chip-btn--quiet"]}
            aria-pressed={to_string(@saved.pinned == true)}
            phx-click="toggle_pin"
            phx-value-id={@saved.id}
            phx-target={@myself}
          >
            <Icons.icon name="arrow-up" />{if @saved.pinned, do: "Pinned", else: "Pin"}
          </button>
          <button
            :if={@saved}
            id={"catalog-pull-#{@entry.key}"}
            type="button"
            class="inventory-chip-btn"
            phx-click="pull_feed"
            phx-value-id={@saved.id}
            phx-target={@myself}
            disabled={@pulling?}
            aria-busy={to_string(@pulling?)}
          >
            <Icons.icon name="rotate-ccw" />{if @pulling?, do: "Pulling…", else: "Pull now"}
          </button>
          <button
            id={"catalog-toggle-#{@entry.key}"}
            type="button"
            class={["inventory-toggle", @selected? && "inventory-toggle--on"]}
            aria-pressed={to_string(@selected?)}
            phx-click="toggle_catalog"
            phx-value-key={@entry.key}
            phx-target={@myself}
          >
            <Icons.icon name={if @selected?, do: "check", else: "plus"} />
            {if @selected?, do: "Selected", else: "Select"}
          </button>
        </div>
      </div>
      <.feed_shaping_drawer
        :if={@saved}
        id={"catalog-shape-#{@entry.key}"}
        feed={@saved}
        myself={@myself}
      />
    </article>
    """
  end

  defp feed_shaping_drawer(assigns) do
    rules_count =
      [
        assigns.feed.include_keywords,
        assigns.feed.exclude_keywords,
        assigns.feed.highlight_keywords
      ]
      |> Enum.count(&(is_binary(&1) and &1 != ""))

    assigns = assign(assigns, :rules_count, rules_count)

    ~H"""
    <details id={@id} class="inventory-shaping">
      <summary>
        Keyword rules{if @rules_count > 0, do: " (#{@rules_count} active)", else: ""}
      </summary>
      <form
        id={"#{@id}-form"}
        class="inventory-shaping__form"
        phx-submit="save_feed_shaping"
        phx-target={@myself}
      >
        <input type="hidden" name="feed_id" value={@feed.id} />
        <div class="inventory-shaping__grid">
          <label>
            Include (show only)
            <input
              type="text"
              name="include_keywords"
              value={@feed.include_keywords}
              maxlength="400"
              placeholder="etf, hbm4, rate cut"
              autocomplete="off"
            />
          </label>
          <label>
            Exclude (hide)
            <input
              type="text"
              name="exclude_keywords"
              value={@feed.exclude_keywords}
              maxlength="400"
              placeholder="sponsored, podcast"
              autocomplete="off"
            />
          </label>
          <label>
            Highlight (flag)
            <input
              type="text"
              name="highlight_keywords"
              value={@feed.highlight_keywords}
              maxlength="400"
              placeholder="fomc, exploit, fusaka"
              autocomplete="off"
            />
          </label>
        </div>
        <div class="deck-col__shaper-actions">
          <button type="submit" class="inventory-chip-btn">Save rules</button>
          <button
            :if={@rules_count > 0}
            type="button"
            class="inventory-chip-btn inventory-chip-btn--quiet"
            phx-click="clear_feed_shaping"
            phx-value-id={@feed.id}
            phx-target={@myself}
          >
            Clear
          </button>
        </div>
      </form>
    </details>
    """
  end

  defp render_state(assigns) do
    catalog = DataCatalog.list()
    saved_feeds = assigns.feeds.value || []
    saved_by_key = selected_by_key(saved_feeds)
    private_feeds = Enum.filter(saved_feeds, &(&1.visibility == :private))
    items_list = assigns.items.value || []

    selected_keys =
      if assigns.actor,
        do: saved_by_key |> Map.keys() |> MapSet.new(),
        else: assigns.preview_keys

    query = assigns.query |> String.trim() |> String.downcase()
    filtered_catalog = filter_catalog(catalog, assigns.category, query)
    total_items = Enum.sum(Enum.map(saved_feeds, &(&1.item_count || 0)))
    export_feeds = export_entries(catalog, selected_keys)

    private_feeds_limit = Map.get(assigns, :private_feeds_limit, 24)
    items_limit = Map.get(assigns, :items_limit, 24)
    items_show_all? = Map.get(assigns, :items_show_all?, false)

    {decorated_items, hidden_items_count} = decorate_pulled_items(items_list, items_show_all?)

    deck_spec =
      if not is_nil(assigns.actor) and saved_feeds != [] do
        DeckCodec.from_user_feeds(saved_feeds, "My Signal Deck")
      else
        DeckCodec.from_catalog_keys(MapSet.to_list(selected_keys), "Signal Deck")
      end

    deck_share_url =
      ChainagentWeb.PublicDocuments.url(
        "/feed?tab=deck&deck=" <> DeckCodec.encode_token(deck_spec)
      )

    %{
      views: @views,
      kinds: @kinds,
      private_categories: @private_categories,
      categories: DataCatalog.categories(),
      starter_decks: DataCatalog.decks(),
      catalog_count: length(catalog),
      filtered_catalog: filtered_catalog,
      saved_by_key: saved_by_key,
      selected_keys: selected_keys,
      selected_public_count: MapSet.size(selected_keys),
      has_active_feeds?: Enum.any?(saved_feeds, &(&1.state == :active)),
      private_feeds: private_feeds,
      private_feeds_shown: Enum.take(private_feeds, private_feeds_limit),
      private_feeds_more: max(length(private_feeds) - private_feeds_limit, 0),
      items_list: items_list,
      items_shown: Enum.take(decorated_items, items_limit),
      items_more: max(length(decorated_items) - items_limit, 0),
      hidden_items_count: hidden_items_count,
      total_items: total_items,
      deck_share_url: deck_share_url,
      deck_share_json: DeckCodec.encode_json(deck_spec),
      export_markdown: format_catalog_markdown(export_feeds),
      export_json: format_catalog_json(export_feeds),
      export_curl:
        "curl -sH 'Accept: text/markdown' '#{ChainagentWeb.PublicDocuments.url("/inventory")}'"
    }
  end

  defp decorate_pulled_items(items, show_all?) do
    {kept, hidden} = Enum.reduce(items, {[], 0}, &decorate_pulled_item(&1, &2, show_all?))
    {Enum.reverse(kept), hidden}
  end

  defp decorate_pulled_item(item, {acc, hidden_n}, show_all?) do
    {inc, exc, hl} = feed_keywords(item.user_feed)
    passes? = SignalFilter.passes_shaping?(item, inc, exc)
    next_hidden = if passes?, do: hidden_n, else: hidden_n + 1

    if passes? or show_all? do
      matched = SignalFilter.matched_keywords(item, hl)
      entry = %{item: item, matched_keywords: matched, highlighted?: matched != []}
      {[entry | acc], next_hidden}
    else
      {acc, next_hidden}
    end
  end

  defp feed_keywords(%{include_keywords: inc, exclude_keywords: exc, highlight_keywords: hl}),
    do: {inc || "", exc || "", hl || ""}

  defp feed_keywords(_feed), do: {"", "", ""}

  @doc "Machine-readable Markdown listing of the curated public Data Inventory."
  def agent_markdown do
    {:ok, format_catalog_markdown(DataCatalog.list())}
  end

  defp export_entries(catalog, selected_keys) do
    picked = Enum.filter(catalog, &MapSet.member?(selected_keys, &1.key))
    if picked == [], do: catalog, else: picked
  end

  defp format_catalog_markdown(feeds) do
    grouped =
      feeds
      |> Enum.group_by(& &1.category)
      |> Enum.sort_by(fn {cat, _} -> cat end)
      |> Enum.map_join("\n\n", fn {cat, entries} ->
        lines =
          Enum.map_join(entries, "\n", fn feed ->
            "- [#{feed.name}](#{feed.url}) (#{feed.format}, #{feed.cadence}) · #{feed.description}"
          end)

        "## #{DataCatalog.category_label(cat)}\n\n#{lines}"
      end)

    "# Chainagent Data Inventory\n\nCurated public RSS, Atom, and GitHub Release feeds.\n\n#{grouped}\n"
  end

  defp format_catalog_json(feeds) do
    feeds
    |> Enum.map(&Map.take(&1, [:key, :name, :publisher, :category, :format, :cadence, :url]))
    |> Jason.encode!(pretty: true)
  end

  defp filter_catalog(catalog, category, query) do
    Enum.filter(catalog, fn entry ->
      cat_ok? = category in ["all", entry.category]

      text =
        Enum.join([entry.name, entry.publisher, entry.description, entry.url, entry.format], " ")

      cat_ok? and (query == "" or String.contains?(String.downcase(text), query))
    end)
  end

  defp selected_by_key(feeds) do
    feeds
    |> Enum.filter(&(&1.visibility == :public and is_binary(&1.catalog_key)))
    |> Map.new(&{&1.catalog_key, &1})
  end

  defp view_label("public", label, catalog_count, _priv, _items),
    do: "#{label} (#{Format.int(catalog_count)})"

  defp view_label("private", label, _cat, priv_count, _items),
    do: "#{label} (#{Format.int(priv_count)})"

  defp view_label("items", label, _cat, _priv, item_count),
    do: "#{label} (#{Format.int(item_count)})"

  defp view_label(_value, label, _cat, _priv, _items), do: label

  defp short_url(url) do
    case URI.parse(url) do
      %URI{host: host, path: path} when is_binary(host) ->
        clean_host = String.replace_prefix(host, "www.", "")
        clean_path = if path in [nil, "", "/"], do: "", else: String.slice(path, 0, 34)
        clean_host <> clean_path

      _ ->
        String.slice(url, 0, 48)
    end
  end

  defp kind_label(:github_releases), do: "GitHub Releases"
  defp kind_label(:web_page), do: "Listing Page"
  defp kind_label(_), do: "RSS / Atom / JSON"

  defp failure_label(reason),
    do: Map.get(@failures, reason, "The feed could not be checked.")

  defp feed_status(%{failure: reason}) when not is_nil(reason), do: failure_label(reason)
  defp feed_status(%{state: :paused}), do: "Paused"

  defp feed_status(%{collected_at: %DateTime{}, item_count: count}),
    do: "Synced · #{Format.count(count, "item", "items")}"

  defp feed_status(_), do: "Scheduled (every 15m)"

  defp format_timestamp(nil), do: "Not pulled yet"
  defp format_timestamp(dt), do: Calendar.strftime(dt, "%-d %b %Y, %H:%M UTC")

  defp format_error(%Ash.Error.Invalid{errors: [%{message: message} | _]})
       when is_binary(message) and message != "",
       do: message

  defp format_error(%Ash.Error.Invalid{errors: [first | _]}), do: Exception.message(first)

  defp format_error(_other),
    do: "Could not save that feed. Check that it uses a valid https:// URL."
end
