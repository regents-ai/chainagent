defmodule Chainagent.Research.TakeScaffold do
  @moduledoc """
  Turns a plain-English Take about any situation into a structured Cause & Effect Chain,
  along with the affected prediction markets, affected onchain tokens (up or down),
  and live data feeds from `Chainagent.Research.DataCatalog` that watch the chain.

  Works deterministically in milliseconds on any input, powers the homepage and studio
  composers, enriches existing C&E Chain pages, and serves the public `takes_scaffold`
  API, MCP, WebMCP, and CLI tool.
  """

  alias Chainagent.Autotake.MarketFeed
  alias Chainagent.Research
  alias Chainagent.Research.DataCatalog

  @starters [
    %{
      id: "crypto_break",
      label: "Cryptography scare",
      take:
        "Rumors of cryptography breaking cause worry for blockchains because it weakens security, so crypto tokens go down while cybersecurity tokens go up."
    },
    %{
      id: "rate_cut",
      label: "Fed rate cut",
      take:
        "Softer inflation lets the Fed cut rates sooner than expected, easing dollar liquidity so growth tech and crypto rise while short-term treasury yields fall."
    },
    %{
      id: "ai_chips",
      label: "AI chip curbs",
      take:
        "Tighter export controls restrict advanced AI chips overseas, hurting semiconductor supply chains while domestic fabs and defense software gain."
    }
  ]

  @negative_words ~w(down drop drops dropped fall falls fell lose loses losing lost worry worried fear break breaks breaking broken weak weakens weakened hurt hurts hurting crash crashes selloff sell-off compress compresses decline declines delay delays delayed restrict restricts restricted risk risks breach hack vulnerable vulnerability outflow outflows)
  @positive_words ~w(up rise rises rising rose gain gains gaining rally rallies surge surges surging jump jumps boost boosts boosted benefit benefits grow grows growing ease eases easing cut cuts inflows inflow approve approval strong stronger demand accelerate accelerates)

  # Direct entity/ticker recognition over Chainagent's real Coinbase + Base + Robinhood catalog.
  @entity_aliases [
    {"BTC", ~w(bitcoin btc)},
    {"ETH", ~w(ethereum eth ether rollup l2 blob)},
    {"SOL", ~w(solana sol)},
    {"LINK", ~w(chainlink link oracle)},
    {"AAVE", ~w(aave defi lending)},
    {"MSTRc", ~w(microstrategy strategy mstr)},
    {"CRCL", ~w(circle stablecoin usdc crcl)},
    {"PLTR", ~w(palantir pltr defense cyber)},
    {"MSFTc", ~w(microsoft msft azure)},
    {"GOOGLc", ~w(google alphabet googl cloud mandiant)},
    {"NVDAc", ~w(nvidia nvda gpu)},
    {"AAPLc", ~w(apple aapl iphone)},
    {"AMZNc", ~w(amazon amzn aws retail shipping)},
    {"METAc", ~w(meta facebook instagram)},
    {"TSLAc", ~w(tesla tsla ev)},
    {"SPCXc", ~w(spacex starlink space)},
    {"TSM", ~w(tsmc tsm taiwan foundry)},
    {"AMD", ~w(amd)},
    {"MU", ~w(micron mu memory hbm)},
    {"INTC", ~w(intel intc domestic fab)},
    {"DELL", ~w(dell server)},
    {"SPY", ~w(s&p spy equities stocks market)},
    {"QQQ", ~w(nasdaq qqq tech growth)},
    {"SGOV", ~w(treasury t-bill tbill sgov yield bonds cash)},
    {"USO", ~w(oil crude opec hormuz energy petroleum)},
    {"SLV", ~w(silver gold precious metal slv)},
    {"USAR", ~w(rare earth minerals usar)},
    {"BABA", ~w(alibaba baba china)},
    {"GME", ~w(gamestop gme)}
  ]

  @themes [
    %{
      id: :cryptography,
      title: "Cryptography & Blockchain Security",
      category: "security",
      mode: :thesis,
      keywords: [
        "cryptograph",
        "quantum",
        "ecdsa",
        "rsa",
        "sha-256",
        "encryption",
        "private key",
        "zero-day",
        "cybersecurity",
        "cyber security",
        "post-quantum",
        "signature break",
        "security breach"
      ],
      secondary: ["blockchain", "crypto", "security", "cyber", "hack", "vulnerability"],
      sector_note:
        "Onchain equities above (PLTR, MSFTc, GOOGLc) capture security budgets; off-chain pure-play cybersecurity leaders to watch include CRWD, PANW, and NET.",
      steps: [
        %{
          id: "s1",
          role: :trigger,
          role_label: "Trigger",
          label: "Cryptography break rumors surface",
          text:
            "Reports or rumors question the security of elliptic-curve or public-key cryptography.",
          direction: :neutral,
          importance: 5
        },
        %{
          id: "s2",
          role: :mechanism,
          role_label: "Mechanism",
          label: "Blockchain security confidence weakens",
          text:
            "Holders and institutions worry public ledgers could face signature or key-recovery risk before post-quantum upgrades ship.",
          direction: :down,
          importance: 4
        },
        %{
          id: "s3",
          role: :effect,
          role_label: "Effect",
          label: "Crypto & blockchain tokens sell off",
          text:
            "Layer-1 networks and crypto-linked equities reprice lower as security risk premiums jump.",
          direction: :down,
          importance: 4
        },
        %{
          id: "s4",
          role: :counter,
          role_label: "Counter-move",
          label: "Cybersecurity & defense demand rises",
          text:
            "Enterprises and governments accelerate spending on threat response, zero-trust security, and post-quantum migration.",
          direction: :up,
          importance: 4
        }
      ],
      tokens: [
        {"BTC", :down, "s3",
         "Store-of-value confidence depends directly on ECDSA signature security."},
        {"ETH", :down, "s3",
         "Smart-contract settlement faces urgent post-quantum migration risk."},
        {"SOL", :down, "s3",
         "High-beta L1 valuations compress first during core cryptography scares."},
        {"MSTRc", :down, "s3", "Leveraged Bitcoin treasury amplifies L1 security drawdowns."},
        {"CRCL", :down, "s3",
         "Onchain settlement and stablecoin velocity slow during protocol fear."},
        {"PLTR", :up, "s4", "Government and enterprise cyber-defense budgets accelerate."},
        {"MSFTc", :up, "s4", "Enterprise security suite captures emergency remediation demand."},
        {"GOOGLc", :up, "s4",
         "Cloud security (Mandiant) and post-quantum tooling see urgent spend."},
        {"SGOV", :up, "s2", "Short-duration T-bills absorb risk-off rotation out of crypto."}
      ],
      predictions: [
        %{
          id: "p1",
          question:
            "Will a credible quantum or cryptographic break of ECC/RSA be demonstrated before 2028?",
          direction: :up,
          why: "Direct probability barometer for the trigger rumor becoming verified fact.",
          step_id: "s1",
          query: "quantum cryptography bitcoin"
        },
        %{
          id: "p2",
          question: "Will Bitcoin or Ethereum ship an emergency post-quantum upgrade this year?",
          direction: :up,
          why: "Protocol governance response if signature security confidence weakens.",
          step_id: "s2",
          query: "bitcoin ethereum quantum fork"
        },
        %{
          id: "p3",
          question: "Will BTC close below its prior quarter low following security headlines?",
          direction: :up,
          why: "Captures downside tail repricing across major blockchain assets.",
          step_id: "s3",
          query: "bitcoin price"
        }
      ],
      feed_keys: [
        {"ethresearch",
         "Core cryptography, post-quantum signatures, and protocol security threads."},
        {"geth_releases", "Execution client advisories and emergency hard-fork patches."},
        {"cloudflare_blog", "Internet cryptography, TLS/PQ rollouts, and security postmortems."},
        {"coindesk", "Crypto market repricing and institutional security coverage."}
      ]
    },
    %{
      id: :rates_macro,
      title: "Rates & Liquidity Shift",
      category: "macro",
      mode: :prediction,
      keywords: [
        "rate cut",
        "rate hike",
        "fed ",
        "fomc",
        "interest rate",
        "inflation",
        "cpi",
        "powell",
        "liquidity",
        "treasury yield",
        "monetary policy",
        "recession"
      ],
      secondary: ["rates", "fed", "yield", "dollar", "macro", "central bank"],
      sector_note: nil,
      steps: [
        %{
          id: "s1",
          role: :trigger,
          role_label: "Trigger",
          label: "Inflation or Fed guidance shifts",
          text:
            "Incoming inflation prints or FOMC commentary change the expected policy rate path.",
          direction: :neutral,
          importance: 5
        },
        %{
          id: "s2",
          role: :mechanism,
          role_label: "Mechanism",
          label: "Real yields and dollar liquidity reprice",
          text:
            "Discount rates adjust across duration assets as funding conditions ease or tighten.",
          direction: :up,
          importance: 4
        },
        %{
          id: "s3",
          role: :effect,
          role_label: "Effect",
          label: "Growth tech and crypto re-rate",
          text:
            "Long-duration equities and liquid crypto tokens move sharply with real-yield shifts.",
          direction: :up,
          importance: 4
        },
        %{
          id: "s4",
          role: :counter,
          role_label: "Counter-move",
          label: "Short-term cash yields adjust",
          text: "Front-end Treasury yields compress as money-market returns follow policy rates.",
          direction: :down,
          importance: 3
        }
      ],
      tokens: [
        {"QQQ", :up, "s3", "Long-duration tech valuations expand when discount rates fall."},
        {"BTC", :up, "s3", "Global liquidity barometer responds quickly to easing cycles."},
        {"ETH", :up, "s3", "High-beta onchain risk asset benefits from looser funding."},
        {"SPY", :up, "s3", "Broad U.S. equities gain as financial conditions ease."},
        {"SGOV", :down, "s4", "0-3 month Treasury ETF yield declines directly with policy cuts."}
      ],
      predictions: [
        %{
          id: "p1",
          question: "Will the Fed cut interest rates at the next FOMC meeting?",
          direction: :up,
          why: "Primary catalyst setting front-end funding costs and liquidity.",
          step_id: "s1",
          query: "Fed rate cut FOMC"
        },
        %{
          id: "p2",
          question: "Will U.S. headline CPI print below consensus on the next release?",
          direction: :up,
          why: "Cooling inflation gives policymakers room to ease sooner.",
          step_id: "s2",
          query: "US inflation CPI"
        },
        %{
          id: "p3",
          question: "Will the 10-year Treasury yield finish the quarter lower?",
          direction: :up,
          why: "Confirms easing transmits from policy expectations to long-duration assets.",
          step_id: "s3",
          query: "Treasury yield Fed"
        }
      ],
      feed_keys: [
        {"fed_press", "Official FOMC statements, rate decisions, and balance-sheet updates."},
        {"sec_edgar", "Corporate funding, debt issuance, and ETF flow filings."},
        {"arxiv_qfin", "Macro liquidity and market microstructure research."},
        {"coindesk", "Crypto sensitivity to Fed policy and dollar liquidity."}
      ]
    },
    %{
      id: :ai_chips,
      title: "AI Compute & Semiconductor Supply",
      category: "ai",
      mode: :thesis,
      keywords: [
        "export control",
        "export rule",
        "ai chip",
        "semiconductor",
        "gpu",
        "foundry",
        "taiwan",
        "tsmc",
        "nvidia",
        "data center",
        "compute",
        "hbm"
      ],
      secondary: ["ai", "chip", "chips", "silicon", "fab", "hardware", "model"],
      sector_note: nil,
      steps: [
        %{
          id: "s1",
          role: :trigger,
          role_label: "Trigger",
          label: "AI chip policy or supply shift",
          text:
            "New export controls, foundry constraints, or capex changes hit advanced compute supply.",
          direction: :neutral,
          importance: 5
        },
        %{
          id: "s2",
          role: :mechanism,
          role_label: "Mechanism",
          label: "Cross-border supply chains re-route",
          text:
            "Restricted shipments compress overseas volume while buyers scramble for compliant capacity.",
          direction: :down,
          importance: 4
        },
        %{
          id: "s3",
          role: :effect,
          role_label: "Effect",
          label: "Exposed chipmakers face near-term drag",
          text:
            "Semiconductor and overseas cloud revenue estimates adjust to licensing friction.",
          direction: :down,
          importance: 4
        },
        %{
          id: "s4",
          role: :counter,
          role_label: "Counter-move",
          label: "Domestic fabs and defense software gain",
          text: "Onshore semiconductor incentives and sovereign AI software pick up share.",
          direction: :up,
          importance: 4
        }
      ],
      tokens: [
        {"NVDAc", :down, "s3",
         "Tighter export rules cap high-margin overseas accelerator shipments."},
        {"TSM", :down, "s3",
         "Leading-edge foundry carries direct cross-border licensing sensitivity."},
        {"AMD", :down, "s3",
         "Data-center GPU alternatives face the same export compliance ceiling."},
        {"BABA", :down, "s3",
         "Overseas cloud workloads face tighter access to frontier accelerators."},
        {"INTC", :up, "s4", "Domestic fab capacity benefits from onshore chip policy priority."},
        {"PLTR", :up, "s4",
         "Sovereign AI and defense analytics gain from national-security spend."},
        {"USAR", :up, "s4",
         "Domestic critical-minerals supply benefits from supply-chain localization."}
      ],
      predictions: [
        %{
          id: "p1",
          question: "Will the U.S. expand semiconductor export restrictions this year?",
          direction: :up,
          why: "Direct policy trigger tightening cross-border GPU shipments.",
          step_id: "s1",
          query: "AI chip export controls China"
        },
        %{
          id: "p2",
          question: "Will NVIDIA beat data-center revenue guidance despite export curbs?",
          direction: :down,
          why: "Measures whether hyperscaler demand offsets restricted overseas orders.",
          step_id: "s3",
          query: "NVIDIA revenue"
        },
        %{
          id: "p3",
          question: "Will TSMC or Intel announce new U.S. advanced-node capacity expansion?",
          direction: :up,
          why: "Tracks capital rotating into onshore semiconductor supply.",
          step_id: "s4",
          query: "TSMC Intel US fab"
        }
      ],
      feed_keys: [
        {"openai_news", "Frontier model compute demand and infrastructure announcements."},
        {"sec_edgar", "Chipmaker 8-K export-control disclosures and capex guidance."},
        {"hn_frontpage", "Developer and infrastructure signals on GPU availability."},
        {"arxiv_ai", "Model efficiency shifts that alter compute demand."}
      ]
    },
    %{
      id: :energy_shock,
      title: "Supply & Commodity Shock",
      category: "macro",
      mode: :thesis,
      keywords: [
        "oil",
        "crude",
        "hormuz",
        "opec",
        "tanker",
        "shipping",
        "energy",
        "pipeline",
        "sanction",
        "commodity",
        "silver",
        "rare earth",
        "drought",
        "grain",
        "harvest",
        "harbour",
        "harbor",
        "canal",
        "port strike"
      ],
      secondary: [
        "supply chain",
        "port",
        "freight",
        "war",
        "geopolitic",
        "tariff",
        "dock",
        "strike"
      ],
      sector_note: nil,
      steps: [
        %{
          id: "s1",
          role: :trigger,
          role_label: "Trigger",
          label: "Supply route or commodity disruption",
          text:
            "Physical supply bottlenecks or geopolitical friction restrict energy and cargo flows.",
          direction: :neutral,
          importance: 5
        },
        %{
          id: "s2",
          role: :mechanism,
          role_label: "Mechanism",
          label: "Input costs and inflation expectations rise",
          text:
            "Higher energy and freight prices squeeze margins and complicate central-bank easing.",
          direction: :up,
          importance: 4
        },
        %{
          id: "s3",
          role: :effect,
          role_label: "Effect",
          label: "Energy and hard assets rally",
          text: "Crude oil, precious metals, and strategic supply tokens reprice higher.",
          direction: :up,
          importance: 4
        },
        %{
          id: "s4",
          role: :counter,
          role_label: "Counter-move",
          label: "Rate-sensitive equities and crypto soften",
          text:
            "Sticky inflation risk weighs on consumer logistics, equities, and high-beta tokens.",
          direction: :down,
          importance: 3
        }
      ],
      tokens: [
        {"USO", :up, "s3",
         "Direct exposure to crude oil price spikes during supply disruptions."},
        {"SLV", :up, "s3", "Hard-asset hedge against inflation shocks and geopolitical stress."},
        {"USAR", :up, "s3",
         "Strategic domestic supply chains gain urgency during trade friction."},
        {"PLTR", :up, "s3",
         "Defense and logistics intelligence demand rises under conflict risk."},
        {"AMZNc", :down, "s4", "Higher freight and fuel costs compress fulfillment margins."},
        {"SPY", :down, "s4", "Broad equities face margin pressure and delayed rate cuts."}
      ],
      predictions: [
        %{
          id: "p1",
          question: "Will commodity and energy prices finish the quarter higher?",
          direction: :up,
          why: "Direct price gauge of physical supply tightening.",
          step_id: "s3",
          query: "commodity oil inflation prices"
        },
        %{
          id: "p2",
          question: "Will supply or shipping disruptions persist past 30 days?",
          direction: :up,
          why: "Duration decides whether a supply shock feeds into core inflation.",
          step_id: "s1",
          query: "supply chain shipping disruption"
        },
        %{
          id: "p3",
          question: "Will sticky goods inflation delay the next Fed rate cut?",
          direction: :up,
          why: "Links the supply shock to broader equity and crypto repricing.",
          step_id: "s4",
          query: "Fed rate cut inflation"
        }
      ],
      feed_keys: [
        {"fed_press", "Policy response to energy-driven inflation expectations."},
        {"sec_edgar", "Corporate margin and supply-chain risk filings."},
        {"coindesk", "Macro risk-off spillover into digital assets."},
        {"hn_frontpage", "Global infrastructure and logistics reporting."}
      ]
    },
    %{
      id: :crypto_flows,
      title: "Onchain Adoption & ETF Flows",
      category: "crypto",
      mode: :thesis,
      keywords: [
        "etf",
        "inflow",
        "outflow",
        "blob",
        "rollup",
        "staking",
        "ethereum",
        "bitcoin",
        "solana",
        "blockchain",
        "stablecoin",
        "defi",
        "onchain"
      ],
      secondary: ["crypto", "token", "l2", "eth", "btc", "sol"],
      sector_note: nil,
      steps: [
        %{
          id: "s1",
          role: :trigger,
          role_label: "Trigger",
          label: "Onchain demand or fund-flow catalyst",
          text: "Spot ETF flows, protocol upgrades, or stablecoin velocity shift net demand.",
          direction: :neutral,
          importance: 5
        },
        %{
          id: "s2",
          role: :mechanism,
          role_label: "Mechanism",
          label: "Settlement demand meets circulating supply",
          text: "Sustained inflows tighten exchange float and lift protocol fee revenue.",
          direction: :up,
          importance: 4
        },
        %{
          id: "s3",
          role: :effect,
          role_label: "Effect",
          label: "Major crypto & onchain equities move",
          text: "Core L1 tokens and crypto-native equities reprice with net flow momentum.",
          direction: :up,
          importance: 4
        }
      ],
      tokens: [
        {"ETH", :up, "s3", "Captures L2 settlement fees and institutional spot ETF demand."},
        {"BTC", :up, "s3", "Primary liquidity anchor for spot crypto ETF flows."},
        {"SOL", :up, "s3", "High-beta retail and onchain activity beneficiary."},
        {"CRCL", :up, "s3", "Stablecoin issuer gains directly from rising onchain settlement."},
        {"MSTRc", :up, "s3", "Equity proxy with high beta to Bitcoin flow momentum."}
      ],
      predictions: [
        %{
          id: "p1",
          question: "Will spot ETH and BTC ETFs post net positive inflows this month?",
          direction: :up,
          why: "Tracks whether institutional demand sustains the thesis.",
          step_id: "s1",
          query: "Bitcoin Ethereum ETF inflows"
        },
        %{
          id: "p2",
          question: "Will Ethereum hit a new cycle high this year?",
          direction: :up,
          why: "Direct market expression of sustained onchain settlement demand.",
          step_id: "s3",
          query: "Ethereum price high"
        }
      ],
      feed_keys: [
        {"ethereum_blog", "Official protocol upgrade schedules and fee-market releases."},
        {"base_blog", "L2 sequencer throughput and onchain usage milestones."},
        {"coindesk", "Spot ETF net flows and crypto policy updates."},
        {"the_block", "DeFi volume, stablecoin supply, and market structure."}
      ]
    }
  ]

  @doc "Curated one-tap plain-English starter Takes."
  @spec starters() :: [map()]
  def starters, do: @starters

  @doc "Returns the lead starter Take scaffold (cryptography scare)."
  @spec default(keyword()) :: map()
  def default(opts \\ []) do
    build(hd(@starters).take, opts)
  end

  @doc "Looks up a starter Take by id, falling back to the lead starter."
  @spec starter_text(String.t()) :: String.t()
  def starter_text(id) do
    case Enum.find(@starters, &(&1.id == id)) do
      %{take: take} -> take
      nil -> hd(@starters).take
    end
  end

  @doc """
  Scaffolds any plain-English Take into a Cause & Effect Chain with affected
  predictions, affected onchain tokens (up or down), and watching data feeds.
  """
  @spec build(String.t(), keyword()) :: map()
  def build(raw_text, opts \\ []) when is_binary(raw_text) do
    text = normalize_input(raw_text)
    lower = String.downcase(text)
    theme = detect_theme(lower)
    inverted? = theme_inverted?(theme, lower)

    custom? = is_nil(theme) and Keyword.get(opts, :studio?, false)

    {steps, tokens, predictions, feeds} =
      if custom? do
        custom_draft(text, lower)
      else
        {build_steps(text, lower, theme, inverted?), build_tokens(text, lower, theme, inverted?),
         build_predictions(text, lower, theme, inverted?, opts), build_feeds(lower, theme)}
      end

    %{
      input: text,
      title:
        if(custom? and match?([_], steps),
          do: safe_slice(text, 200),
          else: build_title(text, theme)
        ),
      claim: build_claim(text),
      mode: detect_mode(lower, theme),
      category: if(theme, do: theme.category, else: "markets"),
      theme_id: if(theme, do: theme.id, else: :custom),
      steps: date_steps(steps, Date.utc_today()),
      predictions: predictions,
      tokens: tokens,
      sector_note: if(theme, do: theme.sector_note, else: nil),
      feeds: feeds
    }
  end

  @doc "Start the interactive builder with matched inputs and markets."
  def draft(text), do: build(text, include_db_markets?: true, studio?: true)

  # A question without a matching theme need not be a trade. Leave room for
  # the author to add consequences instead of seeding generic market moves.
  defp custom_draft(text, lower) do
    steps =
      case split_clauses(text) do
        [_, _ | _] ->
          extract_clause_steps(text, lower)

        _ ->
          trigger = make_step("s1", :trigger, "Trigger", text, :neutral, 5)
          [%{trigger | label: safe_slice(text, 300)}]
      end

    effect = Enum.find(steps, List.last(steps), &(&1.role == :effect))
    tokens = Enum.map(mentioned_tokens(text, token_catalog()), &%{&1 | step_id: effect.id})

    {steps, tokens, find_db_markets(lower), score_catalog_feeds(lower, :matched)}
  end

  @doc "Edit a draft step or add a consequence to the selected step before saving."
  def change_step(scaffold, %{
        "step_id" => id,
        "operation" => action,
        "label" => label,
        "text" => text
      }) do
    label = safe_slice(label, 300)
    text = safe_slice(text, 5000)

    case {label, Enum.find(scaffold.steps, &(&1.id == id)), action} do
      {"", _, _} ->
        scaffold

      {_, nil, _} ->
        scaffold

      {_, step, "edit"} ->
        updated = Map.merge(step, %{label: label, text: text, edited?: true})
        %{scaffold | steps: Enum.map(scaffold.steps, &if(&1.id == id, do: updated, else: &1))}

      {_, step, "branch"} ->
        branch = %{
          id: "branch-#{length(scaffold.steps) + 1}",
          parent_id: step.id,
          label: label,
          text: text,
          role: :branch,
          role_label: "Branch",
          event_on: Date.utc_today(),
          direction: :neutral,
          importance: 3
        }

        %{scaffold | steps: scaffold.steps ++ [branch]}
    end
  end

  @doc """
  Computes active steps, active up/down onchain tokens, active predictions, and
  working conviction percentage after applying user-toggled step exclusions.
  """
  @spec apply_exclusions(map(), MapSet.t()) :: map()
  def apply_exclusions(scaffold, excluded \\ MapSet.new()) do
    # Branches are appended after their parent. Turning a parent back on
    # restores its children without losing exclusions made on individual steps.
    {steps, _} =
      Enum.map_reduce(scaffold.steps, excluded, fn step, off ->
        blocked? = MapSet.member?(off, Map.get(step, :parent_id))
        active? = not (blocked? or MapSet.member?(off, step.id))

        {Map.merge(step, %{
           active?: active?,
           blocked?: blocked?,
           excluded?: MapSet.member?(excluded, step.id)
         }), if(active?, do: off, else: MapSet.put(off, step.id))}
      end)

    active_ids = steps |> Enum.filter(& &1.active?) |> MapSet.new(& &1.id)
    active_count = MapSet.size(active_ids)
    total_count = max(length(steps), 1)

    tokens =
      Enum.map(scaffold.tokens, fn token ->
        Map.put(
          token,
          :active?,
          MapSet.member?(active_ids, token.step_id) or active_count == total_count
        )
      end)

    predictions =
      Enum.map(scaffold.predictions, fn pred ->
        Map.put(
          pred,
          :active?,
          MapSet.member?(active_ids, pred.step_id) or active_count == total_count
        )
      end)

    conviction =
      if active_count == 0 do
        0
      else
        round(active_count / total_count * 84)
      end

    Map.merge(scaffold, %{
      steps: steps,
      tokens: tokens,
      tokens_down: Enum.filter(tokens, &(&1.direction == :down)),
      tokens_up: Enum.filter(tokens, &(&1.direction == :up)),
      predictions: predictions,
      active_steps: active_count,
      total_steps: length(steps),
      conviction: conviction
    })
  end

  @doc """
  Analyzes an existing `Research.Chain` (its claim, title, description, and nodes)
  to show which predictions, onchain tokens, and data feeds are affected.
  """
  @spec analyze_chain(map()) :: map()
  def analyze_chain(chain) do
    node_titles =
      chain
      |> Map.get(:nodes, [])
      |> Enum.map(&Map.get(&1, :title))
      |> Enum.reject(&is_nil/1)
      |> Enum.take(6)

    combined =
      [Map.get(chain, :claim), Map.get(chain, :title), Map.get(chain, :description) | node_titles]
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.join(". ")

    combined
    |> build(include_db_markets?: false)
    |> apply_exclusions()
  end

  @doc "Returns true when `text` matches the normalized input used to build `scaffold`."
  @spec same_input?(String.t() | nil, map() | nil) :: boolean()
  def same_input?(_text, nil), do: false

  def same_input?(text, %{input: input}) do
    normalize_compare(text) == normalize_compare(input)
  end

  @doc "Returns the normalized text length for minimum-length checks."
  @spec normalized_length(String.t() | nil) :: non_neg_integer()
  def normalized_length(text), do: text |> normalize_compare() |> String.length()

  @doc """
  Builds a `ChainPicture`-ready preview chain from the active steps of a scaffold
  view so the composer can render a live dated Canvas with flowing causal links.
  """
  @spec preview_chain(map()) :: map()
  def preview_chain(view) do
    active_steps = Enum.filter(view.steps, &Map.get(&1, :active?, true))

    nodes =
      Enum.map(active_steps, fn step ->
        %{
          id: step.id,
          kind: if(step.role == :trigger, do: :evidence, else: :point),
          title: step.label,
          comment: step.text,
          event_on: Map.get(step, :event_on, Date.utc_today()),
          importance: step.importance,
          citations: [],
          reading: nil,
          referenced_chain: nil
        }
      end)

    links =
      active_steps
      |> step_link_pairs()
      |> Enum.map(fn {from_step, to_step} ->
        %{
          from_node_id: from_step.id,
          to_node_id: to_step.id,
          relation: :led_to
        }
      end)

    %{
      title: view.title,
      claim: view.claim,
      nodes: nodes,
      links: links
    }
  end

  @doc """
  Persists a scaffolded Cause & Effect Chain as a real private `Research.Chain`
  with dated `:point` nodes connected by `:led_to` links.
  """
  @spec persist_chain(map(), map(), MapSet.t()) :: {:ok, Research.Chain.t()} | {:error, term()}
  def persist_chain(scaffold, actor, excluded \\ MapSet.new()) do
    view = apply_exclusions(scaffold, excluded)
    active_steps = Enum.filter(view.steps, & &1.active?)

    if active_steps == [] do
      {:error, :no_active_steps}
    else
      attrs = %{
        title: safe_slice(view.title, 200),
        claim: safe_slice(view.claim, 300),
        mode: view.mode,
        description: format_chain_description(view)
      }

      with {:ok, chain} <- Research.create_chain(attrs, actor: actor),
           {:ok, paired, rev} <- create_step_nodes(chain.id, active_steps, chain.revision, actor),
           {:ok, _rev} <- link_step_nodes(chain.id, paired, rev, actor) do
        {:ok, chain}
      end
    end
  end

  @doc "JSON-ready map for `GET /api/v1/takes/scaffold` and MCP/WebMCP `takes_scaffold`."
  @spec to_json(map()) :: map()
  def to_json(scaffold) do
    view = apply_exclusions(scaffold)

    %{
      take: view.input,
      chain: %{
        title: view.title,
        claim: view.claim,
        mode: Atom.to_string(view.mode),
        category: view.category,
        steps:
          Enum.map(view.steps, fn step ->
            %{
              id: step.id,
              role: Atom.to_string(step.role),
              label: step.label,
              detail: step.text,
              direction: Atom.to_string(step.direction),
              importance: step.importance
            }
          end)
      },
      affected_predictions:
        Enum.map(view.predictions, fn pred ->
          %{
            question: pred.question,
            direction: Atom.to_string(pred.direction),
            why: pred.why,
            step_id: pred.step_id,
            market_id: pred.market_id,
            search_url: pred.search_url
          }
        end),
      affected_tokens: %{
        down: Enum.map(view.tokens_down, &token_json/1),
        up: Enum.map(view.tokens_up, &token_json/1)
      },
      sector_note: view.sector_note,
      watching_feeds:
        Enum.map(view.feeds, fn feed ->
          %{
            key: feed.key,
            name: feed.name,
            publisher: feed.publisher,
            cadence: feed.cadence,
            why: feed.why
          }
        end)
    }
  end

  # ---- Persistence helpers ----

  defp create_step_nodes(chain_id, steps, revision, actor) do
    Enum.reduce_while(steps, {:ok, [], revision}, fn step, {:ok, acc, rev} ->
      params = %{
        kind: :point,
        title: safe_slice(step.label, 300),
        comment: safe_slice(step.text, 5000),
        event_on: Map.get(step, :event_on, Date.utc_today()),
        importance: step.importance,
        expected_revision: rev
      }

      case Research.add_node(chain_id, params, actor: actor) do
        {:ok, node} -> {:cont, {:ok, acc ++ [{step, node}], rev + 1}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp link_step_nodes(chain_id, [_, _ | _] = paired, revision, actor) do
    nodes_by_step = Map.new(paired, fn {step, node} -> {step.id, node} end)

    paired
    |> Enum.map(&elem(&1, 0))
    |> step_link_pairs()
    |> Enum.reduce_while({:ok, revision}, fn {from_step, to_step}, {:ok, rev} ->
      from_node = Map.fetch!(nodes_by_step, from_step.id)
      to_node = Map.fetch!(nodes_by_step, to_step.id)

      params = %{
        from_node_id: from_node.id,
        to_node_id: to_node.id,
        relation: :led_to,
        expected_revision: rev
      }

      case Research.add_link(chain_id, params, actor: actor) do
        {:ok, _link} -> {:cont, {:ok, rev + 1}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp link_step_nodes(_chain_id, _paired, rev, _actor), do: {:ok, rev}

  defp date_steps(steps, today) do
    last = max(length(steps) - 1, 0)

    steps
    |> Enum.with_index()
    |> Enum.map(fn {step, idx} ->
      Map.put(step, :event_on, Date.add(today, -2 * (last - idx)))
    end)
  end

  defp step_link_pairs(steps) do
    {branches, original} = Enum.split_with(steps, &Map.has_key?(&1, :parent_id))
    by_id = Map.new(steps, &{&1.id, &1})
    original_pairs(original) ++ Enum.map(branches, &{Map.fetch!(by_id, &1.parent_id), &1})
  end

  defp original_pairs([s1, s2, s3, %{role: :counter} = s4]),
    do: [{s1, s2}, {s2, s3}, {s2, s4}]

  defp original_pairs([cause, %{role: :effect} = effect, %{role: :counter} = counter]),
    do: [{cause, effect}, {cause, counter}]

  defp original_pairs([%{role: :effect}, %{role: :counter}]), do: []

  defp original_pairs(steps) do
    steps
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [from_step, to_step] -> {from_step, to_step} end)
  end

  defp format_chain_description(view) do
    down = view.tokens_down |> Enum.filter(& &1.active?) |> Enum.map_join(", ", & &1.symbol)
    up = view.tokens_up |> Enum.filter(& &1.active?) |> Enum.map_join(", ", & &1.symbol)
    feeds = Enum.map_join(view.feeds, ", ", & &1.name)

    [
      "Take: #{view.input}",
      if(down != "", do: "Tokens pressured: #{down}"),
      if(up != "", do: "Tokens boosted: #{up}"),
      if(feeds != "", do: "Suggested feeds: #{feeds}")
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n")
    |> safe_slice(5000)
  end

  # ---- Theme detection & polarity ----

  defp detect_theme(lower) do
    scored =
      for theme <- @themes do
        primary = Enum.count(theme.keywords, &String.contains?(lower, &1))
        secondary = Enum.count(theme.secondary, &String.contains?(lower, &1))
        score = primary * 3 + secondary
        {score, primary, theme}
      end

    case Enum.max_by(scored, fn {score, primary, _} -> {score, primary} end, fn -> {0, 0, nil} end) do
      {score, primary, theme} when score >= 3 or (primary >= 1 and score >= 2) -> theme
      _none -> nil
    end
  end

  # Detects when a matched theme is expressed in the opposite direction (e.g. rate hike vs rate cut,
  # or crypto outflow vs inflow).
  defp theme_inverted?(nil, _lower), do: false

  defp theme_inverted?(%{id: :rates_macro}, lower) do
    Enum.any?(
      ["hike", "higher for longer", "hot inflation", "hawkish", "tighten", "delay rate"],
      &String.contains?(lower, &1)
    )
  end

  defp theme_inverted?(%{id: :ai_chips}, lower) do
    not Enum.any?(
      ["restrict", "curb", "ban", "hurt", "sanction", "control", "block", "shortage"],
      &String.contains?(lower, &1)
    ) and
      Enum.any?(
        ["boom", "surge", "capex", "breakthrough", "rally", "expand", "demand"],
        &String.contains?(lower, &1)
      )
  end

  defp theme_inverted?(%{id: :crypto_flows}, lower) do
    clause_direction(lower) == :down
  end

  defp theme_inverted?(_theme, _lower), do: false

  # ---- Step scaffolding ----

  defp build_steps(text, lower, nil, _inverted?) do
    extract_clause_steps(text, lower)
  end

  defp build_steps(text, lower, theme, inverted?) do
    starter? = Enum.any?(@starters, &(String.downcase(&1.take) == lower))
    custom_clauses = if starter?, do: [], else: split_clauses(text)

    case custom_clauses do
      [_, _, _ | _] -> merge_clauses_with_theme(custom_clauses, theme.steps, inverted?)
      _fewer -> maybe_invert_steps(theme.steps, inverted?)
    end
  end

  defp maybe_invert_steps(steps, true), do: invert_steps(steps, "")
  defp maybe_invert_steps(steps, false), do: steps

  defp merge_clauses_with_theme(clauses, theme_steps, inverted?) do
    steps = if inverted?, do: invert_steps(theme_steps, ""), else: theme_steps

    steps
    |> Enum.with_index()
    |> Enum.map(fn {step, idx} -> merge_clause_step(step, Enum.at(clauses, idx)) end)
  end

  defp merge_clause_step(step, nil), do: step

  defp merge_clause_step(step, clause) do
    dir = clause_direction(String.downcase(clause))
    direction = if dir == :neutral, do: step.direction, else: dir

    %{
      step
      | text: sentence_case(clause),
        direction: direction
    }
  end

  defp invert_steps(steps, _lower) do
    Enum.map(steps, fn step ->
      %{step | direction: flip_direction(step.direction)}
    end)
  end

  defp extract_clause_steps(text, lower) do
    clauses = split_clauses(text)

    case clauses do
      [c1, c2, c3, c4 | _] ->
        [
          make_step("s1", :trigger, "Trigger", c1, :neutral, 5),
          make_step("s2", :mechanism, "Mechanism", c2, clause_direction(c2), 4),
          make_step("s3", :effect, "Effect", c3, default_effect_dir(c3, lower), 4),
          make_step("s4", :counter, "Counter-move", c4, default_counter_dir(c4, c3), 3)
        ]

      [c1, c2, c3] ->
        [
          make_step("s1", :trigger, "Trigger", c1, :neutral, 5),
          make_step("s2", :mechanism, "Mechanism", c2, clause_direction(c2), 4),
          make_step("s3", :effect, "Effect", c3, default_effect_dir(c3, lower), 4)
        ]

      [c1, c2] ->
        [
          make_step("s1", :trigger, "Trigger", c1, :neutral, 5),
          make_step("s2", :effect, "Effect", c2, default_effect_dir(c2, lower), 4)
        ]

      _single ->
        dir = clause_direction(lower)

        [
          make_step("s1", :trigger, "Trigger", text, :neutral, 5),
          %{
            id: "s2",
            role: :mechanism,
            role_label: "Mechanism",
            label: "Market expectations reprice",
            text: "Traders and data feeds update probabilities as confirming evidence arrives.",
            direction: dir,
            importance: 4
          },
          %{
            id: "s3",
            role: :effect,
            role_label: "Effect",
            label:
              if(dir == :down, do: "Exposed assets face pressure", else: "Exposed assets re-rate"),
            text: "Directly exposed tokens and related prediction markets absorb the shift.",
            direction: if(dir == :neutral, do: :up, else: dir),
            importance: 4
          }
        ]
    end
  end

  defp make_step(id, role, role_label, clause, direction, importance) do
    %{
      id: id,
      role: role,
      role_label: role_label,
      label: short_label(clause, role_label),
      text: sentence_case(clause),
      direction: direction,
      importance: importance
    }
  end

  defp split_clauses(text) do
    text
    |> String.split(
      ~r/\s*(?:,\s*(?:so|while|whereas|causing|leading to|pushing|driving|hurting|boosting|lifting)\b|\b(?:because|therefore|while|whereas|so that|leading to|resulting in)\b|[.;](?=\s|$))\s*/i,
      trim: true
    )
    |> Enum.map(&String.trim(&1, " ,;:"))
    |> Enum.reject(&(String.length(&1) < 6))
    |> Enum.take(4)
  end

  # ---- Token mapping (strictly grounded in MarketFeed + OnchainStocks) ----

  defp build_tokens(text, lower, theme, inverted?) do
    catalog = token_catalog()
    direct = mentioned_tokens(text, catalog)
    themed = resolve_themed_tokens(theme, catalog, inverted?)

    merged =
      (direct ++ themed)
      |> Enum.uniq_by(& &1.symbol)
      |> Enum.take(9)

    if merged == [] do
      fallback_tokens(lower, catalog)
    else
      merged
    end
  end

  defp resolve_themed_tokens(nil, _catalog, _inverted?), do: []

  defp resolve_themed_tokens(theme, catalog, inverted?) do
    Enum.flat_map(theme.tokens, fn {symbol, dir, step_id, why} ->
      effective_dir = if inverted?, do: flip_direction(dir), else: dir

      case Map.get(catalog, symbol) do
        nil -> []
        meta -> [Map.merge(meta, %{direction: effective_dir, step_id: step_id, why: why})]
      end
    end)
  end

  defp mentioned_tokens(text, catalog) do
    clauses = split_clauses(text)
    clauses = if clauses == [], do: [text], else: clauses

    for {symbol, aliases} <- @entity_aliases,
        meta = Map.get(catalog, symbol),
        not is_nil(meta),
        clause = Enum.find(clauses, &mentions_any?(String.downcase(&1), aliases)),
        not is_nil(clause) do
      dir = clause_direction(String.downcase(clause))
      direction = if dir == :neutral, do: :up, else: dir

      Map.merge(meta, %{
        direction: direction,
        step_id: "s3",
        why: "Named directly in your Take: \"#{safe_slice(clause, 90)}\"."
      })
    end
  end

  defp fallback_tokens(lower, catalog) do
    dir = clause_direction(lower)
    primary_dir = if dir == :neutral, do: :down, else: dir
    hedge_dir = flip_direction(primary_dir)

    [
      {"SPY", primary_dir, "s3", "Broad U.S. equity benchmark absorbs macro and event risk."},
      {"QQQ", primary_dir, "s3",
       "Growth equities reprice fastest on sentiment and liquidity shifts."},
      {"BTC", primary_dir, "s3", "24/7 liquid crypto market reflects real-time risk appetite."},
      {"SGOV", hedge_dir, "s3",
       "Short-term Treasury bills act as the onchain cash parking venue."}
    ]
    |> Enum.flat_map(fn {symbol, direction, step_id, why} ->
      case Map.get(catalog, symbol) do
        nil -> []
        meta -> [Map.merge(meta, %{direction: direction, step_id: step_id, why: why})]
      end
    end)
  end

  defp token_catalog do
    assets = MarketFeed.supported_assets()

    crypto =
      for item <- assets.crypto do
        {item.symbol,
         %{
           symbol: item.symbol,
           pair: item.pair,
           name: item.name,
           venue: item.venue,
           chain: "crypto",
           kind: :crypto
         }}
      end

    stocks =
      for stock <- assets.onchain_stocks do
        chain_label = if stock.chain == "base", do: "Base", else: "Robinhood"

        {stock.symbol,
         %{
           symbol: stock.symbol,
           pair: stock.pair,
           name: stock.name,
           venue: "#{chain_label} · #{stock.venue}",
           chain: stock.chain,
           kind: :onchain_stock
         }}
      end

    Map.new(crypto ++ stocks)
  end

  # ---- Predictions ----

  defp build_predictions(text, lower, theme, inverted?, opts) do
    db_matches =
      if Keyword.get(opts, :include_db_markets?, false) do
        find_db_markets(lower)
      else
        []
      end

    themed = resolve_themed_predictions(theme, text, lower, inverted?)

    (db_matches ++ themed)
    |> Enum.uniq_by(&String.downcase(&1.question))
    |> Enum.take(4)
  end

  defp resolve_themed_predictions(nil, text, lower, _inverted?),
    do: custom_predictions(text, lower)

  defp resolve_themed_predictions(theme, _text, _lower, inverted?) do
    Enum.map(theme.predictions, fn pred ->
      dir = if inverted?, do: flip_direction(pred.direction), else: pred.direction

      %{
        id: pred.id,
        question: pred.question,
        direction: dir,
        side_label: side_label(dir),
        why: pred.why,
        step_id: pred.step_id,
        market_id: nil,
        latest_price: nil,
        unit: :percent,
        search_url: polymarket_search_url(pred.query)
      }
    end)
  end

  defp custom_predictions(text, lower) do
    topic = extract_topic_phrase(text)
    dir = clause_direction(lower)
    outcome_dir = if dir == :down, do: :down, else: :up

    [
      %{
        id: "p1",
        question: "Will markets price in \"#{topic}\" before quarter end?",
        direction: :up,
        side_label: side_label(:up),
        why: "Tracks direct resolution odds for the trigger event in your Take.",
        step_id: "s1",
        market_id: nil,
        latest_price: nil,
        unit: :percent,
        search_url: polymarket_search_url(topic)
      },
      %{
        id: "p2",
        question: "Will related risk indicators shift on \"#{topic}\"?",
        direction: outcome_dir,
        side_label: side_label(outcome_dir),
        why: "Measures downstream confirmation if the causal mechanism plays out.",
        step_id: "s3",
        market_id: nil,
        latest_price: nil,
        unit: :percent,
        search_url: polymarket_search_url(topic)
      }
    ]
  end

  # Match whole words so a draft like "test" doesn't match "latest filings".
  @common_words ~w(
    will what when does would should could have that this than from with while more
    fewer event events before after about into over under their they there which where
  )
  defp topic_words(lower) do
    lower
    |> String.split(~r/[^a-z0-9]+/, trim: true)
    |> Enum.filter(&(String.length(&1) >= 4 and &1 not in @common_words))
    |> Enum.uniq()
  end

  defp find_db_markets(lower) do
    words = lower |> topic_words() |> Enum.take(8)

    with [_ | _] <- words,
         {:ok, markets} <- safe_list_markets() do
      markets
      |> Enum.filter(&market_matches_words?(&1, words))
      |> Enum.take(2)
      |> Enum.with_index(1)
      |> Enum.map(&format_db_market/1)
    else
      _none -> []
    end
  end

  defp market_matches_words?(market, words) do
    name = topic_words(String.downcase(market.name || ""))
    Enum.any?(words, &(&1 in name))
  end

  defp format_db_market({market, idx}) do
    %{
      id: "db-#{idx}",
      question: market.name,
      direction: :up,
      side_label: "Tracked",
      why: "Tracked prediction market on Chainagent matching your Take.",
      step_id: "s1",
      market_id: market.id,
      latest_price: Map.get(market, :latest_price),
      unit: Map.get(market, :unit) || :percent,
      search_url: "/markets/#{market.id}"
    }
  end

  defp safe_list_markets do
    Research.list_markets(load: [:latest_price])
  rescue
    _ -> {:error, :unavailable}
  end

  # ---- Data Feeds ----

  defp build_feeds(lower, nil), do: score_catalog_feeds(lower, :general)

  defp build_feeds(_lower, theme) do
    Enum.flat_map(theme.feed_keys, &fetch_theme_feed/1)
  end

  defp fetch_theme_feed({key, why}) do
    case DataCatalog.fetch(key) do
      {:ok, feed} ->
        [
          %{
            key: feed.key,
            name: feed.name,
            publisher: feed.publisher,
            cadence: feed.cadence,
            category: feed.category,
            why: why
          }
        ]

      :error ->
        []
    end
  end

  @general_fallback_feeds ~w(fed_press sec_edgar hn_frontpage)

  defp score_catalog_feeds(lower, selection) do
    words = topic_words(lower)

    DataCatalog.list()
    |> Enum.map(fn feed ->
      topics = topic_words(String.downcase("#{feed.name} #{feed.description} #{feed.category}"))
      hits = Enum.count(words, &(&1 in topics))
      general_boost = if feed.key in @general_fallback_feeds, do: 1, else: 0
      {hits * 3 + general_boost, feed}
    end)
    |> Enum.filter(fn {score, _} -> selection == :general or score >= 3 end)
    |> Enum.sort_by(fn {score, feed} -> {-score, feed.name} end)
    |> Enum.take(3)
    |> Enum.map(fn {_score, feed} ->
      %{
        key: feed.key,
        name: feed.name,
        publisher: feed.publisher,
        cadence: feed.cadence,
        category: feed.category,
        why: feed.description
      }
    end)
  end

  # ---- Text & direction helpers ----

  defp normalize_compare(nil), do: ""

  defp normalize_compare(raw) do
    raw
    |> to_string()
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end

  defp normalize_input(raw) do
    raw
    |> normalize_compare()
    |> case do
      "" -> hd(@starters).take
      clean -> String.slice(clean, 0, 1000)
    end
  end

  defp build_title(text, %{title: title}) do
    if String.length(text) <= 56 do
      sentence_case(text) |> String.trim_trailing(".")
    else
      title
    end
  end

  defp build_title(text, nil) do
    text
    |> split_clauses()
    |> List.first(text)
    |> short_label("Custom Cause & Effect Chain")
  end

  defp build_claim(text) do
    trimmed = text |> String.trim() |> safe_slice(298)
    if String.ends_with?(trimmed, [".", "!", "?"]), do: trimmed, else: trimmed <> "."
  end

  defp detect_mode(lower, theme) do
    cond do
      String.contains?(lower, "will ") or String.contains?(lower, "by ") -> :prediction
      theme -> theme.mode
      true -> :thesis
    end
  end

  defp clause_direction(clause) do
    words =
      clause
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9\s-]/, " ")
      |> String.split()

    neg = Enum.count(words, &(&1 in @negative_words))
    pos = Enum.count(words, &(&1 in @positive_words))

    cond do
      neg > pos -> :down
      pos > neg -> :up
      true -> :neutral
    end
  end

  defp default_effect_dir(clause, full_lower) do
    case clause_direction(clause) do
      :neutral ->
        case clause_direction(full_lower) do
          :neutral -> :up
          dir -> dir
        end

      dir ->
        dir
    end
  end

  defp default_counter_dir(clause, prev_clause) do
    case clause_direction(clause) do
      :neutral -> flip_direction(clause_direction(prev_clause))
      dir -> dir
    end
  end

  defp flip_direction(:up), do: :down
  defp flip_direction(:down), do: :up
  defp flip_direction(:neutral), do: :neutral

  defp side_label(:up), do: "Yes ↑"
  defp side_label(:down), do: "No ↓"
  defp side_label(:neutral), do: "Watch"

  defp mentions_any?(lower_clause, aliases) do
    Enum.any?(aliases, fn term ->
      Regex.match?(~r/(?:^|[^a-z0-9])#{Regex.escape(term)}(?:$|[^a-z0-9])/i, lower_clause)
    end)
  end

  @dangling_words ~w(for of to in on at by with from that and or so the a an because while as into)

  defp short_label(clause, fallback) do
    words =
      clause
      |> String.trim()
      |> String.replace(~r/^(so|while|because|when|if|that|and|but|as)\s+/i, "")
      |> String.split(~r/\s+/, trim: true)
      |> Enum.take(7)
      |> drop_trailing_dangling()
      |> Enum.join(" ")
      |> String.trim_trailing(".,;:")

    if words == "", do: fallback, else: capitalize_first(words)
  end

  defp drop_trailing_dangling(words) do
    words
    |> Enum.reverse()
    |> Enum.drop_while(&(String.downcase(String.trim_trailing(&1, ".,;:")) in @dangling_words))
    |> Enum.reverse()
  end

  defp sentence_case(clause) do
    clean =
      clause
      |> String.trim()
      |> String.replace(~r/^(so|while|because|and|but)\s+/i, "")
      |> capitalize_first()

    if String.ends_with?(clean, [".", "!", "?"]), do: clean, else: clean <> "."
  end

  defp capitalize_first(""), do: ""

  defp capitalize_first(<<first::utf8, rest::binary>>) do
    String.upcase(<<first::utf8>>) <> rest
  end

  defp extract_topic_phrase(text) do
    text
    |> split_clauses()
    |> List.first(text)
    |> String.replace(~r/^(if|when|rumors of|reports of)\s+/i, "")
    |> String.split(~r/\s+/, trim: true)
    |> Enum.take(8)
    |> Enum.join(" ")
    |> String.trim_trailing(".,;:")
    |> String.downcase()
  end

  defp polymarket_search_url(query) do
    "https://polymarket.com/markets?_q=" <> URI.encode_www_form(query)
  end

  defp token_json(token) do
    %{
      symbol: token.symbol,
      pair: token.pair,
      name: token.name,
      venue: token.venue,
      chain: token.chain,
      direction: Atom.to_string(token.direction),
      why: token.why,
      step_id: token.step_id
    }
  end

  defp safe_slice(nil, _max), do: ""
  defp safe_slice(text, max), do: text |> String.trim() |> String.slice(0, max)
end
