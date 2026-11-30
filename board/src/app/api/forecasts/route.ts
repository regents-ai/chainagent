import { NextRequest, NextResponse } from "next/server";
import { getAssetForecast, getForecastBundle } from "@/lib/forecasts";

export const dynamic = "force-dynamic";

export function GET(request: NextRequest) {
  const asset = request.nextUrl.searchParams.get("asset");
  const bundle = getForecastBundle();

  if (asset) {
    const signal = getAssetForecast(asset);
    if (!signal) {
      return NextResponse.json(
        {
          error: {
            code: "asset_not_found",
            message: `No Chronos-2 forecast found for asset "${asset}".`,
            hint: `Available assets: ${Object.keys(bundle.forecasts).join(", ")}.`,
          },
        },
        { status: 404 },
      );
    }
    return NextResponse.json(
      {
        schema: "chainagent-signal/1",
        as_of_semantics: "strict_causal",
        forecast: signal,
      },
      {
        headers: {
          "Cache-Control": "public, max-age=60",
        },
      },
    );
  }

  return NextResponse.json(
    {
      schema: "chainagent-signal/1",
      as_of_semantics: "strict_causal",
      ...bundle,
    },
    {
      headers: {
        "Cache-Control": "public, max-age=60",
      },
    },
  );
}
