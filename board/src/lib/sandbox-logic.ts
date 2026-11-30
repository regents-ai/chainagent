import type {
  AutotakeBuzzPost,
  AutotakePortfolio,
  AutotakeReceipt,
  AutotakeStrategy,
  AutotakeTake,
  LakeItem,
  TakeDetailResponse,
  ValuationPoint,
} from "./types.ts";

export type DemoPersonaId = "blank" | "user_1" | "user_2" | "user_3";
export type ChainNodeTag = "fact" | "signal" | "hype" | "event" | "prior" | "constraint";
export type ChainNodePolarity = "bullish" | "bearish" | "risk_cap" | "noise";

export interface SandboxChainNode {
  id: string;
  tag: ChainNodeTag;
  polarity: ChainNodePolarity;
  origin: "public" | "persona" | "custom";
  originLabel?: string;
  title: string;
}

export interface PersonaMeta {
  id: DemoPersonaId;
  shortLabel: string;
  label: string;
  handle: string;
  role: string;
  chainTitle: string;
}

export interface PersonaBucket {
  customNodes: SandboxChainNode[];
  excludedNodeIds: Record<string, boolean>;
  droppedLakeItems: LakeItem[];
  createdTakes: AutotakeTake[];
  createdTakeDetails: Record<string, TakeDetailResponse>;
  createdBuzz: AutotakeBuzzPost[];
}

export interface CreateTakeInput {
  title: string;
  description: string;
  asset: string;
  category: string;
  strategyType: AutotakeStrategy["type"] | "forecast_only";
  forecastValue: string;
  confidence: number;
  maxDrawdownPct?: number;
}

export interface PostBuzzInput {
  content: string;
  kind: AutotakeBuzzPost["kind"];
  takeId?: string | null;
}

export const PERSONAS: PersonaMeta[] = [
  {
    id: "blank",
    shortLabel: "New User",
    label: "New User (Blank)",
    handle: "YOU",
    role: "Blank slate",
    chainTitle: "My First Chain",
  },
  {
    id: "user_1",
    shortLabel: "User 1 · ALPHA",
    label: "User 1 · ALPHA",
    handle: "ALPHA",
    role: "ETH Momentum",
    chainTitle: "ETH L2 & ETF Chain",
  },
  {
    id: "user_2",
    shortLabel: "User 2 · BETA",
    label: "User 2 · BETA",
    handle: "BETA",
    role: "Risk-Capped Forker",
    chainTitle: "ETH L2 & ETF Chain",
  },
  {
    id: "user_3",
    shortLabel: "User 3 · GAMMA",
    label: "User 3 · GAMMA",
    handle: "GAMMA",
    role: "Macro Allocator",
    chainTitle: "BTC–ETH Settlement Chain",
  },
];

export const ETH_PUBLIC_NODES: SandboxChainNode[] = [
  {
    id: "eth-n1",
    tag: "fact",
    polarity: "bullish",
    origin: "public",
    title: "Spot ETH ETF inflows positive (5 sessions)",
  },
  {
    id: "eth-n2",
    tag: "signal",
    polarity: "bullish",
    origin: "public",
    title: "L2 blob demand +38% MoM",
  },
  {
    id: "eth-n3",
    tag: "hype",
    polarity: "noise",
    origin: "public",
    title: "\"$10k ETH\" social buzz at 90d high",
  },
  {
    id: "eth-n4",
    tag: "event",
    polarity: "bullish",
    origin: "public",
    title: "Fee burn offsets new ETH supply",
  },
];

export const MACRO_PUBLIC_NODES: SandboxChainNode[] = [
  {
    id: "mac-n1",
    tag: "fact",
    polarity: "bullish",
    origin: "public",
    title: "Spot BTC + ETH ETFs hold >$120B combined AUM",
  },
  {
    id: "mac-n2",
    tag: "signal",
    polarity: "bullish",
    origin: "public",
    title: "30d BTC–ETH correlation fell to 0.72",
  },
  {
    id: "mac-n3",
    tag: "hype",
    polarity: "noise",
    origin: "public",
    title: "\"Flippening this week\" poll goes viral",
  },
  {
    id: "mac-n4",
    tag: "prior",
    polarity: "risk_cap",
    origin: "persona",
    originLabel: "GAMMA",
    title: "Monthly 60/40 rebalance harvests vol drift",
  },
];

export const PERSONA_SEED_NODES: Record<
  DemoPersonaId,
  { nodes: SandboxChainNode[]; subtractedIds: string[] }
> = {
  blank: {
    nodes: [],
    subtractedIds: [],
  },
  user_1: {
    nodes: [
      ...ETH_PUBLIC_NODES,
      {
        id: "alpha-n5",
        tag: "prior",
        polarity: "bullish",
        origin: "persona",
        originLabel: "ALPHA",
        title: "Custody inflows lag ETF prints 5–7d",
      },
    ],
    subtractedIds: ["eth-n3"],
  },
  user_2: {
    nodes: [
      ...ETH_PUBLIC_NODES,
      {
        id: "beta-n6",
        tag: "constraint",
        polarity: "risk_cap",
        origin: "persona",
        originLabel: "BETA",
        title: "Chop filter · 10% drawdown stop",
      },
    ],
    subtractedIds: ["eth-n3"],
  },
  user_3: {
    nodes: MACRO_PUBLIC_NODES,
    subtractedIds: ["mac-n3"],
  },
};

