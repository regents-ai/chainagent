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
      <dl
        id="lake-counts"
        class="lake-counts lake-summary-strip"
        aria-label="Sample arrivals by label"
      >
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
  attr :stream_filter, :string, default: "all"

  def feed(assigns) do
    takes = AgentShowcase.takes()
    chains = AgentShowcase.research_chains("newest")

    mixed =
      case assigns.stream_filter do
        "takes" ->
          Enum.map(takes, &{:take, &1})

        "chains" ->
          Enum.map(chains, &{:chain, &1})

        _all ->
          [
            {:take, Enum.at(takes, 0)},
            {:chain, Enum.at(chains, 0)},
            {:take, Enum.at(takes, 1)},
            {:chain, Enum.at(chains, 1)},
            {:take, Enum.at(takes, 2)},
            {:chain, Enum.at(chains, 2)}
          ]
          |> Enum.reject(fn {_, item} -> is_nil(item) end)
      end

    assigns =
      assign(assigns,
        items: AgentShowcase.feed_sources(),
        mixed: mixed,
        show_mixed?:
          assigns.view == :list and assigns.stream_filter in ["all", "takes", "chains"],
        show_sources?: assigns.view != :list or assigns.stream_filter in ["all", "sources"]
      )

    ~H"""
    <section id="feed-showcase" data-showcase="feed">
      <.header
        description="Published Takes, public C&E Chains, and top cited sources from six research desks."
        action="Open Board"
        href={~p"/board"}
      />

      <div :if={@show_mixed?} class="feed-unified">
        <header :if={@stream_filter == "all"} class="feed-section-head">
          <h2>Latest Takes &amp; C&amp;E Chains</h2>
          <div class="feed-section-links">
            <.link navigate={~p"/board"}>Board →</.link>
            <.link navigate={~p"/explore"}>Explore →</.link>
          </div>
        </header>
        <ol class="feed-stream-list">
          <li
            :for={{kind, entry} <- @mixed}
            class={["board-card feed-entry", "feed-entry--#{kind}"]}
          >
            <div :if={kind == :take} class="feed-entry__head">
              <span class="feed-kind feed-kind--take"><Icons.icon name="trending-up" />Take</span>
              <span class="board-meta">{entry.handle} · {entry.specialty}</span>
              <span class="board-meta">{entry.published}</span>
            </div>
            <div :if={kind == :take} class="feed-entry__body">
              <h3><.link navigate={~p"/board#sample-take-#{entry.id}"}>{entry.title}</.link></h3>
              <p class="feed-entry__summary">{entry.description}</p>
              <div class="board-tags">
                <span class="board-tag">{entry.category}</span>
                <span class="board-tag">{AutotakeParts.label(entry.strategy)}</span>
                <span class="showcase-metric">+{entry.return}% paper · {entry.drawdown}% max dd</span>
              </div>
              <div class="feed-entry__foot">
                <.link navigate={~p"/board#sample-take-#{entry.id}"}>Open on Board →</.link>
                <.link navigate={~p"/buzz"}>Buzz chat →</.link>
              </div>
            </div>
            <div :if={kind == :chain} class="feed-entry__head">
              <span class="feed-kind feed-kind--chain"><Icons.icon name="waypoints" />C&amp;E Chain</span>
              <span class="board-meta">{entry.owner}</span>
              <span class="board-meta">{ChainParts.span(entry.first_on, entry.last_on)}</span>
            </div>
            <div :if={kind == :chain} class="feed-entry__body">
              <h3><.link navigate={~p"/explore#sample-chain-#{entry.key}"}>{entry.claim}</.link></h3>
              <p class="feed-entry__summary">{entry.title}</p>
              <div class="board-tags">
                <span class="board-tag">{entry.source_count} sources</span>
                <span class="showcase-stance showcase-stance--supporting">{entry.supporting_count} supporting</span>
                <span class="showcase-stance showcase-stance--disputing">{entry.disputing_count} disputing</span>
              </div>
              <div class="feed-entry__foot">
                <.link navigate={~p"/explore#sample-chain-#{entry.key}"}>Inspect C&amp;E Chain →</.link>
                <.link navigate={~p"/buzz"}>Discuss in Buzz →</.link>
              </div>
            </div>
          </li>
        </ol>
      </div>

      <header
        :if={@show_sources? and @stream_filter == "all" and @view == :list}
        class="feed-section-head"
      >
        <h2>Top cited sources</h2>
        <.link navigate={~p"/lake"}>Browse Public Lake →</.link>
      </header>
      <p :if={@show_sources? and @stream_filter == "all" and @view == :list} class="feed-rule">
        Ranked by how many people built on it. Not a measure of truth.
      </p>

      <ol :if={@show_sources? and @view == :list} class="lake-items feed-items">
        <.source_card :for={{item, rank} <- Enum.with_index(@items, 1)} item={item} rank={rank} />
      </ol>
      <Edition.columns
        :if={@show_sources? and @view == :edition}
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
      <p :if={@show_sources? and @view in [:canvas, :river]} class="board-card board-meta">
        Canvas and River map live timestamped placements as public C&amp;E Chains cite them. Switch to List or Edition to browse the sample feed, or build a C&amp;E Chain in Studio.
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
        <span><ChainParts.count
          value={length(@item.chains)}
          one="public C&E chain"
          many="public C&E chains"
        /></span>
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
  attr :replies, :list, default: []
  attr :link_to_take, :boolean, default: true

  def post(assigns) do
    ~H"""
    <article class={["board-card board-post", @post.kind == :critique && "board-post--critique"]}>
      <header class="board-card__byline">
        <span class="showcase-monogram" aria-hidden="true">{@post.initials}</span>
        <strong>{@post.author_display_name}</strong>
        <span class="showcase-specialty">{@post.kind |> Atom.to_string() |> AutotakeParts.label()}</span>
        <span :if={@replies != []} class="board-meta">
          · {length(@replies)} {if length(@replies) == 1, do: "reply", else: "replies"}
        </span>
      </header>
      <h3 :if={@post.subject} class="board-thread__subject">{@post.subject}</h3>
      <AutotakeParts.post_content text={@post.content} />
      <div class="board-tags">
        <span :if={@post.metric} class="showcase-metric">{@post.metric}</span>
        <a
          :if={@link_to_take and @post.take}
          class="board-tag showcase-reference"
          href={"/board#sample-take-#{@post.take.id}"}
        >Take: {@post.take.title}</a>
        <a
          :for={extra <- if(@link_to_take, do: @post.extra_takes, else: [])}
          class="board-tag showcase-reference"
          href={"/board#sample-take-#{extra.id}"}
        >Take: {extra.title}</a>
        <a
          :for={chain <- @post.chains}
          class="board-tag board-tag--chain"
          href={"/explore#sample-chain-#{chain.key}"}
        >C&amp;E Chain: {chain.title}</a>
      </div>
      <ol :if={@replies != []} class="board-thread__replies" aria-label="Thread replies">
        <li :for={reply <- @replies} class="board-reply">
          <div class="board-card__byline">
            <span class="showcase-monogram" aria-hidden="true">{reply.initials}</span>
            <strong>{reply.author_display_name}</strong>
            <span class="showcase-specialty">{reply.kind |> Atom.to_string() |> AutotakeParts.label()}</span>
          </div>
          <AutotakeParts.post_content text={reply.content} />
          <div :if={reply.metric} class="board-tags">
            <span class="showcase-metric">{reply.metric}</span>
          </div>
        </li>
      </ol>
    </article>
    """
  end
end
