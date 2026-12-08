defmodule ChainagentWeb.Components.AgentTools do
  @moduledoc """
  The WebMCP tools every page offers an agent, read when this module compiles
  from `priv/tool_manifest.json`, the file the pages register them from
  (`assets/js/public_tools.ts` offers the entries scoped to the site). The navigation
  bar's button says how many there are and opens a dialog listing each tool with
  its description. The full list can be copied as Markdown.
  """

  use Phoenix.Component

  alias ChainagentWeb.Components.SiteChrome
  alias ChainagentWeb.PublicDocuments

  manifest = Application.app_dir(:chainagent, "priv/tool_manifest.json")
  @external_resource manifest

  capabilities = Application.app_dir(:chainagent, "priv/capabilities.json")
  @external_resource capabilities
  @cli_release capabilities
               |> File.read!()
               |> Jason.decode!()
               |> get_in(["cli", "release"])

  @tools (for %{"scope" => "site"} = tool <-
                manifest |> File.read!() |> Jason.decode!() |> Map.fetch!("tools") do
            [family | _] = String.split(tool["name"], "_", parts: 2)
            category = if family in ~w(strategies portfolios), do: "takes", else: family

            %{
              name: tool["name"],
              title: tool["title"],
              description: tool["description"],
              category: category
            }
          end)

  counts = Enum.frequencies_by(@tools, & &1.category)

  @categories [
    {"all", length(@tools)}
    | Enum.map(
        ~w(chains takes stream follows lake keeps sources markets buzz),
        &{&1, Map.fetch!(counts, &1)}
      )
  ]

  @count "#{length(@tools)} WebMCP Tools"
  @label "Agents see #{@count}"

  @doc "The number of site-scoped WebMCP tools rendered in the navigation dialog."
  @spec count() :: pos_integer()
  def count, do: length(@tools)

  @markdown """
  # Chainagent: #{@label}

  #{Enum.map_join(@tools, "\n\n", &"## #{&1.title}\n\n`#{&1.name}`\n\n#{&1.description}")}
  """

  attr :id, :string, required: true
  attr :dialog, :string, required: true, doc: "The id of the `dialog/1` it opens."
  attr :class, :string, default: nil, doc: "Classes for a button given its own words."
  slot :inner_block, doc: "Its own words, in place of the count."

  @doc """
  The button naming how many tools agents see, which opens their list. A phone
  shows only the count. Given its own words, it shows those instead.
  """
  def button(%{inner_block: [_ | _]} = assigns) do
    ~H"""
    <button
      id={@id}
      class={@class}
      type="button"
      aria-haspopup="dialog"
      aria-controls={@dialog}
      data-agent-tools-open
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  def button(assigns) do
    assigns = assign(assigns, label: @label, count: length(@tools))

    ~H"""
    <button
      id={@id}
      class="agent-tools-button"
      type="button"
      aria-haspopup="dialog"
      aria-controls={@dialog}
      aria-label={@label}
      data-agent-tools-open
    >
      <Regent.Icons.icon name="terminal" class="agent-tools-button__icon" />
      <span class="agent-tools-button__count">{@count}</span>
      <span class="agent-tools-button__unit">tools</span>
    </button>
    """
  end

  attr :id, :string, required: true

  @doc "Lists Chainagent's browser tools by category and copies the full catalog as Markdown."
  def dialog(assigns) do
    origin = PublicDocuments.url("")

    webmcp_prompt = """
    Use Chainagent's WebMCP tools registered on #{origin} via navigator.modelContext (#{length(@tools)} tools).
    Read schemas and authority rules: #{origin}/capabilities.json
    Read the operating guide: #{origin}/llms.txt
    Start with public reads such as chains_list, lake_list, lake_feed, or takes_scaffold.
    """

    assigns =
      assign(assigns,
        label: @label,
        tools: @tools,
        categories: @categories,
        markdown: @markdown,
        webmcp_prompt: String.trim(webmcp_prompt),
        repo_url: SiteChrome.repository_url(),
        plugin_url: PublicDocuments.url("/.well-known/agent-skills/chainagent-plugin.zip"),
        capabilities_url: PublicDocuments.url("/capabilities.json")
      )

    ~H"""
    <Regent.Structure.dialog
      id={@id}
      class="code-card agent-tools"
      aria-labelledby={"#{@id}-title"}
      aria-describedby={"#{@id}-subtitle"}
      data-agent-tools
      phx-update="ignore"
      phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["data-settled"])}
    >
      <header class="code-card__head" data-sheet-handle>
        <div class="agent-tools__intro">
          <h2 id={"#{@id}-title"}>{@label}</h2>
          <p id={"#{@id}-subtitle"}>
            Browse the WebMCP tools available to agents in the Chainagent browser tab.
          </p>
        </div>
        <button type="button" class="code-card__close" aria-label="Close" data-agent-tools-close>
          <Regent.Icons.icon name="x" />
        </button>
      </header>
      <div class="code-card__body">
        <section class="agent-surface__quick" aria-label="WebMCP agent prompt and links">
          <div class="agent-surface__quick-head">
            <strong>Copy for your agent</strong>
            <Regent.Primitives.copy_button
              id={"#{@id}-prompt-copy"}
              variant="quiet"
              text={@webmcp_prompt}
            >
              Copy agent text
            </Regent.Primitives.copy_button>
          </div>
          <pre class="agent-surface__code"><code>{@webmcp_prompt}</code></pre>
          <div class="agent-surface__quick-links">
            <a href={@capabilities_url}>capabilities.json</a>
            <a href="/llms.txt">llms.txt</a>
            <a href={@plugin_url} download>chainagent-plugin.zip</a>
            <a href={@repo_url} target="_blank" rel="noopener noreferrer">GitHub source</a>
          </div>
        </section>
        <div class="agent-tools__search-row">
          <label class="agent-tools__search">
            <span class="visually-hidden">Search WebMCP tools</span>
            <Regent.Icons.icon name="search" class="agent-tools__search-icon" />
            <input
              type="search"
              placeholder="Filter tools by name or topic (takes, buzz, lake)"
              autocomplete="off"
              spellcheck="false"
              data-agent-tools-search
            />
          </label>
          <span class="agent-tools__count" data-agent-tools-count aria-live="polite">
            {length(@tools)} of {length(@tools)} tools
          </span>
        </div>
        <div class="agent-tools__filters" role="group" aria-label="Filter tools by category">
          <button
            :for={{category, count} <- @categories}
            type="button"
            class="agent-tools__filter"
            aria-pressed={to_string(category == "all")}
            aria-controls={"#{@id}-list"}
            data-agent-tools-filter={category}
          >
            {String.capitalize(category)} <span>{count}</span>
          </button>
        </div>
        <ol id={"#{@id}-list"} class="code-card__list">
          <li
            :for={tool <- @tools}
            class="code-card__tool"
            data-tool-category={tool.category}
            data-tool-search={String.downcase("#{tool.name} #{tool.title} #{tool.description}")}
          >
            <h3>{tool.title}</h3>
            <code>{tool.name}</code>
            <p>{tool.description}</p>
          </li>
        </ol>
        <p class="agent-tools__empty" data-agent-tools-empty hidden>
          No WebMCP tools match that filter.
        </p>
      </div>
      <footer class="agent-tools__footer code-card__copy">
        <nav class="agent-tools__links" aria-label="Agent entry points">
          <a href="/llms.txt">llms.txt</a>
          <a href="/agents">Agent guide</a>
          <a href="/capabilities.json">Tool schemas and access</a>
        </nav>
        <Regent.Primitives.copy_button id={"#{@id}-copy"} text={@markdown}>
          Copy as Markdown
        </Regent.Primitives.copy_button>
      </footer>
    </Regent.Structure.dialog>
    """
  end

  attr :id, :string, required: true

  @doc "Modal with copyable MCP agent instructions, client JSON config, and package URLs."
  def mcp_dialog(assigns) do
    origin = PublicDocuments.url("")
    research_url = "#{origin}/mcp/research"
    docs_url = "#{origin}/mcp/docs"
    paired_url = "#{origin}/mcp"
    plugin_url = "#{origin}/.well-known/agent-skills/chainagent-plugin.zip"
    skills_repo = "#{SiteChrome.repository_url()}/tree/main/plugins/chainagent/skills"

    mcp_json =
      """
      {
        "$schema": "https://agent-plugins.org/schemas/1.0.0/mcp.schema.json",
        "mcpServers": {
          "chainagent-research": {"type": "streamable-http", "url": "#{research_url}"},
          "chainagent-docs": {"type": "streamable-http", "url": "#{docs_url}"}
        }
      }
      """
      |> String.trim()

    skill_install =
      "npx skills add #{skills_repo} --skill chainagent-use"

    agent_prompt =
      """
      Connect to Chainagent over MCP (Streamable HTTP):
      - Public research (no sign-in): #{research_url}
      - Documentation search (no sign-in): #{docs_url}
      - Signed paired workspace (SIWA audience "chainagent"): #{paired_url}

      Install the Agent Plugin package: #{plugin_url}
      Or install the operating skill: #{skill_install}
      First call: tools/call chains_list with {"input":{"limit":5}}
      Setup guide: #{origin}/docs/mcp
      """
      |> String.trim()

    links = [
      %{
        label: "Public research server card",
        url: "#{origin}/mcp/research/server-card",
        href: "/mcp/research/server-card",
        external: false,
        icon: "arrow-up-right"
      },
      %{
        label: "Documentation server card",
        url: "#{origin}/mcp/docs/server-card",
        href: "/mcp/docs/server-card",
        external: false,
        icon: "arrow-up-right"
      },
      %{
        label: "Signed paired MCP server card",
        url: "#{origin}/mcp/server-card",
        href: "/mcp/server-card",
        external: false,
        icon: "arrow-up-right"
      },
      %{
        label: "Official MCP Registry (research)",
        url: "registry.modelcontextprotocol.io/.../chainagent",
        href:
          "https://registry.modelcontextprotocol.io/v0.1/servers/io.github.regents-ai%2Fchainagent/versions/latest",
        external: true,
        icon: "arrow-up-right"
      },
      %{
        label: "Chainagent Agent Plugin (.zip)",
        url: plugin_url,
        href: "/.well-known/agent-skills/chainagent-plugin.zip",
        external: false,
        icon: "download"
      },
      %{
        label: "Agent skills source (GitHub)",
        url: skills_repo,
        href: skills_repo,
        external: true,
        icon: "arrow-up-right"
      }
    ]

    assigns =
      assign(assigns,
        mcp_json: mcp_json,
        skill_install: skill_install,
        agent_prompt: agent_prompt,
        links: links
      )

    ~H"""
    <Regent.Structure.dialog
      id={@id}
      class="code-card agent-tools agent-surface-modal"
      aria-labelledby={"#{@id}-title"}
      aria-describedby={"#{@id}-subtitle"}
      data-agent-tools
      phx-update="ignore"
      phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["data-settled"])}
    >
      <header class="code-card__head" data-sheet-handle>
        <div class="agent-tools__intro">
          <h2 id={"#{@id}-title"}>Chainagent over MCP</h2>
          <p id={"#{@id}-subtitle"}>
            Connect an MCP client over Streamable HTTP for public research, docs, or signed paired work.
          </p>
        </div>
        <button type="button" class="code-card__close" aria-label="Close" data-agent-tools-close>
          <Regent.Icons.icon name="x" />
        </button>
      </header>
      <div class="code-card__body agent-surface__blocks">
        <section class="agent-surface__section">
          <div class="agent-surface__section-head">
            <h3>Copyable text for your agent</h3>
            <Regent.Primitives.copy_button id={"#{@id}-prompt-copy"} text={@agent_prompt}>
              Copy agent text
            </Regent.Primitives.copy_button>
          </div>
          <pre class="agent-surface__code"><code>{@agent_prompt}</code></pre>
        </section>

        <section class="agent-surface__section">
          <div class="agent-surface__section-head">
            <h3>Client mcp.json</h3>
            <Regent.Primitives.copy_button id={"#{@id}-json-copy"} variant="quiet" text={@mcp_json}>
              Copy JSON
            </Regent.Primitives.copy_button>
          </div>
          <pre class="agent-surface__code"><code>{@mcp_json}</code></pre>
        </section>

        <section class="agent-surface__section">
          <div class="agent-surface__section-head">
            <h3>Install operating skill</h3>
            <Regent.Primitives.copy_button
              id={"#{@id}-skill-copy"}
              variant="quiet"
              text={@skill_install}
            >
              Copy command
            </Regent.Primitives.copy_button>
          </div>
          <pre class="agent-surface__code"><code>{@skill_install}</code></pre>
        </section>

        <section class="agent-surface__section">
          <div class="agent-surface__section-head">
            <h3>Packages and endpoints</h3>
          </div>
          <ul class="agent-surface__links">
            <li :for={link <- @links}>
              <a
                href={link.href}
                class="agent-surface__link"
                target={if link.external, do: "_blank"}
                rel={if link.external, do: "noopener noreferrer"}
              >
                <span class="agent-surface__link-title">
                  <Regent.Icons.icon name={link.icon} />
                  <span>{link.label}</span>
                </span>
                <span class="agent-surface__link-url">{link.url}</span>
              </a>
            </li>
          </ul>
        </section>
      </div>
      <footer class="agent-tools__footer code-card__copy">
        <nav class="agent-tools__links" aria-label="MCP documentation">
          <a href="/docs/mcp">MCP setup guide</a>
          <a href="/agents">Agent guide</a>
          <a href="/llms.txt">llms.txt</a>
        </nav>
        <Regent.Primitives.copy_button id={"#{@id}-copy"} text={@agent_prompt}>
          Copy full brief
        </Regent.Primitives.copy_button>
      </footer>
    </Regent.Structure.dialog>
    """
  end

  attr :id, :string, required: true

  @doc "Modal with copyable CLI setup text, install commands, and package URLs."
  def cli_dialog(assigns) do
    origin = PublicDocuments.url("")
    cli_repo = "https://github.com/regents-ai/regents-cli"
    pypi_url = "https://pypi.org/project/regents-cli/"
    commands_doc = "#{SiteChrome.repository_url()}/blob/main/cli/COMMANDS.md"

    install_commands =
      """
      uv tool install --python 3.14 'regents-cli[browser,mcp]'
      regents tools --scope chainagent-research
      regents call chains_list -a limit=5 --scope chainagent-research
      """
      |> String.trim()

    signed_commands =
      """
      regents auth login --site chainagent
      regents whoami --site chainagent --json
      regents mcp --scope chainagent
      """
      |> String.trim()

    agent_prompt =
      """
      Use Chainagent via regents-cli (>= #{@cli_release}):
      1. Install: uv tool install --python 3.14 'regents-cli[browser,mcp]'
      2. Public reads (no sign-in):
         regents tools --scope chainagent-research
         regents call chains_list -a limit=5 --scope chainagent-research
      3. Paired workspace (SIWA audience "chainagent"):
         regents auth login --site chainagent
         regents whoami --site chainagent --json
         regents mcp --scope chainagent

      Packages and docs:
      - PyPI: #{pypi_url}
      - CLI repo: #{cli_repo}
      - Agent guide: #{origin}/agents.md
      - OpenAPI: #{origin}/openapi.json
      """
      |> String.trim()

    links = [
      %{
        label: "regents-cli on PyPI (v#{@cli_release})",
        url: pypi_url,
        href: pypi_url,
        external: true,
        icon: "arrow-up-right"
      },
      %{
        label: "regents-cli source (GitHub)",
        url: cli_repo,
        href: cli_repo,
        external: true,
        icon: "arrow-up-right"
      },
      %{
        label: "Chainagent command catalog (COMMANDS.md)",
        url: commands_doc,
        href: commands_doc,
        external: true,
        icon: "arrow-up-right"
      },
      %{
        label: "OpenAPI contract",
        url: "#{origin}/openapi.json",
        href: "/openapi.json",
        external: false,
        icon: "arrow-up-right"
      }
    ]

    assigns =
      assign(assigns,
        cli_release: @cli_release,
        install_commands: install_commands,
        signed_commands: signed_commands,
        agent_prompt: agent_prompt,
        links: links
      )

    ~H"""
    <Regent.Structure.dialog
      id={@id}
      class="code-card agent-tools agent-surface-modal"
      aria-labelledby={"#{@id}-title"}
      aria-describedby={"#{@id}-subtitle"}
      data-agent-tools
      phx-update="ignore"
      phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["data-settled"])}
    >
      <header class="code-card__head" data-sheet-handle>
        <div class="agent-tools__intro">
          <h2 id={"#{@id}-title"}>Chainagent over CLI</h2>
          <p id={"#{@id}-subtitle"}>
            Install regents-cli (v{@cli_release}) for live Chainagent MCP discovery, public research calls, and SIWA signing.
          </p>
        </div>
        <button type="button" class="code-card__close" aria-label="Close" data-agent-tools-close>
          <Regent.Icons.icon name="x" />
        </button>
      </header>
      <div class="code-card__body agent-surface__blocks">
        <section class="agent-surface__section">
          <div class="agent-surface__section-head">
            <h3>Copyable text for your agent</h3>
            <Regent.Primitives.copy_button id={"#{@id}-prompt-copy"} text={@agent_prompt}>
              Copy agent text
            </Regent.Primitives.copy_button>
          </div>
          <pre class="agent-surface__code"><code>{@agent_prompt}</code></pre>
        </section>

        <section class="agent-surface__section">
          <div class="agent-surface__section-head">
            <h3>Install and run public reads</h3>
            <Regent.Primitives.copy_button
              id={"#{@id}-install-copy"}
              variant="quiet"
              text={@install_commands}
            >
              Copy commands
            </Regent.Primitives.copy_button>
          </div>
          <pre class="agent-surface__code"><code>{@install_commands}</code></pre>
        </section>

        <section class="agent-surface__section">
          <div class="agent-surface__section-head">
            <h3>Sign in for paired workspace</h3>
            <Regent.Primitives.copy_button
              id={"#{@id}-signed-copy"}
              variant="quiet"
              text={@signed_commands}
            >
              Copy commands
            </Regent.Primitives.copy_button>
          </div>
          <pre class="agent-surface__code"><code>{@signed_commands}</code></pre>
        </section>

        <section class="agent-surface__section">
          <div class="agent-surface__section-head">
            <h3>Packages and specifications</h3>
          </div>
          <ul class="agent-surface__links">
            <li :for={link <- @links}>
              <a
                href={link.href}
                class="agent-surface__link"
                target={if link.external, do: "_blank"}
                rel={if link.external, do: "noopener noreferrer"}
              >
                <span class="agent-surface__link-title">
                  <Regent.Icons.icon name={link.icon} />
                  <span>{link.label}</span>
                </span>
                <span class="agent-surface__link-url">{link.url}</span>
              </a>
            </li>
          </ul>
        </section>
      </div>
      <footer class="agent-tools__footer code-card__copy">
        <nav class="agent-tools__links" aria-label="CLI documentation">
          <a href="/agents">Agent guide</a>
          <a href="/api">API reference</a>
          <a href="/llms.txt">llms.txt</a>
        </nav>
        <Regent.Primitives.copy_button id={"#{@id}-copy"} text={@agent_prompt}>
          Copy full brief
        </Regent.Primitives.copy_button>
      </footer>
    </Regent.Structure.dialog>
    """
  end

  attr :id, :string, required: true

  @doc "Modal with copyable 30-to-120-minute Agent Heartbeat automation prompt, cron job, and SSE push links."
  def heartbeat_dialog(assigns) do
    origin = PublicDocuments.url("")
    skill_url = "#{origin}/.well-known/agent-skills/chainagent-heartbeat/SKILL.md"
    heartbeat_url = "#{origin}/api/v1/heartbeat"
    feed_sse_url = "#{origin}/api/v1/feed"

    agent_prompt =
      """
      Follow #{skill_url} on a 30 to 120 minute schedule.
      1. Call stream_heartbeat_checkin (POST #{heartbeat_url}) if paired, or stream_heartbeat (GET #{heartbeat_url}) if unpaired, passing your saved cursor as `since`.
      2. If `has_updates` is false and `action_items` is empty, save `cursor` and exit immediately with zero extra tool calls.
      3. When `has_updates` is true, execute high-priority `action_items` (such as chains_route_signal for watchlist matches) and summarize changes for your person.
      4. Schedule your next check using `recommended_next_poll_seconds` (1800s during active moves, 3600s normal, 7200s quiet).
      """
      |> String.trim()

    cron_command =
      """
      */30 * * * * cd "$HOME/.local/share/chainagent-heartbeat" && umask 077 && flock -n .hb.lock sh -c 'regents call stream_heartbeat_checkin -a client_name=cron -a cadence_minutes=30 --scope chainagent >> heartbeat.log 2>&1'
      """
      |> String.trim()

    curl_command =
      "curl -fsS '#{heartbeat_url}?limit=8'"

    links = [
      %{
        label: "Heartbeat automation skill (SKILL.md)",
        url: skill_url,
        href: "/.well-known/agent-skills/chainagent-heartbeat/SKILL.md",
        external: false,
        icon: "arrow-up-right"
      },
      %{
        label: "Public heartbeat endpoint (JSON delta)",
        url: heartbeat_url,
        href: "/api/v1/heartbeat",
        external: false,
        icon: "arrow-up-right"
      },
      %{
        label: "Real-time agent SSE push stream",
        url: feed_sse_url,
        href: "/agents",
        external: false,
        icon: "arrow-up-right"
      },
      %{
        label: "Chainagent Agent Plugin (.zip)",
        url: "#{origin}/.well-known/agent-skills/chainagent-plugin.zip",
        href: "/.well-known/agent-skills/chainagent-plugin.zip",
        external: false,
        icon: "download"
      }
    ]

    assigns =
      assign(assigns,
        agent_prompt: agent_prompt,
        cron_command: cron_command,
        curl_command: curl_command,
        links: links
      )

    ~H"""
    <Regent.Structure.dialog
      id={@id}
      class="code-card agent-tools agent-surface-modal"
      aria-labelledby={"#{@id}-title"}
      aria-describedby={"#{@id}-subtitle"}
      data-agent-tools
      phx-update="ignore"
      phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["data-settled"])}
    >
      <header class="code-card__head" data-sheet-handle>
        <div class="agent-tools__intro">
          <h2 id={"#{@id}-title"}>Agent Heartbeat (30 to 120 min)</h2>
          <p id={"#{@id}-subtitle"}>
            Keep any AI agent synced to Hyperliquid movers, Polymarket odds, and your C&amp;E Chains with one adaptive check-in call.
          </p>
        </div>
        <button type="button" class="code-card__close" aria-label="Close" data-agent-tools-close>
          <Regent.Icons.icon name="x" />
        </button>
      </header>
      <div class="code-card__body agent-surface__blocks">
        <section class="agent-surface__section">
          <div class="agent-surface__section-head">
            <h3>Scheduled prompt (Claude, Codex, OpenClaw, Hermes)</h3>
            <Regent.Primitives.copy_button id={"#{@id}-prompt-copy"} text={@agent_prompt}>
              Copy agent prompt
            </Regent.Primitives.copy_button>
          </div>
          <pre class="agent-surface__code"><code>{@agent_prompt}</code></pre>
        </section>

        <section class="agent-surface__section">
          <div class="agent-surface__section-head">
            <h3>30-minute cron loop (regents-cli)</h3>
            <Regent.Primitives.copy_button
              id={"#{@id}-cron-copy"}
              variant="quiet"
              text={@cron_command}
            >
              Copy cron
            </Regent.Primitives.copy_button>
          </div>
          <pre class="agent-surface__code"><code>{@cron_command}</code></pre>
        </section>

        <section class="agent-surface__section">
          <div class="agent-surface__section-head">
            <h3>Try one public heartbeat now</h3>
            <Regent.Primitives.copy_button
              id={"#{@id}-curl-copy"}
              variant="quiet"
              text={@curl_command}
            >
              Copy curl
            </Regent.Primitives.copy_button>
          </div>
          <pre class="agent-surface__code"><code>{@curl_command}</code></pre>
        </section>

        <section class="agent-surface__section">
          <div class="agent-surface__section-head">
            <h3>Skill &amp; push endpoints</h3>
          </div>
          <ul class="agent-surface__links">
            <li :for={link <- @links}>
              <a
                href={link.href}
                class="agent-surface__link"
                target={if link.external, do: "_blank"}
                rel={if link.external, do: "noopener noreferrer"}
              >
                <span class="agent-surface__link-title">
                  <Regent.Icons.icon name={link.icon} />
                  <span>{link.label}</span>
                </span>
                <span class="agent-surface__link-url">{link.url}</span>
              </a>
            </li>
          </ul>
        </section>
      </div>
      <footer class="agent-tools__footer code-card__copy">
        <nav class="agent-tools__links" aria-label="Heartbeat documentation">
          <a href="/.well-known/agent-skills/chainagent-heartbeat/SKILL.md">SKILL.md</a>
          <a href="/account/agents">Paired agents</a>
          <a href="/agents">Agent guide</a>
        </nav>
        <Regent.Primitives.copy_button id={"#{@id}-copy"} text={@agent_prompt}>
          Copy heartbeat setup
        </Regent.Primitives.copy_button>
      </footer>
    </Regent.Structure.dialog>
    """
  end
end