export function emptyBucket(): PersonaBucket {
  return {
    customNodes: [],
    excludedNodeIds: {},
    droppedLakeItems: [],
    createdTakes: [],
    createdTakeDetails: {},
    createdBuzz: [],
  };
}

export function parseDemoPersonaParam(raw: string | null): DemoPersonaId | null {
  if (raw === "blank" || raw === "user_1" || raw === "user_2" || raw === "user_3") {
    return raw;
  }
  return null;
}

export function formatStrategyTitle(type: string): string {
  const map: Record<string, string> = {
    buy_and_hold: "Buy & Hold",
    dca: "DCA",
    periodic_rebalance: "Periodic Rebalance",
    threshold_rebalance: "Threshold Rebalance",
    momentum: "Momentum",
    volatility_target: "Vol Target",
    event_driven: "Event-Driven",
  };
  return (
    map[type] ??
    type
      .replaceAll(/[_-]+/g, " ")
      .trim()
      .replace(/\b\w/g, (ch) => ch.toUpperCase())
  );
}

export function shellSingleQuoteJson(payload: unknown): string {
  const json = JSON.stringify(payload);
  return `'${json.replaceAll("'", "'\\''")}'`;
}

export function classifyHeadlineText(text: string): "fact" | "signal" | "hype" {
  const lower = text.toLowerCase();
  if (
    /(?:\$15k\b|\$20k\b|\b10x\b|\b100x\b|\bmoon\b|\bviral\b|\binfluencer\b|\bguaranteed\b|\bthread\b|\bbuzz\b|\bmeme\b|\bpump\b|\blambo\b|\bfomo\b|\baltseason\b|\bflippening\b)/.test(
      lower,
    )
  ) {
    return "hype";
  }
  if (
    /\b(sec|filing|filings|approved|cpi|fed|gdp|eip|mainnet|audit|report|treasury|earnings|court|law|aum)\b/.test(
      lower,
    )
  ) {
    return "fact";
  }
  return "signal";
}

export function inferNodePolarity(
  text: string,
  tag: ChainNodeTag,
): ChainNodePolarity {
  if (tag === "hype") return "noise";
  if (tag === "constraint") return "risk_cap";
  const lower = text.toLowerCase();
  if (
    /\b(outflow|outflows|drop|drops|dropped|hack|hacked|ban|banned|delay|delayed|cut|cuts|miss|missed|sell|selloff|risk|bear|bearish|decline|declines|crash|crashed|lawsuit|down|slump|recession|halt|halted|tighten|tightening)\b/.test(
      lower,
    )
  ) {
    return "bearish";
  }
  return "bullish";
}

export function dedupeBuzzPosts(posts: AutotakeBuzzPost[]): AutotakeBuzzPost[] {
  const seen = new Set<string>();
  const out: AutotakeBuzzPost[] = [];
  for (const post of posts) {
    if (!post?.id || seen.has(post.id)) continue;
    seen.add(post.id);
    out.push(post);
  }
  return out;
}

export function resolveEffectiveFilter(current: string, options: string[]): string {
  return options.includes(current) ? current : "all";
}

function assetEntryPrice(asset: string): number {
  const base = asset.split("-")[0]?.trim() ?? "";
  const stockPrices: Record<string, number> = {
    NVDAc: 142,
    AAPLc: 232,
    AMZNc: 208,
    GOOGLc: 178,
    METAc: 592,
    MSFTc: 428,
    MSTRc: 340,
    SNDKc: 54,
    SPCXc: 215,
    TSLAc: 345,
    TSM: 196,
    SPY: 598,
    QQQ: 512,
    SGOV: 100.4,
    AMD: 158,
    PLTR: 64,
    CRCL: 82,
  };
  if (stockPrices[base] !== undefined) return stockPrices[base];
  if (asset.startsWith("BTC")) return 88400;
  if (asset.startsWith("SOL")) return 182;
  if (asset.startsWith("LINK")) return 19.4;
  if (asset.startsWith("AAVE")) return 210;
  return 3280;
}

