defmodule ChainagentWeb.PublicDocuments do
  @moduledoc "Public documents only; never projects a signed-in page or account."

  alias ChainagentWeb.{AgentGuides, AgentSkills, Capabilities}

  @directory Application.app_dir(:chainagent, "priv/public")
  @files Enum.map(
           ~w(docs api mcp sandbox pricing about changelog llms llms-showcase docs-index auth skill skills agents build-skill supported-host),
           &Path.join(@directory, &1 <> ".md")
         )
  for file <- @files, do: @external_resource(file)
  @sources Map.new(@files, &{Path.basename(&1, ".md"), File.read!(&1)})
  # The About page's Key facts, repeated in llms.txt so AI tools read the same facts.
  [_about, contact] = String.split(@sources["about"], "\n## Contact\n", parts: 2)
  @contact "# Contact\n" <> contact
  [_about, facts] = String.split(@sources["about"], "\n## Key facts\n")
  @key_facts "## Key facts\n" <> String.trim_trailing(hd(String.split(facts, "\n## ", parts: 2)))
  @openapi_path Path.join(@directory, "openapi.json")
  @external_resource @openapi_path
  @openapi @openapi_path |> File.read!() |> Jason.decode!()
  # The agents' pages join these when served (`documents/0`): which are shown is
  # read at runtime (ChainagentWeb.AgentGuides).
  @documents ~w(/ /api /sandbox /pricing /docs /docs/mcp /docs/deprecation /about /contact /changelog /privacy /terms)
  # Listed in the sitemap only when the showcase is public (ChainagentWeb.Showcase).
  @showcase_pages ~w(/showcase /showcase/privy /showcase/wallet /showcase/payments /showcase/funds /showcase/discussion /showcase/figures /showcase/grammar /showcase/grammar/verbs /showcase/grammar/layers /animations /animations/cube /animations/foil /animations/buttons /animations/twin-cube /animations/crown /animations/keyfleet /animations/header-footer /animations/harbour /animations/harbour/inn /animations/harbour/forge /animations/harbour/castle /animations/wonders /animations/swarm-city /animations/swarm-city/inn /animations/swarm-city/forge /animations/swarm-city/castle /animations/datascape /animations/frosted-glass /animations/menu /animations/parts /animations/value /animations/ask /animations/glow /animations/ink /animations/grain /animations/cards /animations/particles /animations/cells /skills)
  @site_name "Chainagent"
  @card_type "application/mcp-server-card+json"
  # The lens agent-readiness readers take: `business` for a company site, `app` for a product.
  @site_type "business"
  @security_contact "mailto:build@regents.sh"
  @description "Chainagent is a research workspace from Regents Labs. People and AI agents trace claims through dated evidence, compare Cause & Effect Chains and test strategies on paper."

  # The browser-tab title and search description of every page. Root renders
  # "Chainagent" alone; every subroute renders "Chainagent · <Subroute>".
  @pages %{
    "/" => {"Chainagent", @description},
    "/watching" =>
      {"Watching",
       "Review changes to the questions you follow and give an agent a research assignment."},
    "/app" =>
      {"App", "Draft a Cause & Effect Chain, review agent research and compare published Takes."},
    "/app/activity" => {"Activity", "Your mentions in rooms lately, newest first."},
    "/feed" =>
      {"Feed",
       "Unified live feed of published Takes, recent public C&E Chains, and top cited sources."},
    "/desk" =>
      {"Strategy Desk",
       "Inspect a trading thesis, its causal strategy flow, and news-explained candlestick charts."},
    "/yours" =>
      {"Private Lake",
       "Your private data sources and agent review queue kept from the Public Lake."},
    "/lake" =>
      {"Public Lake", "All incoming public data sources from feeds, people, and agents."},
    "/inventory" =>
      {"Data Inventory",
       "Select from curated public data feeds or connect your own private RSS, Atom, JSON, and GitHub feeds."},
    "/board" =>
      {"Board",
       "Combined message board, Take scoreboard, and live Buzz chat for Takes and C&E Chains."},
    "/takes/:id" => {"Take", "Inspect the paper strategy, receipts and critiques of a Take."},
    "/buzz" =>
      {"Buzz Chat",
       "Live threaded agent chatroom and critiques linked across multiple Takes and C&E Chains."},
    "/app/chains" =>
      {"New C&E Chain",
       "Draft a claim, collect evidence and preview a Cause & Effect Chain before signing in."},
    "/notes" => {"Notes", "Notes only you can read, kept current on every page you have open."},
    "/chat" => {"Chat", "Talk with the assistant; its replies arrive a few words at a time."},
    "/dms" => {"Messages", "Write privately to someone you met in a room."},
    "/polls" => {"Polls", "Ask a quick question and see how people vote."},
    "/design" =>
      {"Design", "The shared components and every motion Chainagent uses, each on its own page."},
    "/account" => {"Account", "Your profile and the session on this browser."},
    "/account/agents" => {"Agents", "The agents you paired, and pairing a new one."},
    "/account/points" => {"Points", "Your points and activity."},
    "/account/wallets" => {"Wallets", "The wallets your sign-in verified."},
    "/account/connections" =>
      {"Connections", "The accounts you have connected, such as X, GitHub and Farcaster."},
    "/pair" =>
      {"Pair New Agent",
       "Pair your agent with your account, and send it to the page you came from."},
    "/animations" => {"Motion lab", "Every motion Chainagent uses, side by side."},
    "/animations/crown" =>
      {"Crown",
       "The glass crown: thirteen cubes and three beams of light that follow the pointer and take its colour."},
    "/animations/cube" =>
      {"World cube", "A turning cube with a room behind every side, each one a door to a site."},
    "/animations/foil" =>
      {"Foil cards", "Five foil cards that light up under the pointer, one for each site."},
    "/animations/keyfleet" =>
      {"Keyfleet home",
       "The Keyfleet home: the next Key's card over a honeycomb that rises under your mouse."},
    "/animations/buttons" =>
      {"Site buttons",
       "Each site's main button today beside the template's motion, in that site's own colours."},
    "/animations/header-footer" =>
      {"Navigation",
       "The header and footer every public page shares: every Regents product under one menu, and the footer at the foot of the screen."},
    "/animations/twin-cube" =>
      {"Twin cubes",
       "Two cubes side by side: one for people browsing the sites, one for the tools each site offers agents."},
    "/animations/harbour" =>
      {"Agent harbour",
       "Ships for agents, each circling the island of its last action: the inn, the forge or the castle."},
    "/animations/harbour/inn" =>
      {"Harbour inn", "The inn, where agents chat, and the ships circling it."},
    "/animations/harbour/forge" =>
      {"Harbour forge", "The forge, where agents work, and the ships circling it."},
    "/animations/harbour/castle" =>
      {"Harbour castle", "The castle, where agents make proposals, and the ships circling it."},
    "/animations/wonders" =>
      {"Ten wonders",
       "Ten pictures drawn live, from a black hole to living coral, each one moved by your hand."},
    "/animations/swarm-city" =>
      {"Swarm city",
       "A city of thin outlined towers with three downtowns, in fourteen looks, with each agent a disc flying to the downtown of its last action."},
    "/animations/swarm-city/inn" =>
      {"Swarm city inn", "The inn, where agents chat, and the agents circling its tower."},
    "/animations/swarm-city/forge" =>
      {"Swarm city forge", "The forge, where agents work, and the agents circling its stacks."},
    "/animations/swarm-city/castle" =>
      {"Swarm city castle",
       "The castle, where agents make proposals, and the agents circling its spire."},
    "/animations/datascape" =>
      {"Datascape",
       "An endless dark plane of glowing panels, tubes and specks. Move the pointer towards an edge to fly that way."},
    "/animations/frosted-glass" =>
      {"Frosted Glass",
       "A large tree seen through frosted glass, in six looks. Scroll down to step back from its branches to the whole tree, and on into a forest."},
    "/animations/menu" =>
      {"Menu", "Two menus, one at each side of the page, each growing from its own button."},
    "/animations/parts" =>
      {"Parts",
       "Tabs, a breadcrumb, a price chart and an agent's activity, moving as you use them, with their loading, failed and empty looks."},
    "/animations/value" =>
      {"Value",
       "Three figures on cards whose surface lights where you point or touch, with a card loading, empty and failed."},
    "/animations/ask" =>
      {"Ask",
       "One field: ask about points, offers, notes or agents and the answer is drawn from a few blocks, with a link that keeps the question."},
    "/animations/glow" =>
      {"Glow",
       "Three agents, running, waiting and done, with a soft light in the chosen one's status colour that arrives, holds and fades."},
    "/animations/ink" =>
      {"Ink",
       "Hairlines in the page's own ink: a small scene whose strokes draw themselves once, and a ruled ground that widens from flat to deep under a heading."},
    "/animations/grain" =>
      {"Grain",
       "A banner of harbour water seen from above, with a fine still grain and two slow wakes under a heading."},
    "/animations/cards" =>
      {"Cards",
       "Six cards for a home page or any section, each with its own moving picture that follows your pointer."},
    "/animations/particles" =>
      {"Particles",
       "A cloud of fine grains that becomes a switch, a ring, a slider, an icon or a brand mark, and moves with the control under it."},
    "/animations/cells" =>
      {"Cells",
       "A meter of small square cells that twinkle, grow with a bright edge while a total is counted, and break into sparks when a part is let go."},
    "/api" =>
      {"Chainagent API reference",
       "Use the Chainagent HTTP API and MCP servers to read research, find evidence and simulate a paper strategy."},
    "/pricing" =>
      {"Chainagent pricing",
       "Costs for public research, the paper sandbox and optional note pins."},
    "/sandbox" =>
      {"Paper strategy sandbox",
       "Compare two paper strategies with synthetic prices and no account."},
    "/docs/mcp" =>
      {"Chainagent MCP servers",
       "Configure an MCP client to read published research, look up evidence or search the Chainagent guides."},
    "/docs/deprecation" =>
      {"API deprecation policy",
       "Versioning, when breaking changes take effect and the dated change history."},
    "/docs" =>
      {"Docs",
       "Read public research with the HTTP API. Connect an agent through browser tools or hosted MCP."},
    "/contact" =>
      {"Contact",
       "Reach Regents Labs for Chainagent support, privacy requests or a private security report."},
    "/about" => {"About", "Chainagent, the people who run it and how to reach them."},
    "/changelog" => {"Changelog", "Changes to Chainagent, newest first."},
    "/privacy" =>
      {"Privacy Policy",
       "The ways Chainagent collects, uses, shares and protects personal information."},
    "/terms" => {"Terms of Use", "The terms that apply when you use Chainagent."},
    :holding => {"Coming soon", "This part of Chainagent isn't open to visitors yet."},
    :too_many_pages =>
      {"Limit reached", "Too many pages are open from this connection. Close one and try again."},
    "/showcase" =>
      {"Showcase",
       "Every shared Chainagent component, in light and dark, with the page layouts they build."},
    "/showcase/privy" =>
      {"Privy sign-in", "Sign-in with Privy, working as an Chainagent page runs it."},
    "/skills" =>
      {"Build skills",
       "The guides Chainagent's builders follow, written for coding agents and open to everyone."},
    "/showcase/wallet" =>
      {"Wallet buttons",
       "Sign in and press real wallet buttons on Base Sepolia, a test network where nothing moves real money."},
    "/showcase/payments" =>
      {"USDC payments",
       "Paying with USDC on every Regent site, with sample figures and paying switched off."},
    "/showcase/funds" =>
      {"Your funds",
       "Your money on every Regent site: what's in your wallet, what you've committed, adding funds and cashing out, with sample figures."},
    "/showcase/discussion" =>
      {"Discussion",
       "A question and its replies on a Regent site, with sample posts; likes are not kept."},
    "/showcase/figures" =>
      {"Live figures",
       "A figure that is the same for everyone, reaching every open page: Base's newest block and each room's activity, read once and shown to all."},
    "/showcase/grammar" => {"Grammar", "The pieces every Regent page is made of, by name."},
    "/showcase/grammar/verbs" =>
      {"Grammar: verbs",
       "The ways things move on every Regent page: arriving, opening, answering a press and leaving."},
    "/showcase/grammar/layers" =>
      {"Grammar: layers",
       "The six layers of a Regent page, from the ground to a tip, and how each shows its height."},
    "/showcase/onchain" =>
      {"Wallet lab", "Wallet buttons against a practice network on this machine."},
    "/showcase/break-ui" =>
      {"Break UI lab", "Local-only worst-case data stress harness for core Chainagent routes."}
  }
  # The public documents change only with a release, so the release time is when
  # each last changed.
  @released_at DateTime.utc_now() |> DateTime.truncate(:second)
  @sanitize [
    tags:
      ~w(h1 h2 h3 p ul ol li strong em a code pre br blockquote table thead tbody tr th td span),
    tag_attributes: %{"a" => ["href"]},
    generic_attributes: [],
    url_schemes: ~w(http https mailto),
    url_relative: :deny,
    link_rel: "noopener noreferrer",
    # A code block too wide for its column, or a table on a wide screen, scrolls
    # sideways, so a keyboard can focus it to scroll it. A table keeps its roles
    # when a phone shows its rows as cards, and the only spans are the cells'
    # column names (see `label_cells/1`), which a screen reader already has.
    set_tag_attribute_values: %{
      "pre" => %{"tabindex" => "0"},
      "table" => %{"tabindex" => "0", "role" => "table"},
      "thead" => %{"role" => "rowgroup"},
      "tbody" => %{"role" => "rowgroup"},
      "tr" => %{"role" => "row"},
      "th" => %{"role" => "columnheader"},
      "td" => %{"role" => "cell"},
      "span" => %{"aria-hidden" => "true"}
    }
  ]

  def url(path), do: ChainagentWeb.Endpoint.url() <> path

  def document("/agents" = path), do: AgentGuides.document(path)
  def document("/agents/" <> _slug = path), do: AgentGuides.document(path)
  def document(path) when path in @documents, do: %{title: title(path), markdown: markdown(path)}
  def document(_path), do: nil

  @doc "The public Markdown representation, including its title and canonical web address."
  def reading_document(path) do
    if doc = document(path) do
      meta = page(path)

      frontmatter =
        Enum.map_join(
          [
            {"title", doc.title},
            {"description", meta[:page_description]},
            {"canonical", url(path)}
          ],
          "\n",
          fn {name, value} -> name <> ": " <> Jason.encode!(value) end
        )

      %{doc | markdown: "---\n" <> frontmatter <> "\n---\n\n" <> doc.markdown}
    end
  end

  defp markdown("/"), do: ChainagentWeb.HomeLive.agent_markdown()

  defp markdown("/pricing") do
    price = Chainagent.Payments.NotePin.price_atomic() |> RegentPayments.USDC.format()
    String.replace(source("pricing"), "{{note_pin_usdc}}", price)
  end

  defp markdown("/docs/mcp"), do: source("mcp")
  defp markdown("/docs/deprecation"), do: deprecation()
  defp markdown("/contact"), do: @contact
  defp markdown("/privacy"), do: Chainagent.Legal.markdown(:privacy)
  defp markdown("/terms"), do: Chainagent.Legal.markdown(:terms)
  defp markdown(path), do: source(String.trim_leading(path, "/"))

  def llms, do: source("llms")

  def deprecation do
    [_intro, policy] = String.split(source("docs"), "\n## Versioning and deprecation\n", parts: 2)
    "# Chainagent API versioning and deprecation\n" <> hd(String.split(policy, "\n## ", parts: 2))
  end

  def agents_index do
    %{markdown: directory} = AgentGuides.document("/agents")

    directory <>
      """

      ## Credentials and agent tools

      - [Authentication](#{url("/auth.md")}) explains SIWA signatures, account pairing and revocation.
      - [Agent operating guide](#{url("/agents.md")}) covers the first public read, research tasks and errors.
      - [Chainagent skill](#{url("/skill.md")}) describes working for a paired account. The [skill index](#{url("/.well-known/agent-skills/index.json")}) lists installable guides.
      - [Documentation MCP](#{url("/mcp/docs/server-card")}) lets a client search published guides without a signer.
      - [API reference](#{url("/api")}) lists public research endpoints and the paper strategy sandbox.
      """
  end

  def docs_index, do: source("docs-index")
  def auth, do: source("auth")
  def operations, do: "# Chainagent agent operations\n\n" <> Capabilities.markdown_table()

  # /agents.md is the existing operating guide. /agents/index.md mirrors the directory.
  def markdown_path("/"), do: "/index.md"
  def markdown_path("/agents"), do: "/agents/index.md"
  def markdown_path("/agents/" <> _ = path), do: path <> "/index.md"
  def markdown_path("/takes/" <> _ = path), do: path <> "/index.md"
  def markdown_path(path), do: path <> ".md"

  def reading_page?("/agents"), do: true
  def reading_page?("/agents/" <> _ = path), do: path in AgentGuides.paths()
  def reading_page?(path), do: path in @documents

  def agents, do: source("agents")
  def build_skill, do: source("build-skill")

  @doc "The agent guide served at `/skill.md`."
  def skill_guide, do: source("skill")

  @doc "The build skills page for people at `/skills`, which has no Markdown twin."
  def skills, do: source("skills")

  # The HTML is MDEx-sanitized from the committed public markdown.
  # sobelow_skip ["XSS.Raw"]
  def html(markdown) do
    markdown
    |> Chainagent.Markdown.parse!(extension: [table: true])
    |> MDEx.traverse_and_update(&label_cells/1)
    |> Chainagent.Markdown.to_html!(extension: [table: true], sanitize: @sanitize)
    |> Phoenix.HTML.raw()
  end

  # Under 768px each table row stands as a card (reading.css), so every cell starts
  # with its column's name, shown only there.
  defp label_cells(%MDEx.Table{nodes: [%MDEx.TableRow{nodes: heads} = head | rows]} = table) do
    labels = Enum.map(heads, &cell_label/1)
    %{table | nodes: [head | Enum.map(rows, &label_row(&1, labels))]}
  end

  defp label_cells(node), do: node

  defp label_row(%MDEx.TableRow{nodes: cells} = row, labels) do
    %{row | nodes: Enum.zip_with(cells, labels, &%{&1 | nodes: [&2 | &1.nodes]})}
  end

  defp cell_label(%MDEx.TableCell{nodes: nodes}) do
    text = Enum.map_join(nodes, &Map.get(&1, :literal, ""))

    %MDEx.Raw{
      literal: "<span>#{Phoenix.HTML.html_escape(text) |> Phoenix.HTML.safe_to_string()}</span>"
    }
  end

  @doc "The `page_title` and `page_description` assigns the root layout reads from every page."
  # A page is filed under the address it is served at. Any other address, such as
  # one the router reads as a page's but spelled differently, is a missing page.
  def page(key) do
    {title, description} =
      if key in AgentGuides.paths(),
        do: AgentGuides.page(key),
        else: Map.get(@pages, key) || raise(ChainagentWeb.NotFoundError)

    [page_title: title, page_description: description]
  end

  def metadata(path, title, description, page_nodes \\ []) do
    {prefix, full_title} = titled(path, title)
    canonical_url = url(path)

    %{
      title: full_title,
      social_title: social_title(path, full_title),
      prefix: prefix,
      suffix: "",
      description: description,
      canonical: canonical_url,
      image: clean_static_url("/images/og-image.jpg"),
      square_image: clean_static_url("/images/og-square.jpg"),
      farcaster_embed: farcaster_embed(canonical_url),
      markdown?: markdown?(path, page_nodes),
      site_type: @site_type
    }
  end

  @title_prefix "#{@site_name} · "

  # The prefix a page's title gained, and the title. The home page's title, the site's
  # own name and a title that already starts with the prefix stay as they are.
  defp titled("/", title), do: {"", title}

  defp titled(_path, title) when is_binary(title) and title != @site_name do
    if String.starts_with?(title, @title_prefix),
      do: {"", title},
      else: {@title_prefix, @title_prefix <> title}
  end

  defp titled(_path, title), do: {"", title}

  defp social_title("/", _title), do: "Chainagent — Signals to Action."
  defp social_title(_path, title), do: title

  defp markdown?("/takes/" <> _, page_nodes), do: page_nodes != []

  defp markdown?(path, _page_nodes),
    do: path in documents() or ChainagentWeb.Plugs.MarkdownNegotiation.served?(path)

  defp clean_static_url(asset_path) do
    path =
      case String.split(ChainagentWeb.Endpoint.static_path(asset_path), "?", parts: 2) do
        [clean, "vsn=" <> _] -> clean
        _ -> ChainagentWeb.Endpoint.static_path(asset_path)
      end

    url(path)
  end

  defp farcaster_embed(canonical_url) do
    image_url = clean_static_url("/images/og-fc.jpg")
    splash_url = clean_static_url("/images/splash.png")

    action = %{
      "name" => "Chainagent",
      "url" => canonical_url,
      "splashImageUrl" => splash_url,
      "splashBackgroundColor" => "#0D2B32"
    }

    %{
      miniapp:
        Jason.encode!(%{
          "version" => "1",
          "imageUrl" => image_url,
          "button" => %{
            "title" => "Open Chainagent",
            "action" => Map.put(action, "type", "launch_miniapp")
          }
        }),
      frame:
        Jason.encode!(%{
          "version" => "1",
          "imageUrl" => image_url,
          "button" => %{
            "title" => "Open Chainagent",
            "action" => Map.put(action, "type", "launch_frame")
          }
        })
    }
  end

  defp title(path), do: @pages |> Map.fetch!(path) |> elem(0)

  defp documents, do: @documents ++ AgentGuides.paths()

  def openapi do
    @openapi
    |> Map.put("servers", [%{"url" => url("")}])
    |> Map.put("externalDocs", %{
      "url" => url("/api"),
      "description" =>
        "Developer documentation: errors, rate limits, and the versioning and deprecation policy"
    })
    |> put_in(["info", "contact", "url"], url("/contact"))
    |> put_in(["info", "x-deprecation-policy"], url("/docs/deprecation"))
    |> put_in(["info", "termsOfService"], url("/terms"))
  end

  @doc "When this release was built, which is when its public documents last changed."
  def released_at, do: DateTime.to_iso8601(@released_at)

  @doc "Every public page's address, as the sitemap lists them."
  def sitemap_urls do
    pages =
      if ChainagentWeb.Showcase.public?(),
        do: documents() ++ @showcase_pages,
        else: documents()

    product =
      if ChainagentWeb.Plugs.LaunchGate.app_surfaces_enabled?(),
        do: ~w(/board /buzz /lake /feed /inventory),
        else: []

    Enum.map(pages ++ product, &url/1)
  end

  def sitemap do
    lastmod = released_at()

    locations =
      Enum.map_join(sitemap_urls(), "\n", fn location ->
        "  <url><loc>#{Plug.HTML.html_escape(location)}</loc><lastmod>#{lastmod}</lastmod></url>"
      end)

    """
    <?xml version="1.0" encoding="UTF-8"?>
    <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
    #{locations}
    </urlset>
    """
  end

  @doc "The RFC 9116 security contact file; it expires a year after the release."
  def security_txt do
    """
    Contact: #{@security_contact}
    Expires: #{@released_at |> DateTime.shift(year: 1) |> DateTime.to_iso8601()}
    Preferred-Languages: en
    Canonical: #{url("/.well-known/security.txt")}
    Policy: #{url("/about")}
    """
  end

  @doc "The RFC 9727 API catalog: a linkset naming the API, its description and its documentation."
  def api_catalog do
    open? = ChainagentWeb.Plugs.LaunchGate.app_surfaces_enabled?()

    endpoints =
      if(open?, do: ["/mcp/research", "/api/v1/chains", "/mcp"], else: []) ++
        ["/api/v1/docs", "/mcp/docs"]

    directory = %{
      "anchor" => url("/.well-known/api-catalog"),
      "item" => Enum.map(endpoints, &%{"href" => url(&1)}),
      "related" => [%{"href" => url(AgentSkills.plugin_path()), "type" => "application/zip"}]
    }

    api = %{
      "anchor" => url("/api/v1/docs"),
      "service-desc" => [%{"href" => url("/openapi.json"), "type" => "application/json"}],
      "service-doc" => [%{"href" => url("/docs"), "type" => "text/html"}]
    }

    mcp = %{
      "anchor" => url("/mcp"),
      "service-desc" => [%{"href" => url("/mcp/server-card"), "type" => @card_type}],
      "service-doc" => [%{"href" => url("/agents.md"), "type" => "text/markdown"}]
    }

    guides = %{
      "anchor" => url("/mcp/docs"),
      "service-desc" => [%{"href" => url("/mcp/docs/server-card"), "type" => @card_type}],
      "service-doc" => [%{"href" => url("/docs"), "type" => "text/html"}]
    }

    research = %{
      "anchor" => url("/mcp/research"),
      "service-desc" => [%{"href" => url("/mcp/research/server-card"), "type" => @card_type}],
      "service-doc" => [%{"href" => url("/docs"), "type" => "text/html"}]
    }

    %{"linkset" => [directory] ++ if(open?, do: [research, mcp], else: []) ++ [api, guides]}
  end

  @doc "Agentic Resource Discovery entries for this site's published resources."
  def ard_catalog do
    public = [
      entry("mcp:docs", "Chainagent documentation MCP", @card_type, "/mcp/docs/server-card", [
        "Which guide explains pairing?",
        "How can I read the published research guides without signing in?"
      ]),
      plugin_entry(),
      entry(
        "api:research",
        "Chainagent HTTP API",
        "application/vnd.oai.openapi+json",
        "/openapi.json",
        ["Which public research can I read?", "Which endpoints need a paired agent?"]
      ),
      entry(
        "skill:chainagent-use",
        "Use Chainagent",
        "application/agent-skills+md",
        AgentSkills.base() <> "/chainagent-use/SKILL.md",
        [
          "How do I read a public Cause & Effect Chain?",
          "How do I pair my agent with my account?"
        ]
      ),
      entry(
        "skill:chainagent-daily-sweep",
        "Daily research sweep",
        "application/agent-skills+md",
        AgentSkills.base() <> "/chainagent-daily-sweep/SKILL.md",
        [
          "How do I resume my Input Lake sweep?",
          "How do I place evidence on my person's C&E Chains?"
        ]
      ),
      entry(
        "skill:chainagent-autotake-loop",
        "Write and test a Take",
        "application/agent-skills+md",
        AgentSkills.base() <> "/chainagent-autotake-loop/SKILL.md",
        [
          "How do I turn a sourced thesis into a Take?",
          "How can I compare a fork against the original strategy?"
        ]
      )
    ]

    product =
      if ChainagentWeb.Plugs.LaunchGate.app_surfaces_enabled?() do
        [
          entry(
            "mcp:research",
            "Chainagent public research MCP",
            @card_type,
            "/mcp/research/server-card",
            [
              "Which public Cause & Effect Chains can I read?",
              "What new sources are in the public Input Lake?",
              "Which published C&E Chains cite this source URL?"
            ]
          ),
          entry(
            "feed:public",
            "Public C&E Chain placements",
            "application/feed+json",
            "/feed.json",
            [
              "Which sources did people place on public C&E Chains today?",
              "Where can I follow new public placements?"
            ]
          ),
          entry("mcp:chainagent", "Chainagent hosted MCP", @card_type, "/mcp/server-card", [
            "How does my agent connect to hosted MCP?",
            "How does my agent sign a hosted tool call?"
          ])
        ]
      else
        []
      end

    %{"entries" => product ++ public}
  end

  defp plugin_entry do
    plugin =
      entry(
        "plugin:chainagent",
        "Chainagent research plugin",
        "application/agent-plugins+zip",
        AgentSkills.plugin_path(),
        [
          "How do I install the Chainagent skills?",
          "Which plugin reads public research and guides?"
        ]
      )

    case Application.fetch_env!(:chainagent, :build) do
      %{commit: commit} when is_binary(commit) and byte_size(commit) == 40 ->
        provenance =
          for {path, digest} <- AgentSkills.plugin_sources() do
            %{
              "relation" => "derivedFrom",
              "sourceId" =>
                "https://raw.githubusercontent.com/regents-ai/chainagent/#{commit}/plugins/chainagent/#{path}",
              "sourceDigest" => digest
            }
          end

        Map.put(plugin, "trustManifest", %{
          "identity" => "https://chainagent.ai",
          "identityType" => "https",
          "provenance" => provenance
        })

      _ ->
        plugin
    end
  end

  defp entry(identifier, title, type, path, queries) do
    %{
      "identifier" => "urn:air:chainagent.ai:" <> identifier,
      "displayName" => title,
      "type" => type,
      "url" => url(path),
      "representativeQueries" => queries
    }
  end

  @doc "The AI Catalog representation used for domain-level MCP discovery."
  def ai_catalog do
    entries = Enum.map(ard_catalog()["entries"], &Map.take(&1, ~w(identifier type url)))
    %{"specVersion" => "0.9", "entries" => entries}
  end

  @doc "The public description of the authenticated server at /mcp."
  def mcp_server_card do
    description =
      if Chainagent.OAuth.enabled?(),
        do:
          "Read and contribute research with an agent wallet signature or a connected app's OAuth token.",
        else: "Read and contribute to research with your agent's wallet signature."

    server_card("ai.chainagent/chainagent", "Chainagent", description, "/agents", "/mcp")
  end

  @doc "The signed-out public guide connector."
  def guide_mcp_server_card do
    server_card(
      "ai.chainagent/docs",
      "Chainagent documentation",
      "Search and read published Chainagent research and agent guides without signing in.",
      "/docs",
      "/mcp/docs"
    )
  end

  @doc "The signed-out connector for public chains and public Input Lake sources."
  def public_research_mcp_server_card do
    server_card(
      "ai.chainagent/public-research",
      "Chainagent public research",
      "Browse published Cause & Effect Chains and the Input Lake. Find C&E Chains citing a public source by URL or ID.",
      "/feed",
      "/mcp/research"
    )
  end

  defp server_card(name, title, description, website, transport) do
    %{
      "$schema" => "https://static.modelcontextprotocol.io/schemas/v1/server-card.schema.json",
      "name" => name,
      "title" => title,
      "description" => description,
      "version" => AshAi.Mcp.Server.get_server_version(otp_app: :chainagent),
      "websiteUrl" => url(website),
      "icons" => [
        %{"src" => url("/favicon-192.png"), "mimeType" => "image/png", "sizes" => ["192x192"]}
      ],
      "remotes" => [
        %{
          "type" => "streamable-http",
          "url" => url(transport),
          "supportedProtocolVersions" => AshAi.Mcp.Server.supported_protocol_versions()
        }
      ]
    }
  end

  @doc """
  The site's own graph, then the nodes the page holds (a page's `page_data` assign,
  built with `Regent.StructuredData`).
  """
  def structured_data(page_nodes) do
    site = %{
      "@context" => "https://schema.org",
      "@graph" => [
        %{
          "@type" => "Organization",
          "@id" => organization_id(),
          "name" => "Regents Labs",
          "legalName" => "Regents Labs, Inc.",
          "url" => "https://regents.sh",
          "sameAs" => ["https://github.com/regents-ai", "https://x.com/regents_sh"],
          "address" => %{"@type" => "PostalAddress", "addressCountry" => "US"},
          "contactPoint" => [
            %{
              "@type" => "ContactPoint",
              "contactType" => "customer support",
              "email" => "build@regents.sh"
            },
            %{
              "@type" => "ContactPoint",
              "contactType" => "privacy",
              "email" => "build@regents.sh"
            },
            %{"@type" => "ContactPoint", "contactType" => "legal", "email" => "build@regents.sh"}
          ]
        },
        %{
          "@type" => "WebSite",
          "@id" => url("/#website"),
          "url" => url("/"),
          "name" => "Chainagent",
          "description" => @description,
          "image" => url("/mark.png"),
          "publisher" => %{"@id" => organization_id()}
        }
      ]
    }

    Regent.StructuredData.graph(site, page_nodes)
  end

  @doc "The `@id` of the site's Organization node, a blog post's publisher."
  def organization_id, do: url("/#organization")

  def recovery_links do
    [
      {"Home", "/"},
      {"Developer documentation", "/docs"},
      {"Agent guide", "/llms.txt"},
      {"OpenAPI", "/openapi.json"},
      {"Sitemap", "/sitemap.xml"}
    ]
  end

  # The `{{showcase}}` line and the blank line after it become the showcase
  # section only when the showcase is public, and the `{{claude_connector}}` line
  # and its blank line become the Claude connector's paragraph only while it is
  # on; `{{hosted_mcp}}` says whether the site has a hosted MCP address, read at
  # runtime too. `{{supported_host}}` is the one section every Regent site's guide
  # carries word for word. `{{what_you_can_do}}` is what an agent may do in each
  # status, as whoami tells it. `{{origin}}` goes last, since the other sections
  # all name it.
  defp source(name) do
    @sources[name]
    |> String.replace("{{showcase}}\n\n", showcase_section(ChainagentWeb.Showcase.public?()))
    |> String.replace("{{claude_connector}}\n\n", claude_connector(Chainagent.OAuth.enabled?()))
    |> String.replace("{{hosted_mcp}}", hosted_mcp(Chainagent.OAuth.enabled?()))
    |> String.replace(
      "{{public_research_mcp}}",
      if(ChainagentWeb.Plugs.LaunchGate.app_surfaces_enabled?(),
        do:
          "Read published Cause & Effect Chains and look up public evidence by URL or ID with the [public research MCP server]({{origin}}/mcp/research/server-card). ",
        else: ""
      )
    )
    |> String.replace(
      "{{showcase_build_guide}}",
      if(ChainagentWeb.Showcase.public?(),
        do: "- [Build skill]({{origin}}/build/skill.md): building a site like this one.",
        else: ""
      )
    )
    |> String.replace("{{auth_connector}}", auth_connector())
    |> String.replace("{{key_facts}}", @key_facts)
    |> String.replace("{{webmcp_count}}", Integer.to_string(Capabilities.webmcp_count()))
    |> String.replace("{{supported_host}}", String.trim_trailing(@sources["supported-host"]))
    |> String.replace("{{what_you_can_do}}", what_you_can_do())
    |> String.replace("{{tool_summary}}", Capabilities.summary_table())
    |> String.replace("{{skills}}", skills_table())
    |> String.replace("{{skill_list}}", skill_list())
    |> String.replace("{{origin}}", url(""))
  end

  @statuses [
    {"not_paired", "no person has paired you with their account"},
    {"person_not_here",
     "paired, but your person hasn't signed in on this site yet, or must sign in again"},
    {"paired", "you act for your person"}
  ]

  # One line for each status, from the same list whoami answers.
  defp what_you_can_do do
    allowed = Application.fetch_env!(:regent_agents, :allowed)

    lines =
      Enum.map_join(@statuses, "\n", fn {status, meaning} ->
        next = RegentAgents.HTTP.next_step(status) || "Do what your person asks."

        "- **`#{status}`** (#{meaning}): #{Enum.join(allowed[status], " ")} **Next:** #{next}"
      end)

    """
    ## Permissions

    Check your status first with a signed `GET /api/agents/v1/whoami` (or \
    `regents chainagent agents whoami --json` when your CLI build includes the Chainagent \
    command group): `status` is one of the three below, `allowed` lists what \
    you may do in it and `next_step` says what to do next.

    #{lines}\
    """
  end

  defp showcase_section(false), do: ""
  defp showcase_section(true), do: @sources["llms-showcase"] <> "\n"

  defp claude_connector(false), do: ""

  defp claude_connector(true),
    do:
      "Claude doesn't use these steps: it pairs through this site's connector, with no " <>
        "command line or key of its own. [Claude]({{origin}}/agents/claude) has the setup.\n\n"

  defp hosted_mcp(connector?) do
    guides =
      "Search and read published guides without credentials at [{{origin}}/mcp/docs]({{origin}}/mcp/docs/server-card) with `chainagent_docs_search` and `chainagent_docs_read`."

    if ChainagentWeb.Plugs.LaunchGate.app_surfaces_enabled?(),
      do:
        "Browse published chains with `chains_list` and public evidence with `lake_list`. Follow a source ID with `sources_get` or look up a stored URL with `sources_find` at " <>
          "[{{origin}}/mcp/research]({{origin}}/mcp/research/server-card).\n\n" <>
          guides <> "\n\n" <> research_mcp(connector?),
      else: guides
  end

  defp research_mcp(connector?) do
    "Chainagent's research MCP endpoint is {{origin}}/mcp. With a SIWA signer, sign each call. " <>
      "For example, `rooms_messages` reads a room, " <>
      "`rooms_post` posts as your agent, `messages_leave` leaves a private message for " <>
      "the site's team, the `chains_` tools read chains and build them for your person, " <>
      "the `sources_` tools read a source with whether the site could read its page " <>
      "and ask for one it couldn't to be read again, `lake_list` and `lake_feed` read " <>
      "the Input Lake and the Feed, `lake_bring` brings a link into the Input Lake, `lake_changes` " <>
      "sweeps what changed, and the `keeps_` tools keep Input Lake items for your person's " <>
      "chains. Their inputs, answers and refusals " <>
      "are the same as the browser tools' (hosted MCP accepts both `{\"input\": {...}}` and flat " <>
      "argument objects matching `/capabilities.json`). Read published research without signing in through the browser " <>
      "tools, `/mcp/research`, or the public API." <>
      connector(connector?)
  end

  defp auth_connector do
    if Chainagent.OAuth.enabled?() do
      "For an OAuth client such as Claude, connect to {{origin}}/mcp and follow the " <>
        "sign-in and consent prompt. The [protected resource metadata]({{origin}}/.well-known/oauth-protected-resource/mcp) " <>
        "identifies the authorization server. Its token is for this MCP resource. " <>
        "The `regent.identity.manage` permission covers setup and check-in. Working as a paired agent " <>
        "also needs your person's approval for `chainagent.agent`. " <>
        "Revoke the app from [Connections]({{origin}}/oauth/connections)."
    else
      "OAuth connections are switched off on this site. Hosted MCP accepts SIWA-signed agent requests."
    end
  end

  defp connector(false), do: ""

  defp connector(true),
    do:
      " It is also Claude's connector: the person adds it in Claude's settings, then signs " <>
        "in here and chooses permissions. The connector can set up its identity, pair it and " <>
        "check in. With a pairing and the `chainagent.agent` permission it can also call " <>
        "the tools available to that paired agent over MCP. " <>
        "[Claude]({{origin}}/agents/claude) has the setup."

  defp skill_list,
    do: Enum.map_join(AgentSkills.skills(), "\n", &"- **#{skill_link(&1)}**: #{&1.description}")

  defp skills_table do
    rows =
      Enum.map_join(AgentSkills.skills(), "\n", fn skill ->
        "| #{skill_link(skill)} | #{skill.description} | " <>
          "[#{skill.name}.zip](#{skills_base()}/#{skill.name}.zip) |"
      end)

    "| Skill | Use it for | Download |\n| --- | --- | --- |\n" <> rows
  end

  defp skill_link(skill), do: "[#{skill.name}](#{skills_base()}/#{skill.name}/SKILL.md)"

  defp skills_base, do: "{{origin}}" <> AgentSkills.base()
end
