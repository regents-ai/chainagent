"use client";

import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useState,
} from "react";
import {
  buildForkedTakeDetail,
  buildSimulatedPortfolio,
  classifyHeadlineText,
  dedupeBuzzPosts,
  emptyBucket,
  formatStrategyTitle,
  inferNodePolarity,
  parseDemoPersonaParam,
  PERSONAS,
  PERSONA_SEED_NODES,
  resolveParentTake,
  type ChainNodePolarity,
  type ChainNodeTag,
  type CreateTakeInput,
  type DemoPersonaId,
  type PersonaBucket,
  type PersonaMeta,
  type PostBuzzInput,
  type SandboxChainNode,
} from "@/lib/sandbox-logic";
import type {
  AutotakeBuzzPost,
  AutotakeStrategy,
  AutotakeTake,
  LakeItem,
  ResearchChainTile,
  TakeDetailResponse,
} from "@/lib/types";

export {
  classifyHeadlineText,
  inferNodePolarity,
  PERSONAS,
  type ChainNodePolarity,
  type ChainNodeTag,
  type CreateTakeInput,
  type DemoPersonaId,
  type PersonaMeta,
  type PostBuzzInput,
  type SandboxChainNode,
};

interface DemoSandboxContextValue {
  persona: DemoPersonaId;
  personaMeta: PersonaMeta;
  setPersona: (next: DemoPersonaId) => void;
  isBlank: boolean;
  isDirty: boolean;
  resetSandbox: () => void;
  announcement: string;
  announce: (message: string) => void;

  // Chains & Nodes
  chainNodes: SandboxChainNode[];
  customNodes: SandboxChainNode[];
  isNodeSubtracted: (nodeId: string) => boolean;
  toggleChainNode: (nodeId: string) => void;
  removeCustomNode: (nodeId: string) => void;
  addChainNode: (input: {
    tag: ChainNodeTag;
    polarity: ChainNodePolarity;
    title: string;
  }) => void;
  pushLakeItemToChain: (item: LakeItem) => void;
  isLakeItemInChain: (itemId: string) => boolean;

  // Signal Lake
  droppedLakeItems: LakeItem[];
  getLakeItems: (serverItems: LakeItem[]) => LakeItem[];
  dropHeadline: (headline: string) => LakeItem | null;

  // Public Chains
  getPublicChains: (serverChains: ResearchChainTile[]) => ResearchChainTile[];

  // Takes & Forks
  getTakes: (serverTakes: AutotakeTake[]) => AutotakeTake[];
  getTakeDetail: (
    id: string,
    serverDetail: TakeDetailResponse | null,
  ) => TakeDetailResponse | null;
  findSandboxTakeOwner: (id: string) => PersonaMeta | null;
  resolveParent: (
    take: AutotakeTake,
    allServerTakes: AutotakeTake[],
  ) => AutotakeTake | null;
  createSandboxTake: (input: CreateTakeInput) => AutotakeTake;
  forkSandboxTake: (source: AutotakeTake) => AutotakeTake;

  // Buzz
  getBuzzPosts: (
    serverPosts: AutotakeBuzzPost[],
    takeId?: string,
  ) => AutotakeBuzzPost[];
  postSandboxBuzz: (input: PostBuzzInput) => AutotakeBuzzPost | null;
}

const DemoSandboxContext = createContext<DemoSandboxContextValue | null>(null);

