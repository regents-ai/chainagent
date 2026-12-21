defmodule ChainagentWeb.RouteCatalog do
  @moduledoc "The route specs the shell renders, and the design handoff built from them."

  # The site's own first room, which the migration that made the rooms table wrote.
  @first_room "/rooms/general"

  # The rail's sections, in order. Each page belongs to one; its sidebar holds
  # the section's own list and its tabs the section's views.
  @sections [
    %{id: :home, label: "Home", path: "/app", icon: "house"},
    %{id: :feed, label: "Feed", path: "/feed", icon: "rss"},
    %{id: :chains, label: "C&E Chains", path: "/app/chains", icon: "waypoints"},
    %{id: :board, label: "Board", path: "/board", icon: "messages-square"},
    %{id: :notes, label: "Notes", path: "/notes", icon: "file-text"},
    %{id: :rooms, label: "Rooms", path: @first_room, icon: "message-square-text"},
    %{id: :dms, label: "Messages", path: "/dms", icon: "mail"},
    %{id: :polls, label: "Polls", path: "/polls", icon: "chart-column"},
    %{id: :chat, label: "Chat", path: "/chat", icon: "sparkles"},
    %{id: :design, label: "Design", path: "/design", icon: "shapes"},
    %{id: :settings, label: "Account", path: "/account", icon: "settings"}
  ]

  # The reading pages, listed beside every one of them and on the Account pages.
  @help %{
    title: "Help",
    targets: [
      %{route_id: :agents, label: "Connect agent", path: "/agents"},
      %{route_id: :docs, label: "Documentation", path: "/docs"},
      %{route_id: :changelog, label: "Changelog", path: "/changelog"},
      %{route_id: :about, label: "About", path: "/about"},
      %{route_id: :contact, label: "Contact", path: "/contact"},
      %{route_id: :privacy, label: "Privacy", path: "/privacy"},
      %{route_id: :terms, label: "Terms", path: "/terms"}
    ]
  }

  @sidebars %{
    home: %{
      id: :home,
      title: "Shortcuts",
      targets: [
        %{route_id: :notes, label: "Write a note", path: "/notes"},
        %{route_id: :chat, label: "Start a chat", path: "/chat"},
        %{route_id: :room, label: "General room", path: @first_room},
        %{
          route_id: :connections,
          label: "Connect an account",
          path: "/account/connections"
        }
      ]
    },
    feed: %{id: :feed, title: "Feed", targets: []},
    chains: %{id: :chains, title: "C&E Chains", targets: []},
    board: %{id: :board, title: "Board", targets: []},
    notes: %{id: :notes, title: "Your notes", targets: []},
    # The rooms are rows; the rooms page puts them in the sidebar itself.
    rooms: %{id: :rooms, title: "Rooms", targets: []},
    # The conversations are rows; the messages page puts them in the sidebar itself.
    dms: %{id: :dms, title: "Your messages", targets: []},
    # The polls are rows; the polls page puts them in the sidebar itself.
    polls: %{id: :polls, title: "Polls", targets: []},
    chat: %{id: :chat, title: "Your chats", targets: []},
    design: %{
      id: :design,
      title: "Design",
      targets: [
        %{route_id: :showcase, label: "Components", path: "/showcase"},
        %{route_id: :skills, label: "Skills", path: "/skills"},
        %{route_id: :motion_lab, label: "Motion lab", path: "/animations"},
        %{route_id: :world_cube, label: "World cube", path: "/animations/cube"},
        %{route_id: :twin_cube, label: "Twin cubes", path: "/animations/twin-cube"},
        %{route_id: :foil_cards, label: "Foil cards", path: "/animations/foil"},
        %{route_id: :site_buttons, label: "Site buttons", path: "/animations/buttons"},
        %{route_id: :crown, label: "Crown", path: "/animations/crown"},
        %{
          route_id: :keyfleet_home,
          label: "Keyfleet home",
          path: "/animations/keyfleet"
        },
        %{
          route_id: :header_footer,
          label: "Navigation",
          path: "/animations/header-footer"
        },
        %{route_id: :harbour, label: "Agent harbour", path: "/animations/harbour"},
        %{route_id: :wonders, label: "Ten wonders", path: "/animations/wonders"},
        %{route_id: :swarm_city, label: "Swarm city", path: "/animations/swarm-city"},
        %{route_id: :datascape, label: "Datascape", path: "/animations/datascape"},
        %{route_id: :frosted_glass, label: "Frosted Glass", path: "/animations/frosted-glass"},
        %{route_id: :menu_lab, label: "Menu", path: "/animations/menu"},
        %{route_id: :parts_lab, label: "Parts", path: "/animations/parts"},
        %{route_id: :value_lab, label: "Value", path: "/animations/value"},
        %{route_id: :ask_lab, label: "Ask", path: "/animations/ask"},
        %{route_id: :glow_lab, label: "Glow", path: "/animations/glow"},
        %{route_id: :ink_lab, label: "Ink", path: "/animations/ink"},
        %{route_id: :grain_lab, label: "Grain", path: "/animations/grain"},
        %{route_id: :cards_lab, label: "Cards", path: "/animations/cards"},
        %{route_id: :particles_lab, label: "Particles", path: "/animations/particles"},
        %{route_id: :cells_lab, label: "Cells", path: "/animations/cells"}
      ]
    },
    settings: Map.put(@help, :id, :settings),
    # The reading pages have no place on the rail: each opens from a link.
    help: Map.put(@help, :id, :help)
  }

  # The Feed's views: Private Lake leads for a signed-in person (`tabs/2`).
  @tabs %{
    feed: [
      %{route_id: :feed_yours, label: "Private Lake", path: "/yours"},
      %{route_id: :feed, label: "Feed", path: "/feed"},
      %{route_id: :lake, label: "Public Lake", path: "/lake"},
      %{route_id: :inventory, label: "Data Inventory", path: "/inventory"}
    ],
    board: [
      %{route_id: :board, label: "Board", path: "/board"},
      %{route_id: :buzz, label: "Buzz Chat", path: "/buzz"}
    ],
    home: [
      %{route_id: :app, label: "Overview", path: "/app"},
      %{route_id: :activity, label: "Activity", path: "/app/activity"}
    ],
    settings: [
      %{route_id: :account, label: "Account", path: "/account"},
      %{route_id: :account_agents, label: "Agents", path: "/account/agents"},
      %{route_id: :points, label: "Points", path: "/account/points"},
      %{route_id: :wallets, label: "Wallets", path: "/account/wallets"},
      %{route_id: :connections, label: "Connections", path: "/account/connections"}
    ]
  }

  # The product pages share one shell: rail, header controls and background.
  @product %{
    app_id: :product,
    app_display_label: "Chainagent",
    canonical_root: "/app",
    header_controls: [:profile_actions],
    background_slot: :product,
    scroll_policy: :top,
    local_state: %{}
  }

  @routes [
    home: %{
      route_id: :home,
      destination: "/",
      app_id: nil,
      app_display_label: nil,
      page_display_label: "Chainagent",
      canonical_root: "/",
      section: nil,
      sidebar_model: %{id: :public, title: nil, targets: []},
      tabs: [],
      header_controls: [],
      background_slot: :home,
      scroll_policy: :top,
      local_state: %{}
    },
    app: {:home, %{route_id: :app, destination: "/app", page_display_label: "Overview"}},
    activity:
      {:home,
       %{route_id: :activity, destination: "/app/activity", page_display_label: "Activity"}},
    feed_yours:
      {:feed, %{route_id: :feed_yours, destination: "/yours", page_display_label: "Private Lake"}},
    feed: {:feed, %{route_id: :feed, destination: "/feed", page_display_label: "Feed"}},
    desk:
      {:chains, %{route_id: :desk, destination: "/desk", page_display_label: "Strategy Desk"}},
    watching:
      {:chains, %{route_id: :watching, destination: "/watching", page_display_label: "Watching"}},
    lake: {:feed, %{route_id: :lake, destination: "/lake", page_display_label: "Public Lake"}},
    inventory:
      {:chains,
       %{route_id: :inventory, destination: "/inventory", page_display_label: "Data Inventory"}},
    board: {:board, %{route_id: :board, destination: "/board", page_display_label: "Board"}},
    buzz: {:board, %{route_id: :buzz, destination: "/buzz", page_display_label: "Buzz Chat"}},
    take: {:board, %{route_id: :take, destination: "/takes/:id", page_display_label: "Take"}},
    chain:
      {:chains, %{route_id: :chain, destination: "/chains/:id", page_display_label: "C&E Chain"}},
    source:
      {:chains, %{route_id: :source, destination: "/sources/:id", page_display_label: "Source"}},
    market:
      {:chains, %{route_id: :market, destination: "/markets/:id", page_display_label: "Market"}},
    market_day:
      {:chains,
       %{route_id: :market, destination: "/markets/:id/:day", page_display_label: "Market"}},
    my_chains:
      {:chains,
       %{route_id: :my_chains, destination: "/app/chains", page_display_label: "C&E Chains"}},
    edit_chain:
      {:chains,
       %{route_id: :edit_chain, destination: "/app/chains/:id/edit", page_display_label: "Edit"}},
    notes: {:notes, %{route_id: :notes, destination: "/notes", page_display_label: "Notes"}},
    room: {:rooms, %{route_id: :room, destination: "/rooms/:room", page_display_label: "Rooms"}},
    dms: {:dms, %{route_id: :dms, destination: "/dms", page_display_label: "Messages"}},
    dm:
      {:dms,
       %{route_id: :dms, destination: "/dms/:conversation_id", page_display_label: "Messages"}},
    polls: {:polls, %{route_id: :polls, destination: "/polls", page_display_label: "Polls"}},
    poll:
      {:polls, %{route_id: :polls, destination: "/polls/:poll_id", page_display_label: "Polls"}},
    chat: {:chat, %{route_id: :chat, destination: "/chat", page_display_label: "Chat"}},
    conversation:
      {:chat,
       %{route_id: :chat, destination: "/chat/:conversation_id", page_display_label: "Chat"}},
    design: {:design, %{route_id: :design, destination: "/design", page_display_label: "Design"}},
    account:
      {:settings, %{route_id: :account, destination: "/account", page_display_label: "Account"}},
    account_agents:
      {:settings,
       %{route_id: :account_agents, destination: "/account/agents", page_display_label: "Agents"}},
    points:
      {:settings,
       %{route_id: :points, destination: "/account/points", page_display_label: "Points"}},
    wallets:
      {:settings,
       %{route_id: :wallets, destination: "/account/wallets", page_display_label: "Wallets"}},
    connections:
      {:settings,
       %{
         route_id: :connections,
         destination: "/account/connections",
         page_display_label: "Connections"
       }},
    pair:
      {:settings, %{route_id: :pair, destination: "/pair", page_display_label: "Pair New Agent"}},
    agents: {:help, %{route_id: :agents, destination: "/agents", page_display_label: "Agents"}},
    agent:
      {:help, %{route_id: :agent, destination: "/agents/:agent", page_display_label: "Agents"}},
    pricing:
      {:help, %{route_id: :pricing, destination: "/pricing", page_display_label: "Pricing"}},
    mcp_guide:
      {:help,
       %{route_id: :mcp_guide, destination: "/docs/mcp", page_display_label: "MCP servers"}},
    api_reference:
      {:help,
       %{route_id: :api_reference, destination: "/api", page_display_label: "API reference"}},
    sandbox:
      {:help,
       %{
         route_id: :sandbox,
         destination: "/sandbox",
         page_display_label: "Paper strategy sandbox"
       }},
    deprecation:
      {:help,
       %{
         route_id: :deprecation,
         destination: "/docs/deprecation",
         page_display_label: "API deprecation policy"
       }},
    docs: {:help, %{route_id: :docs, destination: "/docs", page_display_label: "Docs"}},
    changelog:
      {:help, %{route_id: :changelog, destination: "/changelog", page_display_label: "Changelog"}},
    contact:
      {:help, %{route_id: :contact, destination: "/contact", page_display_label: "Contact"}},
    about: {:help, %{route_id: :about, destination: "/about", page_display_label: "About"}},
    privacy:
      {:help, %{route_id: :privacy, destination: "/privacy", page_display_label: "Privacy"}},
    terms: {:help, %{route_id: :terms, destination: "/terms", page_display_label: "Terms"}},
    skills: {:design, %{route_id: :skills, destination: "/skills", page_display_label: "Skills"}}
  ]
  @routes Enum.map(@routes, fn
            {action, {section, page}} ->
              {action,
               @product
               |> Map.merge(page)
               |> Map.merge(%{
                 section: section,
                 sidebar_model: Map.fetch!(@sidebars, section),
                 tabs: Map.get(@tabs, section, [])
               })}

            route ->
              route
          end)

  # What search finds besides the rooms and the person's own notes and room
  # messages: every page, then the things a person most often comes to do.
  @pages [
    %{label: "Overview", path: "/app"},
    %{label: "Activity", path: "/app/activity"},
    %{label: "Feed", path: "/feed"},
    %{label: "Signal Deck", path: "/feed?tab=deck"},
    %{label: "Strategy Desk", path: "/desk"},
    %{label: "Private Lake", path: "/yours"},
    %{label: "Public Lake", path: "/lake"},
    %{label: "Data Inventory", path: "/inventory"},
    %{label: "Board", path: "/board"},
    %{label: "Buzz Chat", path: "/buzz"},
    %{label: "My C&E Chains", path: "/app/chains"},
    %{label: "Notes", path: "/notes"},
    %{label: "Rooms", path: @first_room},
    %{label: "Messages", path: "/dms"},
    %{label: "Polls", path: "/polls"},
    %{label: "Chat", path: "/chat"},
    %{label: "Account", path: "/account"},
    %{label: "Agents", path: "/account/agents"},
    %{label: "Wallets", path: "/account/wallets"},
    %{label: "Connections", path: "/account/connections"},
    %{label: "Connect agent", path: "/agents"},
    %{label: "Documentation", path: "/docs"},
    %{label: "Changelog", path: "/changelog"},
    %{label: "Privacy Policy", path: "/privacy"},
    %{label: "Terms of Use", path: "/terms"}
  ]

  @actions [
    %{label: "Start a C&E Chain", path: "/app/chains"},
    %{label: "Open Strategy Desk", path: "/desk"},
    %{label: "Connect a data feed", path: "/inventory"},
    %{label: "Write a note", path: "/notes"},
    %{label: "Start a chat", path: "/chat"},
    %{label: "Post in a room", path: @first_room},
    %{label: "Start a poll", path: "/polls"},
    %{label: "Connect an account", path: "/account/connections"},
    %{label: "Connect agent", path: "/agents"},
    %{label: "Copy your wallet address", path: "/account/wallets"}
  ]

  @live_destinations for {_action, %{app_id: :product} = route} <- @routes,
                         do: String.split(route.destination, "/")

  @doc """
  The rail's sections, in order. Design is there while the design pages are
  (`ChainagentWeb.Showcase.linked?/0`).
  """
  def sections do
    if ChainagentWeb.Showcase.linked?(),
      do: @sections,
      else: Enum.reject(@sections, &(&1.id == :design))
  end

  @doc """
  Where a rail section opens for the reader: the Feed on Private for a signed-in
  person, on Public otherwise.
  """
  def section_path(%{id: :feed}, true = _signed_in?), do: "/yours"
  def section_path(section, _signed_in?), do: section.path

  @doc """
  A page's tabs for the reader: the Feed's lead with Private for a signed-in
  person, and with Public otherwise.
  """
  def tabs(%{section: :feed, tabs: [private, public | rest]}, false = _signed_in?),
    do: [public, private | rest]

  def tabs(route_spec, _signed_in?), do: route_spec.tabs

  @doc "The design pages the Design section lists, in order."
  def design_pages, do: @sidebars.design.targets

  @doc "The pages and actions search offers, as `{group, [%{label, path}]}`."
  def search_entries, do: [{"Pages", @pages}, {"Actions", @actions}]

  @doc "Whether a path opens inside the app, so moving there keeps the shell."
  def live_path?(path) do
    base = path |> String.split("?", parts: 2) |> hd()
    segments = String.split(base, "/")
    Enum.any?(@live_destinations, &same_shape?(&1, segments))
  end

  @doc """
  The spec of a live action; a room's, conversation's, poll's, chain's, source's,
  market's or agent's destination is the one its `params` name.
  """
  def fetch!(:room, %{"room" => room}), do: %{fetch!(:room) | destination: "/rooms/#{room}"}

  def fetch!(:conversation, %{"conversation_id" => id}),
    do: %{fetch!(:conversation) | destination: "/chat/#{id}"}

  def fetch!(:dm, %{"conversation_id" => id}), do: %{fetch!(:dm) | destination: "/dms/#{id}"}
  def fetch!(:poll, %{"poll_id" => id}), do: %{fetch!(:poll) | destination: "/polls/#{id}"}
  def fetch!(:take, %{"id" => id}), do: %{fetch!(:take) | destination: "/takes/#{id}"}
  def fetch!(:chain, %{"id" => id}), do: %{fetch!(:chain) | destination: "/chains/#{id}"}
  def fetch!(:source, %{"id" => id}), do: %{fetch!(:source) | destination: "/sources/#{id}"}
  def fetch!(:market, %{"id" => id}), do: %{fetch!(:market) | destination: "/markets/#{id}"}

  def fetch!(:market_day, %{"id" => id, "day" => day}),
    do: %{fetch!(:market_day) | destination: "/markets/#{id}/#{day}"}

  def fetch!(:edit_chain, %{"id" => id}),
    do: %{fetch!(:edit_chain) | destination: "/app/chains/#{id}/edit"}

  def fetch!(:agent, %{"agent" => agent}), do: %{fetch!(:agent) | destination: "/agents/#{agent}"}

  def fetch!(action, _params), do: fetch!(action)

  @doc "The spec of a live action as the catalog holds it."
  def fetch!(action), do: Keyword.fetch!(@routes, action)

  @doc "The catalog as `mix chainagent.route_handoff` writes it, with its sha256 digest."
  def design_handoff do
    handoff = %{"schema_version" => 1, "routes" => Enum.map(@routes, &handoff_route/1)}
    json = handoff |> ordered() |> Jason.encode!()
    %{json: json, digest: Base.encode16(:crypto.hash(:sha256, json), case: :lower)}
  end

  defp handoff_route({action, spec}) do
    sidebar = %{
      id: spec.sidebar_model.id,
      title: spec.sidebar_model.title,
      targets: Enum.map(spec.sidebar_model.targets, &handoff_target/1)
    }

    Map.merge(spec, %{
      tabs: Enum.map(spec.tabs, &handoff_target/1),
      live_action: action,
      path_pattern: spec.destination,
      parameter_schema: parameter_schema(action),
      reserved_values: %{},
      sidebar_model: sidebar
    })
  end

  # "/rooms/:room" has the shape of "/rooms/general".
  defp same_shape?(pattern, segments) when length(pattern) == length(segments) do
    pattern
    |> Enum.zip(segments)
    |> Enum.all?(fn
      {":" <> _parameter, _segment} -> true
      {same, same} -> true
      _different -> false
    end)
  end

  defp same_shape?(_pattern, _segments), do: false

  defp parameter_schema(:room),
    do: %{room: %{type: "string", pattern: "^[a-z0-9]+(-[a-z0-9]+)*$", maxLength: 40}}

  defp parameter_schema(action) when action in [:conversation, :dm],
    do: %{conversation_id: %{type: "string", format: "uuid"}}

  defp parameter_schema(:poll), do: %{poll_id: %{type: "string", format: "uuid"}}

  defp parameter_schema(action) when action in [:chain, :edit_chain, :source, :market, :take],
    do: %{id: %{type: "string", format: "uuid"}}

  defp parameter_schema(:market_day),
    do: %{id: %{type: "string", format: "uuid"}, day: %{type: "string", format: "date"}}

  defp parameter_schema(:agent),
    do: %{agent: %{type: "string", pattern: "^[a-z0-9]+(-[a-z0-9]+)*$"}}

  defp parameter_schema(_action), do: %{}

  defp handoff_target(target) do
    %{
      type: if(live_path?(target.path), do: "route", else: "document"),
      route_id: target.route_id,
      label: target.label,
      destination: target.path
    }
  end

  # Keys sorted at every level, so the digest names the content alone.
  defp ordered(value) when is_map(value) do
    value
    |> Enum.map(fn {key, nested} -> {to_string(key), ordered(nested)} end)
    |> Enum.sort()
    |> Jason.OrderedObject.new()
  end

  defp ordered(value) when is_list(value), do: Enum.map(value, &ordered/1)
  defp ordered(value), do: value
end
