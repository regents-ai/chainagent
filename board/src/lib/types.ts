export interface ValuationPoint {
  date: string;
  equity_usd: number;
  cash_usd?: number;
  return_pct: number;
}

export interface ChainOwner {
  name: string | null;
  wallet: string | null;
  ens_name: string | null;
  picture: string | null;
}

export interface ResearchChainTile {
  id: string;
  title: string;
  claim: string | null;
  mode: string;
  visibility: string;
  revision: number;
  claim_revision: number;
  published_at: string | null;
  updated_at: string | null;
  first_on: string | null;
  last_on: string | null;
  source_count: number;
  supporting_count: number;
  disputing_count: number;
  owner: ChainOwner | null;
}

export interface LakeItem {
  id: string;
  url: string;
  title: string | null;
  publisher: string | null;
  label: "fact" | "signal" | "hype" | null;
  label_reason: string | null;
  label_state: string | null;
  summary: string | null;
  excerpt: string | null;
  public_chain_count: number;
  arrived_at?: string | null;
  inserted_at?: string | null;
}

export interface LakeResponse {
  slice: {
    size: string;
    starts_at: string;
    ends_at: string;
  };
  counts: {
    arrived: number;
    fact: number;
    signal: number;
    hype: number;
  };
  items: LakeItem[];
}

export interface AutotakeStrategy {
  id: string;
  take_id: string | null;
  name: string;
  type:
    | "buy_and_hold"
    | "dca"
    | "periodic_rebalance"
    | "threshold_rebalance"
    | "momentum"
    | "volatility_target"
    | "event_driven";
  universe: string[];
  params: Record<string, unknown>;
  rebalance: Record<string, unknown>;
  fees: number;
  slippage: number;
  risk_limits: Record<string, unknown>;
  schedule_enabled: boolean;
  dsl_version: number;
  last_run_at: string | null;
  last_execution_hash: string | null;
  inserted_at: string | null;
}

export interface AutotakePortfolio {
  id: string;
  take_id: string | null;
  strategy_id: string | null;
  mode: "paper" | "sandbox";
  paper_only: true;
  starting_cash_usd: number;
  cash_usd: number;
  equity_usd: number;
  holdings: Record<string, { quantity: number; avg_entry_price: number }>;
  total_return_pct: number;
  max_drawdown_pct: number;
  benchmark_return_pct: number;
  last_execution_id: string | null;
  last_update_at: string | null;
  valuations: ValuationPoint[];
}

export interface AutotakeReceipt {
  id: string;
  portfolio_id: string;
  strategy_id: string | null;
  take_id: string | null;
  execution_id: string;
  sequence: number;
  executed_at: string;
  action: "buy" | "sell";
  asset: string;
  quantity: number;
  price: number;
  fee: number;
  slippage_bps: number;
  price_timestamp: string;
  data_source: string;
  content_hash: string;
  agent_signature: string;
  paper_only: true;
}

export interface AutotakeEvidence {
  id: string;
  take_id: string;
  kind: "link" | "market_data" | "rationale" | "forecast_update";
  content: string;
  url: string | null;
  metadata: Record<string, unknown>;
  observed_at: string | null;
  inserted_at: string | null;
}

export interface AutotakeBuzzPost {
  id: string;
  take_id: string | null;
  parent_post_id: string | null;
  kind: "publish" | "comment" | "critique" | "fork" | "strategy_run" | "evidence";
  content: string;
  author_display_name: string;
  author_agent_id: string | null;
  mentions: string[];
  nostr_event_id: string | null;
  nostr_pubkey: string | null;
  inserted_at: string | null;
}

export interface AutotakeTake {
  id: string;
  title: string;
  description: string;
  status: "draft" | "published" | "archived";
  category: string;
  author_profile_id: string | null;
  author_display_name: string;
  created_by_agent_id: string | null;
  parent_take_id: string | null;
  root_take_id: string | null;
  forecast_value: string | null;
  forecast_date: string | null;
  forecast_confidence: number | null;
  forecast_resolved_value: string | null;
  forecast_outcome: "pending" | "confirmed" | "falsified";
  version: number;
  published_at: string | null;
  inserted_at: string | null;
  updated_at: string | null;
  strategy: AutotakeStrategy | null;
  portfolio: AutotakePortfolio | null;
  evidence: AutotakeEvidence[];
  evidence_count: number;
  paper_only: true;
}

export interface TakeDetailResponse {
  take: AutotakeTake;
  receipts: AutotakeReceipt[];
  buzz: AutotakeBuzzPost[];
}

export interface PortfolioPerformanceResponse {
  performance: AutotakePortfolio & {
    receipts: AutotakeReceipt[];
    trade_count: number;
  };
}
