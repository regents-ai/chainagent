import { BuzzClient } from "@/components/buzz-client";
import { fetchBuzzPosts, getChainagentApiUrl } from "@/lib/chainagent-api";

export const dynamic = "force-dynamic";

export default async function BuzzPage() {
  const res = await fetchBuzzPosts({ limit: 60 });

  return (
    <BuzzClient
      posts={res.data?.posts ?? []}
      backendError={res.ok ? null : res.error}
      apiUrl={getChainagentApiUrl()}
    />
  );
}