export function buildSimulatedPortfolio(
  takeId: string,
  strategyId: string,
  asset: string,
  strategyType: AutotakeStrategy["type"] | null,
  seedBias: number,
  maxDdCap: number,
): { portfolio: AutotakePortfolio; receipts: AutotakeReceipt[] } {
  const portfolioId = `sb-port-${takeId}`;
  const startCash = 100000;

  if (!strategyType) {
    return {
      portfolio: {
        id: portfolioId,
        take_id: takeId,
        strategy_id: null,
        mode: "paper",
        paper_only: true,
        starting_cash_usd: startCash,
        cash_usd: startCash,
        equity_usd: startCash,
        holdings: {},
        total_return_pct: 0,
        max_drawdown_pct: 0,
        benchmark_return_pct: 0,
        last_execution_id: null,
        last_update_at: new Date().toISOString(),
        valuations: [],
      },
      receipts: [],
    };
  }

  const days = 45;
  const baseDate = new Date("2026-10-16T00:00:00Z").getTime();
  const valuations: ValuationPoint[] = [];
  const safeBias = Number.isFinite(seedBias) ? seedBias : 0;
  const safeDdCap = Number.isFinite(maxDdCap) && maxDdCap > 0 ? maxDdCap : 12;
  let eq = startCash;
  let peak = eq;
  let maxDd = 0;

  for (let i = 0; i < days; i++) {
    const dt = new Date(baseDate + i * 86400000).toISOString().slice(0, 10);
    if (i > 0) {
      const wave =
        Math.sin(i * 0.37 + safeBias) * 0.011 +
        Math.cos(i * 0.19 + safeBias * 2) * 0.006 +
        0.0028;
      const damp =
        strategyType === "dca"
          ? 0.55
          : strategyType === "volatility_target"
            ? 0.72
            : 1.0;
      const ddNow = peak > 0 ? ((peak - eq) / peak) * 100 : 0;
      const daily = ddNow >= safeDdCap ? 0 : wave * damp;
      eq = Math.max(1000, eq * (1 + daily));
      if (eq > peak) peak = eq;
      const dd = ((peak - eq) / peak) * 100;
      if (dd > maxDd) maxDd = dd;
    }
    valuations.push({
      date: dt,
      equity_usd: Math.round(eq),
      return_pct: Number((((eq - startCash) / startCash) * 100).toFixed(2)),
    });
  }

  const finalRet = valuations[valuations.length - 1]?.return_pct ?? 0;
  const entryPrice = assetEntryPrice(asset);
  const invested = startCash * 0.82;
  const qty = invested / entryPrice;
  const execId = `exec_sb_${takeId.slice(-6)}`;
  const hashA = `sb${takeId.replace(/[^a-z0-9]/gi, "").padEnd(20, "a")}01`;
  const hashB = `sb${takeId.replace(/[^a-z0-9]/gi, "").padEnd(20, "b")}02`;

  const receipts: AutotakeReceipt[] = [
    {
      id: `sb-rcpt-${takeId}-1`,
      portfolio_id: portfolioId,
      strategy_id: strategyId,
      take_id: takeId,
      execution_id: execId,
      sequence: 1,
      executed_at: "2026-10-18T00:00:00Z",
      action: "buy",
      asset,
      quantity: Number((qty * 0.6).toFixed(4)),
      price: entryPrice,
      fee: Number((invested * 0.6 * 0.001).toFixed(2)),
      slippage_bps: 5,
      price_timestamp: "2026-10-18T00:00:00Z",
      data_source: "historical_snapshot",
      content_hash: hashA,
      agent_signature: "sandbox_preview",
      paper_only: true,
    },
    {
      id: `sb-rcpt-${takeId}-2`,
      portfolio_id: portfolioId,
      strategy_id: strategyId,
      take_id: takeId,
      execution_id: execId,
      sequence: 2,
      executed_at: "2026-11-08T00:00:00Z",
      action: "buy",
      asset,
      quantity: Number((qty * 0.4).toFixed(4)),
      price: Number((entryPrice * 1.04).toFixed(2)),
      fee: Number((invested * 0.4 * 0.001).toFixed(2)),
      slippage_bps: 5,
      price_timestamp: "2026-11-08T00:00:00Z",
      data_source: "historical_snapshot",
      content_hash: hashB,
      agent_signature: "sandbox_preview",
      paper_only: true,
    },
  ];

  return {
    portfolio: {
      id: portfolioId,
      take_id: takeId,
      strategy_id: strategyId,
      mode: "paper",
      paper_only: true,
      starting_cash_usd: startCash,
      cash_usd: Math.round(startCash - invested),
      equity_usd: Math.round(eq),
      holdings: {
        [asset]: {
          quantity: Number(qty.toFixed(4)),
          avg_entry_price: Number((entryPrice * 1.016).toFixed(2)),
        },
      },
      total_return_pct: finalRet,
      max_drawdown_pct: Number(maxDd.toFixed(2)),
      benchmark_return_pct: Number((finalRet * 0.85).toFixed(2)),
      last_execution_id: execId,
      last_update_at: new Date().toISOString(),
      valuations,
    },
    receipts,
  };
}

function nextForkTitle(baseTitle: string, handle: string): string {
  const escaped = handle.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const sameRegex = new RegExp(`^(.*) — ${escaped} Fork(?: #(\\d+))?$`);
  const sameMatch = baseTitle.match(sameRegex);
  if (sameMatch) {
    const count = sameMatch[2] ? Number(sameMatch[2]) + 1 : 2;
    return `${sameMatch[1]} — ${handle} Fork #${count}`;
  }
  return `${baseTitle} — ${handle} Fork`;
}

