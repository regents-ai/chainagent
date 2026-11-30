#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.10"
# dependencies = [
#   "chronos-forecasting>=2.0.0",
#   "torch>=2.2.0",
#   "pandas>=2.2.0",
#   "numpy>=1.26.0",
# ]
# ///
"""
Chainagent Chronos-2 Signal Agent (Apache 2.0)

Runs Amazon Chronos-2 (or Chronos-Bolt) zero-shot quantile forecasting locally
(with optional ASOF backward-aligned multivariate covariates) and emits
deterministic, SHA-256 hashed p10/p50/p90 Signal payloads compatible with:
  - Chainagent Board static forecast snapshot (--emit-snapshot)
  - `regents chainagent` CLI pipes (--pipe-cli)
  - MCP / WebMCP JSON readers (--json)

Examples:
  uv run scripts/chronos_signal_agent.py --asset ETH-USD --horizon 14 --json
  uv run scripts/chronos_signal_agent.py --asset ETH-USD --horizon 14 --pipe-cli
  uv run scripts/chronos_signal_agent.py --emit-snapshot board/src/lib/forecast-signals.json
  uv run scripts/chronos_signal_agent.py --asset ETH-USD --covariate-csv macro.csv --json
"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import pathlib
import sys
import uuid
from typing import Any

import numpy as np
import pandas as pd
import torch
from chronos import BaseChronosPipeline

DEFAULT_MODEL = "amazon/chronos-2"
DEFAULT_SERIES_PATH = pathlib.Path(__file__).with_name("demo_series_60d.json")
DEFAULT_ASSETS = [
    "ETH-USD",
    "BTC-USD",
    "SOL-USD",
    "LINK-USD",
    "AAVE-USD",
    "NVDAc-USD",
    "TSM-USD",
    "SPCXc-USD",
    "TSLAc-USD",
    "AAPLc-USD",
    "SPY-USD",
]


def load_series_from_json(path: pathlib.Path, asset: str) -> pd.DataFrame:
    raw = json.loads(path.read_text(encoding="utf-8"))
    if asset not in raw or not raw[asset]:
        raise SystemExit(f"Asset '{asset}' not found in {path}")
    df = pd.DataFrame(raw[asset])
    df["timestamp"] = pd.to_datetime(df["date"]).astype("datetime64[ns]")
    df["close"] = df["close"].astype(float)
    df["item_id"] = asset
    return df.sort_values("timestamp").reset_index(drop=True)


def align_covariates_asof(
    target_df: pd.DataFrame, covariate_csv: pathlib.Path
) -> tuple[pd.DataFrame, list[str]]:
    """Strictly backward ASOF join to prevent future data leakage."""
    cov_df = pd.read_csv(covariate_csv)
    time_col = "timestamp" if "timestamp" in cov_df.columns else "date"
    cov_df["timestamp"] = (
        pd.to_datetime(cov_df[time_col], utc=True)
        .dt.tz_convert(None)
        .astype("datetime64[ns]")
    )
    cov_cols = [
        c
        for c in cov_df.columns
        if c not in {"timestamp", "date", "item_id", "close"}
        and pd.api.types.is_numeric_dtype(cov_df[c])
    ]
    if not cov_cols:
        return target_df, []
    cov_clean = cov_df[["timestamp", *cov_cols]].sort_values("timestamp")
    merged = pd.merge_asof(
        target_df.sort_values("timestamp"),
        cov_clean,
        on="timestamp",
        direction="backward",
    )
    for col in cov_cols:
        merged[col] = merged[col].ffill().bfill()
    return merged, cov_cols


def canonical_hash(payload: dict[str, Any]) -> str:
    canonical = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(canonical).hexdigest()


def forecast_asset(
    pipeline: Any,
    model_id: str,
    asset: str,
    df: pd.DataFrame,
    horizon: int,
    covariate_cols: list[str],
) -> dict[str, Any]:
    last_row = df.iloc[-1]
    as_of_dt: pd.Timestamp = last_row["timestamp"]
    last_close = float(last_row["close"])

    # Prefer Chronos-2 DataFrame API (supports covariates natively), fall back to predict_quantiles
    if hasattr(pipeline, "predict_df"):
        context_cols = ["item_id", "timestamp", "close", *covariate_cols]
        pred_df = pipeline.predict_df(
            df[context_cols],
            prediction_length=horizon,
            quantile_levels=[0.1, 0.5, 0.9],
            id_column="item_id",
            timestamp_column="timestamp",
            target="close",
        )
        p10_vals = pred_df["0.1"].astype(float).tolist()
        p50_vals = pred_df["0.5"].astype(float).tolist()
        p90_vals = pred_df["0.9"].astype(float).tolist()
    else:
        ctx = torch.tensor(df["close"].to_numpy(dtype=np.float32))
        quantiles, _mean = pipeline.predict_quantiles(
            context=ctx,
            prediction_length=horizon,
            quantile_levels=[0.1, 0.5, 0.9],
        )
        arr = quantiles[0].detach().cpu().numpy()  # shape: [horizon, 3]
        p10_vals = [float(x) for x in arr[:, 0]]
        p50_vals = [float(x) for x in arr[:, 1]]
        p90_vals = [float(x) for x in arr[:, 2]]

    points = []
    for step in range(horizon):
        fdate = (as_of_dt + pd.Timedelta(days=step + 1)).strftime("%Y-%m-%d")
        p10 = round(max(0.01, p10_vals[step]), 2)
        p50 = round(max(0.01, p50_vals[step]), 2)
        p90 = round(max(0.01, p90_vals[step]), 2)
        # Enforce monotone quantile ordering
        lo, mid, hi = sorted([p10, p50, p90])
        points.append(
            {
                "date": fdate,
                "p10": lo,
                "p50": mid,
                "p90": hi,
                "p10_return_pct": round(((lo - last_close) / last_close) * 100.0, 2),
                "p50_return_pct": round(((mid - last_close) / last_close) * 100.0, 2),
                "p90_return_pct": round(((hi - last_close) / last_close) * 100.0, 2),
            }
        )

    final_pt = points[-1]
    spread_pct = round(((final_pt["p90"] - final_pt["p10"]) / final_pt["p50"]) * 100.0, 2)
    core_payload = {
        "asset": asset,
        "model_id": model_id,
        "license": "Apache-2.0",
        "as_of": as_of_dt.strftime("%Y-%m-%d"),
        "last_close": round(last_close, 2),
        "horizon_days": horizon,
        "covariates": covariate_cols,
        "summary": {
            "p10": final_pt["p10"],
            "p50": final_pt["p50"],
            "p90": final_pt["p90"],
            "p10_return_pct": final_pt["p10_return_pct"],
            "p50_return_pct": final_pt["p50_return_pct"],
            "p90_return_pct": final_pt["p90_return_pct"],
            "uncertainty_width_pct": spread_pct,
        },
        "points": points,
    }
    core_payload["content_hash"] = canonical_hash(core_payload)
    return core_payload


def build_cli_pipe_payload(signal: dict[str, Any]) -> dict[str, Any]:
    s = signal["summary"]
    return {
        "kind": "signal",
        "asset": signal["asset"],
        "title": (
            f"{signal['model_id'].split('/')[-1]} {signal['horizon_days']}d {signal['asset']}: "
            f"p50 ${s['p50']:,.0f} ({s['p50_return_pct']:+.1f}%, band ${s['p10']:,.0f}–${s['p90']:,.0f})"
        ),
        "as_of": signal["as_of"],
        "model_id": signal["model_id"],
        "license": signal["license"],
        "quantiles": {
            "p10": s["p10"],
            "p50": s["p50"],
            "p90": s["p90"],
            "uncertainty_width_pct": s["uncertainty_width_pct"],
        },
        "covariates": signal["covariates"],
        "content_hash": signal["content_hash"],
        "operation_id": str(uuid.uuid4()),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Chainagent Chronos-2 Signal Agent")
    parser.add_argument("--model", default=DEFAULT_MODEL, help="Hugging Face model id (Apache 2.0)")
    parser.add_argument("--asset", default="ETH-USD", help="Asset ticker (e.g. ETH-USD)")
    parser.add_argument("--horizon", type=int, default=14, help="Forecast horizon in days")
    parser.add_argument("--series-json", type=pathlib.Path, default=DEFAULT_SERIES_PATH)
    parser.add_argument("--covariate-csv", type=pathlib.Path, default=None)
    parser.add_argument("--emit-snapshot", type=pathlib.Path, default=None)
    parser.add_argument("--json", action="store_true", dest="as_json")
    parser.add_argument("--pipe-cli", action="store_true")
    args = parser.parse_args()

    device = "mps" if torch.backends.mps.is_available() else "cpu"
    print(f"[chronos] loading {args.model} on {device}...", file=sys.stderr)
    pipeline = BaseChronosPipeline.from_pretrained(args.model, device_map=device)

    if args.emit_snapshot:
        forecasts: dict[str, Any] = {}
        for asset in DEFAULT_ASSETS:
            df = load_series_from_json(args.series_json, asset)
            cov_cols: list[str] = []
            if args.covariate_csv:
                df, cov_cols = align_covariates_asof(df, args.covariate_csv)
            forecasts[asset] = forecast_asset(
                pipeline, args.model, asset, df, args.horizon, cov_cols
            )
            s = forecasts[asset]["summary"]
            print(
                f"[chronos] {asset}: last=${forecasts[asset]['last_close']} -> "
                f"14d p10=${s['p10']} p50=${s['p50']} ({s['p50_return_pct']:+.2f}%) p90=${s['p90']}",
                file=sys.stderr,
            )

        bundle = {
            "generated_at": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "model_id": args.model,
            "license": "Apache-2.0",
            "horizon_days": args.horizon,
            "forecasts": forecasts,
        }
        args.emit_snapshot.parent.mkdir(parents=True, exist_ok=True)
        args.emit_snapshot.write_text(json.dumps(bundle, indent=2) + "\n", encoding="utf-8")
        print(f"[chronos] wrote {args.emit_snapshot}", file=sys.stderr)
        return

    df = load_series_from_json(args.series_json, args.asset)
    cov_cols = []
    if args.covariate_csv:
        df, cov_cols = align_covariates_asof(df, args.covariate_csv)
    signal = forecast_asset(pipeline, args.model, args.asset, df, args.horizon, cov_cols)

    if args.pipe_cli:
        print(json.dumps(build_cli_pipe_payload(signal)))
    elif args.as_json:
        print(json.dumps(signal, indent=2))
    else:
        s = signal["summary"]
        print(
            f"{signal['asset']} ({signal['model_id']}, as_of={signal['as_of']}): "
            f"p10=${s['p10']:,.2f} | p50=${s['p50']:,.2f} ({s['p50_return_pct']:+.2f}%) | "
            f"p90=${s['p90']:,.2f} | sha256={signal['content_hash'][:12]}"
        )


if __name__ == "__main__":
    main()
