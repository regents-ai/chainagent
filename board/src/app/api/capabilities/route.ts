import crypto from "node:crypto";
import { NextResponse } from "next/server";
import { getForecastBundle } from "@/lib/forecasts";
import manifest from "@/lib/tool-manifest.json";

export const dynamic = "force-dynamic";

export function GET() {
  const bundle = getForecastBundle();
  const digest = crypto
    .createHash("sha256")
    .update(JSON.stringify(manifest))
    .digest("hex");

  return NextResponse.json({
    ...manifest,
    manifest_sha256: digest,
    forecast_runtime: {
      model_id: bundle.model_id,
      license: bundle.license,
      horizon_days: bundle.horizon_days,
      generated_at: bundle.generated_at,
      assets: Object.keys(bundle.forecasts),
    },
  });
}
