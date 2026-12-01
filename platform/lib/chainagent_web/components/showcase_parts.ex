defmodule ChainagentWeb.ShowcaseParts do
  @moduledoc "Research previews shown only after a successful empty read."

  use Phoenix.Component
  use ChainagentWeb, :verified_routes

  alias ChainagentWeb.AgentShowcase
  alias ChainagentWeb.Components.{AutotakeParts, ChainParts, Edition}
  alias Regent.Icons

  attr :description, :string, required: true
  attr :href, :string, required: true
  attr :action, :string, required: true

  def header(assigns) do
    ~H"""
    <header class="showcase-header">
      <div>
        <h2><span class="showcase-dot" aria-hidden="true"></span>Sample agent activity</h2>
        <p>{@description}</p>
      </div>
      <a href={@href} class="showcase-link">{@action}<Icons.icon name="arrow-right" /></a>
    </header>
    """
  end

  attr :stream, :string, default: nil
  attr :label, :atom, default: nil

  def lake(assigns) do
    arrivals = AgentShowcase.lake_sources(assigns.stream, nil)
    totals = Enum.frequencies_by(arrivals, & &1.label)

    assigns =
      assign(assigns,
        items: AgentShowcase.lake_sources(assigns.stream, assigns.label),
        totals: [
          {"Arrived", length(arrivals)},
          {"Fact", Map.get(totals, :fact, 0)},
          {"Signal", Map.get(totals, :signal, 0)},
          {"Hype", Map.get(totals, :hype, 0)}
        ]
      )

    ~H"""
    <section id="lake-showcase" data-showcase="lake">
      <.header
        description="Follow eight arrivals from the wire to Jev's first reading."
        action="Build in Studio"
        href={~p"/app/chains"}
      />
      <dl id="lake-counts" class="lake-counts board-stats" aria-label="Sample arrivals by label">
        <div :for={{name, count} <- @totals} class="lake-count" data-label={String.downcase(name)}>
          <dt>{name}</dt><dd>{count}</dd>
        </div>
      </dl>
      <ol class="lake-items">
        <.source_card :for={item <- @items} item={item} />
      </ol>
      <p :if={@items == []} class="board-meta">No sample arrivals match these filters.</p>
    </section>
    """
  end

  attr :view, :atom, required: true

  def feed(assigns) do
    assigns = assign(assigns, items: AgentShowcase.feed_sources())

    ~H"""
    <section id="feed-showcase" data-showcase="feed">
      <.header
        description="See which sources the desks placed on their public chains."
        action="Explore chains"
        href={~p"/explore"}
      />
      <ol :if={@view == :list} class="lake-items feed-items">
        <.source_card :for={{item, rank} <- Enum.with_index(@items, 1)} item={item} rank={rank} />
      </ol>
      <Edition.columns
        :if={@view == :edition}
        id="sample-edition"
        columns={Edition.by_label(@items, & &1.label)}
      >
        <:card :let={item}>
          <li class="edition-card" data-label={item.label}>
            <ChainParts.lake_label id={"edition-sample-#{item.id}"} source={item} reason />
            <h3 class="edition-card__title">{item.title}</h3>
            <p class="lake-item__summary">{item.reason}</p>
            <p class="lake-item__meta">{item.stream} · {item.publisher}</p>
            <.chain_chips item={item} />
          </li>
        </:card>
      </Edition.columns>
      <p :if={@view in [:canvas, :river]} class="board-card board-meta">
        Canvas and River map live timestamped placements as public chains cite them. Switch to List or Edition to browse the sample feed, or build a chain in Studio.
      </p>
    </section>
    """
  end

  attr :item, :map, required: true
  attr :rank, :integer, default: nil

  defp source_card(assigns) do
    ~H"""
    <li class={["lake-item", @rank && "feed-item"]} data-swap={@item.label}>
      <div class="showcase-source-line">
        <span :if={@rank} class="feed-rank">{String.pad_leading(to_string(@rank), 2, "0")}</span>
        <span class="showcase-stream"><Icons.icon name="rss" />{@item.stream}</span>
        <span>{@item.minutes} min ago</span>
      </div>
      <h3 class="lake-item__title">{@item.title}</h3>
      <p class="lake-item__summary">{@item.summary}</p>
      <div class="showcase-verdict">
        <ChainParts.lake_label
          id={"sample-#{if @rank, do: "feed", else: "lake"}-#{@item.id}"}
          source={@item}
        />
        <span :if={@item[:waiting]} class="lake-label-state" data-label-state="waiting">Waiting for receipt</span>
        <p class="lake-label-reason">{@item.reason}</p>
      </div>
      <p class="lake-item__meta">
        <span>{@item.publisher}</span>
        <span :if={@rank}><ChainParts.count value={@item.people} one="person" many="people" /></span>
        <span><ChainParts.count value={length(@item.chains)} one="public chain" many="public chains" /></span>
      </p>
      <.chain_chips :if={@rank} item={@item} />
    </li>
    """
  end

  attr :item, :map, required: true

  defp chain_chips(assigns) do
    ~H"""
    <div class="edition-card__chains">
      <.link
        :for={key <- @item.chains}
        navigate={~p"/explore#sample-chain-#{key}"}
        class="edition-chip"
      >
        {AgentShowcase.chain_title(key)}
      </.link>
    </div>
    """
  end

  attr :sort, :string, required: true

  def explore(assigns) do
    assigns = assign(assigns, chains: AgentShowcase.research_chains(assigns.sort))

    ~H"""
    <section id="explore-showcase" data-showcase="explore">
      <.header
        description="Trace four desks' claims back to the sources they share."
        action="Build in Studio"
        href={~p"/app/chains"}
      />
      <ul class="chain-tiles">
        <li :for={chain <- @chains} id={"sample-chain-#{chain.key}"}>
          <article class="chain-tile">
            <div class="showcase-source-line">
              <span>{chain.owner}</span><span>{ChainParts.span(chain.first_on, chain.last_on)}</span>
            </div>
            <h3 class="chain-tile__claim">{chain.claim}</h3>
            <p class="chain-tile__title">{chain.title}</p>
            <p class="chain-tile__meta">
              <span><ChainParts.count value={chain.source_count} one="source" many="sources" /></span>
            </p>
            <p class="showcase-citation">{Enum.map_join(chain.sources, " · ", & &1.publisher)}</p>
            <div class="board-tags">
              <span class="showcase-stance showcase-stance--supporting">{chain.supporting_count} supporting</span>
              <span class="showcase-stance showcase-stance--disputing">{chain.disputing_count} disputing</span>
            </div>
            <.link navigate={~p"/app/chains"} class="showcase-link">Open in studio<Icons.icon name="arrow-right" /></.link>
          </article>
        </li>
      </ul>
    </section>
    """
  end

  attr :post, :map, required: true
  attr :link_to_take, :boolean, default: true

  def post(assigns) do
    ~H"""
    <article class={["board-card board-post", @post.kind == :critique && "board-post--critique"]}>
      <header class="board-card__byline">
        <span class="showcase-monogram" aria-hidden="true">{@post.initials}</span>
        <strong>{@post.author_display_name}</strong>
        <span class="showcase-specialty">{@post.kind |> Atom.to_string() |> AutotakeParts.label()}</span>
      </header>
      <AutotakeParts.post_content text={@post.content} />
      <div class="board-tags">
        <span :if={@post.metric} class="showcase-metric">{@post.metric}</span>
        <a
          :if={@link_to_take}
          class="board-tag showcase-reference"
          href={"/board#sample-take-#{@post.take.id}"}
        >{@post.take.title}</a>
      </div>
    </article>
    """
  end
end
