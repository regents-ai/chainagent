defmodule Chainagent.Research.BitcoinDrivers do
  @moduledoc """
  A sensitivity model for the featured Bitcoin question. These are candidate
  indicators, not measurements. Links are signed hypotheses, not fitted effects.

  Condition on the event, then on ten binary pressures, then on the indicators.
  A shared indicator has one conditional distribution and receives one likelihood
  even when it informs multiple pressures. Evidence can travel both ways.
  """
  import Bitwise

  # A positive sign means a higher reading is associated with more pressure.
  # The optional second pressure is another parent, never a second observation.
  @branches [
    {"dollar", "Tighter money",
     [
       {"US real yields", "Yield", 1, "risk"},
       {"Dollar index", "USD", 1, "risk"},
       {"Fed balance sheet", "Fed", -1, nil},
       {"US bank reserves", "Bank", -1, nil},
       {"Treasury cash balance", "TGA", 1, nil},
       {"Overnight repo spread", "Repo", 1, "books"},
       {"Expected policy rate", "Rates", 1, nil},
       {"Core inflation surprise", "CPI", 1, nil},
       {"Dollar funding premium", "Basis", 1, "stable"},
       {"Money supply growth", "M2", -1, nil}
     ]},
    {"risk", "Risk aversion",
     [
       {"Equity volatility", "VIX", 1, "books"},
       {"High yield credit spreads", "Credit", 1, "dollar"},
       {"Nasdaq returns", "NDX", -1, nil},
       {"Gold / equity ratio", "Gold", 1, nil},
       {"Treasury volatility", "MOVE", 1, "dollar"},
       {"Crypto fund cash share", "Cash", 1, "funds"},
       {"Equity put demand", "Puts", 1, nil},
       {"Emerging market outflows", "EM", 1, nil},
       {"Carry trade unwinds", "Carry", 1, "leverage"},
       {"Recession odds", "GDP", 1, nil}
     ]},
    {"funds", "Fund outflows",
     [
       {"US spot ETF redemptions", "ETF", 1, "books"},
       {"IBIT net creations", "IBIT", -1, nil},
       {"FBTC net creations", "FBTC", -1, nil},
       {"GBTC withdrawals", "GBTC", 1, nil},
       {"ETF discount to NAV", "NAV", 1, "books"},
       {"Global Bitcoin fund inflows", "Global", -1, nil},
       {"CME asset manager longs", "CME", -1, "risk"},
       {"Fund BTC allocations", "Funds", -1, nil},
       {"Wealth platform access", "Access", -1, "access"},
       {"Institutional spot bids", "Bids", -1, "books"}
     ]},
    {"supply", "Holder selling",
     [
       {"Long-term holder spending", "Held", 1, nil},
       {"Whale deposits to exchanges", "Whale", 1, "books"},
       {"Corporate BTC purchases", "Buys", -1, nil},
       {"Treasury company sales", "Sales", 1, "risk"},
       {"Government BTC auctions", "Gov", 1, nil},
       {"Creditor BTC distributions", "Pay", 1, nil},
       {"Exchange reserve growth", "Resrv", 1, nil},
       {"Dormant coins reactivated", "Age", 1, nil},
       {"Realized losses", "Loss", 1, "leverage"},
       {"OTC desk inventory", "OTC", 1, "books"}
     ]},
    {"miners", "Miner stress",
     [
       {"Miner BTC sales", "Sales", 1, "supply"},
       {"Mining revenue per hash", "Hash", -1, nil},
       {"Power prices", "Power", 1, nil},
       {"Network difficulty", "Diff", 1, nil},
       {"Miner treasury balances", "BTC", -1, "supply"},
       {"ASIC resale values", "ASIC", -1, nil},
       {"Mining debt maturities", "Debt", 1, "dollar"},
       {"Mining curtailments", "Stops", 1, "network"},
       {"Mining pool payouts", "Pools", -1, nil},
       {"Miner debt service costs", "Cost", 1, nil}
     ]},
    {"leverage", "Long liquidations",
     [
       {"Liquidated BTC longs", "Longs", 1, "books"},
       {"Perpetual funding rates", "Rate", 1, nil},
       {"Leveraged long exposure", "Open", 1, nil},
       {"Long / short ratio", "L/S", 1, nil},
       {"Margin utilization", "Margin", 1, nil},
       {"Collateral shortfalls", "Collat", 1, "stable"},
       {"Liquidations near spot", "Near", 1, nil},
       {"Short covering", "Cover", -1, "books"},
       {"Forced basis unwinds", "Carry", 1, "funds"},
       {"BTC loan-to-value ratios", "LTV", 1, nil}
     ]},
    {"books", "Thin spot bids",
     [
       {"Bid depth within 1%", "Depth", -1, nil},
       {"Exchange bid–ask spread", "Spread", 1, nil},
       {"Market sell imbalance", "Sell", 1, "supply"},
       {"Slippage on BTC sales", "Slip", 1, nil},
       {"Coinbase premium", "US", -1, "funds"},
       {"Spot quote cancellations", "Pull", 1, nil},
       {"OTC bid depth", "OTC", -1, nil},
       {"Market maker inventory limits", "Limit", -1, nil},
       {"Exchange downtime", "Halts", 1, "access"},
       {"Bid replenishment speed", "Refill", -1, nil}
     ]},
    {"stable", "Stablecoin stress",
     [
       {"USDT discount to USD", "USDT", 1, "books"},
       {"USDC discount to USD", "USDC", 1, "books"},
       {"Net stablecoin issuance", "Mint", -1, nil},
       {"Stablecoin exchange inflows", "In", -1, nil},
       {"Issuer redemption delays", "Pay", 1, "access"},
       {"Stablecoin borrow rates", "Yield", 1, "leverage"},
       {"Stable swap imbalance", "Swap", 1, nil},
       {"Stablecoin pool depth", "Depth", -1, nil},
       {"Issuer reserve coverage", "Back", -1, nil},
       {"Fiat settlement delays", "Fiat", 1, "access"}
     ]},
    {"network", "Network disruption",
     [
       {"Chain reorganizations", "Reorg", 1, nil},
       {"Block propagation delays", "Delay", 1, nil},
       {"Hash rate losses", "Hash", 1, "miners"},
       {"Mempool backlog", "Pool", 1, nil},
       {"Confirmation delays", "Conf", 1, "books"},
       {"Critical client defects", "Bugs", 1, nil},
       {"Upgrade readiness", "Ready", -1, nil},
       {"Mining pool concentration", "Share", 1, nil},
       {"Node connectivity", "Nodes", -1, nil},
       {"Wallet service outages", "Wallet", 1, "access"}
     ]},
    {"access", "Access restrictions",
     [
       {"Exchange withdrawal freezes", "Frozen", 1, "books"},
       {"Banking partner exits", "Banks", 1, "stable"},
       {"Custodian losses", "Loss", 1, "funds"},
       {"Spot trading restrictions", "Ban", 1, nil},
       {"Institutional custody access", "Vault", -1, nil},
       {"Exchange enforcement actions", "Rules", 1, nil},
       {"Fiat deposit limits", "Caps", -1, nil},
       {"ETF distribution restrictions", "ETF", 1, "funds"},
       {"BTC capital requirements", "Buffer", 1, nil},
       {"Exchange insolvencies", "Bust", 1, "supply"}
     ]}
  ]

  @channels Enum.map(@branches, &elem(&1, 0))
  @outcome %{id: "yes", name: "Touch $40,000", parents: [], sign: 1}
  @nodes [@outcome] ++
           Enum.flat_map(@branches, fn {id, name, leaves} ->
             children =
               Enum.map(leaves, fn {title, tag, sign, second} ->
                 %{
                   id: title,
                   name: title,
                   tag: tag,
                   parents: Enum.reject([id, second], &is_nil/1),
                   sign: sign
                 }
               end)

             [%{id: id, name: name, parents: ["yes"], sign: 1} | children]
           end)
  @by_id Map.new(@nodes, &{&1.id, &1})
  @leaves Enum.reject(@nodes, &(&1.id in ["yes" | @channels]))

  def nodes, do: @nodes
  def get(id), do: @by_id[id]

  # Only associate reports already grouped by the public chain. A headline
  # explains the prior and is never replayed here as independent evidence.
  @reports %{
    "Holdings" => "supply",
    "Network" => "network",
    "Mining" => "miners",
    "Liquidations" => "leverage",
    "Fund flows" => "funds"
  }

  def reports(points, id) do
    channels = if id in @channels, do: [id], else: get(id).parents

    Enum.filter(points, fn item ->
      item.group == :report and (id == "yes" or @reports[item[:factor]] in channels)
    end)
  end

  @doc "Return marginal probabilities, with a weaker and stronger link scenario for Yes."
  def estimate(prior, evidence) do
    baseline = infer(prior, %{}, 0.65)
    current = if evidence == %{}, do: baseline, else: infer(prior, evidence, 0.65)
    range = for q <- [0.55, 0.75], do: posterior(prior, evidence, q).yes
    %{current: current, baseline: baseline, alternatives: range}
  end

  # A channel is high with probability q given Yes and 1-q given No.
  # A reading has that same reliability relative to its parent, reversing
  # the association for protective readings and averaging shared parents.
  # Enumerate the 2^10 channel states once, marginalizing the 100 leaves.
  @states (for mask <- 0..((1 <<< length(@channels)) - 1) do
             levels =
               @channels |> Enum.with_index() |> Map.new(fn {id, i} -> {id, mask >>> i &&& 1} end)

             {levels, Enum.sum(Map.values(levels))}
           end)

  defp posterior(prior, evidence, q) do
    observations = for {id, ratio} <- evidence, id != "yes", do: {get(id), ratio}
    odds = Map.get(evidence, "yes", 1.0)

    weighted =
      for {levels, highs} <- @states do
        lows = length(@channels) - highs
        y = prior * odds * :math.pow(q, highs) * :math.pow(1 - q, lows)
        n = (1 - prior) * :math.pow(q, lows) * :math.pow(1 - q, highs)

        likelihood =
          Enum.reduce(observations, 1.0, fn {node, ratio}, acc ->
            acc * (1 + (ratio - 1) * probability(node, levels, q))
          end)

        {levels, (y + n) * likelihood, y * likelihood}
      end

    total = Enum.sum_by(weighted, &elem(&1, 1))
    %{yes: Enum.sum_by(weighted, &elem(&1, 2)) / total, states: weighted, total: total}
  end

  defp infer(prior, evidence, q) do
    %{states: states, total: total, yes: yes} = posterior(prior, evidence, q)

    channels =
      Map.new(@channels, fn id ->
        high = Enum.sum_by(states, fn {levels, weight, _} -> levels[id] * weight end)
        {id, high / total}
      end)

    # Unobserved conditional means are linear in the channel marginals.
    # For observed leaves restore their local likelihood before averaging.
    leaves =
      Map.new(@leaves, fn node ->
        case evidence[node.id] do
          nil ->
            {node.id, probability(node, channels, q)}

          ratio ->
            {node.id, observed_mass(states, node, ratio, q) / total}
        end
      end)

    channels |> Map.merge(leaves) |> Map.put("yes", yes)
  end

  defp observed_mass(states, node, ratio, q) do
    Enum.sum_by(states, fn {levels, weight, _} ->
      p = probability(node, levels, q)
      weight * p * ratio / (1 + (ratio - 1) * p)
    end)
  end

  defp probability(%{id: id, parents: ["yes"]}, levels, _), do: levels[id]

  defp probability(%{parents: parents, sign: sign}, levels, q) do
    average = Enum.sum_by(parents, &Map.fetch!(levels, &1)) / length(parents)
    0.5 + sign * (2 * q - 1) * (average - 0.5)
  end
end