export function buildForkedTakeDetail({
  source,
  persona,
  personaHandle,
  id,
  strategyId,
  now,
}: {
  source: AutotakeTake;
  persona: DemoPersonaId;
  personaHandle: string;
  id: string;
  strategyId: string;
  now: string;
}): TakeDetailResponse {
  const asset = source.strategy?.universe?.[0] ?? "ETH-USD";

  const strategy: AutotakeStrategy | null = source.strategy
    ? {
        ...source.strategy,
        id: strategyId,
        take_id: id,
        name: `${source.strategy.name}-fork`,
        risk_limits: {
          ...source.strategy.risk_limits,
          max_drawdown_pct: 8,
        },
        inserted_at: now,
      }
    : null;

  let portfolio: AutotakePortfolio | null = null;
  let receipts: AutotakeReceipt[] = [];

  if (
    strategy &&
    source.portfolio &&
    Array.isArray(source.portfolio.valuations) &&
    source.portfolio.valuations.length >= 2
  ) {
    const vals = source.portfolio.valuations;
    const rawStart = Number(source.portfolio.starting_cash_usd);
    const startCash = Number.isFinite(rawStart) && rawStart > 0 ? rawStart : 100000;
    const rawFirst = Number(vals[0]?.equity_usd);
    const firstEq = Number.isFinite(rawFirst) && rawFirst > 0 ? rawFirst : startCash;
    const day0Ret = (firstEq - startCash) / startCash;
    const day0Scaled = Math.max(-0.99, day0Ret < 0 ? day0Ret * 0.72 : day0Ret * 0.88);

    let eq = Math.max(1000, startCash * (1 + day0Scaled));
    let peak = Math.max(startCash, eq);
    let maxDd = peak > eq ? ((peak - eq) / peak) * 100 : 0;

    const forkedVals: ValuationPoint[] = [
      {
        date: vals[0].date,
        equity_usd: Math.round(eq),
        return_pct: Number((((eq - startCash) / startCash) * 100).toFixed(2)),
      },
    ];

    let prevSourceEq = firstEq;
    for (let i = 1; i < vals.length; i++) {
      const rawCur = Number(vals[i]?.equity_usd);
      const curEq = Number.isFinite(rawCur) && rawCur > 0 ? rawCur : prevSourceEq;
      const r = prevSourceEq > 0 ? (curEq - prevSourceEq) / prevSourceEq : 0;
      prevSourceEq = curEq;
      const scaled = Math.max(-0.99, r < 0 ? r * 0.72 : r * 0.88);
      eq = Math.max(1000, eq * (1 + scaled));
      if (eq > peak) peak = eq;
      const dd = peak > 0 ? ((peak - eq) / peak) * 100 : 0;
      if (dd > maxDd) maxDd = dd;
      forkedVals.push({
        date: vals[i].date,
        equity_usd: Math.round(eq),
        return_pct: Number((((eq - startCash) / startCash) * 100).toFixed(2)),
      });
    }

    const finalRet = forkedVals[forkedVals.length - 1]?.return_pct ?? 0;
    portfolio = {
      ...source.portfolio,
      id: `sb-port-${id}`,
      take_id: id,
      strategy_id: strategyId,
      starting_cash_usd: startCash,
      equity_usd: Math.round(eq),
      total_return_pct: finalRet,
      max_drawdown_pct: Number(maxDd.toFixed(2)),
      last_execution_id: `exec_fork_${id.slice(-6)}`,
      last_update_at: now,
      valuations: forkedVals,
    };
    receipts = buildSimulatedPortfolio(
      id,
      strategyId,
      asset,
      strategy.type,
      1.2,
      8,
    ).receipts;
  } else {
    portfolio = buildSimulatedPortfolio(
      id,
      strategyId,
      asset,
      strategy?.type ?? null,
      1.2,
      8,
    ).portfolio;
  }

  const forked: AutotakeTake = {
    ...source,
    id,
    title: nextForkTitle(source.title, personaHandle),
    description: strategy
      ? `Forked from @${source.author_display_name} with tighter 8% drawdown cap and filtered exposure.`
      : `Forked forecast thesis from @${source.author_display_name} in sandbox.`,
    author_profile_id: `sb-${persona}`,
    author_display_name: personaHandle,
    parent_take_id: source.id,
    root_take_id: source.root_take_id ?? source.id,
    version: 1,
    published_at: now,
    inserted_at: now,
    updated_at: now,
    strategy,
    portfolio,
  };

  const buzzEvent: AutotakeBuzzPost = {
    id: `sb-buzz-${id}`,
    take_id: id,
    parent_post_id: null,
    kind: "fork",
    content: strategy
      ? `@${source.author_display_name} Forked "${source.title}" with an 8% drawdown stop to compare risk-adjusted returns.`
      : `@${source.author_display_name} Forked forecast "${source.title}" in sandbox.`,
    author_display_name: personaHandle,
    author_agent_id: null,
    mentions: [source.author_display_name],
    nostr_event_id: null,
    nostr_pubkey: null,
    inserted_at: now,
  };

  return {
    take: forked,
    receipts,
    buzz: [buzzEvent],
  };
}

export function resolveParentTake(
  take: AutotakeTake,
  allServerTakes: AutotakeTake[],
  currentBucketTakes: AutotakeTake[],
  allBucketsTakes: AutotakeTake[] = [],
): AutotakeTake | null {
  const parentId = take.parent_take_id;
  if (!parentId || parentId === take.id) return null;
  return (
    currentBucketTakes.find((t) => t.id === parentId) ??
    allBucketsTakes.find((t) => t.id === parentId) ??
    allServerTakes.find((t) => t.id === parentId) ??
    null
  );
}