export function DemoSandboxProvider({
  children,
}: {
  children: React.ReactNode;
}) {
  const [persona, setPersonaState] = useState<DemoPersonaId>("user_1");
  const [buckets, setBuckets] = useState<Record<DemoPersonaId, PersonaBucket>>({
    blank: emptyBucket(),
    user_1: emptyBucket(),
    user_2: emptyBucket(),
    user_3: emptyBucket(),
  });
  const [announcement, setAnnouncement] = useState("");
  const uidSeq = useRef(1);

  const nextUid = useCallback((prefix: string) => {
    uidSeq.current += 1;
    return `${prefix}-${Date.now().toString(36)}-${uidSeq.current.toString(36)}`;
  }, []);

  const announce = useCallback((message: string) => {
    setAnnouncement(message);
  }, []);

  // Safe post-hydration ?as= persona param sync (avoids SSR hydration mismatch)
  useEffect(() => {
    if (typeof window === "undefined") return;
    const raw = new URLSearchParams(window.location.search).get("as");
    const parsed = parseDemoPersonaParam(raw);
    if (parsed) {
      setPersonaState(parsed);
    }
  }, []);

  const bucket = buckets[persona];
  const personaMeta = useMemo(
    () => PERSONAS.find((p) => p.id === persona) ?? PERSONAS[1],
    [persona],
  );
  const seed = PERSONA_SEED_NODES[persona];

  const updateCurrentBucket = useCallback(
    (updater: (prev: PersonaBucket) => PersonaBucket) => {
      setBuckets((all) => ({
        ...all,
        [persona]: updater(all[persona]),
      }));
    },
    [persona],
  );

  const setPersona = useCallback((next: DemoPersonaId) => {
    setPersonaState(next);
    const meta = PERSONAS.find((p) => p.id === next);
    if (meta) {
      setAnnouncement(`Switched view to ${meta.label}`);
    }
  }, []);

  const resetSandbox = useCallback(() => {
    setBuckets((all) => ({
      ...all,
      [persona]: emptyBucket(),
    }));
    setAnnouncement(`Reset sandbox edits for ${personaMeta.label}`);
  }, [persona, personaMeta.label]);

  const isDirty =
    bucket.customNodes.length > 0 ||
    Object.keys(bucket.excludedNodeIds).length > 0 ||
    bucket.droppedLakeItems.length > 0 ||
    bucket.createdTakes.length > 0 ||
    bucket.createdBuzz.length > 0;

  const chainNodes = useMemo(
    () => [...seed.nodes, ...bucket.customNodes],
    [seed.nodes, bucket.customNodes],
  );

  const isNodeSubtracted = useCallback(
    (nodeId: string) => {
      if (nodeId in bucket.excludedNodeIds) return bucket.excludedNodeIds[nodeId];
      return seed.subtractedIds.includes(nodeId);
    },
    [bucket.excludedNodeIds, seed.subtractedIds],
  );

  const toggleChainNode = useCallback(
    (nodeId: string) => {
      const target = [...seed.nodes, ...bucket.customNodes].find(
        (n) => n.id === nodeId,
      );
      updateCurrentBucket((prev) => {
        const currentlySub =
          nodeId in prev.excludedNodeIds
            ? prev.excludedNodeIds[nodeId]
            : seed.subtractedIds.includes(nodeId);
        const nextSub = !currentlySub;
        const nextExcluded = { ...prev.excludedNodeIds };
        if (nextSub === seed.subtractedIds.includes(nodeId)) {
          delete nextExcluded[nodeId];
        } else {
          nextExcluded[nodeId] = nextSub;
        }
        return {
          ...prev,
          excludedNodeIds: nextExcluded,
        };
      });
      if (target) {
        const wasSub = isNodeSubtracted(nodeId);
        setAnnouncement(
          `${wasSub ? "Included" : "Subtracted"} node: ${target.title}`,
        );
      }
    },
    [
      bucket.customNodes,
      isNodeSubtracted,
      seed.nodes,
      seed.subtractedIds,
      updateCurrentBucket,
    ],
  );

  const removeCustomNode = useCallback(
    (nodeId: string) => {
      const target = bucket.customNodes.find((n) => n.id === nodeId);
      updateCurrentBucket((prev) => {
        const nextExcluded = { ...prev.excludedNodeIds };
        delete nextExcluded[nodeId];
        return {
          ...prev,
          customNodes: prev.customNodes.filter((n) => n.id !== nodeId),
          excludedNodeIds: nextExcluded,
        };
      });
      if (target) {
        setAnnouncement(`Removed custom node: ${target.title}`);
      }
    },
    [bucket.customNodes, updateCurrentBucket],
  );

  const addChainNode = useCallback(
    (input: { tag: ChainNodeTag; polarity: ChainNodePolarity; title: string }) => {
      const cleaned = input.title.trim();
      if (!cleaned) return;
      const node: SandboxChainNode = {
        id: nextUid("sb-node"),
        tag: input.tag,
        polarity: input.polarity,
        origin: "custom",
        originLabel: personaMeta.handle,
        title: cleaned,
      };
      updateCurrentBucket((prev) => ({
        ...prev,
        customNodes: [...prev.customNodes, node],
      }));
      setAnnouncement(`Added ${input.tag} node: ${cleaned}`);
    },
    [nextUid, personaMeta.handle, updateCurrentBucket],
  );

  const isLakeItemInChain = useCallback(
    (itemId: string) => {
      const id = `sb-lake-${itemId}`;
      return (
        bucket.customNodes.some((n) => n.id === id) && !isNodeSubtracted(id)
      );
    },
    [bucket.customNodes, isNodeSubtracted],
  );

  const pushLakeItemToChain = useCallback(
    (item: LakeItem) => {
      const id = `sb-lake-${item.id}`;
      const title = item.title || item.url;
      updateCurrentBucket((prev) => {
        const alreadyExists = prev.customNodes.some((n) => n.id === id);
        if (alreadyExists) {
          const nextExcluded = { ...prev.excludedNodeIds };
          delete nextExcluded[id];
          return {
            ...prev,
            excludedNodeIds: nextExcluded,
          };
        }
        const tag: ChainNodeTag =
          item.label === "fact"
            ? "fact"
            : item.label === "hype"
              ? "hype"
              : "signal";
        return {
          ...prev,
          customNodes: [
            ...prev.customNodes,
            {
              id,
              tag,
              polarity: inferNodePolarity(title, tag),
              origin: "custom",
              originLabel: personaMeta.handle,
              title,
            },
          ],
        };
      });
      setAnnouncement(`Added Lake item to chain: ${title}`);
    },
    [personaMeta.handle, updateCurrentBucket],
  );

  const dropHeadline = useCallback(
    (headline: string): LakeItem | null => {
      const cleaned = headline.trim();
      if (!cleaned) return null;
      const norm = cleaned.toLowerCase();
      const existing = bucket.droppedLakeItems.find(
        (i) => (i.title ?? "").trim().toLowerCase() === norm,
      );
      if (existing) {
        setAnnouncement(`Headline already in Signal Lake: ${cleaned}`);
        return existing;
      }

      const label = classifyHeadlineText(cleaned);
      const item: LakeItem = {
        id: nextUid("drop"),
        url: "https://chainagent.ai/lake",
        title: cleaned,
        publisher: `Dropped by ${personaMeta.handle}`,
        label,
        label_reason: "live_classifier",
        label_state: "labelled",
        summary: null,
        excerpt: null,
        public_chain_count: 0,
        arrived_at: new Date().toISOString(),
      };
      updateCurrentBucket((prev) => {
        const dupe = prev.droppedLakeItems.some(
          (i) => (i.title ?? "").trim().toLowerCase() === norm,
        );
        if (dupe) return prev;
        return {
          ...prev,
          droppedLakeItems: [item, ...prev.droppedLakeItems],
        };
      });
      setAnnouncement(`Dropped headline tagged as ${label}: ${cleaned}`);
      return item;
    },
    [bucket.droppedLakeItems, nextUid, personaMeta.handle, updateCurrentBucket],
  );

  const getLakeItems = useCallback(
    (serverItems: LakeItem[]): LakeItem[] => {
      if (persona === "blank") return bucket.droppedLakeItems;
      return [...bucket.droppedLakeItems, ...serverItems];
    },
    [persona, bucket.droppedLakeItems],
  );

  const getPublicChains = useCallback(
    (serverChains: ResearchChainTile[]): ResearchChainTile[] => {
      if (persona === "blank") return [];
      return serverChains;
    },
    [persona],
  );

  const getTakes = useCallback(
    (serverTakes: AutotakeTake[]): AutotakeTake[] => {
      if (persona === "blank") return bucket.createdTakes;
      return [...bucket.createdTakes, ...serverTakes];
    },
    [persona, bucket.createdTakes],
  );

  const getTakeDetail = useCallback(
    (
      id: string,
      serverDetail: TakeDetailResponse | null,
    ): TakeDetailResponse | null => {
      if (id.startsWith("sb-")) {
        const sandboxDetail = bucket.createdTakeDetails[id] ?? null;
        if (!sandboxDetail) return null;
        const extraBuzz = bucket.createdBuzz.filter((b) => b.take_id === id);
        return {
          ...sandboxDetail,
          buzz: dedupeBuzzPosts([...extraBuzz, ...sandboxDetail.buzz]),
        };
      }

      if (!serverDetail) return null;
      const extraBuzz = bucket.createdBuzz.filter((b) => b.take_id === id);
      if (extraBuzz.length === 0) return serverDetail;
      return {
        ...serverDetail,
        buzz: dedupeBuzzPosts([...extraBuzz, ...serverDetail.buzz]),
      };
    },
    [bucket.createdTakeDetails, bucket.createdBuzz],
  );

  const findSandboxTakeOwner = useCallback(
    (id: string): PersonaMeta | null => {
      if (!id.startsWith("sb-")) return null;
      for (const meta of PERSONAS) {
        if (id in buckets[meta.id].createdTakeDetails) {
          return meta;
        }
      }
      return null;
    },
    [buckets],
  );

  const resolveParent = useCallback(
    (take: AutotakeTake, allServerTakes: AutotakeTake[]): AutotakeTake | null => {
      const allBucketTakes = Object.values(buckets).flatMap(
        (b) => b.createdTakes,
      );
      return resolveParentTake(
        take,
        allServerTakes,
        bucket.createdTakes,
        allBucketTakes,
      );
    },
    [bucket.createdTakes, buckets],
  );

  const createSandboxTake = useCallback(
    (input: CreateTakeInput): AutotakeTake => {
      const now = new Date().toISOString();
      const id = nextUid("sb-take");
      const strategyId = nextUid("sb-strat");
      const resolvedStrategyType: AutotakeStrategy["type"] | null =
        input.strategyType === "forecast_only" ? null : input.strategyType;
      const maxDd = input.maxDrawdownPct ?? 12;
      const cleanTitle = input.title.trim();

      const strategy: AutotakeStrategy | null = resolvedStrategyType
        ? {
            id: strategyId,
            take_id: id,
            name: `${personaMeta.handle.toLowerCase()}-${resolvedStrategyType}`,
            type: resolvedStrategyType,
            universe: [input.asset],
            params:
              resolvedStrategyType === "momentum"
                ? { lookback_days: 7, entry_z: 1.0, exit_z: 0.0 }
                : resolvedStrategyType === "dca"
                  ? { amount_usd: 10000 }
                  : { weights: { [input.asset]: 1.0 } },
            rebalance: { cadence: "weekly" },
            fees: 0.001,
            slippage: 0.0005,
            risk_limits: { max_position_pct: 0.8, max_drawdown_pct: maxDd },
            schedule_enabled: false,
            dsl_version: 1,
            last_run_at: now,
            last_execution_hash: `sb_${id}`,
            inserted_at: now,
          }
        : null;

      const { portfolio, receipts } = buildSimulatedPortfolio(
        id,
        strategyId,
        input.asset,
        resolvedStrategyType,
        cleanTitle.length * 0.31,
        maxDd,
      );

      const take: AutotakeTake = {
        id,
        title: cleanTitle,
        description:
          input.description.trim() ||
          `Created in interactive sandbox by ${personaMeta.handle} from personal chain conviction.`,
        status: "published",
        category: input.category || "crypto",
        author_profile_id: `sb-${persona}`,
        author_display_name: personaMeta.handle,
        created_by_agent_id: null,
        parent_take_id: null,
        root_take_id: null,
        forecast_value: input.forecastValue.trim() || null,
        forecast_date: "2027-03-31",
        forecast_confidence: input.confidence,
        forecast_resolved_value: null,
        forecast_outcome: "pending",
        version: 1,
        published_at: now,
        inserted_at: now,
        updated_at: now,
        strategy,
        portfolio,
        evidence: [
          {
            id: `sb-ev-${id}`,
            take_id: id,
            kind: "rationale",
            content: `Derived from ${personaMeta.handle}'s cause-effect chain in interactive demo mode.`,
            url: null,
            metadata: {},
            observed_at: now,
            inserted_at: now,
          },
        ],
        evidence_count: 1,
        paper_only: true,
      };

      const buzzEvent: AutotakeBuzzPost = {
        id: nextUid("sb-buzz"),
        take_id: id,
        parent_post_id: null,
        kind: "publish",
        content: `Published "${take.title}" (${strategy ? `${formatStrategyTitle(strategy.type)} · ${portfolio.total_return_pct >= 0 ? "+" : ""}${portfolio.total_return_pct}% sim` : "Forecast only"}) in sandbox.`,
        author_display_name: personaMeta.handle,
        author_agent_id: null,
        mentions: [],
        nostr_event_id: null,
        nostr_pubkey: null,
        inserted_at: now,
      };

      updateCurrentBucket((prev) => ({
        ...prev,
        createdTakes: [take, ...prev.createdTakes],
        createdTakeDetails: {
          ...prev.createdTakeDetails,
          [id]: { take, receipts, buzz: [buzzEvent] },
        },
        createdBuzz: [buzzEvent, ...prev.createdBuzz],
      }));
      setAnnouncement(`Created sandbox take: ${take.title}`);

      return take;
    },
    [nextUid, persona, personaMeta.handle, updateCurrentBucket],
  );

  const forkSandboxTake = useCallback(
    (source: AutotakeTake): AutotakeTake => {
      const now = new Date().toISOString();
      const id = nextUid("sb-fork");
      const strategyId = nextUid("sb-strat");
      const detail = buildForkedTakeDetail({
        source,
        persona,
        personaHandle: personaMeta.handle,
        id,
        strategyId,
        now,
      });

      updateCurrentBucket((prev) => ({
        ...prev,
        createdTakes: [detail.take, ...prev.createdTakes],
        createdTakeDetails: {
          ...prev.createdTakeDetails,
          [id]: detail,
        },
        createdBuzz: [...detail.buzz, ...prev.createdBuzz],
      }));
      setAnnouncement(`Forked take as ${personaMeta.handle}: ${detail.take.title}`);

      return detail.take;
    },
    [nextUid, persona, personaMeta.handle, updateCurrentBucket],
  );

  const getBuzzPosts = useCallback(
    (serverPosts: AutotakeBuzzPost[], takeId?: string): AutotakeBuzzPost[] => {
      const local = takeId
        ? bucket.createdBuzz.filter((b) => b.take_id === takeId)
        : bucket.createdBuzz;
      if (persona === "blank") return dedupeBuzzPosts(local);
      return dedupeBuzzPosts([...local, ...serverPosts]);
    },
    [persona, bucket.createdBuzz],
  );

  const postSandboxBuzz = useCallback(
    (input: PostBuzzInput): AutotakeBuzzPost | null => {
      const content = input.content.trim();
      if (!content) return null;
      const mentions = Array.from(content.matchAll(/@([A-Za-z0-9_-]+)/g)).map(
        (m) => m[1],
      );
      const post: AutotakeBuzzPost = {
        id: nextUid("sb-buzz"),
        take_id: input.takeId ?? null,
        parent_post_id: null,
        kind: input.kind,
        content,
        author_display_name: personaMeta.handle,
        author_agent_id: null,
        mentions,
        nostr_event_id: null,
        nostr_pubkey: null,
        inserted_at: new Date().toISOString(),
      };
      updateCurrentBucket((prev) => ({
        ...prev,
        createdBuzz: [post, ...prev.createdBuzz],
      }));
      setAnnouncement(`Posted Buzz ${input.kind} as ${personaMeta.handle}`);
      return post;
    },
    [nextUid, personaMeta.handle, updateCurrentBucket],
  );

  const value: DemoSandboxContextValue = {
    persona,
    personaMeta,
    setPersona,
    isBlank: persona === "blank",
    isDirty,
    resetSandbox,
    announcement,
    announce,
    chainNodes,
    customNodes: bucket.customNodes,
    isNodeSubtracted,
    toggleChainNode,
    removeCustomNode,
    addChainNode,
    pushLakeItemToChain,
    isLakeItemInChain,
    droppedLakeItems: bucket.droppedLakeItems,
    getLakeItems,
    dropHeadline,
    getPublicChains,
    getTakes,
    getTakeDetail,
    findSandboxTakeOwner,
    resolveParent,
    createSandboxTake,
    forkSandboxTake,
    getBuzzPosts,
    postSandboxBuzz,
  };

  return (
    <DemoSandboxContext.Provider value={value}>
      {children}
    </DemoSandboxContext.Provider>
  );
}

export function useDemoSandbox(): DemoSandboxContextValue {
  const ctx = useContext(DemoSandboxContext);
  if (!ctx) {
    throw new Error("useDemoSandbox must be used inside DemoSandboxProvider");
  }
  return ctx;
}
