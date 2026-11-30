import { defaultEnvironment, run } from "@quri/squiggle-lang";

export interface SquigglePriorPreset {
  id: string;
  label: string;
  expression: string;
  target: number;
  unit: string;
}

export const SQUIGGLE_PRESETS: SquigglePriorPreset[] = [
  {
    id: "eth-range",
    label: "ETH 60d range",
    expression: "3800 to 5600",
    target: 5000,
    unit: "$",
  },
  {
    id: "eth-bimodal",
    label: "ETH breakout vs chop",
    expression: "mx(normal(4200, 350), normal(5450, 320), [0.35, 0.65])",
    target: 5000,
    unit: "$",
  },
  {
    id: "btc-normal",
    label: "BTC 90d target",
    expression: "normal(82000, 9500)",
    target: 90000,
    unit: "$",
  },
  {
    id: "freight-index",
    label: "Winter freight surge %",
    expression: "lognormal(2.4, 0.45)",
    target: 15,
    unit: "%",
  },
];

export interface SquiggleBin {
  x: number;
  y: number;
}

export interface SquigglePriorResult {
  ok: true;
  expression: string;
  target: number | null;
  mean: number;
  p10: number;
  p50: number;
  p90: number;
  probAboveTarget: number | null;
  minX: number;
  maxX: number;
  bins: SquiggleBin[];
  nodeSummary: string;
}

export interface SquigglePriorError {
  ok: false;
  expression: string;
  error: string;
}

export type SquiggleEvalOutput = SquigglePriorResult | SquigglePriorError;

const MAX_EXPR_LENGTH = 240;

function unwrapOk(
  res: { ok: true; value: number } | { ok: false; value: unknown },
): number | null {
  if (!res.ok || typeof res.value !== "number" || !Number.isFinite(res.value)) {
    return null;
  }
  return res.value;
}

interface CdfReadableDist {
  cdf: (
    env: typeof defaultEnvironment,
    x: number,
  ) => { ok: true; value: number } | { ok: false; value: unknown };
}

function buildDensityBins(
  dist: CdfReadableDist,
  env: typeof defaultEnvironment,
  minX: number,
  maxX: number,
  binCount = 32,
): SquiggleBin[] {
  const span = Math.max(1e-6, maxX - minX);
  const step = span / binCount;
  const bins: SquiggleBin[] = [];

  for (let i = 0; i < binCount; i++) {
    const x0 = minX + i * step;
    const x1 = x0 + step;
    const mid = (x0 + x1) / 2;
    const c0 = unwrapOk(dist.cdf(env, x0)) ?? 0;
    const c1 = unwrapOk(dist.cdf(env, x1)) ?? c0;
    const mass = Math.max(0, c1 - c0);
    bins.push({ x: mid, y: mass });
  }

  const maxY = Math.max(...bins.map((b) => b.y), 1e-9);
  return bins.map((b) => ({ x: b.x, y: Number((b.y / maxY).toFixed(4)) }));
}

function formatNumCompact(n: number, unit: string): string {
  const abs = Math.abs(n);
  const formatted =
    abs >= 1000
      ? Math.round(n).toLocaleString("en-US")
      : abs >= 10
        ? n.toFixed(1).replace(/\.0$/, "")
        : n.toFixed(2);
  if (unit === "$") return `$${formatted}`;
  if (unit === "%") return `${formatted}%`;
  return formatted;
}

export async function evaluateSquigglePrior(
  rawExpression: string,
  target?: number | null,
  unit = "$",
): Promise<SquiggleEvalOutput> {
  const expression = rawExpression.trim();
  if (!expression) {
    return { ok: false, expression, error: "Enter a Squiggle distribution (e.g. 3800 to 5600)." };
  }
  if (expression.length > MAX_EXPR_LENGTH) {
    return {
      ok: false,
      expression,
      error: `Expression must be ${MAX_EXPR_LENGTH} characters or fewer.`,
    };
  }

  const env = {
    ...defaultEnvironment,
    sampleCount: 1500,
    xyPointLength: 100,
    seed: "chainagent-prior-v1",
  };

  try {
    const out = await run(expression, { environment: env });
    if (!out.result.ok) {
      return {
        ok: false,
        expression,
        error: out.result.value.toString().slice(0, 180),
      };
    }

    const sqVal = out.result.value.result;
    if (sqVal.tag === "Number") {
      const n = sqVal.value;
      const probAbove =
        typeof target === "number" && Number.isFinite(target)
          ? n >= target
            ? 1
            : 0
          : null;
      return {
        ok: true,
        expression,
        target: typeof target === "number" && Number.isFinite(target) ? target : null,
        mean: Number(n.toFixed(2)),
        p10: Number(n.toFixed(2)),
        p50: Number(n.toFixed(2)),
        p90: Number(n.toFixed(2)),
        probAboveTarget: probAbove,
        minX: n - 1,
        maxX: n + 1,
        bins: [{ x: n, y: 1 }],
        nodeSummary: `Squiggle prior (${expression}): point ${formatNumCompact(n, unit)}`,
      };
    }

    if (sqVal.tag !== "Dist") {
      return {
        ok: false,
        expression,
        error: `Expected a distribution or number, got ${sqVal.tag}. Try "3800 to 5600" or "normal(5000, 600)".`,
      };
    }

    const dist = sqVal.value;
    const mean = dist.mean(env);
    const p02 = unwrapOk(dist.inv(env, 0.02));
    const p10 = unwrapOk(dist.inv(env, 0.1));
    const p50 = unwrapOk(dist.inv(env, 0.5));
    const p90 = unwrapOk(dist.inv(env, 0.9));
    const p98 = unwrapOk(dist.inv(env, 0.98));

    if (p10 === null || p50 === null || p90 === null || !Number.isFinite(mean)) {
      return {
        ok: false,
        expression,
        error: "Distribution could not be evaluated into finite quantiles.",
      };
    }

    const minX = p02 ?? Math.min(p10, p50 - Math.max(1, (p90 - p10) * 0.6));
    const maxX = p98 ?? Math.max(p90, p50 + Math.max(1, (p90 - p10) * 0.6));
    const bins = buildDensityBins(dist, env, minX, maxX, 32);

    const hasTarget = typeof target === "number" && Number.isFinite(target);
    let probAboveTarget: number | null = null;
    if (hasTarget) {
      const cdfVal = unwrapOk(dist.cdf(env, target));
      if (cdfVal !== null) {
        probAboveTarget = Number(Math.max(0, Math.min(1, 1 - cdfVal)).toFixed(4));
      }
    }

    const probPart =
      hasTarget && probAboveTarget !== null
        ? `, P(>=${formatNumCompact(target, unit)}) ${Math.round(probAboveTarget * 100)}%`
        : "";
    const nodeSummary = `Prior (${expression}): p50 ${formatNumCompact(p50, unit)} [${formatNumCompact(p10, unit)}..${formatNumCompact(p90, unit)}]${probPart}`;

    return {
      ok: true,
      expression,
      target: hasTarget ? target : null,
      mean: Number(mean.toFixed(2)),
      p10: Number(p10.toFixed(2)),
      p50: Number(p50.toFixed(2)),
      p90: Number(p90.toFixed(2)),
      probAboveTarget,
      minX: Number(minX.toFixed(2)),
      maxX: Number(maxX.toFixed(2)),
      bins,
      nodeSummary,
    };
  } catch (err) {
    return {
      ok: false,
      expression,
      error: err instanceof Error ? err.message.slice(0, 180) : "Invalid Squiggle expression.",
    };
  }
}
