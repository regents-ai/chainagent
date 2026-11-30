import { BoardClient } from "@/components/board-client";
import {
  fetchBuzzPosts,
  fetchPublishedTakes,
  getChainagentApiUrl,
} from "@/lib/chainagent-api";

export const dynamic = "force-dynamic";

export default async function BoardPage() {
  const [takesRes, buzzRes] = await Promise.all([
    fetchPublishedTakes({ limit: 50 }),
    fetchBuzzPosts({ limit: 12 }),
  ]);

  return (
    <BoardClient
      takes={takesRes.data?.takes ?? []}
      buzz={buzzRes.data?.posts ?? []}
      backendError={takesRes.ok ? null : takesRes.error}
      apiUrl={getChainagentApiUrl()}
    />
  );
}
