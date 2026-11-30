"use client";

import { useId, useState } from "react";
import {
  alignComparisonPoints,
  clientXToChartIndex,
  computeYBounds,
  sanitizeValuations,
} from "@/lib/chart-logic";
import type { ChartForecastCone } from "@/lib/forecasts";
import type { ValuationPoint } from "@/lib/types";
import { formatSignedPct, formatUsd } from "./format";

export function TakePnlMiniChart({
  valuations,
  width = 210,
  height = 54,
  label = "Simulated paper return curve",
}: {
  valuations: ValuationPoint[];
  width?: number;
  height?: number;
  label?: string;
}) {
  const reactId = useId().replace(/:/g, "");
  const clean = sanitizeValuations(valuations);
  if (clean.length < 2) {
    return (
      <div
        className="flex items-center justify-center rounded bg-[#f5f4f0] text-[11px] text-[#57534e]"
        style={{ width, height }}
      >
        Forecast-only
      </div>
    );
  }

  const values = clean.map((p) => p.return_pct);
  const { minVal, span } = computeYBounds(values, 0.5, 0.25);
  const padX = 3;
  const padY = 5;

  const coords = values.map((val, i) => ({
    x: padX + (i / (values.length - 1)) * (width - padX * 2),
    y: height - padY - ((val - minVal) / span) * (height - padY * 2),
  }));

  const zeroY = height - padY - ((0 - minVal) / span) * (height - padY * 2);
  const pointsStr = coords
    .map((c) => `${c.x.toFixed(1)},${c.y.toFixed(1)}`)
    .join(" ");
  const areaStr = [
    `${coords[0].x.toFixed(1)},${zeroY.toFixed(1)}`,
    ...coords.map((c) => `${c.x.toFixed(1)},${c.y.toFixed(1)}`),
    `${coords[coords.length - 1].x.toFixed(1)},${zeroY.toFixed(1)}`,
  ].join(" ");

  const isFlat = values.every((v) => Math.abs(v) < 0.005);
  const lastVal = values[values.length - 1] ?? 0;
  const strokeColor = isFlat
    ? "#a8a29e"
    : lastVal < 0
      ? "#b91c1c"
      : "#0f766e";
  const gradId = `mini-v2-${reactId}`;

  return (
    <svg
      width={width}
      height={height}
      viewBox={`0 0 ${width} ${height}`}
      role="img"
      aria-label={label}
      className="block max-w-full"
    >
      <defs>
        <linearGradient id={gradId} x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stopColor={strokeColor} stopOpacity="0.18" />
          <stop offset="100%" stopColor={strokeColor} stopOpacity="0.01" />
        </linearGradient>
      </defs>
      <line
        x1={padX}
        x2={width - padX}
        y1={zeroY}
        y2={zeroY}
        stroke="rgba(28, 25, 23, 0.14)"
        strokeDasharray="2 2"
        strokeWidth="1"
      />
      {!isFlat && <polygon points={areaStr} fill={`url(#${gradId})`} />}
      <polyline
        fill="none"
        stroke={strokeColor}
        strokeWidth="1.75"
        strokeLinecap="round"
        strokeLinejoin="round"
        points={pointsStr}
      />
      <circle
        cx={coords[coords.length - 1].x}
        cy={coords[coords.length - 1].y}
        r="2.5"
        fill={strokeColor}
      />
    </svg>
  );
}

