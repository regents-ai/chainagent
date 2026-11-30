import { notFound } from "next/navigation";
import { TakeDetailClient } from "@/components/take-detail-client";
import { fetchPublishedTakes, fetchTakeDetail } from "@/lib/chainagent-api";

export const dynamic = "force-dynamic";

export default async function TakeDetailPage({
  params,
}: {
  params: Promise<{ id: string }>;
}) {
  const { id } = await params;

  // Sandbox-created takes live strictly in browser memory (never persisted to DB).
  if (id.startsWith("sb-")) {
    const takesRes = await fetchPublishedTakes({ limit: 50 });
    return (
      <TakeDetailClient
        key={id}
        id={id}
        serverDetail={null}
        serverParentTake={null}
        allServerTakes={takesRes.data?.takes ?? []}
      />
    );
  }

  const res = await fetchTakeDetail(id);
  if (!res.ok || !res.data) {
    notFound();
  }

  const parentRes = res.data.take.parent_take_id
    ? await fetchTakeDetail(res.data.take.parent_take_id)
    : null;
  const parentTake =
    parentRes?.ok && parentRes.data ? parentRes.data.take : null;

  return (
    <TakeDetailClient
      key={id}
      id={id}
      serverDetail={res.data}
      serverParentTake={parentTake}
      allServerTakes={[]}
    />
  );
}
