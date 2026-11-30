import { ChainsClient } from "@/components/chains-client";
import {
  fetchBackendHealth,
  fetchLake,
  fetchPublicChains,
  fetchPublishedTakes,
  getChainagentApiUrl,
} from "@/lib/chainagent-api";

export const dynamic = "force-dynamic";

export default async function ChainsPage() {
  const [chainsRes, lakeRes, takesRes, healthRes] = await Promise.all([
    fetchPublicChains({ limit: 25 }),
    fetchLake({ slice: "day", limit: 20 }),
    fetchPublishedTakes({ limit: 25 }),
    fetchBackendHealth(),
  ]);

  return (
    <ChainsClient
      chains={chainsRes.data?.chains ?? []}
      lake={lakeRes.data ?? null}
      takes={takesRes.data?.takes ?? []}
      backendOk={healthRes.ok}
      backendError={
        chainsRes.ok
          ? takesRes.ok
            ? null
            : takesRes.error
          : chainsRes.error
      }
      apiUrl={getChainagentApiUrl()}
    />
  );
}