export function TakePnlFullChart({
  valuations,
  primaryLabel = "Strategy",
  comparisonValuations,
  comparisonLabel,
  whatIfValuations,
  whatIfLabel = "What-If",
  forecastCone,
  height = 230,
}: {
  valuations: ValuationPoint[];
  primaryLabel?: string;
  comparisonValuations?: ValuationPoint[] | null;
  comparisonLabel?: string;
  whatIfValuations?: ValuationPoint[] | null;
  whatIfLabel?: string;
  forecastCone?: ChartForecastCone | null;
  height?: number;
}) {
  const fullGradId = `full-v2-${useId().replace(/:/g, "")}`;
  const [hoverIdx, setHoverIdx] = useState<number | null>(null);

  const cleanPrimary = sanitizeValuations(valuations);
  const cleanComparison = sanitizeValuations(comparisonValuations);
  const cleanWhatIf = sanitizeValuations(whatIfValuations);
  const hasForecast = Boolean(forecastCone && forecastCone.points.length >= 2);

  if (cleanPrimary.length < 2) {
    return (
      <div
        className="flex items-center justify-center rounded-lg border border-dashed border-[rgba(28,25,23,0.12)] text-[13px] text-[#57534e]"
        style={{ height }}
      >
        Forecast only · 0 trades
      </div>
    );
  }

  const hasComparison = cleanComparison.length >= 2;
  const hasWhatIf = cleanWhatIf.length >= 2;

  const alignedComp = alignComparisonPoints(
    cleanPrimary,
    hasComparison ? cleanComparison : null,
  );

  const allValues = [
    ...cleanPrimary.map((p) => p.return_pct),
    ...(hasComparison ? cleanComparison.map((p) => p.return_pct) : []),
    ...(hasWhatIf ? cleanWhatIf.map((p) => p.return_pct) : []),
    ...(hasForecast && forecastCone
      ? forecastCone.points.flatMap((p) => [p.p10_return_pct, p.p90_return_pct])
      : []),
    0,
  ];

  const { minVal, span } = computeYBounds(allValues, 1.0, 0.16);

  const width = 720;
  const leftPad = 62;
  const rightPad = 16;
  const topPad = 16;
  const bottomPad = 26;
  const totalPlotW = width - leftPad - rightPad;
  const forecastW = hasForecast ? Math.round(totalPlotW * 0.2) : 0;
  const plotW = totalPlotW - forecastW;
  const plotH = height - topPad - bottomPad;

  const toY = (val: number) =>
    topPad + plotH - ((val - minVal) / span) * plotH;

  const coords = cleanPrimary.map((pt, i) => ({
    ...pt,
    x: leftPad + (i / (cleanPrimary.length - 1)) * plotW,
    y: toY(pt.return_pct),
  }));

  const compCoords = alignedComp.points.map((item) => ({
    ...item.point,
    x: leftPad + item.xRatio * plotW,
    y: toY(item.point.return_pct),
  }));

  const whatIfCoords = hasWhatIf
    ? cleanWhatIf.map((pt, i) => ({
        ...pt,
        x: leftPad + (i / (cleanWhatIf.length - 1)) * plotW,
        y: toY(pt.return_pct),
      }))
    : [];

  const anchorPoint = coords[coords.length - 1];
  const forecastCoords =
    hasForecast && forecastCone
      ? forecastCone.points.map((pt, i) => ({
          ...pt,
          x:
            anchorPoint.x +
            ((i + 1) / forecastCone.points.length) * forecastW,
          y10: toY(pt.p10_return_pct),
          y50: toY(pt.p50_return_pct),
          y90: toY(pt.p90_return_pct),
        }))
      : [];
  const lastForecast =
    forecastCoords.length > 0
      ? forecastCoords[forecastCoords.length - 1]
      : null;

  const zeroY = toY(0);
  const yTicks = [0, 0.5, 1].map((t) => ({
    y: topPad + plotH * (1 - t),
    value: minVal + span * t,
  }));

  const lastPrimary = cleanPrimary[cleanPrimary.length - 1]?.return_pct ?? 0;
  const isFlat = cleanPrimary.every((p) => Math.abs(p.return_pct) < 0.005);
  const primaryStroke = isFlat
    ? "#78716c"
    : lastPrimary < 0
      ? "#b91c1c"
      : "#0f766e";

  const clampedHover =
    hoverIdx !== null ? Math.min(Math.max(0, hoverIdx), coords.length - 1) : null;
  const activeIndex = clampedHover !== null ? clampedHover : coords.length - 1;
  const active = coords[activeIndex];
  const activeCompPoint =
    hasComparison ? alignedComp.byPrimaryIndex[activeIndex] ?? null : null;
  const activeCompCoord =
    activeCompPoint !== null
      ? {
          ...activeCompPoint,
          x:
            alignedComp.mode === "date"
              ? coords[activeIndex].x
              : leftPad +
                (Math.round(
                  (activeIndex / (coords.length - 1)) *
                    (cleanComparison.length - 1),
                ) /
                  (cleanComparison.length - 1)) *
                  plotW,
          y: toY(activeCompPoint.return_pct),
        }
      : null;

  const activeWhatIf =
    whatIfCoords.length > 0
      ? whatIfCoords[
          Math.min(
            Math.round(
              (activeIndex / (coords.length - 1)) * (whatIfCoords.length - 1),
            ),
            whatIfCoords.length - 1,
          )
        ]
      : null;

  function handlePointerScrub(e: React.PointerEvent<SVGSVGElement>) {
    const rect = e.currentTarget.getBoundingClientRect();
    const idx = clientXToChartIndex({
      clientX: e.clientX,
      rectLeft: rect.left,
      rectWidth: rect.width,
      svgWidth: width,
      leftPad,
      rightPad: rightPad + forecastW,
      count: coords.length,
    });
    setHoverIdx(idx);
  }

  function handleKeyDown(e: React.KeyboardEvent<SVGSVGElement>) {
    const cur = clampedHover !== null ? clampedHover : coords.length - 1;
    if (e.key === "ArrowLeft") {
      e.preventDefault();
      setHoverIdx(Math.max(0, cur - 1));
    } else if (e.key === "ArrowRight") {
      e.preventDefault();
      setHoverIdx(Math.min(coords.length - 1, cur + 1));
    } else if (e.key === "Home") {
      e.preventDefault();
      setHoverIdx(0);
    } else if (e.key === "End") {
      e.preventDefault();
      setHoverIdx(coords.length - 1);
    } else if (e.key === "Escape") {
      setHoverIdx(null);
    }
  }

  return (
    <div className="space-y-2.5 min-w-0">
      <div className="flex flex-wrap items-center justify-between gap-2 text-[11.5px] font-mono tabular-nums text-[#57534e]">
        <div className="flex flex-wrap items-center gap-x-3 gap-y-1 min-w-0">
          <span className="text-[#171614] font-semibold">{active.date}</span>
          <span>{formatUsd(active.equity_usd)}</span>
        </div>

        <div className="flex flex-wrap items-center gap-x-3 gap-y-1 min-w-0">
          <span className="inline-flex items-center gap-1.5 min-w-0">
            <span
              className="h-2 w-2 rounded-full shrink-0"
              style={{ backgroundColor: primaryStroke }}
              aria-hidden="true"
            />
            <span className="truncate max-w-[140px]">{primaryLabel}</span>
            <strong
              className={
                active.return_pct >= 0 ? "text-[#0f766e]" : "text-[#b91c1c]"
              }
            >
              {formatSignedPct(active.return_pct)}
            </strong>
          </span>

          {activeCompCoord && comparisonLabel && (
            <span className="inline-flex items-center gap-1.5 min-w-0">
              <span
                className="inline-block w-3 border-t-2 border-dashed border-[#78716c] shrink-0"
                aria-hidden="true"
              />
              <span className="truncate max-w-[140px]">{comparisonLabel}</span>
              <strong
                className={
                  activeCompCoord.return_pct >= 0
                    ? "text-[#57534e]"
                    : "text-[#b91c1c]"
                }
              >
                {formatSignedPct(activeCompCoord.return_pct)}
              </strong>
            </span>
          )}

          {activeWhatIf && (
            <span className="inline-flex items-center gap-1.5 min-w-0">
              <span
                className="h-2 w-2 rounded-full bg-[#4338ca] shrink-0"
                aria-hidden="true"
              />
              <span>{whatIfLabel}</span>
              <strong
                className={
                  activeWhatIf.return_pct >= 0
                    ? "text-[#4338ca]"
                    : "text-[#b91c1c]"
                }
              >
                {formatSignedPct(activeWhatIf.return_pct)}
              </strong>
            </span>
          )}

          {lastForecast && forecastCone && (
            <span className="inline-flex items-center gap-1.5 min-w-0">
              <span
                className="h-2 w-2 rounded-full bg-[#d97706] shrink-0"
                aria-hidden="true"
              />
              <span>Chronos-2 {forecastCone.horizonDays}d</span>
              <strong className="text-[#92400e]">
                {formatSignedPct(lastForecast.p50_return_pct)}
              </strong>
              <span className="text-[#57534e]">
                ({formatSignedPct(lastForecast.p10_return_pct)}..
                {formatSignedPct(lastForecast.p90_return_pct)})
              </span>
            </span>
          )}
        </div>
      </div>

      <svg
        viewBox={`0 0 ${width} ${height}`}
        className="w-full h-auto overflow-visible rounded focus-visible:outline-2 focus-visible:outline-[#0f766e] focus-visible:outline-offset-2 touch-pan-y cursor-crosshair"
        tabIndex={0}
        role="img"
        aria-label={`Simulated paper portfolio cumulative return over time. Active point ${active.date}: ${formatSignedPct(active.return_pct)}. Use Left and Right arrows to inspect dates.`}
        onPointerDown={handlePointerScrub}
        onPointerMove={handlePointerScrub}
        onPointerLeave={() => setHoverIdx(null)}
        onKeyDown={handleKeyDown}
        onBlur={() => setHoverIdx(null)}
      >
        <defs>
          <linearGradient id={fullGradId} x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stopColor={primaryStroke} stopOpacity="0.14" />
            <stop offset="100%" stopColor={primaryStroke} stopOpacity="0" />
          </linearGradient>
        </defs>

        {yTicks.map((tick, idx) => (
          <g key={idx}>
            <line
              x1={leftPad}
              x2={width - rightPad}
              y1={tick.y}
              y2={tick.y}
              stroke="rgba(28, 25, 23, 0.07)"
              strokeWidth="1"
            />
            <text
              x={leftPad - 8}
              y={tick.y + 4}
              textAnchor="end"
              fill="#57534e"
              fontSize="11"
              className="font-mono tabular-nums"
            >
              {formatSignedPct(tick.value)}
            </text>
          </g>
        ))}

        <line
          x1={leftPad}
          x2={width - rightPad}
          y1={zeroY}
          y2={zeroY}
          stroke="rgba(28, 25, 23, 0.22)"
          strokeDasharray="3 3"
        />

        {!isFlat && (
          <polygon
            points={[
              `${coords[0].x.toFixed(1)},${zeroY.toFixed(1)}`,
              ...coords.map((c) => `${c.x.toFixed(1)},${c.y.toFixed(1)}`),
              `${coords[coords.length - 1].x.toFixed(1)},${zeroY.toFixed(1)}`,
            ].join(" ")}
            fill={`url(#${fullGradId})`}
          />
        )}

        {/* Parent Comparison Curve */}
        {compCoords.length >= 2 && (
          <polyline
            fill="none"
            stroke="#78716c"
            strokeWidth="1.75"
            strokeDasharray="5 4"
            strokeLinecap="round"
            strokeLinejoin="round"
            points={compCoords
              .map((c) => `${c.x.toFixed(1)},${c.y.toFixed(1)}`)
              .join(" ")}
          />
        )}

        {/* Primary Strategy Curve */}
        <polyline
          fill="none"
          stroke={primaryStroke}
          strokeWidth="2"
          strokeLinecap="round"
          strokeLinejoin="round"
          points={coords
            .map((c) => `${c.x.toFixed(1)},${c.y.toFixed(1)}`)
            .join(" ")}
        />

        {/* Live What-If Sandbox Curve */}
        {whatIfCoords.length >= 2 && (
          <polyline
            fill="none"
            stroke="#4338ca"
            strokeWidth="2"
            strokeDasharray="3 3"
            strokeLinecap="round"
            strokeLinejoin="round"
            points={whatIfCoords
              .map((c) => `${c.x.toFixed(1)},${c.y.toFixed(1)}`)
              .join(" ")}
          />
        )}

        {/* Chronos-2 14d Quantile Forecast Cone (p10-p90 band + p50 median) */}
        {forecastCoords.length >= 2 && (
          <g>
            <line
              x1={anchorPoint.x}
              x2={anchorPoint.x}
              y1={topPad}
              y2={topPad + plotH}
              stroke="rgba(217, 119, 6, 0.35)"
              strokeDasharray="2 3"
              strokeWidth="1"
            />
            <polygon
              points={[
                `${anchorPoint.x.toFixed(1)},${anchorPoint.y.toFixed(1)}`,
                ...forecastCoords.map(
                  (c) => `${c.x.toFixed(1)},${c.y90.toFixed(1)}`,
                ),
                ...[...forecastCoords]
                  .reverse()
                  .map((c) => `${c.x.toFixed(1)},${c.y10.toFixed(1)}`),
              ].join(" ")}
              fill="rgba(217, 119, 6, 0.14)"
            />
            <polyline
              fill="none"
              stroke="rgba(217, 119, 6, 0.45)"
              strokeWidth="1"
              points={[
                `${anchorPoint.x.toFixed(1)},${anchorPoint.y.toFixed(1)}`,
                ...forecastCoords.map(
                  (c) => `${c.x.toFixed(1)},${c.y90.toFixed(1)}`,
                ),
              ].join(" ")}
            />
            <polyline
              fill="none"
              stroke="rgba(217, 119, 6, 0.45)"
              strokeWidth="1"
              points={[
                `${anchorPoint.x.toFixed(1)},${anchorPoint.y.toFixed(1)}`,
                ...forecastCoords.map(
                  (c) => `${c.x.toFixed(1)},${c.y10.toFixed(1)}`,
                ),
              ].join(" ")}
            />
            <polyline
              fill="none"
              stroke="#b45309"
              strokeWidth="1.75"
              strokeDasharray="4 3"
              strokeLinecap="round"
              strokeLinejoin="round"
              points={[
                `${anchorPoint.x.toFixed(1)},${anchorPoint.y.toFixed(1)}`,
                ...forecastCoords.map(
                  (c) => `${c.x.toFixed(1)},${c.y50.toFixed(1)}`,
                ),
              ].join(" ")}
            />
            {lastForecast && (
              <circle
                cx={lastForecast.x}
                cy={lastForecast.y50}
                r="3"
                fill="#b45309"
                stroke="#ffffff"
                strokeWidth="1.5"
              />
            )}
          </g>
        )}

        {clampedHover !== null && coords[clampedHover] && (
          <g>
            <line
              x1={coords[clampedHover].x}
              x2={coords[clampedHover].x}
              y1={topPad}
              y2={topPad + plotH}
              stroke="rgba(15, 118, 110, 0.35)"
              strokeDasharray="3 3"
            />
            {activeCompCoord && (
              <circle
                cx={activeCompCoord.x}
                cy={activeCompCoord.y}
                r="3.5"
                fill="#78716c"
                stroke="#ffffff"
                strokeWidth="1.5"
              />
            )}
            {activeWhatIf && (
              <circle
                cx={activeWhatIf.x}
                cy={activeWhatIf.y}
                r="3.5"
                fill="#4338ca"
                stroke="#ffffff"
                strokeWidth="1.5"
              />
            )}
            <circle
              cx={coords[clampedHover].x}
              cy={coords[clampedHover].y}
              r="4"
              fill={primaryStroke}
              stroke="#ffffff"
              strokeWidth="2"
            />
          </g>
        )}

        <text
          x={leftPad}
          y={height - 6}
          fill="#57534e"
          fontSize="10.5"
          className="font-mono"
        >
          {coords[0].date}
        </text>
        {hasForecast && lastForecast ? (
          <>
            <text
              x={anchorPoint.x}
              y={height - 6}
              textAnchor="middle"
              fill="#57534e"
              fontSize="10.5"
              className="font-mono"
            >
              {coords[coords.length - 1].date}
            </text>
            <text
              x={width - rightPad}
              y={height - 6}
              textAnchor="end"
              fill="#92400e"
              fontSize="10.5"
              className="font-mono"
            >
              {lastForecast.date}
            </text>
          </>
        ) : (
          <text
            x={width - rightPad}
            y={height - 6}
            textAnchor="end"
            fill="#57534e"
            fontSize="10.5"
            className="font-mono"
          >
            {coords[coords.length - 1].date}
          </text>
        )}
      </svg>
    </div>
  );
}
