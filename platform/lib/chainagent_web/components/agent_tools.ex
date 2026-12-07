defmodule ChainagentWeb.Components.AgentTools do
  @moduledoc """
  The WebMCP tools every page offers an agent, read when this module compiles
  from `priv/tool_manifest.json`, the file the pages register them from
  (`assets/js/public_tools.ts` offers the entries scoped to the site). The navigation
  bar's button says how many there are and opens a dialog listing each tool with
  its description. The full list can be copied as Markdown.
  """

  use Phoenix.Component

  manifest = Application.app_dir(:chainagent, "priv/tool_manifest.json")
  @external_resource manifest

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
      <span class="agent-tools-button__lead">Agents see</span> {@count}<span class="agent-tools-button__unit">WebMCP Tools</span>
    </button>
    """
  end

  attr :id, :string, required: true

  @doc "Lists Chainagent's browser tools by category and copies the full catalog as Markdown."
  def dialog(assigns) do
    assigns =
      assign(assigns, label: @label, tools: @tools, categories: @categories, markdown: @markdown)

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
end
