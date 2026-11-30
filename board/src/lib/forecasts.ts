import forecastBundleJson from "./forecast-signals.json" with { type: "json" };
import type { ValuationPoint } from "./types.ts";

export interface ForecastQuantilePoint {
  date: string;
  p10: number;
  p50: number;
  p90: number;
  p10_return_pct: number;
  p50_return_pct: number;
  p90_return_pct: number;
}

export interface AssetForecastSignal {
  asset: string;
  model_id: string;
  license: string;
  as_of: string;
  last_close: number;
  horizon_days: number;
  covariates: string[];
  summary: {
    p10: number;
    p50: number;
    p90: number;
    p10_return_pct: number;
    p50_return_pct: number;
    p90_return_pct: number;
    uncertainty_width_pct: number;
  };
  points: ForecastQuantilePoint[];
  content_hash: string;
}

export interface ForecastSignalsBundle {
  generated_at: string;
  model_id: string;
  license: string;
  horizon_days: number;
  forecasts: Record<string, AssetForecastSignal>;
}

export interface ChartForecastPoint {
  date: string;
  p10_return_pct: number;
  p50_return_pct: number;
  p90_return_pct: number;
  p10_price: number;
  p50_price: number;
  p90_price: number;
}

export interface ChartForecastCone {
  asset: string;
  modelId: string;
  license: string;
  asOf: string;
  contentHash: string;
  horizonDays: number;
  points: ChartForecastPoint[];
}

export function getForecastBundle(): ForecastSignalsBundle {
  return forecastBundleJson as ForecastSignalsBundle;
}

export function getAssetForecast(asset: string | null | undefined): AssetForecastSignal | null {
  if (!asset) return null;
  const bundle = getForecastBundle();
  if (bundle.forecasts[asset]) return bundle.forecasts[asset];
  const normalized = asset.trim().toLowerCase().replace("/", "-");
  const withUsd = normalized.includes("-") ? normalized : `${normalized}-usd`;
  for (const [key, signal] of Object.entries(bundle.forecasts)) {
    const k = key.toLowerCase();
    if (k === normalized || k === withUsd) return signal;
  }
  return null;
}

/**
 * Anchors an asset's 14-day Chronos-2 p10/p50/p90 quantile forecast cone to the
 * final realized return_pct of a paper portfolio so the cone projects seamlessly
 * off the right edge of the equity curve without lookahead.
 */
export function buildChartForecastCone(
  asset: string | null | undefined,
  valuations: ValuationPoint[],
): ChartForecastCone | null {
  const signal = getAssetForecast(asset);
  if (!signal || !Array.isArray(valuations) || valuations.length < 2) {
    return null;
  }
  const lastVal = valuations[valuations.length - 1];
  const baseRet = Number(lastVal?.return_pct);
  if (!Number.isFinite(baseRet)) return null;

  const baseFactor = 1 + baseRet / 100;
  const points: ChartForecastPoint[] = signal.points.map((pt) => ({
    date: pt.date,
    p10_return_pct: Number(((baseFactor * (1 + pt.p10_return_pct / 100) - 1) * 100).toFixed(2)),
    p50_return_pct: Number(((baseFactor * (1 + pt.p50_return_pct / 100) - 1) * 100).toFixed(2)),
    p90_return_pct: Number(((baseFactor * (1 + pt.p90_return_pct / 100) - 1) * 100).toFixed(2)),
    p10_price: pt.p10,
    p50_price: pt.p50,
    p90_price: pt.p90,
  }));

  return {
    asset: signal.asset,
    modelId: signal.model_id,
    license: signal.license,
    asOf: signal.as_of,
    contentHash: signal.content_hash,
    horizonDays: signal.horizon_days,
    points,
  };
}

export function formatChronosSignalHeadline(signal: AssetForecastSignal): string {
  const s = signal.summary;
  const fmt = (n: number) =>
    n >= 1000 ? `$${Math.round(n).toLocaleString("en-US")}` : `$${n.toFixed(1)}`;
  const shortModel = signal.model_id.split("/").pop() ?? "Chronos-2";
  const sign = s.p50_return_pct >= 0 ? "+" : "";
  return `${shortModel} ${signal.horizon_days}d ${signal.asset.replace("-USD", "")}: p50 ${fmt(s.p50)} (${sign}${s.p50_return_pct.toFixed(1)}%, band ${fmt(s.p10)}–${fmt(s.p90)})`;
}
