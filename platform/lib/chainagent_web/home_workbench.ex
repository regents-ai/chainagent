defmodule ChainagentWeb.HomeWorkbench do
  @moduledoc """
  Ephemeral interactive Additive & Subtractive Chain Composition state for the
  public home page (`ChainagentWeb.HomeLive`).

  Every node has a time. An event is fixed at its date and carries an importance the
  visitor can change. A time series is a run of readings from its first date to today,
  and its latest reading sets its signal. The home page starts with a prior included
  and hype excluded. Visitors can toggle nodes, weigh events or add their own to see
  the conclusion and conviction score change.
  """

  @perspectives [
    %{
      id: "public",
      label: "Public",
      role: "Shared base graph",
      chain_title: "ETH L2 & ETF Chain"
    },
    %{
      id: "alpha",
      label: "Momentum",
      role: "+Prior, −Hype",
      chain_title: "ETH L2 & ETF Chain"
    },
    %{
      id: "beta",
      label: "Risk-capped",
      role: "−Hype, +Risk",
      chain_title: "ETH L2 & ETF Chain"
    }
  ]

  # Seeds are written in days before today. Readings run oldest first, evenly spaced
  # from the series' first date to today.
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
      origin: :public,
      title: ~s("$10k ETH" social buzz at 90d high)
    },
    %{
      id: "eth-n4",
      tag: :event,
      kind: :event,
      ago: 18,
      importance: 3,
      polarity: :bullish,
      origin: :public,
      title: "Fee burn offsets new ETH supply"
    }
  ]

  @alpha_prior %{
    id: "alpha-n5",
    tag: :prior,
    kind: :event,
    ago: 6,
    importance: 3,
    polarity: :bullish,
    origin: :persona,
    title: "Custody inflows lag ETF prints 5–7d"
  }

  @beta_risk %{
    id: "beta-n6",
    tag: :risk,
    kind: :event,
    ago: 3,
    importance: 3,
    polarity: :risk_cap,
    origin: :persona,
    title: "Chop filter · 10% drawdown stop"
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
          title: "ETF creations outpace redemptions"
        },
        %{
          tag: :signal,
          kind: :series,
          ago: 35,
          rise: :supports,
          readings: [-0.3, -0.1, -0.25, 0.0, -0.1, 0.15, 0.1, 0.3, 0.2, 0.4, 0.35, 0.6],
          title: "Spot premiums widen"
        },
        %{
          tag: :event,
          kind: :event,
          ago: 12,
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
          title: "Custody balances rise"
        },
        %{
          tag: :fact,
          kind: :event,
          ago: 4,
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
          title: "Real yields rise"
        },
        %{
          tag: :signal,
          kind: :series,
          ago: 30,
          rise: :contradicts,
          readings: [-0.3, -0.2, -0.3, -0.1, 0.0, -0.05, 0.2, 0.3, 0.25, 0.5, 0.65],
          title: "Funding spreads widen"
        },
        %{
          tag: :hype,
          kind: :event,
          ago: 9,
          importance: 1,
          polarity: :noise,
          title: "Unverified unlock chatter"
        },
        %{
          tag: :risk,
          kind: :event,
          ago: 5,
          importance: 2,
          polarity: :risk_cap,
          title: "Vesting cliff approaches"
        },
        %{
          tag: :risk,
          kind: :event,
          ago: 2,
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

  @composer_tags [:fact, :signal, :hype, :prior, :risk]
  @max_custom_nodes 6
  @window_days 56
  @neutral_importance 3

  @doc "Available workbench seeds."
  def perspectives, do: @perspectives

  @doc "Node tags offered in the inline composer."
  def composer_tags, do: @composer_tags

  @doc "Display metadata (label, Lucide icon name, CSS modifier) for a node tag."
  def tag_meta(tag), do: Map.get(@tags, tag, @tags.signal)

  @doc "A date as the page shows it, such as \"14 Nov\"."
  def short_date(%Date{} = date), do: Calendar.strftime(date, "%-d %b")

  @doc """
  Builds initial workbench state for `today`, with the prior included and hype
  excluded by default.
  """
  def new(perspective, %Date{} = today) do
    perspective = normalize_perspective(perspective)

    %{
      perspective: perspective,
      today: today,
      excluded: MapSet.new(default_subtracted(perspective)),
      importance: %{},
      selected_chain: "core",
      custom_nodes: [],
      composer_tag: :prior,
      composer_text: "",
      last_toggled: nil,
      delta: nil,
      seq: 0
    }
  end

  @doc "Switches perspective and resets ephemeral edits to that perspective's seed."
  def select_perspective(state, perspective) do
    %{new(perspective, state.today) | composer_tag: state.composer_tag}
  end

  @doc "Resets all three chains to the current perspective's seed."
  def reset(state), do: new(state.perspective, state.today)

  @doc "The first day a visitor's node may be dated."
  def window_start(state), do: Date.add(state.today, -@window_days)

  def select_chain(state, id) when is_map_key(@chain_labels, id),
    do: %{state | selected_chain: id}

  def select_chain(state, _id), do: state

  def chain_label(id), do: Map.fetch!(@chain_labels, id)

  def selected_nodes(state), do: chain_nodes(state, state.selected_chain)

  def toggle_node(state, node_id) do
    case Enum.find(all_nodes(state), &(&1.id == node_id)) do
      nil ->
        state

      node ->
        {action, excluded} =
          if node.subtracted?,
            do: {"Agreed with", MapSet.delete(state.excluded, node_id)},
            else: {"Disagreed with", MapSet.put(state.excluded, node_id)}

        next = %{state | selected_chain: node.chain, excluded: excluded, last_toggled: node_id}
        describe_edit(state, next, action, node)
    end
  end

  @doc """
  Sets an event's importance, from 1 to 5. Any other node or value, or the importance
  the event already has, leaves the state as it is. An event set back to the importance
  it started with is no longer an edit.
  """
  def set_importance(state, node_id, value) when value in 1..5 do
    case Enum.find(all_nodes(state), &(&1.id == node_id and &1.kind == :event)) do
      %{importance: current, seed_importance: seed} = node when current != value ->
        importance =
          if value == seed,
            do: Map.delete(state.importance, node_id),
            else: Map.put(state.importance, node_id, value)

        next = %{state | importance: importance, last_toggled: node_id}
        describe_edit(state, next, "Importance #{value} for", node)

      _same_or_none ->
        state
    end
  end

  def set_importance(state, _node_id, _value), do: state

  defp all_nodes(state), do: nodes(state) ++ Enum.flat_map(feeding_chains(state), & &1.nodes)

  defp describe_edit(state, next, action, node) do
    description = "#{action} #{tag_meta(node.tag).label} in #{chain_label(node.chain)}"

    %{
      next
      | delta:
          "#{description} · Conviction #{summary(state).conviction}% → #{summary(next).conviction}%"
    }
  end

  @doc "Selects the node tag in the inline composer."
  def select_composer_tag(state, raw_tag) do
    case parse_tag(raw_tag) do
      {:ok, tag} -> %{state | composer_tag: tag}
      :error -> state
    end
  end

  @doc """
  Appends a visitor-composed event to the selected chain, dated `raw_on` (an ISO
  date inside the window that ends today).
  """
  def add_node(state, raw_title, raw_on) when is_binary(raw_title) and is_binary(raw_on) do
    title = raw_title |> String.trim() |> String.slice(0, 120)

    case Date.from_iso8601(raw_on) do
      {:ok, on} ->
        if title != "" and not custom_limit?(state) and within_window?(state, on),
          do: append_node(state, title, on),
          else: state

      {:error, _reason} ->
        state
    end
  end

  def add_node(state, _raw_title, _raw_on), do: state

  defp within_window?(state, on) do
    Date.compare(on, window_start(state)) != :lt and Date.compare(on, state.today) != :gt
  end

  defp append_node(state, title, on) do
    seq = state.seq + 1
    tag = state.composer_tag

    node = %{
      id: "custom-#{seq}",
      tag: tag,
      kind: :event,
      on: on,
      importance: @neutral_importance,
      polarity: infer_polarity(title, tag),
      chain: state.selected_chain,
      origin: :custom,
      title: title
    }

    next = %{
      state
      | seq: seq,
        last_toggled: node.id,
        custom_nodes: state.custom_nodes ++ [node],
        composer_text: ""
    }

    describe_edit(state, next, "Added", node)
  end

  def custom_limit?(state) do
    Enum.count(state.custom_nodes, &(&1.chain == state.selected_chain)) >= @max_custom_nodes
  end

  @doc "Removes a visitor-added node, including a subtracted one."
  def remove_custom_node(state, node_id) do
    case Enum.find(state.custom_nodes, &(&1.id == node_id)) do
      nil ->
        state

      node ->
        next = %{
          state
          | custom_nodes: List.delete(state.custom_nodes, node),
            excluded: MapSet.delete(state.excluded, node_id),
            importance: Map.delete(state.importance, node_id),
            last_toggled: nil
        }

        describe_edit(state, next, "Removed", node)
    end
  end

  @doc "Foreground nodes used to derive the verdict and place its terminal."
  def nodes(state), do: chain_nodes(state, "core")

  @doc "The three most recent core nodes, counted by the side they currently take."
  def frontier(state) do
    effects =
      state
      |> nodes()
      |> Enum.sort_by(& &1.at, {:desc, Date})
      |> Enum.take(3)
      |> Enum.map(& &1.effect)

    %{positive: Enum.count(effects, &(&1 > 0)), negative: Enum.count(effects, &(&1 < 0))}
  end

  defp chain_nodes(state, id) do
    seeds =
      if id == "core",
        do: seed_nodes(state.perspective),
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
    |> Map.merge(%{importance: importance, seed_importance: node.importance, at: node.on})
    |> weigh(importance, state)
  end

  defp annotate(%{kind: :series} = node, state) do
    latest = List.last(node.readings)
    strength = max(1, round(abs(latest) * 3))

    node
    |> Map.merge(%{polarity: series_polarity(node, latest), strength: strength, at: state.today})
    |> weigh(strength, state)
  end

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

  @doc "The connected chains, their ordered evidence and current contribution in points."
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

  @doc "Returns true when the visitor has modified the active perspective's seed."
  def dirty?(state) do
    state.custom_nodes != [] or state.importance != %{} or
      state.excluded != MapSet.new(default_subtracted(state.perspective))
  end

  @doc "Returns metadata for the current perspective."
  def current_perspective(state) do
    Enum.find(@perspectives, hd(@perspectives), &(&1.id == state.perspective))
  end

  @doc "Computes active/subtracted counts, derived conclusion, conviction score, diff chips, and CLI command."
  def summary(state) do
    all = nodes(state)
    {subtracted, active} = Enum.split_with(all, & &1.subtracted?)

    counts = Enum.frequencies_by(active, & &1.polarity)
    bull = Map.get(counts, :bullish, 0)
    bear = Map.get(counts, :bearish, 0)
    noise = Map.get(counts, :noise, 0)
    risk = Map.get(counts, :risk_cap, 0)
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

    core = Enum.at([0, 24, 48, 64, 72], pillars) + min(bull - pillars, 4)
    score = min(94, max(0, core - bear * 14 - noise * 12 - risk * 4 + impact + tilt))

    conviction =
      cond do
        active == [] -> 0
        pillars <= 1 -> min(score, 35)
        true -> score
      end

    {stance, headline, dsl} =
      verdict(active, pillars, bull - bear, bear, noise, risk, conviction, feeders)

    tone =
      case stance do
        bullish when bullish in [:aligned, :tempered, :risk_capped, :constructive] -> :bull
        :invalidated -> :bear
        _ -> :neutral
      end

    drivers = [
      "Core #{length(active)}/#{length(all)}"
      | Enum.map(feeders, &"#{&1.label} #{signed_impact(&1.impact)}")
    ]

    %{
      active_count: length(active),
      subtracted_count: length(subtracted),
      headline: headline,
      dsl: dsl,
      tone: tone,
      stance: stance,
      conviction: conviction,
      drivers: Enum.join(drivers, " · "),
      diffs: build_diffs(active, subtracted, noise > 0),
      cli: cli_command(state.perspective, risk > 0, noise > 0)
    }
  end

  defp verdict([], _, _, _, _, _, _, _),
    do: {:empty, "No active nodes selected", "hold · waiting for cited evidence"}

  defp verdict(_, _, net, _, _, _, _, _) when net < 0,
    do: {:invalidated, "Bearish divergence invalidates the thesis", "flat_or_hedge · max_dd: 5%"}

  defp verdict(_, pillars, _, _, _, _, _, _) when pillars <= 1,
    do:
      {:thin, "Thin evidence · too few supporting links",
       "stand_aside · insufficient_evidence · max_dd: 5%"}

  defp verdict(_, _, _, _, noise, _, _, _) when noise > 0,
    do:
      {:unfiltered, "Mixed consensus with unverified hype",
       "unfiltered · await_confirmation · max_dd: 5%"}

  defp verdict(_, _, _, _, _, risk, score, _) when risk > 0 and score >= 60,
    do: {:risk_capped, "Risk-capped bullish momentum", "momentum · capped_exposure · max_dd: 10%"}

  defp verdict(_, _, _, bear, _, _, score, [macro, drag])
       when score < 64 and (bear > 0 or drag.impact < 0 or macro.impact < 0),
       do:
         {:contested, "Contested thesis · support falls short",
          "stand_aside · contested_signals · max_dd: 5%"}

  defp verdict(_, _, _, _, _, _, score, _) when score < 64,
    do:
      {:partial, "Partial thesis · needs corroboration",
       "stand_aside · await_corroboration · max_dd: 5%"}

  defp verdict(_, _, _, _, _, _, _, [macro, drag]) when macro.impact < 0 and drag.impact > 0,
    do:
      {:tempered, "Unlock support offsets weaker macro flows",
       "momentum · measured_entry · max_dd: 10%"}

  defp verdict(_, _, _, _, _, _, _, [_, drag]) when drag.impact > 0,
    do:
      {:constructive, "Unlock evidence supports the core",
       "momentum · measured_entry · max_dd: 15%"}

  defp verdict(_, _, _, _, _, _, _, [macro, _]) when macro.impact < 0,
    do: {:tempered, "Macro flows weigh on the core", "momentum · measured_entry · max_dd: 10%"}

  defp verdict(_, _, _, _, _, _, score, [macro, drag])
       when score >= 82 and macro.impact > 0 and drag.impact == 0,
       do: {:aligned, "Core and macro flows align", "momentum · confirmed_flows · max_dd: 15%"}

  defp verdict(_, _, _, _, _, _, _, [_, drag]) when drag.impact < 0,
    do:
      {:tempered, "Constructive thesis tempered by unlock drag",
       "momentum · measured_entry · max_dd: 10%"}

  defp verdict(_, _, _, _, _, _, _, _),
    do:
      {:constructive, "Constructive thesis on core evidence",
       "momentum · measured_entry · max_dd: 15%"}

  defp build_diffs(active, subtracted, hype_active?) do
    added_personal =
      active
      |> Enum.filter(&(&1.origin != :public))
      |> Enum.map(fn n ->
        kind = if n.polarity == :risk_cap, do: :risk, else: :add
        %{kind: kind, label: "+ #{short_label(n.title)}"}
      end)

    dropped =
      subtracted
      |> Enum.map(fn n -> %{kind: :sub, label: "− #{short_label(n.title)}"} end)

    hype_warning =
      if hype_active?,
        do: [%{kind: :warn, label: "! Unverified hype included"}],
        else: []

    Enum.take(added_personal ++ dropped ++ hype_warning, 4)
  end

  defp short_label(title) when byte_size(title) <= 34, do: title
  defp short_label(title), do: String.slice(title, 0, 31) <> "…"

  defp cli_command("beta", true, _hype?),
    do: "regents chainagent chains list && regents chainagent lake list --label signal"

  defp cli_command(_perspective, _risk?, _hype?),
    do: "regents chainagent chains list && regents chainagent lake list --label fact"

  defp seed_nodes("alpha"), do: @public_nodes ++ [@alpha_prior]
  defp seed_nodes("beta"), do: @public_nodes ++ [@beta_risk]
  defp seed_nodes(_public), do: @public_nodes

  defp default_subtracted("alpha"), do: ["eth-n3"]
  defp default_subtracted("beta"), do: ["eth-n3"]
  defp default_subtracted(_public), do: []

  defp normalize_perspective(id) when id in ["public", "alpha", "beta"], do: id
  defp normalize_perspective(_other), do: "alpha"

  defp parse_tag("fact"), do: {:ok, :fact}
  defp parse_tag("signal"), do: {:ok, :signal}
  defp parse_tag("hype"), do: {:ok, :hype}
  defp parse_tag("prior"), do: {:ok, :prior}
  defp parse_tag("risk"), do: {:ok, :risk}
  defp parse_tag(_other), do: :error

  defp infer_polarity(_title, :hype), do: :noise
  defp infer_polarity(_title, :risk), do: :risk_cap

  defp infer_polarity(title, _tag) do
    if Regex.match?(
         ~r/\b(outflows?|drops?|hacks?|bans?|delays?|cuts?|miss(es)?|sells?|risks?|bear(ish)?|declines?|crash(es)?|lawsuits?|slumps?|halts?|tighten(s|ing)?)\b/i,
         title
       ),
       do: :bearish,
       else: :bullish
  end
end
