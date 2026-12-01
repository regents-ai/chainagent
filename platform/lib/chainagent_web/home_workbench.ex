defmodule ChainagentWeb.HomeWorkbench do
  @moduledoc """
  Ephemeral interactive Additive & Subtractive Chain Composition state for the
  public home page (`ChainagentWeb.HomeLive`).

  The home page starts with a prior included and hype excluded. Visitors can toggle
  nodes or add their own to see the conclusion and conviction score change.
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

  @public_nodes [
    %{
      id: "eth-n1",
      tag: :fact,
      polarity: :bullish,
      origin: :public,
      title: "Spot ETH ETF inflows positive (5 sessions)"
    },
    %{
      id: "eth-n2",
      tag: :signal,
      polarity: :bullish,
      origin: :public,
      title: "L2 blob demand +38% MoM"
    },
    %{
      id: "eth-n3",
      tag: :hype,
      polarity: :noise,
      origin: :public,
      title: ~s("$10k ETH" social buzz at 90d high)
    },
    %{
      id: "eth-n4",
      tag: :event,
      polarity: :bullish,
      origin: :public,
      title: "Fee burn offsets new ETH supply"
    }
  ]

  @alpha_prior %{
    id: "alpha-n5",
    tag: :prior,
    polarity: :bullish,
    origin: :persona,
    title: "Custody inflows lag ETF prints 5–7d"
  }

  @beta_risk %{
    id: "beta-n6",
    tag: :risk,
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
        {:fact, :bullish, 3, "ETF creations outpace redemptions"},
        {:signal, :bullish, 2, "Spot premiums widen"},
        {:event, :bullish, 2, "Funds settle new subscriptions"},
        {:signal, :bullish, 2, "Custody balances rise"},
        {:fact, :bullish, 3, "Net fund flows stay positive"}
      ]
    },
    %{
      id: "drag",
      lane: 2,
      title: "Rates & Unlock Drag",
      label: "Unlock Drag",
      evidence: [
        {:fact, :bearish, -2, "Real yields rise"},
        {:signal, :bearish, -2, "Funding spreads widen"},
        {:hype, :noise, -1, "Unverified unlock chatter"},
        {:risk, :risk_cap, -2, "Vesting cliff approaches"},
        {:risk, :risk_cap, -3, "Unlock supply meets thin bids"}
      ]
    }
  ]

  @chain_labels Map.new(@feeders, &{&1.id, &1.label}) |> Map.put("core", "ETH Core")
  @weights %{bullish: 3, bearish: -3, risk_cap: -2, noise: -1}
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

  @doc "Available workbench seeds."
  def perspectives, do: @perspectives

  @doc "Node tags offered in the inline composer."
  def composer_tags, do: @composer_tags

  @doc "Display metadata (label, Lucide icon name, CSS modifier) for a node tag."
  def tag_meta(tag), do: Map.get(@tags, tag, @tags.signal)

  @doc "Builds initial workbench state, with the prior included and hype excluded by default."
  def new(perspective \\ "alpha") do
    perspective = normalize_perspective(perspective)

    %{
      perspective: perspective,
      excluded: MapSet.new(default_subtracted(perspective)),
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
    %{new(perspective) | composer_tag: state.composer_tag}
  end

  @doc "Resets all three chains to the current perspective's seed."
  def reset(state), do: new(state.perspective)

  def select_chain(state, id) when is_map_key(@chain_labels, id),
    do: %{state | selected_chain: id}

  def select_chain(state, _id), do: state

  def chain_label(id), do: Map.fetch!(@chain_labels, id)

  def selected_nodes(state), do: chain_nodes(state, state.selected_chain)

  def toggle_node(state, node_id) do
    all_nodes = nodes(state) ++ Enum.flat_map(feeding_chains(state), & &1.nodes)

    case Enum.find(all_nodes, &(&1.id == node_id)) do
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

  @doc "Appends a visitor-composed node to the current perspective."
  def add_node(state, raw_title) when is_binary(raw_title) do
    title = raw_title |> String.trim() |> String.slice(0, 120)

    cond do
      title == "" ->
        state

      custom_limit?(state) ->
        state

      true ->
        seq = state.seq + 1
        tag = state.composer_tag
        polarity = infer_polarity(title, tag)

        node = %{
          id: "custom-#{seq}",
          tag: tag,
          polarity: polarity,
          chain: state.selected_chain,
          weight: Map.fetch!(@weights, polarity),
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
  end

  def add_node(state, _raw_title), do: state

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
            last_toggled: nil
        }

        describe_edit(state, next, "Removed", node)
    end
  end

  @doc "Foreground nodes used to derive the verdict and place its terminal."
  def nodes(state), do: chain_nodes(state, "core")

  defp chain_nodes(state, id) do
    seeds = if id == "core", do: seed_nodes(state.perspective), else: feeder_nodes(id)
    custom = Enum.filter(state.custom_nodes, &(&1.chain == id))

    Enum.map(seeds ++ custom, fn node ->
      annotate(Map.put(node, :chain, id), MapSet.member?(state.excluded, node.id))
    end)
  end

  defp feeder_nodes(id) do
    chain = Enum.find(@feeders, &(&1.id == id))

    for {{tag, polarity, weight, title}, index} <- Enum.with_index(chain.evidence, 1) do
      %{
        id: "#{id}-#{index}",
        origin: :public,
        tag: tag,
        polarity: polarity,
        weight: weight,
        title: title
      }
    end
  end

  defp annotate(node, subtracted?) do
    Map.merge(node, %{
      subtracted?: subtracted?,
      effect: if(subtracted? or node.polarity != :bullish, do: -1, else: 1)
    })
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
    state.custom_nodes != [] or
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

    # A second fact corroborates the first. It cannot replace a missing event or signal.
    pillars =
      active |> Enum.filter(&(&1.polarity == :bullish)) |> Enum.uniq_by(& &1.tag) |> length()

    core = Enum.at([0, 24, 48, 64, 72], pillars) + min(bull - pillars, 4)
    score = min(94, max(0, core - bear * 14 - noise * 12 - risk * 4 + impact))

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
      terminal_effect: if(tone == :bull, do: 1, else: -1),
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
