defmodule ChainagentWeb.HomeWorkbench do
  @moduledoc """
  The homepage demo's Chain, held for each visitor and never stored
  (`ChainagentWeb.HomeLive`).

  Three chains feed one thesis: the core chain and two feeding chains. Every node has a
  time. An event is fixed at its date and carries an importance the visitor can change.
  A series is a run of readings from its first date to today, and its latest reading
  sets its side. Its feed holds the figures and headlines of its readings, oldest first:
  each stands for one reading and takes that reading's side. The demo starts with the
  prior included and the hype series switched off.

  Each chain has a short queue of incoming items. The visitor says which side the head
  item takes; a taken item becomes an event dated today, like any other node. Each item
  also carries an agent's saved call on it, `agent`: a side and how sure it was. The
  page's "Agent Takes" plays that call as a take on its side. `history`
  holds the thesis' conviction after each step: the seed nodes added in time order, then
  every change the visitor makes. It keeps the latest 24; `steps` counts them all.
  """

  # Seeds are written in days before today. Events fall inside the window that ends
  # today; a series may start before it. Readings run oldest first, evenly spaced from
  # the series' first date to today.
  @public_nodes [
    %{
      id: "eth-n1",
      tag: :fact,
      kind: :series,
      ago: 42,
      rise: :supports,
      readings: [
        -0.35,
        -0.5,
        -0.2,
        -0.45,
        -0.15,
        -0.3,
        0.05,
        -0.2,
        -0.05,
        -0.25,
        0.2,
        0.35,
        0.3,
        0.55,
        0.7
      ],
      feed: ["ETF flows −$41M", "ETF flows −$33M", "ETF flows −$18M", "ETF flows +$212M"],
      origin: :public,
      title: "Spot ETH ETF inflows positive (5 sessions)"
    },
    %{
      id: "eth-n2",
      tag: :signal,
      kind: :series,
      ago: 56,
      rise: :supports,
      readings: [
        -0.7,
        -0.6,
        -0.65,
        -0.5,
        -0.4,
        -0.45,
        -0.3,
        -0.15,
        -0.2,
        0.0,
        0.15,
        0.1,
        0.3,
        0.45,
        0.6
      ],
      feed: ["Blob fees −21%", "Blob fees −9%", "Blob fees flat", "Blob fees +38%"],
      origin: :public,
      title: "L2 blob demand +38% MoM"
    },
    %{
      id: "eth-n3",
      tag: :hype,
      kind: :series,
      ago: 49,
      rise: :contradicts,
      readings: [
        -0.5,
        -0.45,
        -0.55,
        -0.4,
        -0.5,
        -0.35,
        -0.45,
        -0.3,
        -0.4,
        -0.2,
        -0.3,
        0.0,
        0.3,
        0.7,
        0.95
      ],
      feed: ["Buzz −48%", "Buzz −31%", "Buzz −12%", "Buzz at 90d high"],
      origin: :public,
      title: ~s("$10k ETH" social buzz at 90d high)
    },
    %{
      id: "eth-n4",
      tag: :event,
      kind: :event,
      ago: 8,
      importance: 3,
      polarity: :bullish,
      origin: :public,
      title: "Fee burn offsets new ETH supply"
    }
  ]

  @prior %{
    id: "alpha-n5",
    tag: :prior,
    kind: :event,
    ago: 5,
    importance: 3,
    polarity: :bullish,
    origin: :persona,
    title: "Custody inflows lag ETF prints 5–7d"
  }

  @feeders [
    %{
      id: "macro",
      lane: 1,
      title: "Macro & ETF Flows",
      label: "Macro Flows",
      evidence: [
        %{
          tag: :fact,
          kind: :series,
          ago: 49,
          rise: :supports,
          readings: [
            -0.4,
            -0.3,
            -0.35,
            -0.1,
            -0.2,
            0.0,
            0.1,
            0.05,
            0.3,
            0.25,
            0.5,
            0.6,
            0.55,
            0.8,
            0.95
          ],
          feed: ["Creations −$58M", "Creations flat", "Creations +$140M", "Creations +$275M"],
          title: "ETF creations outpace redemptions"
        },
        %{
          tag: :signal,
          kind: :series,
          ago: 35,
          rise: :supports,
          readings: [-0.3, -0.1, -0.25, 0.0, -0.1, 0.15, 0.1, 0.3, 0.2, 0.4, 0.35, 0.6],
          feed: ["Premium −0.06%", "Premium −0.02%", "Premium +0.15%", "Premium +0.22%"],
          title: "Spot premiums widen"
        },
        %{
          tag: :event,
          kind: :event,
          ago: 7,
          importance: 2,
          polarity: :bullish,
          title: "Funds settle new subscriptions"
        },
        %{
          tag: :signal,
          kind: :series,
          ago: 28,
          rise: :supports,
          readings: [-0.2, -0.05, 0.0, 0.2, 0.1, 0.3, 0.4, 0.35, 0.55, 0.7],
          feed: ["Custody −12K ETH", "Custody +18K ETH", "Custody +41K ETH", "Custody +64K ETH"],
          title: "Custody balances rise"
        },
        %{
          tag: :fact,
          kind: :event,
          ago: 3,
          importance: 3,
          polarity: :bullish,
          title: "Net fund flows stay positive"
        }
      ]
    },
    %{
      id: "drag",
      lane: 2,
      title: "Rates & Unlock Drag",
      label: "Unlock Drag",
      evidence: [
        %{
          tag: :fact,
          kind: :series,
          ago: 42,
          rise: :contradicts,
          readings: [
            -0.5,
            -0.4,
            -0.45,
            -0.3,
            -0.2,
            -0.25,
            -0.05,
            0.0,
            0.15,
            0.1,
            0.3,
            0.45,
            0.4,
            0.6
          ],
          feed: ["10y real −9bp", "10y real −4bp", "10y real +3bp", "10y real +14bp"],
          title: "Real yields rise"
        },
        %{
          tag: :signal,
          kind: :series,
          ago: 30,
          rise: :contradicts,
          readings: [-0.3, -0.2, -0.3, -0.1, 0.0, -0.05, 0.2, 0.3, 0.25, 0.5, 0.65],
          feed: ["Funding cools", "Spreads narrow", "Spreads widen", "Widest in 3 months"],
          title: "Funding spreads widen"
        },
        %{
          tag: :hype,
          kind: :event,
          ago: 6,
          importance: 1,
          polarity: :noise,
          title: "Unverified unlock chatter"
        },
        %{
          tag: :risk,
          kind: :event,
          ago: 3,
          importance: 2,
          polarity: :risk_cap,
          title: "Vesting cliff approaches"
        },
        %{
          tag: :risk,
          kind: :event,
          ago: 1,
          importance: 3,
          polarity: :risk_cap,
          title: "Unlock supply meets thin bids"
        }
      ]
    }
  ]

  @chain_labels Map.new(@feeders, &{&1.id, &1.label}) |> Map.put("core", "ETH Core")
  @tags %{
    fact: %{label: "Fact", icon: "check-circle-2", class: "fact"},
    signal: %{label: "Signal", icon: "activity", class: "signal"},
    hype: %{label: "Hype", icon: "flame", class: "hype"},
    event: %{label: "Event", icon: "zap", class: "event"},
    prior: %{label: "Prior", icon: "brain", class: "prior"},
    risk: %{label: "Risk", icon: "shield-alert", class: "risk"}
  }

  # Incoming items, head first, written like the seeds: one sourced headline each.
  # `agent` is the Decision API's own answer for the item, its side and how sure it was,
  # asked once and saved here (scripts/home_agent_calls.exs, ~typesafe/jev-latest,
  # 4 Dec 2026). The "Agent Takes" button plays it; the site never asks. Ask again when
  # an item's words change.
  @queues %{
    "core" => [
      %{
        source: "Fund flows",
        tag: :fact,
        text: "ETH ETFs log a sixth straight day of inflows",
        agent: %{side: :supports, confidence: 0.85}
      },
      %{
        source: "Social",
        tag: :hype,
        text: "Influencer calls for $10k ETH by Friday",
        agent: %{side: :skip, confidence: 1.0}
      },
      %{
        source: "On-chain",
        tag: :signal,
        text: "Exchange ETH balances hit a five-year low",
        agent: %{side: :supports, confidence: 0.74}
      },
      %{
        source: "Protocol",
        tag: :event,
        text: "Major L2 routes fee revenue to its own token",
        agent: %{side: :disputes, confidence: 0.1}
      }
    ],
    "macro" => [
      %{
        source: "Rates",
        tag: :fact,
        text: "Fed minutes point to a slower pace of cuts",
        agent: %{side: :skip, confidence: 0.42}
      },
      %{
        source: "Filings",
        tag: :fact,
        text: "Pension fund files to hold spot ETH ETF shares",
        agent: %{side: :supports, confidence: 0.83}
      },
      %{
        source: "Markets",
        tag: :signal,
        text: "Dollar index climbs to a two-month high",
        agent: %{side: :skip, confidence: 0.42}
      },
      %{
        source: "Social",
        tag: :hype,
        text: "Newsletter says ETF demand has peaked",
        agent: %{side: :skip, confidence: 0.46}
      }
    ],
    "drag" => [
      %{
        source: "On-chain",
        tag: :signal,
        text: "Foundation moves 40K ETH to an exchange",
        agent: %{side: :disputes, confidence: 0.43}
      },
      %{
        source: "Protocol",
        tag: :event,
        text: "Token unlock delayed by six months",
        agent: %{side: :supports, confidence: 0.28}
      },
      %{
        source: "Rates",
        tag: :fact,
        text: "Treasury auction draws weak demand",
        agent: %{side: :skip, confidence: 0.74}
      },
      %{
        source: "Social",
        tag: :hype,
        text: "Forum post warns of a staking exit queue",
        agent: %{side: :skip, confidence: 0.53}
      }
    ]
  }

  @autotakes [
    {"momentum", "Momentum", [:aligned, :tempered, :constructive]},
    {"stand-aside", "Stand aside", [:thin, :contested, :partial, :unfiltered]},
    {"hedge", "Hedge", [:invalidated]}
  ]

  @default_excluded ["eth-n3"]
  @window_days 9
  @neutral_importance 3
  @history_size 24

  @doc "Display metadata (label, Lucide icon name, CSS modifier) for a node tag."
  def tag_meta(tag), do: Map.fetch!(@tags, tag)

  @doc "A date as the page shows it, such as \"14 Nov\"."
  def short_date(%Date{} = date), do: Calendar.strftime(date, "%-d %b")

  @doc "The demo's seed for `today`: the prior included, the hype series switched off."
  def new(%Date{} = today) do
    state = %{
      today: today,
      excluded: MapSet.new(@default_excluded),
      importance: %{},
      selected_chain: "core",
      custom_nodes: [],
      queues: deal(),
      last_toggled: nil,
      steps: 0,
      history: []
    }

    history = seed_history(state)
    %{state | history: history, steps: length(history)}
  end

  @doc "Restores all three chains, their queues and the history to the seed."
  def reset(state), do: new(state.today)

  @doc "The first day on the demo's day axis, which ends today."
  def window_start(state), do: Date.add(state.today, -@window_days)

  def select_chain(state, id) when is_map_key(@chain_labels, id),
    do: %{state | selected_chain: id}

  def select_chain(state, _id), do: state

  def chain_label(id), do: Map.fetch!(@chain_labels, id)

  def selected_nodes(state), do: chain_nodes(state, state.selected_chain)

  @doc "Switches a node off, or back on, and selects its chain."
  def toggle_node(state, node_id) do
    case Enum.find(all_nodes(state), &(&1.id == node_id)) do
      nil ->
        state

      node ->
        excluded =
          if node.subtracted?,
            do: MapSet.delete(state.excluded, node_id),
            else: MapSet.put(state.excluded, node_id)

        record(%{state | selected_chain: node.chain, excluded: excluded, last_toggled: node_id})
    end
  end

  @doc """
  Sets an event's importance, from 1 to 5. Any other node or value, or the importance
  the event already has, leaves the state as it is.
  """
  def set_importance(state, node_id, value) when value in 1..5 do
    case Enum.find(all_nodes(state), &(&1.id == node_id and &1.kind == :event)) do
      %{importance: current, seed_importance: seed} when current != value ->
        importance =
          if value == seed,
            do: Map.delete(state.importance, node_id),
            else: Map.put(state.importance, node_id, value)

        record(%{state | importance: importance, last_toggled: node_id})

      _same_or_none ->
        state
    end
  end

  def set_importance(state, _node_id, _value), do: state

  @doc "The head of the selected chain's incoming queue, or nil once it is empty."
  def incoming(state), do: List.first(Map.fetch!(state.queues, state.selected_chain))

  @doc """
  Takes the head of the selected chain's queue: `:supports` or `:disputes` adds it to
  that chain as an event dated today on that side, `:skip` drops it.
  """
  def take(state, side) when side in [:supports, :disputes, :skip] do
    case Map.fetch!(state.queues, state.selected_chain) do
      [] ->
        state

      [item | rest] ->
        state
        |> put_in([:queues, state.selected_chain], rest)
        |> add_taken(item, side)
    end
  end

  defp add_taken(state, _item, :skip), do: state

  defp add_taken(state, item, side) do
    node = %{
      id: item.id,
      tag: item.tag,
      kind: :event,
      on: state.today,
      importance: @neutral_importance,
      polarity: if(side == :supports, do: :bullish, else: :bearish),
      chain: state.selected_chain,
      origin: :custom,
      source: item.source,
      title: item.text
    }

    record(%{state | custom_nodes: state.custom_nodes ++ [node], last_toggled: node.id})
  end

  @doc "Removes a taken item, including one switched off."
  def remove_custom_node(state, node_id) do
    case Enum.find(state.custom_nodes, &(&1.id == node_id)) do
      nil ->
        state

      node ->
        record(%{
          state
          | custom_nodes: List.delete(state.custom_nodes, node),
            excluded: MapSet.delete(state.excluded, node_id),
            importance: Map.delete(state.importance, node_id),
            last_toggled: nil
        })
    end
  end

  @doc "The core chain's nodes, which set the thesis' verdict."
  def nodes(state), do: chain_nodes(state, "core")

  defp all_nodes(state), do: nodes(state) ++ Enum.flat_map(feeding_chains(state), & &1.nodes)

  defp record(state) do
    history = Enum.take(state.history ++ [summary(state).conviction], -@history_size)
    %{state | steps: state.steps + 1, history: history}
  end

  # The conviction after each seed node that starts on, added one at a time in the
  # order the nodes began, from a thesis with nothing on.
  defp seed_history(state) do
    all = all_nodes(state)
    start = %{state | excluded: MapSet.new(all, & &1.id)}

    all
    |> Enum.reject(& &1.subtracted?)
    |> Enum.sort_by(&began/1, Date)
    |> Enum.map_reduce(start, fn node, acc ->
      acc = %{acc | excluded: MapSet.delete(acc.excluded, node.id)}
      {summary(acc).conviction, acc}
    end)
    |> elem(0)
  end

  defp began(%{kind: :event, on: on}), do: on
  defp began(%{kind: :series, since: since}), do: since

  defp deal do
    Map.new(@queues, fn {chain, items} ->
      {chain,
       for(
         {item, index} <- Enum.with_index(items, 1),
         do: Map.put(item, :id, "#{chain}-in-#{index}")
       )}
    end)
  end

  defp chain_nodes(state, id) do
    seeds =
      if id == "core",
        do: @public_nodes ++ [@prior],
        else: feeder_nodes(id)

    seeds = Enum.map(seeds, &place(&1, state.today))
    custom = Enum.filter(state.custom_nodes, &(&1.chain == id))

    Enum.map(seeds ++ custom, fn node ->
      annotate(Map.put(node, :chain, id), state)
    end)
  end

  defp feeder_nodes(id) do
    chain = Enum.find(@feeders, &(&1.id == id))

    for {node, index} <- Enum.with_index(chain.evidence, 1) do
      Map.merge(node, %{id: "#{id}-#{index}", origin: :public})
    end
  end

  defp place(%{kind: :event, ago: ago} = node, today),
    do: node |> Map.delete(:ago) |> Map.put(:on, Date.add(today, -ago))

  defp place(%{kind: :series, ago: ago} = node, today),
    do: node |> Map.delete(:ago) |> Map.put(:since, Date.add(today, -ago))

  defp annotate(%{kind: :event} = node, state) do
    importance = Map.get(state.importance, node.id, node.importance)

    node
    |> Map.merge(%{importance: importance, seed_importance: node.importance})
    |> weigh(importance, state)
  end

  defp annotate(%{kind: :series} = node, state) do
    latest = List.last(node.readings || []) || 0.0
    strength = max(1, round(abs(latest) * 3))

    node
    |> Map.merge(%{polarity: series_polarity(node, latest), strength: strength, feed: feed(node)})
    |> weigh(strength, state)
  end

  # The feed's items stand for readings evenly spaced from the first to the latest, the
  # last item for the latest, and each takes the side its reading gives.
  defp feed(%{feed: texts, readings: [_ | _] = readings} = node) when is_list(texts) do
    last = length(readings) - 1
    steps = max(length(texts) - 1, 1)

    texts
    |> Enum.with_index()
    |> Enum.map(fn {text, i} ->
      reading = Enum.at(readings, last - round((length(texts) - 1 - i) * last / steps))
      %{text: text, polarity: series_polarity(node, reading)}
    end)
  end

  defp feed(_node), do: []

  defp weigh(node, magnitude, state) do
    subtracted? = MapSet.member?(state.excluded, node.id)

    Map.merge(node, %{
      subtracted?: subtracted?,
      weight: if(node.polarity == :bullish, do: magnitude, else: -magnitude),
      effect: if(subtracted? or node.polarity != :bullish, do: -1, else: 1)
    })
  end

  defp series_polarity(%{tag: :hype}, _latest), do: :noise
  defp series_polarity(%{tag: :risk}, _latest), do: :risk_cap

  defp series_polarity(%{rise: rise}, latest) do
    if latest > 0 == (rise == :supports), do: :bullish, else: :bearish
  end

  @doc "The feeding chains, their ordered evidence and current contribution in points."
  def feeding_chains(state) do
    Enum.map(@feeders, fn chain ->
      nodes = chain_nodes(state, chain.id)
      active = Enum.reject(nodes, & &1.subtracted?)
      impact = Enum.sum_by(active, & &1.weight)

      stance =
        cond do
          impact > 0 -> :supporting
          impact < 0 -> :disputing
          active == [] -> :muted
          true -> :balanced
        end

      chain
      |> Map.drop([:evidence])
      |> Map.merge(%{nodes: nodes, impact: impact, stance: stance, active?: active != []})
    end)
  end

  def signed_impact(value) when value < 0, do: "−#{abs(value)}%"
  def signed_impact(value) when value > 0, do: "+#{value}%"
  def signed_impact(0), do: "0%"

  @doc "The thesis: its conviction, stance, tone, headline and strategy line."
  def summary(state) do
    active = state |> nodes() |> Enum.reject(& &1.subtracted?)

    counts = Enum.frequencies_by(active, & &1.polarity)
    bull = Map.get(counts, :bullish, 0)
    bear = Map.get(counts, :bearish, 0)
    noise = Map.get(counts, :noise, 0)
    feeders = feeding_chains(state)
    impact = Enum.sum_by(feeders, & &1.impact)

    # An event weighed above the middle pushes the core its way; below it, against.
    tilt =
      active
      |> Enum.filter(&(&1.kind == :event))
      |> Enum.sum_by(&(&1.effect * (&1.importance - @neutral_importance) * 2))

    # A second fact corroborates the first. It cannot replace a missing event or signal.
    pillars =
      active |> Enum.filter(&(&1.polarity == :bullish)) |> Enum.uniq_by(& &1.tag) |> length()

    core = Enum.at([0, 24, 48, 64, 72], min(pillars, 4)) + min(bull - pillars, 4)
    score = min(94, max(0, core - bear * 14 - noise * 12 + impact + tilt))

    conviction =
      cond do
        active == [] -> 0
        pillars <= 1 -> min(score, 35)
        true -> score
      end

    {stance, headline, dsl} =
      verdict(active, pillars, bull - bear, bear, noise, conviction, feeders)

    tone =
      case stance do
        bullish when bullish in [:aligned, :tempered, :constructive] -> :bull
        :invalidated -> :bear
        _ -> :neutral
      end

    %{headline: headline, dsl: dsl, tone: tone, stance: stance, conviction: conviction}
  end

  @doc """
  The three Autotakes a thesis can hand to, each marked `running` when the summary's
  stance runs it: Momentum for a bullish stance, Stand aside while the evidence is
  thin, mixed or short, and Hedge once the thesis is invalidated. An empty thesis runs
  none.
  """
  def autotakes(%{stance: stance}) do
    for {id, name, stances} <- @autotakes,
        do: %{id: id, name: name, running: stance in stances}
  end

  defp verdict([], _, _, _, _, _, _),
    do: {:empty, "No active nodes selected", "hold · waiting for cited evidence"}

  defp verdict(_, _, net, _, _, _, _) when net < 0,
    do: {:invalidated, "Bearish divergence invalidates the thesis", "flat_or_hedge · max_dd: 5%"}

  defp verdict(_, pillars, _, _, _, _, _) when pillars <= 1,
    do:
      {:thin, "Thin evidence · too few supporting links",
       "stand_aside · insufficient_evidence · max_dd: 5%"}

  defp verdict(_, _, _, _, noise, _, _) when noise > 0,
    do:
      {:unfiltered, "Mixed consensus with unverified hype",
       "unfiltered · await_confirmation · max_dd: 5%"}

  defp verdict(_, _, _, bear, _, score, [macro, drag])
       when score < 64 and (bear > 0 or drag.impact < 0 or macro.impact < 0),
       do:
         {:contested, "Contested thesis · support falls short",
          "stand_aside · contested_signals · max_dd: 5%"}

  defp verdict(_, _, _, _, _, score, _) when score < 64,
    do:
      {:partial, "Partial thesis · needs corroboration",
       "stand_aside · await_corroboration · max_dd: 5%"}

  defp verdict(_, _, _, _, _, _, [macro, drag]) when macro.impact < 0 and drag.impact > 0,
    do:
      {:tempered, "Unlock support offsets weaker macro flows",
       "momentum · measured_entry · max_dd: 10%"}

  defp verdict(_, _, _, _, _, _, [_, drag]) when drag.impact > 0,
    do:
      {:constructive, "Unlock evidence supports the core",
       "momentum · measured_entry · max_dd: 15%"}

  defp verdict(_, _, _, _, _, _, [macro, _]) when macro.impact < 0,
    do: {:tempered, "Macro flows weigh on the core", "momentum · measured_entry · max_dd: 10%"}

  defp verdict(_, _, _, _, _, score, [macro, drag])
       when score >= 82 and macro.impact > 0 and drag.impact == 0,
       do: {:aligned, "Core and macro flows align", "momentum · confirmed_flows · max_dd: 15%"}

  defp verdict(_, _, _, _, _, _, [_, drag]) when drag.impact < 0,
    do:
      {:tempered, "Constructive thesis tempered by unlock drag",
       "momentum · measured_entry · max_dd: 10%"}

  defp verdict(_, _, _, _, _, _, _),
    do:
      {:constructive, "Constructive thesis on core evidence",
       "momentum · measured_entry · max_dd: 15%"}
end
