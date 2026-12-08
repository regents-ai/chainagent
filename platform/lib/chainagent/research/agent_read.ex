defmodule Chainagent.Research.AgentRead do
  @moduledoc """
  The chain reads every agent surface answers, the same on each:

  - `:public_chains`: `%{chains: [tile], pagination}`, the public chains, most
    recently published first, read as a signed-out reader reads them;
  - `:my_chains`: the same for the chains of the person the agent is paired with,
    private ones included, most recently changed first;
  - `:read_chain`: `%{chain: chain}`, one chain the agent may read, with its
    nodes, their sources, its links, its spine and its newest five items for
    and against its claim (`for`, `against`), each a page as `:chain_bearings`
    answers it;
  - `:chain_bearings`: `%{bearing, items: [%{item, node_id, kept_at}],
    pagination}`, a chain's items that support (`supports`) or contradict
    (`contradicts`) its claim, newest kept first: those placed on it while it
    is public, and for its owner's agents those kept for it and not placed yet
    too, with no `node_id` (`Chainagent.Research.Keep` `:bearing_on`);
  - `:chain_revisions`: `%{revisions: [revision], pagination}`, newest first;
  - `:find_by_link`: `%{url, source, chains: [tile], pagination}`, the source
    already here under the link, in its one spelling, and the public chains
    citing it; `source` is nil and `chains` empty when the reader may not read
    it or nobody has cited it;
  - `:read_source`: `%{source, chains: [tile], pagination}`, one source by its id
    and the public chains citing it, read as a signed-out reader reads them; no
    source with that id the reader may read is `source_not_found`;
  - `:lake`: `%{slice, counts, items: [item], pagination}`, the items that
    arrived in an hour or a day (`slice`: `size`, `starts_at`, `ends_at`), newest
    first, optionally of one label or Stream, with how many arrived and how many
    of each label (`counts`: `arrived`, `hype`, `fact`, `signal`) for the slice
    and Stream; each item is a source with when it arrived, its Stream and how
    many public chains cite it;
  - `:feed`: `%{slice, items: [%{item, people_count, chain_count,
    last_placed_at, chains}], pagination}`, the items placed on public chains in
    an hour, a day or a week, the ones the most people placed first (each person
    once, however many chains or agents they have), then the most recent
    placement, each with how many public chains placed it then and at most three
    of them as tiles; a chain counts from when it was published, and a private
    chain is never counted or shown;
  - `:chain_attachments`: `%{counts, attachments: [attachment], pagination}`,
    the chains attached to a public chain, newest first, optionally of one
    `stance`, with how many there are of each stance (`counts`, `supports`,
    `disputes` and `none`), leaving out those answering an earlier claim and
    those its owner hid, read as a signed-out reader reads them;
  - `:chain_attached_to`: `%{attachments: [attachment], pagination}`, the
    chains a public chain is attached to, newest first, read the same way;
  - `:my_attachments`: the same for the attachments of the agent's person;
  - `:my_keeps`: `%{keeps: [keep], pagination}`, the keeps of the agent's
    person, newest first, optionally of one review `state`, each with its item;
  - `:look_up`: `%{events: [%{title, on, url, page_title, publisher}], streams:
    [%{name, slug, outcome, url, listed}]}`, what some words find for one of
    the person's chains (`Chainagent.Research.Lookup`), spending one of the
    person's lookups: dated events on the web, each with the page reporting it,
    and open Polymarket markets, each saying whether the site lists it. Someone
    else's chain is `not_chain_owner`, a lookup past the person's allowance
    `too_many_requests` with `retry_after`, and a search that could not be
    reached `lookup_unavailable`;
  - `:markets`: `%{markets: [market]}`, every market a chain may be tied to, by
    name;
  - `:market`: `%{market, prices: [%{hour, price}]}`, one market and its hourly
    prices over the UTC days from `from` to `to` (the 30 days to today when left
    out, at most 90), oldest first;
  - `:changes`: `%{entries: [entry], pagination}`, the change stream
    (`Chainagent.Research.LakeChange`) after the cursor given, oldest first, up
    to 50 a page: each entry's `cursor`, `kind` (`arrived`, `labelled` or
    `steered`), when it was recorded (`at`), its `item` as it stands now and, for
    `steered`, the person's `keep` as it stands now. `next_cursor` is the last
    entry's cursor, or the one given when there are none yet, so the agent
    resumes from it; `has_more` says whether to read again now. Each read marks
    when the agent last synced (`Chainagent.Agents.Agent` `synced_at`).

  A keep carries its id, its item's `source_id`, its `chain_id` (nil when
  loose), its `bearing` on that chain's claim (`supports`, `contradicts` or
  `neither`; nil when loose), its `node_id` once placed, its private `reason`, its review `state`
  (`kept`, `approved` or `removed`), the agent that kept it and when it was kept
  and last changed. Only the agent's own person's keeps are ever read.

  A market carries its `venue` (`polymarket`), its question (`name`), its `url`
  at the venue, the `outcome` whose price it follows, its `unit` (`percent`:
  the probability the venue gives that outcome, 0 to 100), its `state`
  (`active`, `paused`, `ended` or `removed`), when it ends (`ends_at`), its
  `latest_price` (a decimal string) and the hour it stood then (`latest_hour`).
  A chain read carries the market it is tied to (`market`, or nil) and each
  dated node the market's last price that day (`market_price`: `%{price,
  hour}`, or nil). A price is the venue's, read hourly: context for a claim,
  never advice.

  Every node carries `series`, nil unless it is a Series: its `market`, its
  start day (`start_on`), its `rise` (`supports` or `disputes`), the market's
  price at the end of the start day (`start_price`, `start_hour`) and now
  (`latest_price`, `latest_hour`), the `move` between them in percentage
  points, and what that move reads as for the chain's claim (`reading`:
  `supports`, `disputes` or `neither`) and how strongly (`strength`, 0 to 5),
  worked out on every read (`Chainagent.Research.Series`). The five price
  fields are nil, the reading `neither` and the strength 0, when the market has
  no price to compare.

  A source carries whether the site has read its page (`fetch_state`:
  `link_supplied`, `retrieved` or `unavailable`), when (`read_at`), why not
  (`unavailable_reason`), the page's `excerpt`, the feed's `summary` and
  `published_at` for an item a Stream brought, and Jev's `label` (`hype`, `fact`
  or `signal`) with its one `label_reason`, the question's `label_version`, what
  it was read from (`label_basis`: `page`, `feed` or `supplied`), `label_model`
  and `labelled_at`; `label_state` is `labelled`, `unlabelled` once Jev answered
  with no label, `waiting` for an item in the Lake until Jev labels it, or
  `private` for one outside the Lake, which Jev is never asked about
  (`Chainagent.Research.Source` `label_state`).

  A source is read only while it is in the Lake, or is the reader's own: one a
  chain of their person's cites, or one their person kept
  (`Chainagent.Research.Source` `in_lake`). The Lake and the Feed list and count
  the Lake alone, as a signed-out reader reads them.

  `pagination` is `%{has_more, next_cursor}`. A chain the agent may not read is
  `chain_not_found`, whoever owns it. A node referring to a chain the reader may
  not read keeps the referenced chain's id and shows `referenced_chain: nil`.
  A tile's `supporting_count` and `disputing_count` count the chains attached to
  it supporting or disputing its claim as it stands (`claim_revision`), and not
  hidden. An attachment carries the `claim_revision` it answers, whether that is
  an earlier claim (`earlier_claim`) and whether the target's owner hid it
  (`hidden`); it is seen only while both its chains are public
  (`Chainagent.Research.Attachment`).
  """

  use Ash.Resource.Actions.Implementation

  alias Ash.Error.Changes.InvalidArgument
  alias Chainagent.Actors.Agent
  alias Chainagent.{Agents, Research}

  alias Chainagent.Research.{
    AgentRefused,
    Chain,
    Lake,
    Market,
    MarketPrice,
    Slice,
    Source,
    SourceUrl
  }

  @tile [:first_on, :last_on, :source_count, :owner_person, :supporting_count, :disputing_count]
  @attachment [:earlier_claim, attached_chain: @tile, target_chain: @tile]
  @counts [:supporting_count, :disputing_count, :other_count]
  # The items for and against a chain's claim it is read with.
  @bearings 5
  @market [:latest_price, :latest_hour]
  # The days of a market's prices one read spans, at most and when left out.
  @most_days 90
  @default_days 30

  # The reads of a person's own: an agent reads them only for its person.
  @own [:my_chains, :my_attachments, :my_keeps, :changes, :look_up]

  @impl true
  def run(input, opts, context), do: read(Keyword.fetch!(opts, :read), input.arguments, context)

  # The public reads read as a signed-out reader, so every surface answers the
  # same page for the same input.
  defp read(:public_chains, args, _context) do
    with {:ok, page} <- page(args, &Research.list_public_chains(page: &1, load: @tile)),
         do: {:ok, chains_page(page)}
  end

  defp read(:my_chains, args, %{actor: %Agent{pairing: :active} = actor}) do
    with {:ok, page} <-
           page(
             args,
             &Research.list_chains_by_owner(actor.human_account_id,
               page: &1,
               load: @tile,
               actor: actor
             )
           ),
         do: {:ok, chains_page(page)}
  end

  defp read(:my_attachments, args, %{actor: %Agent{pairing: :active} = actor}) do
    with {:ok, page} <-
           page(
             args,
             &Research.list_my_attachments(page: &1, load: @attachment, actor: actor)
           ),
         do: {:ok, attachments_page(page)}
  end

  defp read(:my_keeps, args, %{actor: %Agent{pairing: :active} = actor}) do
    with {:ok, page} <-
           page(
             args,
             &Research.list_my_keeps(Map.take(args, [:state]),
               page: &1,
               load: [:source],
               actor: actor
             )
           ) do
      {:ok,
       %{
         keeps: Enum.map(page.results, &Map.put(keep(&1), :item, source(&1.source))),
         pagination: pagination(page)
       }}
    end
  end

  # The stream's next page, and the agent's sweep marked for its person.
  defp read(:changes, args, %{actor: %Agent{pairing: :active} = actor}) do
    with {:ok, page} <- page(args, &Research.sweep_lake_changes(page: &1, actor: actor)),
         {:ok, agent} <- Agents.get_agent(actor.agent_id),
         {:ok, _agent} <- Agents.sync_agent(agent, actor: actor) do
      cursor =
        case List.last(page.results) do
          nil -> args[:after]
          last -> last.__metadata__.keyset
        end

      {:ok,
       %{
         entries: Enum.map(page.results, &entry/1),
         pagination: %{has_more: page.more?, next_cursor: cursor}
       }}
    end
  end

  defp read(:look_up, %{chain: id, words: words}, %{actor: %Agent{pairing: :active} = actor}) do
    with {:ok, chain} <- own_chain(id, actor),
         {:ok, found} <- look_up(chain, words, actor),
         do: {:ok, %{events: found.events, streams: Enum.map(found.streams, &stream/1)}}
  end

  defp read(own, _args, %{actor: %Agent{pairing: :none}}) when own in @own,
    do: refuse("agent_not_paired")

  defp read(own, _args, %{actor: %Agent{}}) when own in @own, do: refuse("person_not_here")

  defp read(:read_chain, %{chain: id}, %{actor: actor}) do
    with {:ok, %Chain{} = chain} <-
           Research.get_chain_for_display(id, load: @tile ++ [market: @market], actor: actor),
         {:ok, closes} <- closes(chain),
         {:ok, supporting} <- bearings(chain, :supports, %{limit: @bearings}, actor),
         {:ok, contradicting} <- bearings(chain, :contradicts, %{limit: @bearings}, actor) do
      {:ok, %{chain: Map.merge(chain(chain, closes), %{for: supporting, against: contradicting})}}
    else
      {:ok, nil} -> refuse("chain_not_found")
      {:error, error} -> {:error, error}
    end
  end

  defp read(:markets, _args, _context) do
    with {:ok, markets} <- Research.list_markets(),
         do: {:ok, %{markets: Enum.map(markets, &market/1)}}
  end

  defp read(:market, %{market: id} = args, _context) do
    with {:ok, {from, to}} <- days(args),
         {:ok, %Market{} = market} <- Research.get_market(id, load: @market),
         {:ok, prices} <-
           Research.list_market_prices(
             market.id,
             DateTime.new!(from, ~T[00:00:00]),
             DateTime.new!(Date.add(to, 1), ~T[00:00:00])
           ) do
      {:ok, %{market: market(market), prices: Enum.map(prices, &price(&1, market.unit))}}
    else
      {:ok, nil} -> refuse("market_not_found")
      {:error, error} -> {:error, error}
    end
  end

  defp read(:chain_bearings, %{chain: id, bearing: bearing} = args, %{actor: actor}) do
    case Research.get_chain(id, actor: actor) do
      {:ok, %Chain{} = chain} ->
        with {:ok, page} <- bearings(chain, bearing, args, actor),
             do: {:ok, Map.put(page, :bearing, bearing)}

      {:ok, nil} ->
        refuse("chain_not_found")

      {:error, error} ->
        {:error, error}
    end
  end

  defp read(:chain_revisions, %{chain: id} = args, %{actor: actor}) do
    with {:ok, %Chain{} = chain} <- Research.get_chain(id, actor: actor),
         {:ok, page} <- page(args, &Research.list_revisions(chain.id, page: &1, actor: actor)) do
      {:ok,
       %{
         revisions: Enum.map(page.results, &revision/1),
         pagination: pagination(page)
       }}
    else
      {:ok, nil} -> refuse("chain_not_found")
      {:error, error} -> {:error, error}
    end
  end

  defp read(:chain_attachments, %{chain: id} = args, _context) do
    with {:ok, %Chain{} = chain} <- Research.get_chain(id, load: @counts),
         {:ok, page} <-
           page(
             args,
             &Research.list_chain_attachments(chain.id, Map.take(args, [:stance]),
               page: &1,
               load: @attachment
             )
           ) do
      {:ok, Map.put(attachments_page(page), :counts, counts(chain))}
    else
      {:ok, nil} -> refuse("chain_not_found")
      {:error, error} -> {:error, error}
    end
  end

  defp read(:chain_attached_to, %{chain: id} = args, _context) do
    with {:ok, %Chain{} = chain} <- Research.get_chain(id),
         {:ok, page} <-
           page(args, &Research.list_attached_to(chain.id, page: &1, load: @attachment)) do
      {:ok, attachments_page(page)}
    else
      {:ok, nil} -> refuse("chain_not_found")
      {:error, error} -> {:error, error}
    end
  end

  defp read(:find_by_link, %{url: url} = args, context) do
    with {:ok, url} <- link(url),
         {:ok, source} <- Research.get_source_by_url(url, actor: context.actor),
         do: citing(url, source, args)
  end

  defp read(:read_source, %{source: id} = args, context) do
    case Research.get_source(id, actor: context.actor) do
      {:ok, %Source{} = source} ->
        with {:ok, page} <- citing_page(source, args),
             do: {:ok, Map.put(chains_page(page), :source, source(source))}

      {:ok, nil} ->
        refuse("source_not_found")

      {:error, error} ->
        {:error, error}
    end
  end

  defp read(:lake, args, _context) do
    slice = Slice.at(args[:slice] || :hour, args[:at] || DateTime.utc_now())
    only = %{label: args[:label], stream_id: args[:stream], q: args[:q]}

    with {:ok, counts} <- Lake.counts(slice, args[:stream], args[:q]),
         {:ok, page} <-
           page(
             args,
             &Research.list_lake(slice.starts_at, slice.ends_at, only,
               page: &1,
               load: [:public_chain_count, :stream]
             )
           ) do
      {:ok,
       %{
         slice: slice(slice),
         counts: counts,
         items: Enum.map(page.results, &item/1),
         pagination: pagination(page)
       }}
    end
  end

  defp read(:feed, args, _context) do
    slice = Slice.at(args[:slice] || :day, args[:at] || DateTime.utc_now())
    only = %{q: args[:q]}

    with {:ok, page} <-
           page(
             args,
             &Research.list_feed(slice.starts_at, slice.ends_at, only,
               page: &1,
               load: [:public_chain_count, :stream]
             )
           ),
         {:ok, chains} <- Lake.placing_chains(page.results) do
      {:ok,
       %{
         slice: slice(slice),
         items: Enum.map(page.results, &placed(&1, chains[&1.id])),
         pagination: pagination(page)
       }}
    end
  end

  # A page of the chain's items of one bearing on its claim, as the actor may
  # read them.
  defp bearings(chain, bearing, args, actor) do
    with {:ok, page} <-
           page(
             args,
             &Research.list_bearings(chain.id, bearing, page: &1, load: [:source], actor: actor)
           ) do
      {:ok, %{items: Enum.map(page.results, &bearing_row/1), pagination: pagination(page)}}
    end
  end

  defp bearing_row(keep),
    do: %{item: source(keep.source), node_id: keep.node_id, kept_at: keep.inserted_at}

  # The chain as the agent reads it, when it is its person's.
  defp own_chain(id, actor) do
    case Research.get_chain(id, actor: actor) do
      {:ok, %Chain{owner_id: owner} = chain} when owner == actor.human_account_id -> {:ok, chain}
      {:ok, %Chain{}} -> refuse("not_chain_owner")
      {:ok, nil} -> refuse("chain_not_found")
      {:error, error} -> {:error, error}
    end
  end

  # The person's own lookup, as the agent. Its refusals carry no field of the
  # read's input: past the allowance it holds the seconds left, and otherwise
  # the search could not be reached. A pairing that ended while it ran is
  # `agent_not_paired`.
  defp look_up(chain, words, actor) do
    case Research.look_up(chain.id, words, actor: actor) do
      {:ok, found} -> {:ok, found}
      {:error, error} -> {:error, lookup_refusal(Ash.Error.to_error_class(error))}
    end
  end

  defp lookup_refusal(%Ash.Error.Forbidden{}),
    do: AgentRefused.exception(code: "agent_not_paired")

  defp lookup_refusal(%Ash.Error.Invalid{errors: errors}) do
    case Enum.find_value(errors, &(is_struct(&1, InvalidArgument) && &1.vars[:retry_after])) do
      nil -> AgentRefused.exception(code: "lookup_unavailable")
      seconds -> AgentRefused.exception(code: "too_many_requests", retry_after: seconds)
    end
  end

  defp lookup_refusal(error), do: error

  defp stream(stream),
    do: %{
      name: stream.name,
      slug: stream.slug,
      outcome: stream.outcome,
      url: stream.url,
      listed: stream.listed?
    }

  # The public chains citing the source kept under `url`; none when nobody cited it.
  defp citing(url, nil, _args),
    do:
      {:ok,
       %{url: url, source: nil, chains: [], pagination: %{has_more: false, next_cursor: nil}}}

  defp citing(url, source, args) do
    with {:ok, page} <- citing_page(source, args),
         do: {:ok, Map.merge(%{url: url, source: source(source)}, chains_page(page))}
  end

  defp citing_page(source, args),
    do: page(args, &Research.list_public_chains_citing(source.id, page: &1, load: @tile))

  defp link(url) do
    case SourceUrl.normalize(url) do
      {:ok, url} -> {:ok, url}
      :error -> refuse("invalid_url")
    end
  end

  # A limit or cursor left out is left out of the page, which then has the read's
  # own size and starts at the newest. A cursor the read cannot take is
  # `invalid_cursor`.
  defp page(args, read) do
    page = Enum.reject([after: args[:after], limit: args[:limit]], &is_nil(elem(&1, 1)))

    case read.(page) do
      {:ok, page} -> {:ok, page}
      {:error, %Ash.Error.Invalid{}} -> refuse("invalid_cursor")
      {:error, error} -> {:error, error}
    end
  end

  defp chains_page(page),
    do: %{chains: Enum.map(page.results, &tile/1), pagination: pagination(page)}

  defp attachments_page(page),
    do: %{attachments: Enum.map(page.results, &attachment/1), pagination: pagination(page)}

  defp counts(chain),
    do: %{
      supports: chain.supporting_count,
      disputes: chain.disputing_count,
      none: chain.other_count
    }

  defp pagination(page), do: %{has_more: page.more?, next_cursor: next_cursor(page)}

  defp next_cursor(%{more?: true, results: results}), do: List.last(results).__metadata__.keyset
  defp next_cursor(_page), do: nil

  defp tile(chain) do
    %{
      id: chain.id,
      title: chain.title,
      claim: chain.claim,
      mode: chain.mode,
      visibility: chain.visibility,
      revision: chain.revision,
      claim_revision: chain.claim_revision,
      published_at: chain.published_at,
      updated_at: chain.updated_at,
      first_on: chain.first_on,
      last_on: chain.last_on,
      source_count: chain.source_count,
      supporting_count: chain.supporting_count,
      disputing_count: chain.disputing_count,
      owner: person(chain.owner_person)
    }
  end

  defp attachment(attachment) do
    %{
      id: attachment.id,
      stance: attachment.stance,
      claim_revision: attachment.claim_revision,
      earlier_claim: attachment.earlier_claim,
      hidden: attachment.hidden,
      chain: tile(attachment.attached_chain),
      target: tile(attachment.target_chain),
      via_agent_id: attachment.via_agent_id,
      inserted_at: attachment.inserted_at,
      updated_at: attachment.updated_at
    }
  end

  defp person(person), do: Map.take(person, [:name, :wallet, :ens_name, :picture])

  defp chain(chain, closes) do
    unit = chain.market && chain.market.unit

    chain
    |> tile()
    |> Map.merge(%{
      description: chain.description,
      inserted_at: chain.inserted_at,
      market: chain.market && market(chain.market),
      nodes: Enum.map(chain.nodes, &node_row(&1, closes, unit)),
      links: Enum.map(chain.links, &link_row/1),
      spine: chain.spine
    })
  end

  # The tied market's last price on each day a node is dated.
  defp closes(%Chain{market: nil}), do: {:ok, %{}}

  defp closes(%Chain{market: market, nodes: nodes}) do
    days = for %{event_on: %Date{} = day} <- nodes, uniq: true, do: day
    MarketPrice.on_days(market.id, days)
  end

  # The days a market read spans: `to` today and `from` the 30 days to it when
  # left out, in order and at most 90 days.
  defp days(args) do
    to = args[:to] || Date.utc_today()
    from = args[:from] || Date.add(to, 1 - @default_days)

    if Date.compare(from, to) != :gt and Date.diff(to, from) < @most_days,
      do: {:ok, {from, to}},
      else: refuse("invalid_range")
  end

  defp node_row(node, closes, unit) do
    %{
      id: node.id,
      kind: node.kind,
      title: node.title,
      comment: node.comment,
      event_on: node.event_on,
      importance: node.importance,
      inserted_at: node.inserted_at,
      via_agent_id: node.via_agent_id,
      referenced_chain_id: node.referenced_chain_id,
      referenced_revision: node.referenced_revision,
      referenced_chain: node.referenced_chain && referenced(node.referenced_chain),
      market_price: node.event_on && closes[node.event_on] && price(closes[node.event_on], unit),
      series: series(node),
      citations: Enum.map(node.citations, &citation/1)
    }
  end

  defp series(%{kind: :series} = node) do
    Map.merge(
      %{market: market(node.market), start_on: node.event_on, rise: node.rise},
      reading(node.reading, node.market.unit)
    )
  end

  defp series(_node), do: nil

  defp reading(nil, _unit),
    do: %{
      start_price: nil,
      start_hour: nil,
      latest_price: nil,
      latest_hour: nil,
      move: nil,
      reading: :neither,
      strength: 0
    }

  defp reading(reading, unit) do
    reading
    |> Map.take([:start_price, :start_hour, :latest_price, :latest_hour, :move, :strength])
    |> Map.update(:start_price, nil, &format_price(&1, unit))
    |> Map.update(:latest_price, nil, &format_price(&1, unit))
    |> Map.update(:move, nil, &format_price(&1, unit))
    |> Map.put(:reading, reading.side)
  end

  @doc "A market as every agent surface answers it."
  def market(market) do
    %{
      id: market.id,
      venue: market.venue,
      name: market.name,
      url: market.url,
      outcome: market.outcome,
      unit: market.unit,
      state: market.state,
      ends_at: market.ends_at,
      latest_price: format_price(market.latest_price, market.unit),
      latest_hour: market.latest_hour
    }
  end

  defp price(price, unit), do: %{hour: price.hour, price: format_price(price.price, unit)}

  defp format_price(%Decimal{} = d, :percent), do: Decimal.round(d, 2)
  defp format_price(val, _unit), do: val

  defp referenced(chain) do
    %{
      id: chain.id,
      title: chain.title,
      claim: chain.claim,
      visibility: chain.visibility,
      revision: chain.revision
    }
  end

  defp citation(citation) do
    %{
      id: citation.id,
      first_hand: citation.first_hand,
      quote: citation.quote,
      quote_status: citation.quote_status,
      quote_checked_at: citation.quote_checked_at,
      via_agent_id: citation.via_agent_id,
      inserted_at: citation.inserted_at,
      source: source(citation.source)
    }
  end

  @doc "A source as every agent surface answers it."
  def source(source) do
    %{
      id: source.id,
      url: source.url,
      title: source.title,
      publisher: source.publisher,
      published_on: source.published_on,
      date_source: source.date_source,
      fetch_state: source.fetch_state,
      read_at: source.read_at,
      unavailable_reason: source.unavailable_reason,
      excerpt: source.excerpt,
      summary: source.summary,
      published_at: source.published_at,
      release_key: source.release_key,
      release_version: source.release_version,
      market_id: source.market_id,
      label: source.label,
      label_reason: source.label_reason,
      label_version: source.label_version,
      label_basis: source.label_basis,
      label_model: source.label_model,
      labelled_at: source.labelled_at,
      label_state: source.label_state,
      hype_score: source.hype_score,
      fact_score: source.fact_score,
      signal_score: source.signal_score,
      suspect_combo: source.suspect_combo
    }
  end

  # A Lake item: the source, when it arrived, the Stream that brought it, if
  # one did, and how many public chains cite it.
  defp item(source) do
    source
    |> source()
    |> Map.merge(%{
      inserted_at: source.inserted_at,
      stream: source.stream && %{id: source.stream.id, name: source.stream.name},
      public_chain_count: source.public_chain_count
    })
  end

  defp placed(source, chains) do
    %{
      item: item(source),
      people_count: source.people_count,
      chain_count: source.chain_count,
      last_placed_at: source.last_placed_at,
      chains: Enum.map(chains, &tile/1)
    }
  end

  defp slice(slice), do: Map.take(slice, [:size, :starts_at, :ends_at])

  defp entry(change) do
    %{
      cursor: change.__metadata__.keyset,
      kind: change.kind,
      at: change.inserted_at,
      item: source(change.source),
      keep: change.keep && keep(change.keep)
    }
  end

  defp keep(keep) do
    %{
      id: keep.id,
      source_id: keep.source_id,
      chain_id: keep.chain_id,
      bearing: keep.bearing,
      node_id: keep.node_id,
      reason: keep.reason,
      state: keep.state,
      kept_by_agent_id: keep.kept_by_agent_id,
      inserted_at: keep.inserted_at,
      updated_at: keep.updated_at
    }
  end

  defp link_row(link) do
    %{
      id: link.id,
      from_node_id: link.from_node_id,
      to_node_id: link.to_node_id,
      relation: link.relation,
      inserted_at: link.inserted_at
    }
  end

  defp revision(revision) do
    %{
      number: revision.number,
      reason: revision.reason,
      inserted_at: revision.inserted_at,
      via_agent_id: revision.via_agent_id,
      snapshot: revision.snapshot
    }
  end

  defp refuse(code), do: {:error, AgentRefused.exception(code: code)}
end
