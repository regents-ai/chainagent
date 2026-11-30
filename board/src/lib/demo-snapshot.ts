import rawSnapshot from "./demo-snapshot.json";
import type {
  AutotakeBuzzPost,
  AutotakeTake,
  LakeItem,
  LakeResponse,
  ResearchChainTile,
  TakeDetailResponse,
} from "./types";

interface DemoSnapshotData {
  chains: ResearchChainTile[];
  takes: AutotakeTake[];
  buzz: AutotakeBuzzPost[];
  take_details: Record<string, TakeDetailResponse>;
}

const snapshot = rawSnapshot as unknown as DemoSnapshotData;

export const DEMO_LAKE_ITEMS: LakeItem[] = [
  {
    id: "lake-fact-etf-inflows",
    url: "https://www.sec.gov/edgar/searchedgar/companysearch",
    title: "Spot ETH ETF net inflows hit +$412M across 5 sessions",
    publisher: "Issuer Filings",
    label: "fact",
    label_reason: "official_record",
    label_state: "labelled",
    summary: "Daily authorized-participant creation filings confirm net institutional inflows.",
    excerpt: null,
    public_chain_count: 3,
    arrived_at: "2026-11-29T18:10:00Z",
  },
  {
    id: "lake-fact-pectra-blobs",
    url: "https://eips.ethereum.org/",
    title: "Ethereum blob capacity target doubled across L2 rollups",
    publisher: "Ethereum Specs",
    label: "fact",
    label_reason: "official_record",
    label_state: "labelled",
    summary: "Mainnet consensus parameters raised per-block blob throughput.",
    excerpt: null,
    public_chain_count: 2,
    arrived_at: "2026-11-29T16:40:00Z",
  },
  {
    id: "lake-signal-blob-burn",
    url: "https://ultrasound.money/",
    title: "L2 blob settlement demand rose +38% MoM on Base & Arbitrum",
    publisher: "On-Chain Telemetry",
    label: "signal",
    label_reason: "market_move",
    label_state: "labelled",
    summary: "Sustained rollup settlement compressed net ETH issuance.",
    excerpt: null,
    public_chain_count: 4,
    arrived_at: "2026-11-29T19:05:00Z",
  },
  {
    id: "lake-signal-polymarket-eth",
    url: "https://polymarket.com/",
    title: "ETH >= $5k Q1 market odds moved 19% -> 34% in 72h",
    publisher: "Polymarket",
    label: "signal",
    label_reason: "market_move",
    label_state: "labelled",
    summary: "Implied probability repriced higher alongside spot ETF prints.",
    excerpt: null,
    public_chain_count: 2,
    arrived_at: "2026-11-29T17:20:00Z",
  },
  {
    id: "lake-hype-15k-thread",
    url: "https://x.com/",
    title: "\"$15k ETH by summer\" viral thread hits 2.4M views",
    publisher: "Social Velocity",
    label: "hype",
    label_reason: "social_spike",
    label_state: "labelled",
    summary: "High engagement price-target thread with no verifiable flow citation.",
    excerpt: null,
    public_chain_count: 1,
    arrived_at: "2026-11-29T20:15:00Z",
  },
  {
    id: "lake-hype-altseason-poll",
    url: "https://x.com/",
    title: "Influencer poll predicts 10x altseason starting Monday",
    publisher: "Social Velocity",
    label: "hype",
    label_reason: "social_spike",
    label_state: "labelled",
    summary: "Retail sentiment poll frequently correlated with local chop.",
    excerpt: null,
    public_chain_count: 0,
    arrived_at: "2026-11-29T15:00:00Z",
  },
];

export function getDemoChains(limit?: number): ResearchChainTile[] {
  return limit ? snapshot.chains.slice(0, limit) : snapshot.chains;
}

export function getDemoLake(label?: "fact" | "signal" | "hype"): LakeResponse {
  const filtered = label
    ? DEMO_LAKE_ITEMS.filter((i) => i.label === label)
    : DEMO_LAKE_ITEMS;

  return {
    slice: {
      size: "day",
      starts_at: "2026-11-29T00:00:00Z",
      ends_at: "2026-11-30T00:00:00Z",
    },
    counts: {
      arrived: DEMO_LAKE_ITEMS.length,
      fact: DEMO_LAKE_ITEMS.filter((i) => i.label === "fact").length,
      signal: DEMO_LAKE_ITEMS.filter((i) => i.label === "signal").length,
      hype: DEMO_LAKE_ITEMS.filter((i) => i.label === "hype").length,
    },
    items: filtered,
  };
}

export function getDemoTakes(params?: {
  category?: string;
  q?: string;
  limit?: number;
}): { takes: AutotakeTake[]; count: number; paper_only: true } {
  let list = snapshot.takes;
  if (params?.category) {
    list = list.filter((t) => t.category === params.category);
  }
  if (params?.q) {
    const q = params.q.toLowerCase();
    list = list.filter((t) =>
      `${t.title} ${t.description} ${t.author_display_name}`.toLowerCase().includes(q),
    );
  }
  if (params?.limit) {
    list = list.slice(0, params.limit);
  }
  return { takes: list, count: list.length, paper_only: true };
}

export function getDemoTakeDetail(id: string): TakeDetailResponse | null {
  return snapshot.take_details[id] ?? null;
}

export function getDemoBuzz(params?: {
  takeId?: string;
  limit?: number;
}): { posts: AutotakeBuzzPost[]; count: number } {
  let list = snapshot.buzz;
  if (params?.takeId) {
    list = list.filter((p) => p.take_id === params.takeId);
  }
  if (params?.limit) {
    list = list.slice(0, params.limit);
  }
  return { posts: list, count: list.length };
}
