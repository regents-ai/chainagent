import type { ValuationPoint } from "./types.ts";

export interface SanitizedPoint {
  date: string;
  equity_usd: number;
  return_pct: number;
}

export interface ChartCoord extends SanitizedPoint {
  x: number;
  y: number;
}

export function sanitizeValuations(
  valuations: ValuationPoint[] | null | undefined,
): SanitizedPoint[] {
  if (!Array.isArray(valuations)) return [];
  let prevEq = 100000;
  let prevRet = 0;
  return valuations.map((pt, idx) => {
    const rawRet = Number(pt?.return_pct);
    const return_pct = Number.isFinite(rawRet) ? rawRet : prevRet;
    const rawEq = Number(pt?.equity_usd);
    const equity_usd = Number.isFinite(rawEq) && rawEq >= 0 ? rawEq : prevEq;
    prevRet = return_pct;
    prevEq = equity_usd;
    return {
      date: typeof pt?.date === "string" && pt.date ? pt.date : `Day ${idx + 1}`,
      equity_usd,
      return_pct,
    };
  });
}

export function alignComparisonPoints(
  primary: SanitizedPoint[],
  comparison: SanitizedPoint[] | null | undefined,
): {
  points: { point: SanitizedPoint; primaryIndex: number; xRatio: number }[];
  byPrimaryIndex: (SanitizedPoint | null)[];
  mode: "date" | "index";
} {
  if (!comparison || comparison.length < 2 || primary.length < 2) {
    return {
      points: [],
      byPrimaryIndex: primary.map(() => null),
      mode: "date",
    };
  }

  const compByDate = new Map<string, SanitizedPoint>();
  for (const pt of comparison) {
    compByDate.set(pt.date, pt);
  }

  const matchedDateIndices: number[] = [];
  for (let i = 0; i < primary.length; i++) {
    if (compByDate.has(primary[i].date)) matchedDateIndices.push(i);
  }

  if (matchedDateIndices.length >= 2) {
    const byPrimaryIndex: (SanitizedPoint | null)[] = primary.map(
      (pt) => compByDate.get(pt.date) ?? null,
    );
    const points = matchedDateIndices.map((idx) => ({
      point: compByDate.get(primary[idx].date)!,
      primaryIndex: idx,
      xRatio: idx / (primary.length - 1),
    }));
    return { points, byPrimaryIndex, mode: "date" };
  }

  // Disjoint or single-point date overlap: stretch comparison proportionally across timeline
  const points = comparison.map((pt, j) => ({
    point: pt,
    primaryIndex: Math.round((j / (comparison.length - 1)) * (primary.length - 1)),
    xRatio: j / (comparison.length - 1),
  }));
  const byPrimaryIndex = primary.map((_, i) => {
    const j = Math.round((i / (primary.length - 1)) * (comparison.length - 1));
    return comparison[j] ?? null;
  });

  return { points, byPrimaryIndex, mode: "index" };
}

export function computeYBounds(values: number[], minPad = 1.0, padFrac = 0.16): {
  minVal: number;
  maxVal: number;
  span: number;
} {
  const finite = values.filter(Number.isFinite);
  const rawMin = finite.length > 0 ? Math.min(...finite, 0) : 0;
  const rawMax = finite.length > 0 ? Math.max(...finite, 0) : 0;
  const padVal = Math.max((rawMax - rawMin) * padFrac, minPad);
  const minVal = rawMin - padVal;
  const maxVal = rawMax + padVal;
  const span = maxVal - minVal || 1;
  return { minVal, maxVal, span };
}

export function clientXToChartIndex({
  clientX,
  rectLeft,
  rectWidth,
  svgWidth,
  leftPad,
  rightPad,
  count,
}: {
  clientX: number;
  rectLeft: number;
  rectWidth: number;
  svgWidth: number;
  leftPad: number;
  rightPad: number;
  count: number;
}): number {
  if (count <= 1 || rectWidth <= 0) return 0;
  const svgX = ((clientX - rectLeft) / rectWidth) * svgWidth;
  const plotW = Math.max(1, svgWidth - leftPad - rightPad);
  const ratio = Math.min(1, Math.max(0, (svgX - leftPad) / plotW));
  return Math.round(ratio * (count - 1));
}
