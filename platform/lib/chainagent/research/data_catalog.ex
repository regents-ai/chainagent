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
