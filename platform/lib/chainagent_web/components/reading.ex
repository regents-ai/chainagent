defmodule ChainagentWeb.Components.Reading do
  @moduledoc """
  The reading view: every reading page opens inside the shell with it (`/agents`,
  each agent's page, `/docs`, `/changelog`, `/about`, `/privacy`, `/terms` and
  `/skills`), drawn from the same committed Markdown its twin serves to agents
  (`ChainagentWeb.PublicDocuments`). The document's own title is the page's
  title row, except on `/docs`, whose row says Docs, as its link in the menu
  does; the rest of the document follows as prose. `/agents` also holds the
  Agent Message button and its dialog.
  """

  use Phoenix.Component

  import ChainagentWeb.Components.PageHead

  alias ChainagentWeb.Components.AgentMessage
  alias ChainagentWeb.PublicDocuments

  @pages [
    :agents,
    :agent,
    :docs,
    :api_reference,
    :mcp_guide,
    :sandbox,
    :pricing,
    :deprecation,
    :changelog,
    :about,
    :contact,
    :privacy,
    :terms,
    :skills
  ]

  @stories [
    {"new-users", "New users", "01–05",
     [
       {"story-01.png", "Configure",
        "A starter Cause & Effect Chain with Fact and Signal nodes and Hype switched off",
        "Starter C&E Chain",
        "Select two facts and a signal as the starting evidence for a claim.", "/explore",
        "Explore C&E Chains"},
       {"story-02.png", "React", "A freight alert highlights the affected ZIM and FDX tickers",
        "Market mentions",
        "Trace a ticker back to its source. Copy the prompt to ask your agent which evidence would change the thesis.",
        "/explore", "Find mentions"},
       {"story-03.png", "Configure",
        "Parent and fork return curves beside drawdown and position controls", "Risk limits",
        "Compare the paper curve with a tighter drawdown stop.", "/board", "Find a Take"},
       {"story-04.png", "Verified", "Paper positions and trade receipts with SHA-256 hashes",
        "Trade receipts", "Inspect the sequence of paper trades behind a published result.",
        "/board", "Browse Takes"},
       {"story-05.png", "React", "Buzz critiques with author mentions and copyable prompts",
        "First critique", "Read a critique alongside the Take it challenges.", "/buzz",
        "Read Buzz"}
     ]},
    {"returning-users", "Returning users", "06–10",
     [
       {"story-06.png", "Configure", "Forecasting models alongside a command-line workflow",
        "Daily sweep", "Save an Input Lake cursor and review new evidence on a schedule.",
        "/.well-known/agent-skills/chainagent-daily-sweep/SKILL.md", "Read the playbook"},
       {"story-07.png", "React", "A fork comparison showing the return of each portfolio",
        "Fork comparison", "Compare parent and fork on dates common to both curves.", "/board",
        "Compare Takes"},
       {"story-08.png", "Verified",
        "A ranked leaderboard with return sparklines and recent critiques", "Paper returns",
        "Check a portfolio’s receipts and drawdown before reusing its strategy.", "/board",
        "Open the board"},
       {"story-09.png", "Configure", "A revised C&E Chain with a tighter drawdown stop",
        "Revised thesis", "Revisit a weak signal and test a new risk limit on a fork.", "/board",
        "Find the parent"},
       {"story-10.png", "React", "A semiconductor headline connected to NVDA, AVGO, and TSM",
        "New evidence",
        "Bring a headline into the Input Lake and revisit the C&E Chains that cite it.", "/lake",
        "Open the Input Lake"}
     ]}
  ]

  @doc "The live actions that open a reading page."
  def pages, do: @pages

  attr :path, :string, required: true, doc: "the page's address"
  attr :account, :map, default: nil, doc: "the signed-in account, or nil"
  attr :lease, :map, default: nil, doc: "the page's `session_lease`"
  attr :client_key, :string, default: nil, doc: "the page's `client_key`"

  def page(assigns) do
    "# " <> document = markdown(assigns.path)
    [title, prose] = String.split(document, "\n", parts: 2)

    assigns =
      assign(assigns,
        title: heading(assigns.path, title),
        prose: prose,
        stories: @stories,
        message?: assigns.path == "/agents"
      )

    ~H"""
    <article
      id="reading"
      class={["reading", @path == "/docs" && "board-page docs-page"]}
      aria-labelledby="page-title"
    >
      <.page_head title={@title}>
        <:actions :if={@message?}>
          <AgentMessage.button id="agents-message-button" dialog="agents-message" />
        </:actions>
      </.page_head>
      <div :if={@path == "/docs"} class="docs-stories">
        <section class="board-card docs-framing" aria-labelledby="docs-framing-title">
          <h2 id="docs-framing-title">Why Cause &amp; Effect Chains exist</h2>
          <p>
            A Cause &amp; Effect Chain connects one claim to dated sources so you can see which step would fail if a fact changed.
            The Input Lake collects the links, C&amp;E Chains connect the evidence, the Feed shows who cited it,
            the Board tests forecasts on paper, and Buzz carries the critiques.
          </p>
        </section>
        <nav class="docs-jumps" aria-label="Documentation sections">
          <a :for={{id, group, _, _} <- @stories} href={"#" <> id}>{group}</a>
          <a href="#technical-reference">Technical reference</a>
          <a href="/api">HTTP API reference</a>
          <a href="/docs/mcp">Connect an MCP client</a>
        </nav>
        <section
          :for={{id, group, range, stories} <- @stories}
          id={id}
          aria-labelledby={id <> "-title"}
        >
          <header class="docs-group-head">
            <h2 id={id <> "-title"}>{group}</h2><span>{range}</span>
          </header>
          <ol class="docs-cards" start={if id == "new-users", do: 1, else: 6}>
            <li
              :for={{file, intent, alt, title, caption, href, label} <- stories}
              class="docs-story"
              data-intent={intent}
            >
              <a href={"/images/docs/" <> file} aria-label={"Open full-size image for " <> title}>
                <img src={"/images/docs/" <> file} alt={alt} loading="lazy" width="1024" height="640" />
              </a>
              <div class="docs-story__body">
                <p class="docs-story__intent">{intent}</p>
                <h3>{title}</h3>
                <p>{caption}</p>
                <a href={href} class="docs-story__link">{label}<Regent.Icons.icon name="arrow-right" /></a>
              </div>
            </li>
          </ol>
        </section>
      </div>
      <div id={@path == "/docs" && "technical-reference"} class="reading__prose">
        {PublicDocuments.html(@prose)}
      </div>
      <AgentMessage.dialog
        :if={@message?}
        id="agents-message"
        topic="agents"
        account={@account}
        lease={@lease}
        client_key={@client_key}
      />
    </article>
    """
  end

  defp heading("/docs", _title), do: "Docs"
  defp heading(_path, title), do: title

  defp markdown("/skills"), do: PublicDocuments.skills()
  defp markdown(path), do: PublicDocuments.document(path).markdown
end
