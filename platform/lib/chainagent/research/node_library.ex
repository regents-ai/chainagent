defmodule Chainagent.Research.NodeLibrary do
  @moduledoc """
  A person's Node Library for Cause & Effect Chain editing: merges their own
  archived `Chainagent.Research.LibraryNode` records with stocked common example
  nodes, archives active nodes off a chain into the library, restores library
  nodes back onto any hop, and turns spoken or typed agent prompts into
  structured chain nodes.
  """

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.{Chain, LibraryNode, TakeScaffold}

  @stock_nodes [
    %{
      id: "stock-crypto-rumors",
      source: :stock,
      badge: "EXAMPLE",
      tone: "fact",
      category: "security",
      title: "Cryptography break rumors surface",
      comment:
        "Reports or rumors question the security of elliptic-curve or public-key cryptography.",
      kind: :point,
      importance: 5,
      source_chain_title: "Cryptography & Blockchain Security",
      event_on: nil
    },
    %{
      id: "stock-blockchain-confidence",
      source: :stock,
      badge: "EXAMPLE",
      tone: "dispute",
      category: "security",
      title: "Blockchain security confidence weakens",
      comment:
        "Holders and institutions worry public ledgers face key-recovery risk before post-quantum upgrades ship.",
      kind: :point,
      importance: 4,
      source_chain_title: "Cryptography & Blockchain Security",
      event_on: nil
    },
    %{
      id: "stock-cyber-demand",
      source: :stock,
      badge: "EXAMPLE",
      tone: "support",
      category: "security",
      title: "Cybersecurity & defense demand rises",
      comment:
        "Enterprises and governments accelerate spending on threat response, zero-trust tooling, and post-quantum migration.",
      kind: :point,
      importance: 4,
      source_chain_title: "Cryptography & Blockchain Security",
      event_on: nil
    },
    %{
      id: "stock-fed-rate-cut",
      source: :stock,
      badge: "EXAMPLE",
      tone: "fact",
      category: "macro",
      title: "Softer inflation lets Fed cut rates",
      comment:
        "Cooler CPI prints and FOMC guidance pull expected policy rate cuts forward on the curve.",
      kind: :point,
      importance: 5,
      source_chain_title: "Rates & Liquidity Shift",
      event_on: nil
    },
    %{
      id: "stock-dollar-liquidity",
      source: :stock,
      badge: "EXAMPLE",
      tone: "support",
      category: "macro",
      title: "Real yields and dollar liquidity ease",
      comment:
        "Discount rates compress across long-duration equities and crypto as funding conditions loosen.",
      kind: :point,
      importance: 4,
      source_chain_title: "Rates & Liquidity Shift",
      event_on: nil
    },
    %{
      id: "stock-tech-crypto-rerate",
      source: :stock,
      badge: "EXAMPLE",
      tone: "support",
      category: "macro",
      title: "Growth tech and crypto re-rate higher",
      comment:
        "Long-duration equities and liquid layer-1 tokens reprice higher as liquidity expands.",
      kind: :point,
      importance: 4,
      source_chain_title: "Rates & Liquidity Shift",
      event_on: nil
    },
    %{
      id: "stock-ai-export-curbs",
      source: :stock,
      badge: "EXAMPLE",
      tone: "dispute",
      category: "ai",
      title: "Tighter AI chip export controls hit supply",
      comment:
        "Expanded licensing restrictions cap cross-border accelerator shipments and tighten overseas compute capacity.",
      kind: :point,
      importance: 5,
      source_chain_title: "AI Compute & Semiconductor Supply",
      event_on: nil
    },
    %{
      id: "stock-domestic-fabs",
      source: :stock,
      badge: "EXAMPLE",
      tone: "support",
      category: "ai",
      title: "Domestic fabs and defense software gain",
      comment:
        "Onshore semiconductor capacity incentives and sovereign AI platforms pick up share.",
      kind: :point,
      importance: 4,
      source_chain_title: "AI Compute & Semiconductor Supply",
      event_on: nil
    },
    %{
      id: "stock-energy-disruption",
      source: :stock,
      badge: "EXAMPLE",
      tone: "signal",
      category: "energy",
      title: "Supply route or crude oil disruption",
      comment:
        "Physical transit bottlenecks or sanctions restrict energy shipments and raise freight rates.",
      kind: :point,
      importance: 5,
      source_chain_title: "Supply & Commodity Shock",
      event_on: nil
    },
    %{
      id: "stock-hard-assets-rally",
      source: :stock,
      badge: "EXAMPLE",
      tone: "signal",
      category: "energy",
      title: "Energy and hard assets rally on inflation risk",
      comment:
        "Higher input costs lift crude oil, precious metals, and strategic supply tokens while weighing on rate-cut odds.",
      kind: :point,
      importance: 4,
      source_chain_title: "Supply & Commodity Shock",
      event_on: nil
    },
    %{
      id: "stock-eth-etf-inflows",
      source: :stock,
      badge: "EXAMPLE",
      tone: "support",
      category: "crypto",
      title: "Spot ETH ETF net inflows accelerate",
      comment:
        "Sustained institutional creations absorb circulating ETH supply across regulated venues.",
      kind: :point,
      importance: 4,
      source_chain_title: "ETH ETF & Rollup Flows",
      event_on: nil
    },
    %{
      id: "stock-l2-blob-demand",
      source: :stock,
      badge: "EXAMPLE",
      tone: "fact",
      category: "crypto",
      title: "L2 rollup blob demand lifts base-layer fees",
      comment:
        "Rising Base and rollup settlement volume pushes blob utilization and fee burn above baseline.",
      kind: :point,
      importance: 4,
      source_chain_title: "ETH ETF & Rollup Flows",
      event_on: nil
    }
  ]

  @lead_in_patterns [
    ~r/^\s*(?:hey\s+agent|agent|please|can\s+you|could\s+you)\b[\s,:-]*/i,
    ~r/^\s*(?:add|create|make|put|insert|drop|draft)\s+(?:a\s+|an\s+|the\s+)?(?:new\s+)?(?:chain\s+)?(?:node|point|step|event)\b[\s,:-]*/i,
    ~r/^\s*(?:about|for|that\s+says|saying|called|titled|named|showing|on)\b[\s,:-]*/i
  ]

  @high_importance_words ~w(critical urgent major breaking shock crisis crash collapse emergency surge spike break breach ban)
  @elevated_importance_words ~w(key important strong sharp rally jump drop fall cut hike tariff sanction inflow outflow)
  @low_importance_words ~w(minor small subtle slight low note rumor side)

  @doc "Common example nodes stocked in every user's Node Library."
  def stock_nodes, do: @stock_nodes

  @doc "Finds one stocked example node by its stable id."
  def find_stock_node(id) when is_binary(id), do: Enum.find(@stock_nodes, &(&1.id == id))
  def find_stock_node(_other), do: nil

  @doc """
  Lists the user's archived nodes alongside the stocked common example nodes.
  """
  def list_for_actor(%Human{} = actor) do
    archived =
      case Research.list_my_library_nodes(actor: actor) do
        {:ok, nodes} -> Enum.map(nodes, &format_archived/1)
        {:error, _reason} -> []
      end

    %{
      archived: archived,
      stock: @stock_nodes,
      all: archived ++ @stock_nodes,
      archived_count: length(archived),
      stock_count: length(@stock_nodes)
    }
  end

  def list_for_actor(_other) do
    %{
      archived: [],
      stock: @stock_nodes,
      all: @stock_nodes,
      archived_count: 0,
      stock_count: length(@stock_nodes)
    }
  end

  @doc """
  Removes an active node from `chain` and stores a reusable copy in the owner's
  Node Library. Removes the chain node first so revision conflicts or policy
  refusals never leave duplicate orphaned copies behind.
  """
  def archive_chain_node(%Chain{} = chain, node_id, %Human{} = actor) when is_binary(node_id) do
    case Enum.find(chain.nodes || [], &(&1.id == node_id)) do
      nil ->
        {:error, :not_found}

      node ->
        save_attrs = build_archive_attrs(node, chain)

        with :ok <-
               Research.remove_node(
                 node,
                 %{expected_revision: chain.revision, reason: "Archived to node library"},
                 actor: actor
               ),
             {:ok, %LibraryNode{} = saved} <-
               Research.save_library_node(save_attrs, actor: actor) do
          {:ok, saved}
        end
    end
  end

  def archive_chain_node(_chain, _node_id, _actor), do: {:error, :not_found}

  @doc """
  Resolves a library entry (`"archived"` or `"stock"`) and builds valid
  `Research.add_node` attributes to restore it onto `chain`.
  """
  def restore_node(%Chain{} = chain, "stock", stock_id, event_on, %Human{} = actor) do
    case find_stock_node(stock_id) do
      nil ->
        {:error, :not_found}

      entry ->
        add_library_entry(chain, entry, event_on, actor)
    end
  end

  def restore_node(%Chain{} = chain, "archived", library_id, event_on, %Human{} = actor) do
    case Research.get_library_node(library_id, actor: actor) do
      {:ok, %LibraryNode{} = entry} ->
        add_library_entry(chain, entry, event_on || entry.event_on, actor)

      _other ->
        {:error, :not_found}
    end
  end

  def restore_node(_chain, _source, _id, _event_on, _actor), do: {:error, :not_found}

  @doc """
  Turns a natural-language voice or text instruction into structured node
  attributes (`title`, `comment`, `event_on`, `importance`) ready for
  `Research.add_node`.
  """
  def synthesize_node_from_prompt(raw_prompt, %Chain{} = chain, opts \\ [])
      when is_binary(raw_prompt) do
    cleaned = raw_prompt |> sanitize_text() |> String.trim()

    if cleaned == "" do
      {:error, :empty_prompt}
    else
      {date_from_prompt, stripped_date} = extract_date(cleaned)
      event_on = date_from_prompt || Keyword.get(opts, :event_on)
      core = strip_lead_ins(stripped_date)
      core = if core == "", do: cleaned, else: core
      title = build_prompt_title(core)
      importance = infer_importance(cleaned)
      comment = build_prompt_comment(cleaned, title, chain)

      {:ok,
       %{
         kind: :point,
         title: title,
         comment: comment,
         event_on: event_on,
         importance: importance
       }}
    end
  end

  defp add_library_entry(chain, entry, event_on, actor) do
    attrs = %{
      kind: :point,
      title: sanitize_title(entry.title),
      comment: sanitize_comment(entry.comment),
      event_on: event_on,
      importance: clamp_importance(entry.importance),
      expected_revision: chain.revision,
      reason: "Added from node library"
    }

    Research.add_node(chain.id, attrs, actor: actor)
  end

  defp format_archived(%LibraryNode{} = node) do
    %{
      id: node.id,
      source: :archived,
      badge: "ARCHIVED",
      tone: if(node.kind == :evidence, do: "fact", else: "signal"),
      category: node.category || "archived",
      title: node.title,
      comment: node.comment,
      kind: node.kind,
      importance: node.importance || 3,
      source_chain_title: node.source_chain_title,
      event_on: node.event_on
    }
  end

  defp build_archive_attrs(node, chain) do
    raw_title = archive_title(node)
    raw_comment = archive_comment(node)
    chain_title = sanitize_text(chain.title || chain.claim || "") |> String.slice(0, 180)

    %{
      title: sanitize_title(raw_title),
      comment: sanitize_comment(raw_comment),
      kind: if(node.kind == :evidence, do: :evidence, else: :point),
      importance: clamp_importance(node.importance),
      category: "archived",
      source_chain_title: if(chain_title == "", do: nil, else: chain_title),
      event_on: node.event_on
    }
  end

  defp archive_title(%{title: title}) when is_binary(title) and title != "", do: title

  defp archive_title(%{kind: :chain, referenced_chain: %{title: title}})
       when is_binary(title) and title != "",
       do: title

  defp archive_title(%{kind: :chain, referenced_chain: %{claim: claim}})
       when is_binary(claim) and claim != "",
       do: claim

  defp archive_title(_node), do: "Archived node"

  defp archive_comment(%{comment: comment}) when is_binary(comment) and comment != "", do: comment

  defp archive_comment(%{kind: :evidence, citations: citations}) when is_list(citations) do
    titles =
      citations
      |> Enum.map(fn
        %{source: %{title: title}} when is_binary(title) and title != "" -> title
        _other -> nil
      end)
      |> Enum.reject(&is_nil/1)
      |> Enum.take(3)

    case titles do
      [] -> nil
      list -> "Archived evidence citing: " <> Enum.join(list, "; ")
    end
  end

  defp archive_comment(%{kind: :series, market: %{name: name, outcome: outcome}})
       when is_binary(name) do
    "Archived market series: #{name} (#{outcome})"
  end

  defp archive_comment(_node), do: nil

  defp extract_date(text) do
    today = Date.utc_today()

    cond do
      match = Regex.run(~r/\b(20\d{2}-\d{2}-\d{2})\b/, text) ->
        iso = Enum.at(match, 1)

        case Date.from_iso8601(iso) do
          {:ok, date} ->
            cleaned =
              text
              |> String.replace(~r/\b(?:on|for|dated)\s+#{Regex.escape(iso)}\b/i, "")
              |> String.replace(iso, "")
              |> String.trim()

            {date, cleaned}

          _invalid ->
            {nil, text}
        end

      Regex.match?(~r/\byesterday\b/i, text) ->
        {Date.add(today, -1), String.replace(text, ~r/\b(?:on\s+)?yesterday\b/i, "")}

      Regex.match?(~r/\btomorrow\b/i, text) ->
        {Date.add(today, 1), String.replace(text, ~r/\b(?:on\s+)?tomorrow\b/i, "")}

      Regex.match?(~r/\btoday\b/i, text) ->
        {today, String.replace(text, ~r/\b(?:on\s+)?today\b/i, "")}

      true ->
        {nil, text}
    end
  end

  defp strip_lead_ins(text) do
    Enum.reduce(@lead_in_patterns, text, fn regex, acc ->
      Regex.replace(regex, acc, "")
    end)
    |> String.trim()
    |> String.trim_leading(",")
    |> String.trim_leading(":")
    |> String.trim()
  end

  defp build_prompt_title(core) do
    first_clause =
      core
      |> String.split(~r/(?:\.\s+|;\s+|\n)/, parts: 2)
      |> List.first()
      |> to_string()
      |> String.trim()
      |> String.trim_trailing(".")

    base =
      if String.length(first_clause) > 105 do
        first_clause |> String.slice(0, 102) |> String.trim_trailing() |> Kernel.<>("...")
      else
        first_clause
      end

    base
    |> capitalize_first()
    |> sanitize_title()
  end

  defp build_prompt_comment(cleaned, title, chain) do
    scaffold = TakeScaffold.build("#{chain.claim} #{cleaned}")

    token_note =
      scaffold.tokens
      |> Enum.take(3)
      |> Enum.map_join(", ", fn t -> "#{t.symbol} (#{t.direction})" end)

    parts =
      [
        if(String.downcase(cleaned) != String.downcase(title), do: cleaned),
        if(token_note != "", do: "Watch: #{token_note}.")
      ]
      |> Enum.reject(&is_nil/1)

    case parts do
      [] -> "Added via agent node prompt."
      list -> list |> Enum.join(" ") |> sanitize_comment()
    end
  end

  defp infer_importance(text) do
    tokens =
      text
      |> String.downcase()
      |> String.split(~r/[^a-z0-9]+/, trim: true)
      |> MapSet.new()

    cond do
      Enum.any?(@high_importance_words, &MapSet.member?(tokens, &1)) -> 5
      Enum.any?(@elevated_importance_words, &MapSet.member?(tokens, &1)) -> 4
      Enum.any?(@low_importance_words, &MapSet.member?(tokens, &1)) -> 2
      true -> 3
    end
  end

  defp capitalize_first(""), do: ""

  defp capitalize_first(text) do
    {first, rest} = String.split_at(text, 1)
    String.upcase(first) <> rest
  end

  defp sanitize_title(text) do
    cleaned =
      text
      |> to_string()
      |> String.replace(~r/[\r\n\t]+/, " ")
      |> String.replace(~r/\p{C}/u, "")
      |> String.replace(~r/\s+/, " ")
      |> String.trim()
      |> String.slice(0, 290)

    if cleaned == "", do: "Untitled node", else: cleaned
  end

  defp sanitize_comment(nil), do: nil

  defp sanitize_comment(text) do
    cleaned =
      text
      |> to_string()
      |> String.replace(~r/[\r\t]+/, " ")
      |> String.replace(~r/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/, "")
      |> String.trim()
      |> String.slice(0, 4800)

    if cleaned == "", do: nil, else: cleaned
  end

  defp sanitize_text(text) do
    text
    |> to_string()
    |> String.replace(~r/[\r\n\t]+/, " ")
    |> String.replace(~r/\p{C}/u, "")
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end

  defp clamp_importance(n) when is_integer(n) and n >= 1 and n <= 5, do: n
  defp clamp_importance(_other), do: 3
end