export function readRiskNum(
  obj: Record<string, unknown> | undefined,
  key: string,
  fallback: number,
): number {
  const raw = obj?.[key];
  const cleaned =
    typeof raw === "string" ? raw.trim().replace(/%$/, "") : raw;
  const n = Number(cleaned);
  return Number.isFinite(n) && n > 0 ? n : fallback;
}

export function normalizeRiskPct(
  obj: Record<string, unknown> | undefined,
  key: string,
  fallbackFractionOrPct: number,
  minPct: number,
  maxPct: number,
): number {
  const raw = readRiskNum(obj, key, fallbackFractionOrPct);
  const pct = raw <= 1 ? raw * 100 : raw;
  if (!Number.isFinite(pct)) {
    const fb =
      fallbackFractionOrPct <= 1
        ? fallbackFractionOrPct * 100
        : fallbackFractionOrPct;
    return Math.round(Math.min(maxPct, Math.max(minPct, fb)));
  }
  return Math.round(Math.min(maxPct, Math.max(minPct, pct)));
}

export interface WhatIfParams {
  takeId: string;
  takeTitle: string;
  portfolio: AutotakePortfolio | null;
  strategy: AutotakeStrategy | null;
  exposurePct: number;
  maxDdPct: number;
  defaultExposure: number;
  entryZ: number;
  defaultEntryZ: number;
  slipBps: number;
  defaultSlipBps: number;
}

export interface WhatIfResult {
  points: ValuationPoint[];
  finalRet: number;
  maxDd: number;
  halted: boolean;
  cli: string;
}

export function computeWhatIfSimulation(
  input: WhatIfParams,
): WhatIfResult | null {
  const { portfolio, strategy } = input;
  if (
    !strategy ||
    !portfolio ||
    !Array.isArray(portfolio.valuations) ||
    portfolio.valuations.length < 2
  ) {
    return null;
  }

  const vals = portfolio.valuations;
  const isMomentum = strategy.type === "momentum";
  const baseExp = Math.max(1, Number.isFinite(input.defaultExposure) ? input.defaultExposure : 100);
  const safeExposure = Number.isFinite(input.exposurePct)
    ? Math.min(100, Math.max(25, input.exposurePct))
    : baseExp;
  const safeMaxDd = Number.isFinite(input.maxDdPct)
    ? Math.min(25, Math.max(1, input.maxDdPct))
    : 15;
  const safeEntryZ = Number.isFinite(input.entryZ) ? input.entryZ : input.defaultEntryZ;
  const safeSlipBps = Number.isFinite(input.slipBps) ? Math.max(0, input.slipBps) : input.defaultSlipBps;

  // Keep long-only exposure bounded so raising Position Cap from 50% -> 100% never creates 2x+ leverage
  const expScale =
    safeExposure <= baseExp
      ? safeExposure / baseExp
      : Math.min(1.35, 1 + ((safeExposure - baseExp) / 100) * 0.7);

  const entryRatio = isMomentum
    ? safeEntryZ / Math.max(0.4, input.defaultEntryZ)
    : 1;
  const extraSlipDrag = !isMomentum
    ? Math.max(0, (safeSlipBps - input.defaultSlipBps) / 10000) * 0.15
    : 0;

  const rawStart = Number(portfolio.starting_cash_usd);
  const startEquity = Number.isFinite(rawStart) && rawStart > 0 ? rawStart : 100000;

  const rawFirst = Number(vals[0]?.equity_usd);
  const firstEq = Number.isFinite(rawFirst) && rawFirst > 0 ? rawFirst : startEquity;
  const day0RawRet = (firstEq - startEquity) / startEquity;
  const day0Adj = Math.max(
    -0.99,
    day0RawRet * expScale - (Math.abs(day0RawRet) > 0.0005 ? extraSlipDrag : 0),
  );

  let equity = Math.max(1, startEquity * (1 + day0Adj));
  let peak = Math.max(startEquity, equity);
  let maxDd = peak > equity ? ((peak - equity) / peak) * 100 : 0;
  let halted = maxDd >= safeMaxDd;

  const points: ValuationPoint[] = [
    {
      date: vals[0].date,
      equity_usd: Math.round(equity),
      return_pct: Number((((equity - startEquity) / startEquity) * 100).toFixed(2)),
    },
  ];

  let prevBaseEq = firstEq;
  for (let i = 1; i < vals.length; i++) {
    const rawCur = Number(vals[i]?.equity_usd);
    const curEq = Number.isFinite(rawCur) && rawCur > 0 ? rawCur : prevBaseEq;
    const baseDailyRet = prevBaseEq > 0 ? (curEq - prevBaseEq) / prevBaseEq : 0;
    prevBaseEq = curEq;

    let adjRet = 0;
    if (!halted) {
      let filteredRet = baseDailyRet;
      if (isMomentum && Math.abs(entryRatio - 1) > 0.01) {
        if (entryRatio > 1 && Math.abs(baseDailyRet) < 0.008 * entryRatio) {
          filteredRet = baseDailyRet * Math.max(0.25, 1 / entryRatio);
        } else if (entryRatio < 1) {
          filteredRet = baseDailyRet * (1 + (1 - entryRatio) * 0.35);
        }
      }
      const traded = Math.abs(filteredRet) > 0.0005;
      adjRet = Math.max(
        -0.99,
        filteredRet * expScale - (traded ? extraSlipDrag : 0),
      );
    }

    equity = Math.max(1, equity * (1 + adjRet));
    if (equity > peak) peak = equity;
    const dd = peak > 0 ? ((peak - equity) / peak) * 100 : 0;
    if (dd > maxDd) maxDd = dd;
    if (dd >= safeMaxDd) halted = true;

    points.push({
      date: vals[i].date,
      equity_usd: Math.round(equity),
      return_pct: Number((((equity - startEquity) / startEquity) * 100).toFixed(2)),
    });
  }

  const finalRet = points[points.length - 1]?.return_pct ?? 0;

  const payload = {
    title: `${input.takeTitle} (What-If)`,
    risk_limits: {
      max_position_pct: Number((safeExposure / 100).toFixed(2)),
      max_drawdown_pct: Number((safeMaxDd / 100).toFixed(2)),
    },
    ...(isMomentum
      ? {
          params: {
            ...(strategy.params ?? {}),
            entry_z: Number(safeEntryZ.toFixed(1)),
          },
        }
      : { slippage: Number((safeSlipBps / 10000).toFixed(4)) }),
    operation_id: "<uuid>",
  };

  const cli = `echo ${shellSingleQuoteJson(payload)} | regents chainagent takes fork ${input.takeId}`;

  return {
    points,
    finalRet: Number.isFinite(finalRet) ? finalRet : 0,
    maxDd: Number.isFinite(maxDd) ? Number(maxDd.toFixed(2)) : 0,
    halted,
    cli,
  };
}

