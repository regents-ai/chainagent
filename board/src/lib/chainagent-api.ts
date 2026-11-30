import {
  getDemoBuzz,
  getDemoChains,
  getDemoLake,
  getDemoTakeDetail,
  getDemoTakes,
} from "./demo-snapshot";
import type {
  AutotakeBuzzPost,
  AutotakeTake,
  LakeResponse,
  PortfolioPerformanceResponse,
  ResearchChainTile,
  TakeDetailResponse,
} from "./types";

export type DataSourceMode = "live" | "demo";

export function isStaticDemoMode(): boolean {
  if (process.env.CHAINAGENT_DEMO_MODE === "static") return true;
  const hasExplicitApi = Boolean(
    process.env.CHAINAGENT_API_URL || process.env.NEXT_PUBLIC_CHAINAGENT_API_URL,
  );
  // On Vercel without an explicit CHAINAGENT_API_URL, run cleanly in standalone demo snapshot mode.
  if (process.env.VERCEL && !hasExplicitApi) return true;
  return false;
}

export function getChainagentApiUrl(): string {
  const raw =
    process.env.CHAINAGENT_API_URL ||
    process.env.NEXT_PUBLIC_CHAINAGENT_API_URL ||
    "https://chainagent.ai";
  return raw.replace(/\/+$/, "");
}

export interface FetchResult<T> {
  ok: boolean;
  data: T | null;
  error: string | null;
  apiUrl: string;
  source: DataSourceMode;
}

async function fetchLiveJson<T>(path: string): Promise<FetchResult<T>> {
  const apiUrl = getChainagentApiUrl();
  if (isStaticDemoMode()) {
    return {
      ok: false,
      data: null,
      error: "Static demo mode",
      apiUrl,
      source: "demo",
    };
  }

  const url = `${apiUrl}${path}`;

  try {
    const res = await fetch(url, {
      cache: "no-store",
      headers: {
        accept: "application/json",
      },
      signal: AbortSignal.timeout(8000),
    });

    if (!res.ok) {
      return {
        ok: false,
        data: null,
        error: `Chainagent API returned HTTP ${res.status}`,
        apiUrl,
        source: "live",
      };
    }

    const data = (await res.json()) as T;
    return { ok: true, data, error: null, apiUrl, source: "live" };
  } catch (err) {
    const message =
      err instanceof Error ? err.message : "Could not reach Chainagent API";
    return { ok: false, data: null, error: message, apiUrl, source: "live" };
  }
}

export async function fetchPublicChains(params?: {
  limit?: number;
}): Promise<FetchResult<{ chains: ResearchChainTile[] }>> {
  const qs = new URLSearchParams();
  if (params?.limit) qs.set("limit", String(params.limit));
  const suffix = qs.toString() ? `?${qs.toString()}` : "";
  const live = await fetchLiveJson<{ chains: ResearchChainTile[] }>(
    `/api/v1/chains${suffix}`,
  );
  if (live.ok && live.data) return live;

  return {
    ok: true,
    data: { chains: getDemoChains(params?.limit) },
    error: null,
    apiUrl: live.apiUrl,
    source: "demo",
  };
}

export async function fetchLake(params?: {
  slice?: "hour" | "day";
  label?: "fact" | "signal" | "hype";
  limit?: number;
}): Promise<FetchResult<LakeResponse>> {
  const qs = new URLSearchParams();
  if (params?.slice) qs.set("slice", params.slice);
  if (params?.label) qs.set("label", params.label);
  if (params?.limit) qs.set("limit", String(params.limit));
  const suffix = qs.toString() ? `?${qs.toString()}` : "";
  const live = await fetchLiveJson<LakeResponse>(`/api/v1/lake${suffix}`);
  if (live.ok && live.data && live.data.items.length > 0) return live;

  // Populate Signal Lake with curated Fact / Signal / Hype items when standalone or when today's UTC slice is quiet.
  return {
    ok: true,
    data: getDemoLake(params?.label),
    error: null,
    apiUrl: live.apiUrl,
    source: live.ok ? "live" : "demo",
  };
}

export async function fetchPublishedTakes(params?: {
  category?: string;
  q?: string;
  limit?: number;
}): Promise<FetchResult<{ takes: AutotakeTake[]; count: number; paper_only: true }>> {
  const qs = new URLSearchParams();
  if (params?.category) qs.set("category", params.category);
  if (params?.q) qs.set("q", params.q);
  if (params?.limit) qs.set("limit", String(params.limit));
  const suffix = qs.toString() ? `?${qs.toString()}` : "";
  const live = await fetchLiveJson<{
    takes: AutotakeTake[];
    count: number;
    paper_only: true;
  }>(`/api/v1/takes${suffix}`);
  if (live.ok && live.data) return live;

  return {
    ok: true,
    data: getDemoTakes(params),
    error: null,
    apiUrl: live.apiUrl,
    source: "demo",
  };
}

export async function fetchTakeDetail(
  id: string,
): Promise<FetchResult<TakeDetailResponse>> {
  const live = await fetchLiveJson<TakeDetailResponse>(
    `/api/v1/takes/${encodeURIComponent(id)}`,
  );
  if (live.ok && live.data) return live;

  const fallback = getDemoTakeDetail(id);
  if (fallback) {
    return {
      ok: true,
      data: fallback,
      error: null,
      apiUrl: live.apiUrl,
      source: "demo",
    };
  }

  return live;
}

export async function fetchPortfolioPerformance(
  id: string,
): Promise<FetchResult<PortfolioPerformanceResponse>> {
  return fetchLiveJson(`/api/v1/portfolios/${encodeURIComponent(id)}/performance`);
}

export async function fetchBuzzPosts(params?: {
  takeId?: string;
  limit?: number;
}): Promise<FetchResult<{ posts: AutotakeBuzzPost[]; count: number }>> {
  const qs = new URLSearchParams();
  if (params?.takeId) qs.set("take_id", params.takeId);
  if (params?.limit) qs.set("limit", String(params.limit));
  const suffix = qs.toString() ? `?${qs.toString()}` : "";
  const live = await fetchLiveJson<{ posts: AutotakeBuzzPost[]; count: number }>(
    `/api/v1/buzz${suffix}`,
  );
  if (live.ok && live.data) return live;

  return {
    ok: true,
    data: getDemoBuzz(params),
    error: null,
    apiUrl: live.apiUrl,
    source: "demo",
  };
}

export async function fetchBackendHealth(): Promise<
  FetchResult<{ status: string; migrations_applied?: boolean }>
> {
  const live = await fetchLiveJson<{ status: string; migrations_applied?: boolean }>(
    "/api/v1/health",
  );
  if (live.ok) return live;

  return {
    ok: false,
    data: { status: "demo_snapshot" },
    error: null,
    apiUrl: live.apiUrl,
    source: "demo",
  };
}
