defmodule ChainagentWeb.Components.ChainParts do
  @moduledoc """
  The pieces every chain page draws (`Chainagent.Research`): a chain as one tile,
  the Far view of `docs/product.md`, with the chains attached to it counted by
  stance (`standing/1`), and its Timeline, the dated planes in date order with
  the undated nodes last.

  The Timeline draws a chain as the site holds it now, or as one of its revisions
  recorded it (`from_revision/2`), the same way. Each node and each link sits at
  its own anchor, `node-<id>` and `link-<id>`, after the timeline's `prefix`.
  Each source in it opens its own page, says whether the site could read it
  (`source_state/1`) and shows Jev's label for it (`lake_label/1`): pressing or
  resting on the label opens its reason and what the labels mean.
  """

  use Phoenix.Component
  use ChainagentWeb, :verified_routes

  alias Chainagent.Research.{Market, MarketPrice}
  alias ChainagentWeb.Components.Shell
  alias ChainagentWeb.FormErrors
  alias Regent.{Icons, Primitives}

  @kinds %{evidence: "Evidence", point: "Point", chain: "C&E Chain", series: "Series"}

  @kind_names %{
    "evidence" => :evidence,
    "point" => :point,
    "chain" => :chain,
    "series" => :series
  }

  # The relations a person chooses for a link. A Series' link to the point it
  # bears on (`bears_on`) is never chosen: it says the Series' reading.
  @relations [:led_to, :supports, :contradicts, :related]
  @relation_names Map.new([:bears_on | @relations], &{Atom.to_string(&1), &1})

  # Each relation as the node it leaves says it, then as the node it reaches does.
  @relation_words %{
    led_to: {"Led to", "Because of"},
    supports: {"Supports", "Supported by"},
    contradicts: {"Contradicts", "Contradicted by"},
    related: {"Related", "Related"}
  }

  # A Series' reading (`Chainagent.Research.Series`) as its lists say it, and as
  # its link says it from the Series, then from the point it bears on.
  @readings %{
    supports: {"Supports", "Supported by"},
    disputes: {"Disputes", "Disputed by"},
    neither: {"Neither", "Neither"}
  }

  # Which way a rise in a Series' market reads, as a person chooses it.
  @rises [supports: "Supports", disputes: "Disputes"]
  @rise_names %{"supports" => :supports, "disputes" => :disputes}

  @refusals %{
    led_to_backward: "A cause can’t come after its effect.",
    led_to_loop: "That would make a loop.",
    reference_cycle: "That C&E Chain already leads back here.",
    unsupported_point: "Each point needs supporting evidence.",
    private_reference: "Publish the C&E Chains it refers to first.",
    not_in_chain: "Both ends must be in this C&E Chain.",
    series_link: "A Series links only to a point.",
    not_evidence: "Only evidence has sources.",
    last_citation: "Evidence keeps one source at least.",
    same_chain: "A C&E Chain can’t be attached to itself.",
    not_public: "Both C&E Chains must be public.",
    empty_chain: "Add a node to your C&E Chain first.",
    already_public: "This C&E Chain is public already.",
    already_private: "This C&E Chain is private already.",
    public_good_locked: "This C&E Chain is a public good and always stays public."
  }

  # Each stance an attached chain takes on the claim, as a person chooses it.
  @stances [supports: "Supports", disputes: "Disputes", none: "Neither"]
  @bearings [supports: "For", contradicts: "Against", neither: "Neither"]

  # Whether the site could read a source's page (`Chainagent.Research.Source`),
  # its tone, and why not in plain words.
  @source_states %{
    link_supplied: {"Link supplied", "neutral"},
    retrieved: {"Retrieved", "success"},
    unavailable: {"Unavailable", "warning"}
  }

  # Jev's label for a Lake item (`Chainagent.Research.LakeLabels`): its word, its
  # mark and its tone, so the three are told apart by shape and word as well as
  # by colour.
  @lake_labels [
    hype: {"Hype", "megaphone", "neutral"},
    fact: {"Fact", "ruler", "info"},
    signal: {"Signal", "radio-tower", "warning"}
  ]

  # Jev's one reason for each label (`Chainagent.Research.LakeLabels`), what it
  # was read from, and the words for an item with no label, which is never a
  # fourth label.
  @label_reasons %{
    promotion: "Promotion",
    repetition: "Repeats earlier news",
    opinion: "Opinion without new facts",
    event: "Reports an event",
    measurement: "Reports a measurement",
    official_record: "Official record",
    early_sign: "Early sign of change",
    market_move: "Market move",
    stated_plan: "Stated plan"
  }
  @label_bases %{page: "The page", feed: "The feed", supplied: "The link as given"}
  @date_sources %{
    supplied: "Supplied with the link",
    feed: "Feed entry",
    meta: "Page metadata",
    jsonld: "Structured data (JSON-LD)",
    time: "Page timestamp",
    url: "Link path",
    unknown: "Unknown"
  }
  @label_states %{waiting: "Waiting", unlabelled: "Unlabelled", private: "Private"}
  @label_meaning "Fact means it reads as a report of fact, not that it has been checked. Signal is a reading, not a forecast."

  @unread_reasons %{
    not_secure: "Only secure links are read.",
    private_address: "The link leads to a private network.",
    not_found: "The site has no page at this link.",
    refused: "The site turned the visit away.",
    site_error: "The site had a problem answering.",
    timed_out: "The site took too long to answer.",
    unreachable: "The site couldn’t be reached.",
    not_a_page: "The link is a file, not a page.",
    too_large: "The page is too large to read.",
    too_many_redirects: "The link sends visitors on too many times.",
    unreadable: "The page couldn’t be read."
  }

  @doc "The relations a link takes, in the order a person chooses from them."
  def relations, do: Enum.map(@relations, &{elem(@relation_words[&1], 0), &1})

  @doc "The links a chain's page turns off and on: each relation, then the Series' links."
  def toggles, do: relations() ++ [{"Series", :bears_on}]

  @doc "Which way a Series' rise reads, as `Regent.Primitives.segmented/1` options."
  def rises,
    do: for({rise, label} <- @rises, do: %{value: Atom.to_string(rise), label: label})

  @doc "The stances an attachment takes, as `Regent.Primitives.segmented/1` options."
  def stances,
    do: for({stance, label} <- @stances, do: %{value: Atom.to_string(stance), label: label})

  @doc "The bearings a keep for a chain takes, as `Regent.Primitives.segmented/1` options."
  def bearings,
    do: for({bearing, label} <- @bearings, do: %{value: Atom.to_string(bearing), label: label})

  attr :id, :string, required: true
  attr :chain, :map, required: true, doc: "with `first_on`, `last_on` and `source_count` loaded"
  attr :href, :string, required: true
  slot :meta, doc: "more of the line under the title, such as its owner"
  slot :actions, doc: "the reader's own controls for it, under that line"

  @doc "A chain as one tile: its claim, its title, the dates its nodes span and its sources."
  def tile(assigns) do
    ~H"""
    <article id={@id} class="chain-tile">
      <.link navigate={@href} class="chain-tile__claim">{@chain.claim}</.link>
      <p class="chain-tile__title">{@chain.title}</p>
      <p class="chain-tile__meta">
        <span>{span(@chain.first_on, @chain.last_on)}</span>
        <span><.count value={@chain.source_count} one="source" many="sources" /></span>
        {render_slot(@meta)}
      </p>
      <div :if={@actions != []} class="chain-tile__actions">{render_slot(@actions)}</div>
    </article>
    """
  end

  attr :id, :string, required: true
  attr :chain, :map, required: true, doc: "with `supporting_count` and `disputing_count` loaded"

  @doc "How many chains attached to a chain support its claim and dispute it; none at zero."
  def standing(assigns) do
    ~H"""
    <span :if={@chain.supporting_count > 0} id={"#{@id}-supporting"}>
      Supporting <Primitives.figure value={ChainagentWeb.Format.int(@chain.supporting_count)} />
    </span>
    <span :if={@chain.disputing_count > 0} id={"#{@id}-disputing"}>
      Disputing <Primitives.figure value={ChainagentWeb.Format.int(@chain.disputing_count)} />
    </span>
    """
  end

  attr :navigate, :string, required: true
  attr :variant, :string, default: "secondary", values: ~w(primary secondary quiet)
  attr :rest, :global
  slot :inner_block, required: true

  @doc "A step to another page that wears a button's look (`Regent.Primitives.button`)."
  def link_button(assigns) do
    ~H"""
    <.link navigate={@navigate} class={["rg-button", "rg-button--#{@variant}"]} {@rest}>
      <span class="rg-button__label">{render_slot(@inner_block)}</span>
    </.link>
    """
  end

  attr :id, :string, required: true
  attr :person, :map, required: true, doc: "the chain's `owner_person`"

  @doc "Who owns a chain, for the line under its title."
  def owner(assigns) do
    ~H"""
    <span class="chain-owner"><Shell.person_name id={@id} person={@person} /></span>
    """
  end

  attr :id, :string, required: true
  attr :chains, :list, required: true, doc: "each with its tile's fields and its citing `nodes`"
  attr :private, :boolean, default: false, doc: "whether they are the reader's private chains"

  @doc """
  The chains citing a source as Explore's tiles, each with the nodes that cite it
  (`Chainagent.Research.Node.citing/1`), every one opening in its chain.
  """
  def citing_tiles(assigns) do
    ~H"""
    <ul id={@id} class="chain-tiles">
      <li :for={chain <- @chains}>
        <.tile id={"#{@id}-#{chain.id}"} chain={chain} href={~p"/chains/#{chain.id}"}>
          <:meta>
            <.owner id={"#{@id}-#{chain.id}-owner"} person={chain.owner_person} />
            <.standing id={"#{@id}-#{chain.id}"} chain={chain} />
            <Primitives.status :if={@private}>Draft</Primitives.status>
          </:meta>
          <:actions>
            <span class="chain-cited">
              <span class="chain-cited__label">Cited in</span>
              <.link
                :for={node <- chain.nodes}
                id={"#{@id}-#{chain.id}-node-#{node.id}"}
                navigate={~p"/chains/#{chain.id}?#{[node: node.id]}"}
              >
                {node.title}
              </.link>
            </span>
            <ChainagentWeb.Components.AgentCopy.controls
              :if={!@private}
              id={"#{@id}-copy-#{chain.id}"}
              kind={:chain}
              record={chain}
            />
          </:actions>
        </.tile>
      </li>
    </ul>
    """
  end

  attr :id, :string, required: true

  @doc "The line a private chain shows its owner on its page and in its editor: where it is kept, and who may read it."
  def private_notice(assigns) do
    ~H"""
    <p id={@id} class="chain-private">
      <Icons.icon name="lock" />
      <span>
        Unpublished draft. Stored on Chainagent, and readable by the people who run it. Keep secrets with your agent.
      </span>
    </p>
    """
  end

  attr :value, :integer, required: true
  attr :one, :string, required: true
  attr :many, :string, required: true

  @doc "A count and the word for what it counts."
  def count(assigns) do
    ~H"""
    <Primitives.figure value={ChainagentWeb.Format.int(@value)} /> {if @value == 1,
      do: @one,
      else: @many}
    """
  end

  attr :id, :string, required: true
  attr :field, Phoenix.HTML.FormField, required: true, doc: "a node form's `importance`"

  @doc """
  How much a node matters, 1 to 5, as a labelled field holding `importance_slider/1`.
  """
  def importance(assigns) do
    ~H"""
    <Primitives.field
      :let={field}
      id={@id}
      label="Importance"
      class="importance"
      errors={FormErrors.messages(@field)}
    >
      <div class="importance__row">
        <.importance_slider
          id={field.id}
          name={@field.name}
          value={@field.value}
          aria-invalid={field.aria_invalid}
          aria-describedby={field.described_by}
        />
      </div>
    </Primitives.field>
    """
  end

  attr :id, :string, required: true, doc: "the input's id"
  attr :name, :string, required: true
  attr :value, :any, required: true, doc: "1 to 5"
  attr :class, :string, default: nil, doc: "the page's own class on the input, for its layout"
  attr :rest, :global

  @doc """
  The Importance slider, 1 to 5, and its number beside it: the input and the
  number, with no wrapper. The track is filled up to the thumb.
  """
  def importance_slider(assigns) do
    ~H"""
    <input
      id={@id}
      class={["importance__input", @class]}
      type="range"
      min="1"
      max="5"
      step="1"
      name={@name}
      value={@value}
      style={importance_fill(@value)}
      {@rest}
    />
    <output class="importance__value" for={@id}>{@value}</output>
    """
  end

  defp importance_fill(value) when value in 1..5, do: "--fill: #{(value - 1) * 25}%"
  defp importance_fill(_value), do: nil

  attr :id, :string, required: true
  attr :prefix, :string, default: "", doc: "what each node's and link's anchor starts with"

  attr :planes, :list,
    required: true,
    doc: "`%{on, node_ids}`, as `Chainagent.Research.Graph.planes/1` gives them"

  attr :nodes, :map, required: true, doc: "each node by its id, with its citations' sources"
  attr :links, :list, required: true

  attr :select, :any,
    default: nil,
    doc: "the address that opens a node in the inspector, given its id; nil for none"

  attr :selected, :string, default: nil, doc: "the id of the node open in the inspector"
  attr :hidden, :list, default: [], doc: "the relations whose links the reader turned off"

  attr :prices, :map,
    default: nil,
    doc:
      "the tied market's `%{outcome, days}`, its last price by day (`Chainagent.Research.MarketPrice.closes/1`); nil for none"

  slot :reference, doc: "what a chain node shows of the chain it refers to, given the node"

  @doc """
  A chain's Timeline: its dated planes in date order, then its undated nodes.
  With `prices`, each dated plane the market has a price for shows its outcome's
  last price that day; an undated one shows none.
  """
  def timeline(assigns) do
    ~H"""
    <ol id={@id} class="chain-planes">
      <li :for={plane <- @planes} class="chain-plane">
        <div class="chain-plane__when">
          <h3 class="chain-plane__date">{plane_name(plane.on)}</h3>
          <.plane_price
            :if={@prices && plane.on && @prices.days[plane.on]}
            id={"#{@id}-price-#{Date.to_iso8601(plane.on)}"}
            outcome={@prices.outcome}
            unit={Map.get(@prices, :unit) || :percent}
            price={@prices.days[plane.on]}
          />
        </div>
        <ol class="chain-nodes">
          <.node_card
            :for={node_id <- plane.node_ids}
            node={Map.fetch!(@nodes, node_id)}
            nodes={@nodes}
            links={@links}
            prefix={@prefix}
            select={@select}
            selected={@selected}
            hidden={@hidden}
            reference={@reference}
          />
        </ol>
      </li>
    </ol>
    """
  end

  attr :id, :string, required: true
  attr :market, :map, required: true, doc: "a market with its `latest_price` and `latest_hour`"

  @doc """
  A market as a chain shows it: its name, opening its own page, its outcome's
  latest price and the hour it was read, its state when it is no longer read
  hourly, and its venue, a link to the market there.
  """
  def market(assigns) do
    ~H"""
    <div id={@id} class="chain-market">
      <.link navigate={~p"/markets/#{@market.id}"} class="chain-market__name">
        {@market.name}
      </.link>
      <p class="chain-market__price">
        <span class="chain-market__outcome">{@market.outcome}</span>
        <Primitives.figure
          :if={@market.latest_price}
          id={"#{@id}-price"}
          value={MarketPrice.figure(@market.latest_price, @market.unit || :percent)}
        />
        <span :if={@market.latest_hour} class="chain-market__note">
          {MarketPrice.hour(@market.latest_hour)}
        </span>
        <span :if={!@market.latest_price} class="chain-market__note">No price yet</span>
        <Primitives.status :if={@market.state != :active}>
          {Market.state_name(@market.state)}
        </Primitives.status>
      </p>
      <a
        id={"#{@id}-venue"}
        href={@market.url}
        class="chain-market__venue"
        target="_blank"
        rel="noopener noreferrer"
      >
        {Market.venue_name(@market.venue)}<Icons.icon name="arrow-up-right" />
      </a>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :outcome, :string, required: true
  attr :unit, :atom, default: :percent
  attr :price, :map, required: true, doc: "a `Chainagent.Research.MarketPrice`"

  defp plane_price(assigns) do
    ~H"""
    <p id={@id} class="chain-plane__price" title={MarketPrice.hour(@price.hour)}>
      <span>{@outcome}</span> <Primitives.figure value={MarketPrice.figure(@price.price, @unit)} />
    </p>
    """
  end

  attr :id, :string, required: true
  attr :market, :map, required: true, doc: "the tied market"

  attr :days, :map,
    required: true,
    doc:
      "its last price by day over the chain's dates (`Chainagent.Research.MarketPrice.closes/1`)"

  attr :marked, :list, default: [], doc: "the days the chain's dated planes stand on"

  @doc """
  The tied market's price over the chain's dates, as a line heading the
  Timeline: its outcome's last price each day, the chain's dated days marked on
  it, the first and last figures under it, and its venue, a link to the market
  there. Drawn only for two days or more; the line is a picture, and its words
  say what it shows.
  """
  def sparkline(assigns) do
    unit = Map.get(assigns.market, :unit) || :percent
    points = assigns.days |> Enum.sort_by(&elem(&1, 0), Date) |> Enum.map(&elem(&1, 1))
    {first, last} = {List.first(points), List.last(points)}
    {lo, hi} = points |> Enum.map(&Decimal.to_float(&1.price)) |> Enum.min_max()

    {lo, hi} =
      cond do
        hi - lo < 2 and unit == :percent -> {max(lo - 1, 0.0), min(hi + 1, 100.0)}
        hi - lo < 2 -> {max(lo - 1, 0.0), hi + 1}
        true -> {lo, hi}
      end

    {d0, d1} = {DateTime.to_date(first.hour), DateTime.to_date(last.hour)}
    span = max(Date.diff(d1, d0), 1)
    x = fn day -> Float.round(Date.diff(day, d0) / span * 100, 2) end

    y = fn price ->
      Float.round(2 + (hi - Decimal.to_float(price)) / max(hi - lo, 0.0001) * 20, 2)
    end

    assigns =
      assign(assigns,
        unit: unit,
        first: first,
        last: last,
        d:
          points
          |> Enum.with_index()
          |> Enum.map_join(" ", fn {p, i} ->
            "#{if i == 0, do: "M", else: "L"}#{x.(DateTime.to_date(p.hour))} #{y.(p.price)}"
          end),
        ticks:
          for(day <- assigns.marked, Map.has_key?(assigns.days, day), uniq: true, do: x.(day))
      )

    ~H"""
    <figure id={@id} class="chain-spark">
      <figcaption class="chain-spark__head">
        <span class="chain-spark__label">Price</span>
        <a
          id={"#{@id}-venue"}
          href={@market.url}
          class="chain-spark__venue"
          target="_blank"
          rel="noopener noreferrer"
        >
          {Market.venue_name(@market.venue)}
        </a>
      </figcaption>
      <svg
        class="chain-spark__plot"
        viewBox="0 0 100 24"
        preserveAspectRatio="none"
        role="img"
        aria-label={
          "#{@market.outcome} on #{Market.venue_name(@market.venue)}, " <>
            "#{MarketPrice.figure(@first.price, @unit)} on #{date(DateTime.to_date(@first.hour))} " <>
            "and #{MarketPrice.figure(@last.price, @unit)} on #{date(DateTime.to_date(@last.hour))}"
        }
      >
        <line
          :for={tick <- @ticks}
          class="chain-spark__tick"
          x1={tick}
          x2={tick}
          y1="0"
          y2="24"
          vector-effect="non-scaling-stroke"
        />
        <path class="chain-spark__line" d={@d} vector-effect="non-scaling-stroke" />
      </svg>
      <p class="chain-spark__ends" aria-hidden="true">
        <span>
          {date(DateTime.to_date(@first.hour))} · {@market.outcome}
          <Primitives.figure value={MarketPrice.figure(@first.price, @unit)} />
        </span>
        <span>
          {date(DateTime.to_date(@last.hour))} · {@market.outcome}
          <Primitives.figure value={MarketPrice.figure(@last.price, @unit)} />
        </span>
      </p>
    </figure>
    """
  end

  attr :node, :map, required: true
  attr :nodes, :map, required: true
  attr :links, :list, required: true
  attr :prefix, :string, required: true
  attr :select, :any, required: true
  attr :selected, :string, required: true
  attr :hidden, :list, required: true
  attr :reference, :list, required: true

  defp node_card(assigns) do
    ~H"""
    <li
      id={"#{@prefix}node-#{@node.id}"}
      class="chain-node"
      data-kind={@node.kind}
      data-selected={to_string(@selected == @node.id)}
    >
      <div class="chain-node__head">
        <Primitives.status class="chain-node__kind">{kind(@node.kind)}</Primitives.status>
        <.link :if={@select} patch={@select.(@node.id)} class="chain-node__title">
          {label(@node)}
        </.link>
        <span :if={!@select} class="chain-node__title">{label(@node)}</span>
      </div>
      <div :if={@node.kind == :chain} class="chain-node__reference">
        {render_slot(@reference, @node)}
      </div>
      <.series :if={@node.kind == :series} id={"#{@prefix}node-#{@node.id}"} node={@node} />
      <ChainagentWeb.Components.DeskParts.slice_card
        :if={@node.chart_slice}
        slice={@node.chart_slice}
      />
      <.sources :if={@node.kind == :evidence} citations={@node.citations} prefix={@prefix} />
      <p :if={@node.comment} class="chain-node__comment">{@node.comment}</p>
      <.links
        node={@node}
        nodes={@nodes}
        links={@links}
        prefix={@prefix}
        hidden={@hidden}
        anchored
      />
    </li>
    """
  end

  attr :node, :map, required: true
  attr :nodes, :map, required: true
  attr :links, :list, required: true
  attr :prefix, :string, default: ""
  attr :anchored, :boolean, default: false, doc: "whether each link leaving it sits at its anchor"
  attr :hidden, :list, default: [], doc: "the relations whose links the reader turned off"
  slot :link_actions, doc: "a link's own controls, given the link"

  @doc """
  A node's links, each to the node at its other end: those leaving it by their
  relation, then those reaching it, leaving out the relations turned off.
  """
  def links(assigns) do
    shown = Enum.reject(assigns.links, &(&1.relation in assigns.hidden))

    assigns =
      assign(assigns,
        leaving: Enum.filter(shown, &(&1.from_node_id == assigns.node.id)),
        reaching: Enum.filter(shown, &(&1.to_node_id == assigns.node.id))
      )

    ~H"""
    <ul :if={@leaving != [] or @reaching != []} class="chain-links">
      <li :for={link <- @leaving} id={@anchored && "#{@prefix}link-#{link.id}"} class="chain-link">
        <span class="chain-link__relation">{leaving(link, @nodes)}</span>
        <a href={"##{@prefix}node-#{link.to_node_id}"}>{label(Map.fetch!(@nodes, link.to_node_id))}</a>
        {render_slot(@link_actions, link)}
      </li>
      <li :for={link <- @reaching} class="chain-link">
        <span class="chain-link__relation">{reaching(link, @nodes)}</span>
        <a href={"##{@prefix}node-#{link.from_node_id}"}>
          {label(Map.fetch!(@nodes, link.from_node_id))}
        </a>
      </li>
    </ul>
    """
  end

  attr :id, :string, required: true
  attr :node, :map, required: true, doc: "a Series, with its `market` and `reading`"

  @doc """
  A Series in a list: its market's name and outcome, opening the market's page,
  then its reading's word, in the reading's colour, and the sentence of the move.
  """
  def series(assigns) do
    ~H"""
    <div class="chain-series">
      <.link
        id={"#{@id}-market"}
        navigate={~p"/markets/#{@node.market_id}"}
        class="chain-series__market"
      >
        {@node.market.name} · {@node.market.outcome}
      </.link>
      <p id={"#{@id}-reading"} class="chain-series__reading" data-reading={side(@node)}>
        <span :if={@node.reading} class="chain-series__side">{reading(@node)}</span>
        <span>{sentence(@node)}</span>
      </p>
    </div>
    """
  end

  attr :citations, :list, required: true
  attr :prefix, :string, required: true
  slot :source_actions, doc: "a source's own controls, given its citation"

  @doc """
  An evidence node's sources, and how many when there is more than one. Each opens
  its own page, links out with who published it (the site it is on when nobody
  named a publisher), and says whether the site could read it.
  """
  def sources(assigns) do
    ~H"""
    <div class="chain-sources">
      <p :if={length(@citations) > 1} class="chain-sources__count">
        <.count value={length(@citations)} one="source" many="sources" />
      </p>
      <ul class="chain-sources__list">
        <li :for={citation <- @citations} class="chain-source">
          <.link navigate={~p"/sources/#{citation.source.id}"} class="chain-source__title">
            {citation.source.title}
          </.link>
          <a
            href={citation.source.url}
            class="chain-source__note chain-source__out"
            target="_blank"
            rel="noopener noreferrer"
          >
            {publisher(citation.source)}<Icons.icon name="arrow-up-right" />
          </a>
          <span :if={citation.source.published_on} class="chain-source__note">
            {date(citation.source.published_on)}
          </span>
          <.source_state source={citation.source} />
          <.lake_label id={"#{@prefix}citation-#{citation.id}-label"} source={citation.source} />
          <Primitives.status :if={citation.first_hand} tone="info">First-hand</Primitives.status>
          <.quote_status citation={citation} />
          {render_slot(@source_actions, citation)}
          <blockquote
            :if={Map.get(citation, :quote)}
            class="chain-source__quote"
            data-quote-status={Map.get(citation, :quote_status)}
          >
            “{citation.quote}”
          </blockquote>
        </li>
      </ul>
    </div>
    """
  end

  attr :id, :string, default: nil
  attr :source, :map, required: true, doc: "with its `fetch_state`"

  @doc "Whether the site could read a source's page: Link supplied, Retrieved or Unavailable."
  def source_state(assigns) do
    {name, tone} = Map.fetch!(@source_states, assigns.source.fetch_state)
    assigns = assign(assigns, name: name, tone: tone)

    ~H"""
    <Primitives.status
      id={@id}
      class="chain-source__state"
      tone={@tone}
      data-fetch-state={@source.fetch_state}
    >
      {@name}
    </Primitives.status>
    """
  end

  attr :citation, :map, required: true

  # Older citations with no quote stay neutral; only a supplied quote checked and
  # not found on the source page reads "Unbacked".
  defp quote_status(%{citation: %{quote: quote, quote_status: :unbacked}} = assigns)
       when is_binary(quote) do
    ~H"""
    <Primitives.status class="chain-source__quote-status" tone="warning" data-quote-status="unbacked">
      Unbacked
    </Primitives.status>
    """
  end

  defp quote_status(%{citation: %{quote: quote, quote_status: :pending}} = assigns)
       when is_binary(quote) do
    ~H"""
    <Primitives.status class="chain-source__quote-status" tone="neutral" data-quote-status="pending">
      Checking quote
    </Primitives.status>
    """
  end

  defp quote_status(assigns), do: ~H""

  attr :id, :string, required: true
  attr :source, :map, required: true, doc: "with its `label`, `label_reason` and `label_state`"

  attr :states, :boolean,
    default: false,
    doc: "whether an item with no label says Waiting, Unlabelled or Private, rather than nothing"

  attr :reason, :boolean,
    default: false,
    doc: "whether the reason shows beside the label, not only once it is opened"

  @doc """
  Jev's label for a Lake item, Hype, Fact or Signal, each with its own mark.
  Pressing or resting on it opens its reason and what the labels mean. With
  `states`, an item with none says where it stands with Jev in plain words
  (`Chainagent.Research.Source` `label_state`), never as a label: Waiting,
  Unlabelled, or Private for an item outside the Lake, which Jev is never asked
  about.
  """
  def lake_label(%{source: %{label: nil}, states: false} = assigns), do: ~H""

  def lake_label(%{source: %{label: nil}} = assigns) do
    state = assigns.source.label_state
    assigns = assign(assigns, state: state, word: Map.fetch!(@label_states, state))

    ~H"""
    <span id={@id} class="lake-label-state" data-label-state={@state}>{@word}</span>
    """
  end

  def lake_label(assigns) do
    {name, icon, tone} = Keyword.fetch!(@lake_labels, assigns.source.label)
    why = label_reason(assigns.source.label_reason)
    hype = Map.get(assigns.source, :hype_score)
    fact = Map.get(assigns.source, :fact_score)
    signal = Map.get(assigns.source, :signal_score)
    scored? = is_integer(hype) and is_integer(fact) and is_integer(signal)
    suspect? = Map.get(assigns.source, :suspect_combo) == true

    assigns =
      assign(assigns,
        name: name,
        icon: icon,
        tone: tone,
        why: why,
        hype: hype,
        fact: fact,
        signal: signal,
        scored?: scored?,
        suspect?: suspect?
      )

    ~H"""
    <span class="lake-label-group">
      <Primitives.tip id={"#{@id}-about"} class="lake-label-tip">
        <:figure>
          <Primitives.status
            id={@id}
            class="lake-label"
            tone={@tone}
            data-label={@source.label}
            data-reason={@source.label_reason}
            data-suspect-combo={if @suspect?, do: "true"}
          >
            <Icons.icon name={@icon} />{@name}
          </Primitives.status>
        </:figure>
        <strong>{@why}.</strong>
        <span :if={@scored?}>
          Hype {@hype} · Fact {@fact} · Signal {@signal}.
        </span>
        {label_meaning()}
      </Primitives.tip>
      <Primitives.status
        :if={@suspect?}
        id={"#{@id}-suspect"}
        class="lake-label-suspect"
        tone="warning"
      >
        Needs check
      </Primitives.status>
      <span :if={@reason} id={"#{@id}-reason"} class="lake-label-reason">{@why}</span>
    </span>
    """
  end

  @doc "Where a source's publish date came from, in plain words."
  def date_source(source), do: Map.fetch!(@date_sources, source)

  @doc "Jev's label as `{word, mark, tone}`: Hype, Fact or Signal, its icon and its tone."
  def label_parts(label), do: Keyword.fetch!(@lake_labels, label)

  @doc "The word and mark an item wears for Jev's label, or for none yet."
  def label_mark(nil), do: {"No label", "circle-dashed"}

  def label_mark(label) do
    {word, icon, _tone} = label_parts(label)
    {word, icon}
  end

  @doc "Jev's reason for a label, in plain words."
  def label_reason(reason), do: Map.fetch!(@label_reasons, reason)

  @doc "What Jev read to give a label, in plain words."
  def label_basis(basis), do: Map.fetch!(@label_bases, basis)

  @doc "What the labels mean, the line shown wherever they are explained."
  def label_meaning, do: @label_meaning

  @doc "The labels a reader narrows the Lake to, as `Regent.Primitives.segmented/1` options."
  def lake_label_options,
    do: [
      %{value: "all", label: "All"}
      | for(
          {value, {name, _, _}} <- @lake_labels,
          do: %{value: Atom.to_string(value), label: name}
        )
    ]

  @doc "Why the site couldn't read a source's page, in plain words."
  def unread_reason(reason), do: Map.fetch!(@unread_reasons, reason)

  @doc "Who published a source, or the site it is on when nobody named a publisher."
  def publisher(%{publisher: nil, url: url}), do: URI.parse(url).host
  def publisher(%{publisher: publisher}), do: publisher

  @doc """
  Where a Lake item came from: the Stream that brought it, a market's large
  move, or a saved link.
  """
  def origin(%{stream: %{name: name}}), do: name
  def origin(%{market_id: id}) when is_binary(id), do: "Market"
  def origin(_item), do: "Saved link"

  @doc "The icon beside `origin/1`."
  def origin_icon(%{stream: %{}}), do: "rss"
  def origin_icon(%{market_id: id}) when is_binary(id), do: "chart-line"
  def origin_icon(_item), do: "link"

  @doc """
  A revision's chain as the Timeline and the canvas draw it, `%{planes, nodes,
  links}`, with each citation's source taken from `sources`, the ones the reader
  may read: a citation of a source since gone from the Lake, and not the reader's
  own, is left out (`Chainagent.Research.Source` `in_lake`). The nodes come on
  their dated planes the way `Chainagent.Research.Graph.planes/1` orders them, by
  the order the revision lists them in, which is the order the site learned of
  them. A chain node in it names the chain it refers to only by its id; a Series
  names its market by its id, and its reading is the page's to add.
  """
  def from_revision(%{"nodes" => nodes, "citations" => citations, "links" => links}, sources) do
    sources = Map.new(sources, &{&1.id, &1})
    cited = Enum.group_by(citations, & &1["node_id"])

    nodes =
      Enum.map(nodes, fn node ->
        %{
          id: node["id"],
          kind: Map.fetch!(@kind_names, node["kind"]),
          title: node["title"],
          comment: node["comment"],
          event_on: node["event_on"] && Date.from_iso8601!(node["event_on"]),
          referenced_chain_id: node["referenced_chain_id"],
          market_id: node["market_id"],
          rise: node["rise"] && Map.fetch!(@rise_names, node["rise"]),
          citations:
            for citation <- Map.get(cited, node["id"], []),
                {:ok, source} <- [Map.fetch(sources, citation["source_id"])] do
              %{
                id: citation["id"],
                first_hand: citation["first_hand"],
                quote: citation["quote"],
                quote_status: nil,
                quote_checked_at: nil,
                source: source
              }
            end
        }
      end)

    planes =
      nodes
      |> Enum.sort_by(&{is_nil(&1.event_on), &1.event_on && Date.to_iso8601(&1.event_on)})
      |> Enum.chunk_by(& &1.event_on)
      |> Enum.map(fn [first | _] = plane ->
        %{on: first.event_on, node_ids: Enum.map(plane, & &1.id)}
      end)

    links =
      Enum.map(links, fn link ->
        %{
          id: link["id"],
          from_node_id: link["from_node_id"],
          to_node_id: link["to_node_id"],
          relation: Map.fetch!(@relation_names, link["relation"])
        }
      end)

    %{planes: planes, nodes: Map.new(nodes, &{&1.id, &1}), links: links}
  end

  @doc "The sources a revision cites, by id, for `Chainagent.Research.list_sources/1`."
  def cited_sources(%{"citations" => citations}),
    do: citations |> Enum.map(& &1["source_id"]) |> Enum.uniq()

  @doc """
  What a node is called wherever another part of the page names it: its title; for
  a chain node, the title of the chain it refers to, or that it is not available
  to this reader; inside a revision, where that chain is not read, "Chain".
  """
  def label(%{kind: :chain, referenced_chain: %{title: title}}), do: title
  def label(%{kind: :chain, referenced_chain: nil}), do: "Not available"
  def label(%{kind: :chain}), do: "C&E Chain"
  def label(%{title: title}), do: title

  @doc "What a page says when a change meets a newer revision of the chain."
  def conflict, do: "Changed elsewhere and reloaded. Try again."

  @doc """
  What a page says when one of the chain's rules refuses a change
  (`Chainagent.Research.Refused`), or nil for a code it has no words for.
  """
  def refusal(code), do: Map.get(@refusals, code)

  @doc "A stance in a person's words: Supports, Disputes or Neither."
  def stance(stance), do: Keyword.fetch!(@stances, stance)

  @doc "A keep's bearing on its chain's claim in a person's words: For, Against or Neither."
  def bearing(bearing), do: Keyword.fetch!(@bearings, bearing)

  def kind(kind), do: Map.fetch!(@kinds, kind)

  @doc """
  A link's word as the node it leaves says it, among `nodes` by id: its
  relation's, or for a Series' link, the Series' reading.
  """
  def leaving(link, nodes), do: elem(link_words(link, nodes), 0)

  @doc "A link's word as the node it reaches says it (`leaving/2`)."
  def reaching(link, nodes), do: elem(link_words(link, nodes), 1)

  defp link_words(%{relation: :bears_on, from_node_id: id}, nodes),
    do: Map.fetch!(@readings, side(Map.fetch!(nodes, id)))

  defp link_words(%{relation: relation}, _nodes), do: Map.fetch!(@relation_words, relation)

  @doc "Which way a Series reads now: its reading's side, or neither with no price to compare."
  def side(%{reading: %{side: side}}), do: side
  def side(%{reading: nil}), do: :neither

  @doc "A Series' reading in a person's words: Supports, Disputes or Neither."
  def reading(node), do: elem(Map.fetch!(@readings, side(node)), 0)

  @doc "A Series' rise in a person's words: Supports or Disputes."
  def rise(rise), do: Keyword.fetch!(@rises, rise)

  @doc """
  A Series' move as every page says it: its market's latest price, how far it
  moved since the start day, to one place, and that day, such as "41.5%, up 6.2
  since 3 Nov"; with no price to compare, "No price yet".
  """
  def sentence(%{reading: nil} = node), do: figures(node)
  def sentence(%{event_on: day} = node), do: "#{figures(node)} since #{short_date(day)}"

  @doc """
  A Series' latest price and its move, for a card that already stands on its
  start day, such as "41.5%, up 6.2"; with no price to compare, "No price yet".
  """
  def figures(%{reading: nil}), do: "No price yet"

  def figures(%{reading: reading} = node) do
    unit = (Map.get(node, :market) && Map.get(node.market, :unit)) || :percent
    "#{MarketPrice.figure(reading.latest_price, unit)}, #{move(reading)}"
  end

  @doc ~s(A reading's move to one place: "up 6.2", "down 6.2", or "flat".)
  def move(%{move: move}) do
    move = Decimal.round(move, 1)

    case Decimal.compare(move, 0) do
      :gt -> "up #{Decimal.to_string(move, :normal)}"
      :lt -> "down #{move |> Decimal.abs() |> Decimal.to_string(:normal)}"
      :eq -> "flat"
    end
  end

  @doc "A day as every chain page writes one, such as 3 Mar 2024."
  def date(%Date{} = date), do: Calendar.strftime(date, "%-d %b %Y")

  @doc "A day inside a sentence, such as 3 Nov."
  def short_date(%Date{} = date), do: Calendar.strftime(date, "%-d %b")

  @doc "The days a chain's dated nodes span, or that it has none."
  def span(nil, nil), do: "Undated"
  def span(day, day), do: date(day)
  def span(first, last), do: "#{date(first)} – #{date(last)}"

  def plane_name(nil), do: "Undated"
  def plane_name(day), do: date(day)
end
