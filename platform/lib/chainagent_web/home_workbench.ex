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
    next = normalize_perspective(perspective)

    %{
      state
      | perspective: next,
        excluded: MapSet.new(default_subtracted(next)),
        custom_nodes: [],
        last_toggled: nil,
        delta: nil,
        composer_text: ""
    }
  end

  @doc "Resets edits for the current perspective."
  def reset(state), do: select_perspective(state, state.perspective)

  @doc "Toggles whether `node_id` is subtracted from the active perspective."
  def toggle_node(state, node_id) when is_binary(node_id) do
    case Enum.find(nodes(state), &(&1.id == node_id)) do
      nil ->
        state

      node ->
        {action, excluded} =
          if node.subtracted?,
            do: {"Added", MapSet.delete(state.excluded, node_id)},
            else: {"Subtracted", MapSet.put(state.excluded, node_id)}

        next = %{state | excluded: excluded, last_toggled: node_id}
        before = summary(state).conviction
        after_score = summary(next).conviction
        delta = "#{action} #{tag_meta(node.tag).label} · Conviction #{before}% → #{after_score}%"
        %{next | delta: delta}
    end
  end

  def toggle_node(state, _node_id), do: state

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

      length(state.custom_nodes) >= @max_custom_nodes ->
        state

      true ->
        seq = state.seq + 1
        tag = state.composer_tag

        node = %{
          id: "custom-#{seq}",
          tag: tag,
          polarity: infer_polarity(title, tag),
          origin: :custom,
          title: title
        }

        %{
          state
          | seq: seq,
            last_toggled: nil,
            delta: nil,
            custom_nodes: state.custom_nodes ++ [node],
            composer_text: ""
        }
    end
  end

  def add_node(state, _raw_title), do: state

  @doc "Removes a visitor-added custom node."
  def remove_custom_node(state, node_id) when is_binary(node_id) do
    %{
      state
      | last_toggled: nil,
        delta: nil,
        custom_nodes: Enum.reject(state.custom_nodes, &(&1.id == node_id)),
        excluded: MapSet.delete(state.excluded, node_id)
    }
  end

  def remove_custom_node(state, _node_id), do: state

  @doc "Returns the ordered list of nodes for the current state, each annotated with `subtracted?`."
  def nodes(state) do
    (seed_nodes(state.perspective) ++ state.custom_nodes)
    |> Enum.map(&Map.put(&1, :subtracted?, MapSet.member?(state.excluded, &1.id)))
  end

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

    bull_count = Enum.count(active, &(&1.polarity == :bullish))
    bear_count = Enum.count(active, &(&1.polarity == :bearish))
    hype_active? = Enum.any?(active, &(&1.tag == :hype))
    risk_capped? = Enum.any?(active, &(&1.polarity == :risk_cap))
    prior_added? = Enum.any?(active, &(&1.tag == :prior))

    {headline, dsl, tone, conviction} =
      derive_conclusion(
        length(active),
        bull_count,
        bear_count,
        hype_active?,
        risk_capped?,
        prior_added?
      )

    diffs = build_diffs(active, subtracted, hype_active?)

    %{
      active_count: length(active),
      subtracted_count: length(subtracted),
      headline: headline,
      dsl: dsl,
      tone: tone,
      conviction: conviction,
      diffs: diffs,
      cli: cli_command(state.perspective, risk_capped?, hype_active?)
    }
  end

  defp derive_conclusion(0, _bull, _bear, _hype?, _risk?, _prior?) do
    {"No active nodes selected", "hold · waiting for cited evidence", :neutral, 0}
  end

  defp derive_conclusion(_count, bull, bear, _hype?, _risk?, _prior?) when bear > bull do
    score = min(88, 52 + (bear - bull) * 14)

    {"Defensive posture · net bearish divergence", "event_driven · flat_or_hedge · max_dd: 8%",
     :bear, score}
  end

  defp derive_conclusion(_count, bull, bear, false, true, _prior?) when bull >= bear do
    score = min(86, 62 + (bull - bear) * 7)

    {"Risk-capped momentum (10% max drawdown)", "momentum · entry_z: 1.2 · max_dd: 10%", :bull,
     score}
  end

  defp derive_conclusion(_count, bull, bear, false, false, true) when bull > bear do
    score = min(92, 66 + (bull - bear) * 6)

    {"Reflexive breakout toward $5,000 (high conviction)",
     "momentum · entry_z: 0.9 · max_dd: 15%", :bull, score}
  end

  defp derive_conclusion(_count, bull, bear, true, _risk?, _prior?) when bull >= bear do
    score = max(38, min(68, 46 + (bull - bear) * 6))

    {"Mixed consensus with unverified retail hype", "buy_and_hold · unfiltered · max_dd: 25%",
     :neutral, score}
  end

  defp derive_conclusion(_count, bull, bear, _hype?, _risk?, _prior?) do
    score = max(44, min(82, 54 + (bull - bear) * 7))

    {"Constructive thesis on verified public sources", "momentum · entry_z: 1.0 · max_dd: 15%",
     :bull, score}
  end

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
         ~r/\b(outflow|drop|hack|ban|delay|cut|miss|sell|risk|bear|bearish|decline|crash|lawsuit|slump|halt|tighten)\b/i,
         title
       ),
       do: :bearish,
       else: :bullish
  end
end
