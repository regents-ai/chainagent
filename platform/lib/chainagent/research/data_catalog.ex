defmodule Chainagent.Research.DataCatalog do
  @moduledoc """
  Curated directory of public RSS, Atom, and GitHub Release data feeds that any
  user can select into their Data Inventory. Every entry points to a real HTTPS
  feed supported by `Chainagent.Research.StreamFeed`.
  """

  @categories [
    {"all", "All feeds"},
    {"crypto", "Crypto & Onchain"},
    {"macro", "Macro & Markets"},
    {"ai", "AI & Research"},
    {"engineering", "Engineering & Releases"}
  ]

  @feeds [
    %{
      key: "fed_press",
      name: "Federal Reserve Press Releases",
      publisher: "Board of Governors of the Federal Reserve",
      category: "macro",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://www.federalreserve.gov/feeds/press_all.xml",
      description:
        "Official FOMC rate decisions, balance sheet statements, and banking policy releases.",
      default_selected?: true
    },
    %{
      key: "sec_edgar",
      name: "SEC EDGAR Latest Filings",
      publisher: "U.S. Securities and Exchange Commission",
      category: "macro",
      kind: :feed,
      format: "Atom",
      cadence: "Every 15m",
      url:
        "https://www.sec.gov/cgi-bin/browse-edgar?action=getcurrent&type=&company=&dateb=&owner=include&start=0&count=40&output=atom",
      description:
        "Real-time corporate filings stream covering 8-K events, 10-Q/10-K financials, and ETF S-1 updates.",
      default_selected?: false
    },
    %{
      key: "arxiv_qfin",
      name: "arXiv Quantitative Finance",
      publisher: "Cornell arXiv (q-fin)",
      category: "macro",
      kind: :feed,
      format: "RSS",
      cadence: "Daily",
      url: "https://rss.arxiv.org/rss/q-fin",
      description:
        "Daily quantitative finance preprints on market microstructure, liquidity, and portfolio risk.",
      default_selected?: false
    },
    %{
      key: "ethereum_blog",
      name: "Ethereum Foundation Blog",
      publisher: "Ethereum Foundation",
      category: "crypto",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://blog.ethereum.org/feed.xml",
      description:
        "Protocol upgrade timelines, blob fee schedules, consensus research, and client advisories.",
      default_selected?: true
    },
    %{
      key: "ethresearch",
      name: "Ethereum Research (ethresear.ch)",
      publisher: "Ethereum Research Forum",
      category: "crypto",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://ethresear.ch/latest.rss",
      description:
        "Core protocol mechanism design, rollup economics, PBS/MEV research, and cryptography threads.",
      default_selected?: false
    },
    %{
      key: "base_blog",
      name: "Base Engineering Blog",
      publisher: "Base",
      category: "crypto",
      kind: :feed,
      format: "Atom",
      cadence: "Every 15m",
      url: "https://base.mirror.xyz/feed/atom",
      description:
        "Base L2 sequencer throughput upgrades, gas target shifts, and onchain ecosystem milestones.",
      default_selected?: false
    },
    %{
      key: "coindesk",
      name: "CoinDesk Markets & Policy",
      publisher: "CoinDesk",
      category: "crypto",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://www.coindesk.com/arc/outboundfeeds/rss/",
      description:
        "Institutional digital asset markets, spot ETF flow tracking, and regulatory headlines.",
      default_selected?: true
    },
    %{
      key: "the_block",
      name: "The Block News",
      publisher: "The Block",
      category: "crypto",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://www.theblock.co/rss.xml",
      description:
        "Crypto market structure, DeFi protocol volume, stablecoin supply, and venture rounds.",
      default_selected?: false
    },
    %{
      key: "openai_news",
      name: "OpenAI News",
      publisher: "OpenAI",
      category: "ai",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://openai.com/news/rss.xml",
      description:
        "Frontier model releases, reasoning benchmarks, API pricing shifts, and safety research.",
      default_selected?: true
    },
    %{
      key: "arxiv_ai",
      name: "arXiv Artificial Intelligence",
      publisher: "Cornell arXiv (cs.AI)",
      category: "ai",
      kind: :feed,
      format: "RSS",
      cadence: "Daily",
      url: "https://rss.arxiv.org/rss/cs.AI",
      description:
        "Daily research papers on autonomous agents, evaluation harnesses, and decision systems.",
      default_selected?: false
    },
    %{
      key: "hf_blog",
      name: "Hugging Face Blog",
      publisher: "Hugging Face",
      category: "ai",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://huggingface.co/blog/feed.xml",
      description:
        "Open-weight model launches, inference tooling, evaluation benchmarks, and dataset releases.",
      default_selected?: false
    },
    %{
      key: "arxiv_cl",
      name: "arXiv Computation & Language",
      publisher: "Cornell arXiv (cs.CL)",
      category: "ai",
      kind: :feed,
      format: "RSS",
      cadence: "Daily",
      url: "https://rss.arxiv.org/rss/cs.CL",
      description:
        "Daily language-model preprints covering reasoning, post-training, retrieval, and tool use.",
      default_selected?: false
    },
    %{
      key: "flashbots_writings",
      name: "Flashbots Writings",
      publisher: "Flashbots",
      category: "crypto",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://writings.flashbots.net/rss.xml",
      description:
        "Research essays on MEV, block building, TEEs, rollup decentralization, and protocol security.",
      default_selected?: false
    },
    %{
      key: "geth_releases",
      name: "Go-Ethereum (Geth) Releases",
      publisher: "ethereum/go-ethereum",
      category: "engineering",
      kind: :github_releases,
      format: "GitHub Releases",
      cadence: "Every 15m",
      url: "https://github.com/ethereum/go-ethereum/releases.atom",
      description:
        "Official Ethereum execution client release tags, hard-fork patches, and gas limit updates.",
      default_selected?: false
    },
    %{
      key: "optimism_releases",
      name: "Optimism OP Stack Releases",
      publisher: "ethereum-optimism/optimism",
      category: "engineering",
      kind: :github_releases,
      format: "GitHub Releases",
      cadence: "Every 15m",
      url: "https://github.com/ethereum-optimism/optimism/releases.atom",
      description:
        "OP Stack node, batcher, and fault-proof release notes across Superchain rollups.",
      default_selected?: false
    },
    %{
      key: "cloudflare_blog",
      name: "Cloudflare Engineering Blog",
      publisher: "Cloudflare",
      category: "engineering",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://blog.cloudflare.com/rss/",
      description:
        "Global internet traffic telemetry, outage postmortems, DNS security, and edge architecture.",
      default_selected?: false
    },
    %{
      key: "hn_frontpage",
      name: "Hacker News Frontpage",
      publisher: "Y Combinator Hacker News",
      category: "engineering",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://hnrss.org/frontpage",
      description:
        "High-velocity developer launches, infrastructure postmortems, and open-source releases.",
      default_selected?: false
    },
    %{
      key: "lobsters",
      name: "Lobsters Engineering",
      publisher: "Lobsters",
      category: "engineering",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://lobste.rs/rss",
      description:
        "Signal-dense systems engineering, databases, security advisories, and compiler notes.",
      default_selected?: false
    },
    %{
      key: "ecb_press",
      name: "European Central Bank Press Releases",
      publisher: "European Central Bank",
      category: "macro",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://www.ecb.europa.eu/rss/press.html",
      description:
        "Official ECB Governing Council rate decisions, euro liquidity operations, and policy statements.",
      default_selected?: false
    },
    %{
      key: "us_treasury_press",
      name: "U.S. Treasury Press Releases",
      publisher: "U.S. Department of the Treasury",
      category: "macro",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://home.treasury.gov/rss/press-releases",
      description:
        "Quarterly refunding schedules, bond buyback announcements, sanctions, and fiscal policy releases.",
      default_selected?: false
    },
    %{
      key: "bls_releases",
      name: "Bureau of Labor Statistics Releases",
      publisher: "U.S. Bureau of Labor Statistics",
      category: "macro",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://www.bls.gov/feed/bls_latest.rss",
      description:
        "Official CPI inflation, nonfarm payrolls, PPI, and wage growth data releases.",
      default_selected?: false
    },
    %{
      key: "boe_news",
      name: "Bank of England News",
      publisher: "Bank of England",
      category: "macro",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://www.bankofengland.co.uk/rss/news",
      description:
        "Monetary Policy Committee rate announcements, gilt operations, and financial stability reports.",
      default_selected?: false
    },
    %{
      key: "cftc_press",
      name: "CFTC Press Releases",
      publisher: "Commodity Futures Trading Commission",
      category: "macro",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://www.cftc.gov/RSS/RSSGP/rssgp.xml",
      description:
        "Derivatives market enforcement actions, commodity rulings, and prediction market regulation.",
      default_selected?: false
    },
    %{
      key: "cisa_advisories",
      name: "CISA Cybersecurity Advisories",
      publisher: "Cybersecurity & Infrastructure Security Agency",
      category: "macro",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://www.cisa.gov/cybersecurity-advisories/all.xml",
      description:
        "Federal critical-infrastructure alerts, zero-day advisories, and post-quantum transition guidance.",
      default_selected?: false
    },
    %{
      key: "bis_speeches",
      name: "BIS Central Bankers' Speeches",
      publisher: "Bank for International Settlements",
      category: "macro",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://www.bis.org/doclist/cbspeeches.rss",
      description:
        "Global central bank policy speeches covering monetary policy, reserve assets, and settlement rails.",
      default_selected?: false
    },
    %{
      key: "cnbc_markets",
      name: "CNBC Markets Wire",
      publisher: "CNBC",
      category: "macro",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://search.cnbc.com/rs/search/combinedcms/view.xml?partnerId=wrss01&id=20910258",
      description:
        "Breaking macro, Treasury yield, equity index, and digital asset market coverage.",
      default_selected?: false
    },
    %{
      key: "ft_markets",
      name: "Financial Times Markets",
      publisher: "Financial Times",
      category: "macro",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://www.ft.com/markets?format=rss",
      description:
        "Global sovereign bond, FX, commodities, gold, and institutional capital flow reporting.",
      default_selected?: false
    },
    %{
      key: "coinmetrics_state",
      name: "Coin Metrics State of the Network",
      publisher: "Coin Metrics",
      category: "crypto",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://coinmetrics.substack.com/feed",
      description:
        "Institutional on-chain metrics, exchange flows, stablecoin velocity, and market structure.",
      default_selected?: false
    },
    %{
      key: "blockworks",
      name: "Blockworks Markets",
      publisher: "Blockworks",
      category: "crypto",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://blockworks.co/feed",
      description:
        "Institutional crypto flows, DeFi protocol economics, Solana/Ethereum metrics, and macro tie-ins.",
      default_selected?: false
    },
    %{
      key: "dl_news",
      name: "DL News DeFi & Policy",
      publisher: "DL News",
      category: "crypto",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://www.dlnews.com/arc/outboundfeeds/rss/",
      description:
        "DeFi governance disputes, regulatory bills, exploit forensics, and stablecoin issuer reporting.",
      default_selected?: false
    },
    %{
      key: "decrypt",
      name: "Decrypt Crypto News",
      publisher: "Decrypt",
      category: "crypto",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://decrypt.co/feed",
      description:
        "Real-time crypto, AI token, prediction market, and major ecosystem launch reporting.",
      default_selected?: false
    },
    %{
      key: "unchained",
      name: "Unchained Crypto",
      publisher: "Unchained",
      category: "crypto",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://unchainedcrypto.com/feed/",
      description:
        "Protocol policy, ETF filings, tokenomics changes, and crypto regulatory coverage.",
      default_selected?: false
    },
    %{
      key: "bitcoin_optech",
      name: "Bitcoin Optech Newsletter",
      publisher: "Bitcoin Optech",
      category: "crypto",
      kind: :feed,
      format: "Atom",
      cadence: "Daily",
      url: "https://bitcoinops.org/feed.xml",
      description:
        "Weekly primary-source Bitcoin protocol engineering, soft-fork proposals, and security disclosures.",
      default_selected?: false
    },
    %{
      key: "bitcoin_core_releases",
      name: "Bitcoin Core Releases",
      publisher: "bitcoin/bitcoin",
      category: "crypto",
      kind: :github_releases,
      format: "GitHub Releases",
      cadence: "Every 15m",
      url: "https://github.com/bitcoin/bitcoin/releases.atom",
      description:
        "Official Bitcoin Core tagged releases, consensus rules, P2P changes, and security patches.",
      default_selected?: false
    },
    %{
      key: "reth_releases",
      name: "Paradigm Reth Releases",
      publisher: "paradigmxyz/reth",
      category: "crypto",
      kind: :github_releases,
      format: "GitHub Releases",
      cadence: "Every 15m",
      url: "https://github.com/paradigmxyz/reth/releases.atom",
      description:
        "Rust Ethereum execution client releases, hard-fork activations, and performance upgrades.",
      default_selected?: false
    },
    %{
      key: "solana_agave_releases",
      name: "Anza Agave (Solana) Releases",
      publisher: "anza-xyz/agave",
      category: "crypto",
      kind: :github_releases,
      format: "GitHub Releases",
      cadence: "Every 15m",
      url: "https://github.com/anza-xyz/agave/releases.atom",
      description:
        "Solana validator client releases, fee-market upgrades, and network stability patches.",
      default_selected?: false
    },
    %{
      key: "arbitrum_nitro_releases",
      name: "Arbitrum Nitro Releases",
      publisher: "OffchainLabs/nitro",
      category: "crypto",
      kind: :github_releases,
      format: "GitHub Releases",
      cadence: "Every 15m",
      url: "https://github.com/OffchainLabs/nitro/releases.atom",
      description:
        "Arbitrum sequencer, stylus, and fraud-proof release notes across L2 ecosystems.",
      default_selected?: false
    },
    %{
      key: "foundry_releases",
      name: "Foundry Releases",
      publisher: "foundry-rs/foundry",
      category: "crypto",
      kind: :github_releases,
      format: "GitHub Releases",
      cadence: "Every 15m",
      url: "https://github.com/foundry-rs/foundry/releases.atom",
      description:
        "EVM smart-contract compiler, forge, and cast toolchain updates for protocol developers.",
      default_selected?: false
    },
    %{
      key: "anthropic_news",
      name: "Anthropic News",
      publisher: "Anthropic",
      category: "ai",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://www.anthropic.com/news/rss.xml",
      description:
        "Model launches, policy publications, safety evaluations, and enterprise compute announcements.",
      default_selected?: false
    },
    %{
      key: "deepmind_blog",
      name: "Google DeepMind Blog",
      publisher: "Google DeepMind",
      category: "ai",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://deepmind.google/blog/rss.xml",
      description:
        "Frontier Gemini, scientific discovery, reasoning benchmarks, and AI systems papers.",
      default_selected?: false
    },
    %{
      key: "nist_cyber",
      name: "NIST Cybersecurity Insights",
      publisher: "NIST",
      category: "ai",
      kind: :feed,
      format: "RSS",
      cadence: "Daily",
      url: "https://www.nist.gov/blogs/cybersecurity-insights/rss.xml",
      description:
        "Official post-quantum cryptography standards, AI risk frameworks, and federal security updates.",
      default_selected?: false
    },
    %{
      key: "arxiv_crypto",
      name: "arXiv Cryptography & Security",
      publisher: "Cornell arXiv (cs.CR)",
      category: "ai",
      kind: :feed,
      format: "RSS",
      cadence: "Daily",
      url: "https://rss.arxiv.org/rss/cs.CR",
      description:
        "Daily preprints on elliptic-curve cryptanalysis, post-quantum schemes, ZK proofs, and security.",
      default_selected?: false
    },
    %{
      key: "aws_whats_new",
      name: "AWS What's New",
      publisher: "Amazon Web Services",
      category: "engineering",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://aws.amazon.com/about-aws/whats-new/recent/feed/",
      description:
        "Cloud compute capacity, GPU instance launches, networking, and enterprise infrastructure updates.",
      default_selected?: false
    },
    %{
      key: "github_changelog",
      name: "GitHub Changelog",
      publisher: "GitHub",
      category: "engineering",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://github.blog/changelog/feed/",
      description:
        "Platform developer workflows, agent integrations, supply-chain security, and API releases.",
      default_selected?: false
    },
    %{
      key: "krebs_security",
      name: "Krebs on Security",
      publisher: "Krebs on Security",
      category: "engineering",
      kind: :feed,
      format: "RSS",
      cadence: "Every 15m",
      url: "https://krebsonsecurity.com/feed/",
      description:
        "Primary investigative reporting on breaches, supply-chain exploits, and financial cybercrime.",
      default_selected?: false
    },
    %{
      key: "stripe_blog",
      name: "Stripe Blog",
      publisher: "Stripe",
      category: "engineering",
      kind: :feed,
      format: "RSS",
      cadence: "Daily",
      url: "https://stripe.com/blog/feed.rss",
      description:
        "Global internet commerce telemetry, stablecoin settlement rails, and payment infrastructure.",
      default_selected?: false
    }
  ]

  @decks [
    %{
      key: "ai_research",
      name: "AI Research",
      description: "Model launches, arXiv AI/NLP preprints, Hugging Face, and HN signal.",
      columns: [
        %{
          catalog_key: "openai_news",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "reasoning, benchmark, pricing, safety",
          pinned: true
        },
        %{
          catalog_key: "arxiv_ai",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "agent, evaluation, reasoning",
          pinned: false
        },
        %{
          catalog_key: "hf_blog",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "open weights, inference, fine-tuning",
          pinned: false
        },
        %{
          catalog_key: "hn_frontpage",
          include_keywords: "ai, llm, model, gpu, inference, agent, cuda",
          exclude_keywords: "",
          highlight_keywords: "benchmark, release",
          pinned: false
        }
      ]
    },
    %{
      key: "crypto_onchain",
      name: "Crypto & Onchain",
      description: "Protocol research, Base L2 engineering, institutional flows, and essays.",
      columns: [
        %{
          catalog_key: "ethereum_blog",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "upgrade, blob, fusaka, pectra",
          pinned: true
        },
        %{
          catalog_key: "ethresearch",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "rollup, mev, pbs, finality",
          pinned: false
        },
        %{
          catalog_key: "base_blog",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "sequencer, gas, throughput",
          pinned: false
        },
        %{
          catalog_key: "coindesk",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "etf, sec, stablecoin, liquidity",
          pinned: false
        },
        %{
          catalog_key: "flashbots_writings",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "mev, tee, builder, security",
          pinned: false
        }
      ]
    },
    %{
      key: "macro_markets",
      name: "Macro & Markets",
      description:
        "Federal Reserve releases, SEC EDGAR filings, quant finance, and market flows.",
      columns: [
        %{
          catalog_key: "fed_press",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "fomc, rate, inflation, balance sheet",
          pinned: true
        },
        %{
          catalog_key: "sec_edgar",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "8-k, etf, s-1, 10-k",
          pinned: false
        },
        %{
          catalog_key: "arxiv_qfin",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "liquidity, microstructure, volatility",
          pinned: false
        },
        %{
          catalog_key: "coindesk",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "treasury, yields, dollar, etf",
          pinned: false
        }
      ]
    },
    %{
      key: "protocol_engineering",
      name: "Protocol Engineering",
      description: "Execution clients, OP Stack releases, edge postmortems, HN, and Lobsters.",
      columns: [
        %{
          catalog_key: "geth_releases",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "security, fork, gas",
          pinned: true
        },
        %{
          catalog_key: "optimism_releases",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "fault proof, batcher, op-node",
          pinned: false
        },
        %{
          catalog_key: "cloudflare_blog",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "outage, dns, bgp, zero-day",
          pinned: false
        },
        %{
          catalog_key: "lobsters",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "rust, postgres, distributed, security",
          pinned: false
        }
      ]
    },
    %{
      key: "chart_catalysts",
      name: "Chart Catalysts",
      description:
        "Central banks, Treasury refunding, federal security alerts, and fast crypto wires that move charts.",
      columns: [
        %{
          catalog_key: "fed_press",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "fomc, rate, inflation, liquidity",
          pinned: true
        },
        %{
          catalog_key: "ecb_press",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "rate, hike, inflation, euro",
          pinned: false
        },
        %{
          catalog_key: "us_treasury_press",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "buyback, refunding, yield, debt",
          pinned: false
        },
        %{
          catalog_key: "cisa_advisories",
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "quantum, cryptography, zero-day, advisory",
          pinned: false
        },
        %{
          catalog_key: "the_block",
          include_keywords: "",
          exclude_keywords: "sponsored, podcast",
          highlight_keywords: "etf, sec, hyperliquid, liquidation",
          pinned: false
        },
        %{
          catalog_key: "blockworks",
          include_keywords: "",
          exclude_keywords: "sponsored, podcast",
          highlight_keywords: "sol, eth, btc, inflows",
          pinned: false
        }
      ]
    }
  ]

  @by_key Map.new(@feeds, &{&1.key, &1})
  @by_url Map.new(@feeds, &{&1.url, &1})
  @decks_by_key Map.new(@decks, &{&1.key, &1})

  @doc "All curated public data feeds in display order."
  @spec list() :: [map()]
  def list, do: @feeds

  @doc "Curated one-click starter decks backed by public catalog feeds."
  @spec decks() :: [map()]
  def decks, do: @decks

  @doc "Looks up a starter deck by its stable key."
  @spec fetch_deck(String.t()) :: {:ok, map()} | :error
  def fetch_deck(key) when is_binary(key), do: Map.fetch(@decks_by_key, key)
  def fetch_deck(_other), do: :error

  @doc "Looks up a curated public feed by its canonical URL."
  @spec fetch_by_url(String.t() | nil) :: {:ok, map()} | :error
  def fetch_by_url(url) when is_binary(url), do: Map.fetch(@by_url, url)
  def fetch_by_url(_other), do: :error

  @doc "Category filter tuples `{value, label}`."
  @spec categories() :: [{String.t(), String.t()}]
  def categories, do: @categories

  @doc "Human label for a category key."
  @spec category_label(String.t() | nil) :: String.t()
  def category_label("private"), do: "Private"

  def category_label(key) do
    Enum.find_value(@categories, "Custom", fn
      {^key, label} -> label
      _ -> nil
    end)
  end

  @doc "Looks up a curated public feed by its stable key."
  @spec fetch(String.t()) :: {:ok, map()} | :error
  def fetch(key) when is_binary(key), do: Map.fetch(@by_key, key)
  def fetch(_other), do: :error

  @doc "Keys of the starter pack feeds pre-selected for interactive previews."
  @spec starter_keys() :: [String.t()]
  def starter_keys do
    for feed <- @feeds, feed.default_selected?, do: feed.key
  end
end
