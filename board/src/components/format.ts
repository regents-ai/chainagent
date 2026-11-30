export function formatUsd(amount: number): string {
  if (!Number.isFinite(amount)) return "—";
  const normalized = Math.abs(amount) < 0.00005 ? 0 : amount;
  const abs = Math.abs(normalized);
  const digits = abs === 0 ? 2 : abs >= 1000 ? 0 : abs >= 10 ? 2 : 4;
  return new Intl.NumberFormat("en-US", {
    style: "currency",
    currency: "USD",
    minimumFractionDigits: digits,
    maximumFractionDigits: digits,
  }).format(normalized);
}

export function formatSignedUsd(amount: number): string {
  if (!Number.isFinite(amount)) return "—";
  const normalized = Math.abs(amount) < 0.00005 ? 0 : amount;
  const prefix = normalized > 0 ? "+" : normalized < 0 ? "-" : "";
  return `${prefix}${formatUsd(Math.abs(normalized))}`;
}

export function formatSignedPct(pct: number): string {
  if (!Number.isFinite(pct)) return "—";
  const normalized = Math.abs(pct) < 0.005 ? 0 : pct;
  const prefix = normalized > 0 ? "+" : "";
  return `${prefix}${normalized.toFixed(2)}%`;
}

export function formatQuantity(qty: number): string {
  if (!Number.isFinite(qty)) return "—";
  const normalized = Math.abs(qty) < 0.000005 ? 0 : qty;
  const abs = Math.abs(normalized);
  if (abs >= 100) return normalized.toFixed(2);
  if (abs >= 1) return normalized.toFixed(4);
  return normalized.toFixed(5);
}

export function formatStrategyLabel(type: string): string {
  if (!type) return "—";
  const map: Record<string, string> = {
    buy_and_hold: "Buy & Hold",
    dca: "DCA",
    periodic_rebalance: "Periodic Rebalance",
    threshold_rebalance: "Threshold Rebalance",
    momentum: "Momentum",
    volatility_target: "Vol Target",
    event_driven: "Event-Driven",
  };
  return map[type] ?? titleizeSlug(type);
}

export function formatCategoryLabel(category: string): string {
  if (!category) return "—";
  const map: Record<string, string> = {
    crypto: "Crypto",
    "onchain-stocks": "Onchain Stocks",
    macro: "Macro",
    equities: "Equities",
    "tech-forecast": "Tech Forecast",
    defi: "DeFi",
    general: "General",
  };
  return map[category.toLowerCase()] ?? titleizeSlug(category);
}

export function formatBuzzKind(kind: string): string {
  if (!kind) return "—";
  const map: Record<string, string> = {
    critique: "Critique",
    strategy_run: "Strategy Run",
    publish: "Published",
    comment: "Comment",
    fork: "Fork",
    evidence: "Evidence",
  };
  return map[kind] ?? titleizeSlug(kind);
}

export function formatEvidenceKind(kind: string): string {
  if (!kind) return "—";
  const map: Record<string, string> = {
    link: "Source Link",
    market_data: "Market Data",
    rationale: "Rationale",
    forecast_update: "Forecast Update",
  };
  return map[kind] ?? titleizeSlug(kind);
}

export function formatTakeStatus(status: string): string {
  if (!status) return "—";
  const map: Record<string, string> = {
    published: "Published",
    draft: "Draft",
    archived: "Archived",
  };
  return map[status] ?? titleizeSlug(status);
}

export function formatOutcome(outcome: string): string {
  if (!outcome) return "—";
  const map: Record<string, string> = {
    pending: "Open",
    confirmed: "Confirmed",
    falsified: "Falsified",
  };
  return map[outcome] ?? titleizeSlug(outcome);
}

export function formatDataSource(source: string): string {
  if (!source) return "—";
  const map: Record<string, string> = {
    historical_snapshot: "Historical Snapshot",
    coinbase_mcp: "Coinbase MCP",
    coinbase_advanced: "Coinbase Advanced",
    coinbase: "Coinbase",
    coinbase_spot: "Coinbase Spot",
    coingecko: "CoinGecko",
    coingecko_spot: "CoinGecko Spot",
    geckoterminal_base: "GeckoTerminal · Base",
    geckoterminal_robinhood: "GeckoTerminal · Robinhood",
    chainlink_base: "Chainlink · Base",
    chainlink_robinhood: "Chainlink · Robinhood",
    series_override: "Custom Series",
  };
  return map[source] ?? titleizeSlug(source);
}

function titleizeSlug(raw: string): string {
  return raw
    .replaceAll(/[_-]+/g, " ")
    .trim()
    .replace(/\b\w/g, (ch) => ch.toUpperCase());
}

export function formatShortDate(iso: string | null | undefined): string {
  if (!iso) return "—";
  const dt = new Date(iso);
  if (Number.isNaN(dt.getTime())) return iso;
  return new Intl.DateTimeFormat("en-US", {
    month: "short",
    day: "numeric",
    year: "numeric",
    timeZone: "UTC",
  }).format(dt);
}

export function formatDateTime(iso: string | null | undefined): string {
  if (!iso) return "—";
  const dt = new Date(iso);
  if (Number.isNaN(dt.getTime())) return iso;
  return new Intl.DateTimeFormat("en-US", {
    month: "short",
    day: "numeric",
    hour: "2-digit",
    minute: "2-digit",
    timeZone: "UTC",
  }).format(dt);
}
