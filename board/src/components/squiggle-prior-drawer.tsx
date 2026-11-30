"use client";

import { useEffect, useState } from "react";
import { Plus, Sigma } from "lucide-react";
import {
  evaluateSquigglePrior,
  SQUIGGLE_PRESETS,
  type SquiggleEvalOutput,
} from "@/lib/squiggle-prior";

function fmtVal(n: number, unit: string): string {
  const abs = Math.abs(n);
  const body =
    abs >= 1000
      ? Math.round(n).toLocaleString("en-US")
      : abs >= 10
        ? n.toFixed(1).replace(/\.0$/, "")
        : n.toFixed(2);
  if (unit === "$") return `$${body}`;
  if (unit === "%") return `${body}%`;
  return body;
}

export function SquigglePriorDrawer({
  onAddPrior,
}: {
  onAddPrior: (title: string, polarity: "bullish" | "bearish") => void;
}) {
  const [presetId, setPresetId] = useState(SQUIGGLE_PRESETS[0].id);
  const [expression, setExpression] = useState(SQUIGGLE_PRESETS[0].expression);
  const [targetStr, setTargetStr] = useState(String(SQUIGGLE_PRESETS[0].target));
  const [unit, setUnit] = useState(SQUIGGLE_PRESETS[0].unit);
  const [evalState, setEvalState] = useState<SquiggleEvalOutput | null>(null);

  useEffect(() => {
    let active = true;
    const parsedTarget =
      targetStr.trim() === "" ? null : Number(targetStr.trim());
    const safeTarget =
      parsedTarget !== null && Number.isFinite(parsedTarget)
        ? parsedTarget
        : null;

    const timer = window.setTimeout(() => {
      void evaluateSquigglePrior(expression, safeTarget, unit).then((res) => {
        if (active) setEvalState(res);
      });
    }, 120);

    return () => {
      active = false;
      window.clearTimeout(timer);
    };
  }, [expression, targetStr, unit]);

  function selectPreset(id: string) {
    const p = SQUIGGLE_PRESETS.find((item) => item.id === id);
    if (!p) return;
    setPresetId(p.id);
    setExpression(p.expression);
    setTargetStr(String(p.target));
    setUnit(p.unit);
  }

  function handleInsert() {
    if (!evalState || !evalState.ok) return;
    const bullish =
      evalState.probAboveTarget === null || evalState.probAboveTarget >= 0.45;
    onAddPrior(evalState.nodeSummary, bullish ? "bullish" : "bearish");
  }

  const okResult = evalState?.ok ? evalState : null;
  const chartW = 360;
  const chartH = 56;
  const span = okResult ? Math.max(1e-6, okResult.maxX - okResult.minX) : 1;
  const targetX =
    okResult && okResult.target !== null
      ? Math.max(
          2,
          Math.min(
            chartW - 2,
            ((okResult.target - okResult.minX) / span) * chartW,
          ),
        )
      : null;

  return (
    <div
      aria-label="Squiggle prior distribution builder"
      className="rounded-lg border border-[#c7d2fe] bg-white p-3 space-y-2.5 min-w-0"
    >
      <div className="flex flex-wrap items-center justify-between gap-2">
        <span className="inline-flex items-center gap-1.5 font-mono text-[10.5px] uppercase font-semibold text-[#4338ca]">
          <Sigma className="h-3.5 w-3.5 shrink-0" aria-hidden="true" />
          <span>Squiggle Prior Distribution</span>
        </span>
        <div className="flex flex-wrap items-center gap-1">
          {SQUIGGLE_PRESETS.map((p) => (
            <button
              key={p.id}
              type="button"
              onClick={() => selectPreset(p.id)}
              className={`rounded px-1.5 py-0.5 text-[10.5px] font-medium transition-colors cursor-pointer ${
                presetId === p.id
                  ? "bg-[#4338ca] text-white"
                  : "bg-[#eef2ff] text-[#4338ca] hover:bg-[#e0e7ff]"
              }`}
            >
              {p.label}
            </button>
          ))}
        </div>
      </div>

      <div className="grid grid-cols-1 sm:grid-cols-12 gap-2">
        <label className="sm:col-span-7 space-y-0.5 min-w-0">
          <span className="block text-[10px] font-mono uppercase text-[#57534e]">
            Expression
          </span>
          <input
            type="text"
            value={expression}
            onChange={(e) => {
              setExpression(e.target.value);
              setPresetId("");
            }}
            aria-label="Squiggle distribution expression"
            placeholder="e.g. 3800 to 5600 or normal(5000, 600)"
            className="w-full rounded border border-[#c7d2fe] bg-[#fafaf8] px-2.5 py-1 font-mono text-base sm:text-[12px] text-[#171614]"
          />
        </label>

        <label className="sm:col-span-3 space-y-0.5 min-w-0">
          <span className="block text-[10px] font-mono uppercase text-[#57534e]">
            Target ({unit || "val"})
          </span>
          <input
            type="number"
            value={targetStr}
            onChange={(e) => setTargetStr(e.target.value)}
            aria-label="Target threshold"
            className="w-full rounded border border-[#c7d2fe] bg-[#fafaf8] px-2 py-1 font-mono text-base sm:text-[12px] text-[#171614]"
          />
        </label>

        <div className="sm:col-span-2 flex items-end">
          <button
            type="button"
            onClick={handleInsert}
            disabled={!okResult}
            className="w-full inline-flex h-8 sm:h-[30px] items-center justify-center gap-1 rounded bg-[#4338ca] px-2 text-[11.5px] font-medium text-white hover:bg-[#3730a3] disabled:opacity-40 cursor-pointer"
          >
            <Plus className="h-3.5 w-3.5 shrink-0" aria-hidden="true" />
            <span>Add</span>
          </button>
        </div>
      </div>

      {evalState && !evalState.ok && (
        <p role="alert" className="text-[11.5px] font-mono text-[#b91c1c]">
          {evalState.error}
        </p>
      )}

      {okResult && (
        <div className="space-y-1.5">
          <svg
            viewBox={`0 0 ${chartW} ${chartH}`}
            role="img"
            aria-label={`Probability density curve for ${okResult.expression}`}
            className="w-full h-14 block rounded bg-[#fafaf8] border border-[rgba(28,25,23,0.06)]"
          >
            {okResult.bins.map((bin, idx) => {
              const barW = chartW / okResult.bins.length;
              const h = Math.max(2, bin.y * (chartH - 10));
              const above =
                okResult.target !== null && bin.x >= okResult.target;
              return (
                <rect
                  key={idx}
                  x={idx * barW + 0.5}
                  y={chartH - h - 2}
                  width={Math.max(2, barW - 1.5)}
                  height={h}
                  rx="1.5"
                  fill={above ? "#0f766e" : "#6366f1"}
                  fillOpacity={above ? "0.78" : "0.45"}
                />
              );
            })}
            {targetX !== null && (
              <line
                x1={targetX}
                x2={targetX}
                y1={2}
                y2={chartH - 2}
                stroke="#0f766e"
                strokeWidth="1.5"
                strokeDasharray="3 2"
              />
            )}
          </svg>

          <div className="flex flex-wrap items-center justify-between gap-2 text-[11px] font-mono tabular-nums text-[#57534e]">
            <span>
              p10 <strong className="text-[#171614]">{fmtVal(okResult.p10, unit)}</strong>
              {" · "}
              p50 <strong className="text-[#4338ca]">{fmtVal(okResult.p50, unit)}</strong>
              {" · "}
              p90 <strong className="text-[#171614]">{fmtVal(okResult.p90, unit)}</strong>
            </span>
            {okResult.target !== null && okResult.probAboveTarget !== null && (
              <span className="font-semibold text-[#0f766e]">
                P(&ge; {fmtVal(okResult.target, unit)}) ={" "}
                {Math.round(okResult.probAboveTarget * 100)}%
              </span>
            )}
          </div>
        </div>
      )}
    </div>
  );
}