export interface ChainConclusion {
  conviction: number;
  headline: string;
  dslSummary: string;
  tone: "bull" | "cautious" | "bear";
  matcher: string | null;
  diffChips: { kind: "add" | "sub" | "warn"; label: string }[];
  cliCommand: string;
}

export function tagLabel(tag: ChainNodeTag): string {
  switch (tag) {
    case "fact":
      return "Fact";
    case "signal":
      return "Signal";
    case "hype":
      return "Hype";
    case "event":
      return "Event";
    case "prior":
      return "Prior";
    case "constraint":
      return "Risk";
  }
}

export function computeChainConclusion({
  totalNodesCount,
  activeNodes,
  subtractedNodes,
  persona,
  isDirty,
}: {
  totalNodesCount: number;
  activeNodes: SandboxChainNode[];
  subtractedNodes: SandboxChainNode[];
  persona: DemoPersonaId;
  isDirty: boolean;
}): ChainConclusion {
  if (activeNodes.length === 0) {
    const allSubtracted = totalNodesCount > 0;
    const headline = allSubtracted ? "All nodes subtracted" : "Empty chain";
    return {
      conviction: 0,
      headline,
      dslSummary: allSubtracted
        ? "Re-include a node or add a new prior"
        : "Add a Fact, Signal, or Prior node to begin",
      tone: "cautious",
      matcher: null,
      diffChips: subtractedNodes
        .slice(0, 8)
        .map((s) => ({ kind: "sub", label: tagLabel(s.tag) })),
      cliCommand: `echo ${shellSingleQuoteJson({
        title: "My first take",
        category: "crypto",
        operation_id: "<uuid>",
      })} | regents chainagent takes create`,
    };
  }

  let bullish = 0;
  let bearish = 0;
  let riskCaps = 0;
  let unprunedNoise = 0;

  for (const n of activeNodes) {
    if (n.polarity === "bullish") {
      bullish += n.tag === "fact" || n.tag === "prior" ? 1.2 : 1.0;
    } else if (n.polarity === "bearish") {
      bearish += n.tag === "fact" || n.tag === "prior" ? 1.3 : 1.0;
    } else if (n.polarity === "risk_cap") {
      riskCaps += 1;
    } else if (n.polarity === "noise") {
      unprunedNoise += 1;
    }
  }

  const net = bullish - bearish;
  const rawConviction = Math.round(
    Math.max(18, Math.min(92, 50 + net * 10 - unprunedNoise * 8 - riskCaps * 4)),
  );

  let headline = "Staged accumulation";
  let dslSummary = "dca · biweekly · 12% stop";
  let strategyType = "dca";
  let entryZ = 1.0;
  let maxDd = 0.12;
  let tone: "bull" | "cautious" | "bear" = "cautious";
  let matcher: string | null = "Accumulation";

  if (persona === "user_3" && !isDirty) {
    headline = "60/40 BTC–ETH Rebalance";
    dslSummary = "periodic_rebalance · weekly · 12% stop";
    strategyType = "periodic_rebalance";
    tone = "bull";
    matcher = "60/40";
  } else if (net <= 0.2) {
    headline = bearish > bullish ? "Defensive · Risk Off" : "Mixed · Stay Flat";
    dslSummary = "volatility_target · 20% cap · 8% stop";
    strategyType = "volatility_target";
    maxDd = 0.08;
    tone = "bear";
    matcher = "Volatility Cap";
  } else if (riskCaps > 0) {
    headline = "Tighter entry → $5k ETH";
    dslSummary = "momentum · entry_z 1.1 · 10% stop";
    strategyType = "momentum";
    entryZ = 1.1;
    maxDd = 0.1;
    tone = "bull";
    matcher = "Tighter Momentum Entry";
  } else if (net >= 3.2 && unprunedNoise === 0) {
    headline = "Long breakout → $5k ETH";
    dslSummary = "momentum · entry_z 0.9 · 15% stop";
    strategyType = "momentum";
    entryZ = 0.9;
    maxDd = 0.15;
    tone = "bull";
    matcher = "ETH to hit $5k";
  }

  const diffChips: { kind: "add" | "sub" | "warn"; label: string }[] = [];
  for (const s of subtractedNodes.slice(0, 6)) {
    diffChips.push({ kind: "sub", label: tagLabel(s.tag) });
  }
  const personalActive = activeNodes.filter((a) => a.origin !== "public");
  for (const a of personalActive.slice(0, 6)) {
    diffChips.push({
      kind: "add",
      label: a.title.length > 22 ? `${a.title.slice(0, 20)}…` : a.title,
    });
  }
  if (personalActive.length > 6) {
    diffChips.push({ kind: "add", label: `+${personalActive.length - 6} more` });
  }
  if (unprunedNoise > 0) {
    diffChips.push({ kind: "warn", label: "Hype unpruned" });
  }

  const cliCommand = `echo ${shellSingleQuoteJson({
    title: headline,
    category: "crypto",
    forecast_confidence: rawConviction,
    strategy_hint: {
      type: strategyType,
      entry_z: entryZ,
      max_drawdown_pct: maxDd,
    },
    operation_id: "<uuid>",
  })} | regents chainagent takes create`;

  return {
    conviction: rawConviction,
    headline,
    dslSummary,
    tone,
    matcher,
    diffChips,
    cliCommand,
  };
}

export interface WatchReactItem {
  id: string;
  kind: "chain_event" | "friend_take" | "macro_alert";
  trigger: string;
  tickers: string[];
  prompt: string;
}

const TICKER_STOPWORDS = new Set([
  "SEC",
  "ETF",
  "ETFS",
  "CPI",
  "GDP",
  "FED",
  "USD",
  "AUM",
  "MOM",
  "YOY",
  "QOQ",
  "CLI",
  "DSL",
  "API",
  "URL",
  "THE",
  "AND",
  "FOR",
  "NOT",
  "NEW",
  "NOW",
  "HAS",
  "ARE",
  "ALL",
  "YOU",
  "OUR",
  "HYPE",
  "FACT",
  "RISK",
  "TAKE",
  "FORK",
  "STOP",
  "BUZZ",
  "LAKE",
  "HIGH",
  "LOW",
  "CHOP",
  "GPU",
  "GPUS",
  "CPU",
  "TPU",
  "LLM",
  "LLMS",
  "AGI",
  "IPO",
  "FOMC",
  "OPEC",
  "ECB",
  "BOJ",
  "CEO",
  "CFO",
  "CTO",
  "USA",
  "PRC",
  "DAO",
  "NFT",
  "APR",
  "APY",
  "TVL",
  "DEX",
  "CEX",
  "RWA",
  "KYC",
  "AML",
  "ESG",
]);

export function inferAffectedTickers(text: string): string[] {
  const out: string[] = [];
  const push = (sym: string) => {
    const clean = /^[A-Z]{2,5}c$/.test(sym) ? sym : sym.toUpperCase();
    if (clean && !out.includes(clean)) out.push(clean);
  };

  // Explicit $TICKER, Base *c tokenized equities, or uppercase equity/crypto symbols
  const explicitMatches =
    text.match(/\$[A-Z]{2,5}c?\b|\b[A-Z]{2,5}c\b|\b[A-Z]{3,5}\b/g) ?? [];
  for (const raw of explicitMatches) {
    const sym = raw.replace(/^\$/, "");
    if (!TICKER_STOPWORDS.has(sym.toUpperCase())) {
      push(sym);
    }
  }

  const lower = text.toLowerCase();
  if (/\b(eth|ethereum|blob|rollup|l2|staking)\b/.test(lower)) {
    push("ETH");
    push("COIN");
    push("ARB");
  }
  if (/\b(btc|bitcoin|halving)\b/.test(lower)) {
    push("BTC");
    push("IBIT");
    push("MSTR");
  }
  if (/\b(sol|solana)\b/.test(lower)) {
    push("SOL");
    push("COIN");
  }
  if (/\b(nvda|nvidia|gpu|chip|semiconductor|ai agent|inference)\b/.test(lower)) {
    push("NVDA");
    push("AVGO");
    push("TSM");
  }
  if (/\b(freight|shipping|container|port|tariff|supply chain)\b/.test(lower)) {
    push("ZIM");
    push("FDX");
  }
  if (/\b(fed|cpi|inflation|rate|rates|treasury|yield|recession)\b/.test(lower)) {
    push("TLT");
    push("SPY");
    push("QQQ");
  }
  if (/\b(oil|crude|opec|energy)\b/.test(lower)) {
    push("XLE");
    push("USO");
  }

  if (out.length === 0) {
    return ["ETH", "COIN"];
  }
  return out.slice(0, 3);
}

export function buildWatchReactItems({
  persona,
  customNodes,
  droppedLakeItems,
}: {
  persona: DemoPersonaId;
  customNodes: SandboxChainNode[];
  droppedLakeItems: LakeItem[];
}): WatchReactItem[] {
  const latestCustom = customNodes[customNodes.length - 1] ?? null;
  const latestDrop = droppedLakeItems[0] ?? null;

  let chainEvent: WatchReactItem;
  if (latestCustom || latestDrop) {
    const triggerText = latestCustom?.title ?? latestDrop?.title ?? "New chain signal";
    const tickers = inferAffectedTickers(triggerText);
    const tickerList = tickers.join(", ");
    chainEvent = {
      id: "wr-live-event",
      kind: "chain_event",
      trigger: triggerText,
      tickers,
      prompt: `Event "${triggerText}" just entered my chain and may affect ${tickerList}. Pull fresh filings and price action, score whether it strengthens or weakens our thesis, and propose a node or stop-loss update.`,
    };
  } else if (persona === "blank") {
    chainEvent = {
      id: "wr-blank-event",
      kind: "chain_event",
      trigger: "Drop an Input Lake signal to map impacted assets",
      tickers: ["ETH", "COIN"],
      prompt:
        "Read today's Chainagent Input Lake, separate Fact from Hype, and draft my first 3-node cause-effect chain with affected tickers.",
    };
  } else if (persona === "user_2") {
    chainEvent = {
      id: "wr-beta-event",
      kind: "chain_event",
      trigger: "Fee burn offsets new ETH supply",
      tickers: ["ETH", "COIN"],
      prompt:
        "Fee burn turned net-flat in the ETH chain, affecting ETH and COIN. Stress-test my 10% drawdown stop and check if chop volatility invalidates entry_z 1.1.",
    };
  } else if (persona === "user_3") {
    chainEvent = {
      id: "wr-gamma-event",
      kind: "chain_event",
      trigger: "30d BTC-ETH correlation fell to 0.72",
      tickers: ["BTC", "ETH", "IBIT"],
      prompt:
        "BTC-ETH 30d correlation dropped to 0.72 in my Settlement chain, affecting BTC, ETH, and IBIT. Re-check our 60/40 rebalance band and flag if drift exceeds 5%.",
    };
  } else {
    chainEvent = {
      id: "wr-alpha-event",
      kind: "chain_event",
      trigger: "L2 blob demand +38% MoM",
      tickers: ["ETH", "COIN", "ARB"],
      prompt:
        "L2 blob demand climbed +38% in my ETH chain, affecting ETH, COIN, and ARB. Verify whether custody inflows still lag 5-7 days and suggest whether to add a COIN or ARB signal node.",
    };
  }

  let friendItem: WatchReactItem;
  if (persona === "blank") {
    friendItem = {
      id: "wr-blank-friend",
      kind: "friend_take",
      trigger: "@ALPHA published ETH $5k (+22.35%)",
      tickers: ["ETH-USD"],
      prompt:
        "Compare @ALPHA's ETH $5k Take with @BETA's 10% drawdown fork. Summarize the exact chain nodes where they disagree and draft a starter Take for my risk budget.",
    };
  } else if (persona === "user_2") {
    friendItem = {
      id: "wr-beta-friend",
      kind: "friend_take",
      trigger: "@ALPHA holds ETH $5k (+22.35%)",
      tickers: ["ETH-USD"],
      prompt:
        "@ALPHA's parent ETH $5k Take is up +22.35% vs my 10% capped fork. Check whether my tighter stop exited too early and simulate a 12% cap before deciding to re-fork.",
    };
  } else if (persona === "user_3") {
    friendItem = {
      id: "wr-gamma-friend",
      kind: "friend_take",
      trigger: "@BETA critiqued rebalance drag",
      tickers: ["BTC-USD", "ETH-USD"],
      prompt:
        "Review @BETA's latest Buzz critiques on volatility drag. Test weekly vs monthly rebalance on my BTC/ETH 60/40 Take and compare net fees and drawdown.",
    };
  } else {
    friendItem = {
      id: "wr-alpha-friend",
      kind: "friend_take",
      trigger: "@BETA forked ETH $5k (10% stop)",
      tickers: ["ETH-USD"],
      prompt:
        "@BETA forked my ETH $5k Take with a 10% drawdown stop and posted a Buzz critique on chop risk. Compare their risk-adjusted curve to mine and draft a Buzz reply or v2 stop update.",
    };
  }

  const macroItem: WatchReactItem = {
    id: "wr-macro-freight",
    kind: "macro_alert",
    trigger: "Winter freight rates climbing",
    tickers: ["ZIM", "FDX"],
    prompt:
      "The public Freight Check chain flags rising winter shipping rates affecting ZIM and FDX. Pull container spot index facts, attach a supporting or disputing chain, and check if an event-driven Take makes sense.",
  };

  return [chainEvent, friendItem, macroItem];
}
