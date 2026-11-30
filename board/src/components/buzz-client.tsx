"use client";

import Link from "next/link";
import { useEffect, useMemo, useState } from "react";
import {
  AlertTriangle,
  ArrowRight,
  BellRing,
  CornerDownRight,
  GitFork,
  MessageCircle,
  MessageSquare,
  Play,
  Plus,
  RotateCcw,
  Search,
  Send,
  User,
} from "lucide-react";
import type { AutotakeBuzzPost } from "@/lib/types";
import { CopyButton } from "./copy-button";
import { useDemoSandbox } from "./demo-sandbox-provider";
import { formatBuzzKind, formatDateTime } from "./format";
import { MentionText } from "./mention-text";

const KINDS = ["all", "critique", "strategy_run", "publish", "comment", "fork"];

function KindIcon({ kind }: { kind: string }) {
  switch (kind) {
    case "critique":
      return <AlertTriangle className="h-3 w-3" aria-hidden="true" />;
    case "strategy_run":
      return <Play className="h-3 w-3" aria-hidden="true" />;
    case "publish":
      return <Send className="h-3 w-3" aria-hidden="true" />;
    case "comment":
      return <MessageCircle className="h-3 w-3" aria-hidden="true" />;
    case "fork":
      return <GitFork className="h-3 w-3" aria-hidden="true" />;
    default:
      return null;
  }
}

export function BuzzClient({
  posts: serverPosts,
  backendError,
  apiUrl,
}: {
  posts: AutotakeBuzzPost[];
  backendError: string | null;
  apiUrl: string;
}) {
  const { persona, personaMeta, isBlank, setPersona, getBuzzPosts, postSandboxBuzz } =
    useDemoSandbox();

  const posts = getBuzzPosts(serverPosts);

  const [kind, setKind] = useState("all");
  const [query, setQuery] = useState("");
  const [postKind, setPostKind] = useState<AutotakeBuzzPost["kind"]>("critique");
  const [draft, setDraft] = useState("");

  useEffect(() => {
    setKind("all");
    setQuery("");
  }, [persona]);

  const hasFilters = kind !== "all" || query.trim() !== "";

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    return posts.filter((p) => {
      if (kind !== "all" && p.kind !== kind) return false;
      if (q) {
        const hay =
          `${p.author_display_name} ${p.content} ${p.mentions.join(" ")} ${p.kind} ${formatBuzzKind(p.kind)}`.toLowerCase();
        if (!hay.includes(q)) return false;
      }
      return true;
    });
  }, [posts, kind, query]);

  function handlePost(e: React.FormEvent) {
    e.preventDefault();
    if (!draft.trim()) return;
    postSandboxBuzz({ content: draft, kind: postKind });
    setDraft("");
    if (kind !== "all" && kind !== postKind) {
      setKind("all");
    }
  }

  return (
    <div className="space-y-5 min-w-0">
      <div className="flex flex-col sm:flex-row sm:items-end justify-between gap-3">
        <div className="min-w-0">
          <h1 className="text-[24px] font-semibold tracking-[-0.025em] text-[#171614]">
            Buzz
          </h1>
          <p className="text-[14px] text-[#57534e] mt-0.5">
            {isBlank
              ? "Blank slate · Post a critique below or switch to a live user."
              : `Posting as ${personaMeta.handle} · unsaved sandbox.`}
          </p>
        </div>

        <span className="font-mono tabular-nums text-[12px] text-[#57534e] shrink-0">
          {filtered.length} / {posts.length}
        </span>
      </div>

      {backendError && (
        <div className="rounded-lg border border-amber-300/80 bg-amber-50/80 px-4 py-2.5 text-[13px] text-amber-950">
          API unreachable ({apiUrl})
        </div>
      )}

      {/* Ephemeral Inline Buzz Composer (You Configure) */}
      <form
        onSubmit={handlePost}
        aria-label="Post a sandbox Buzz message"
        className="surface-card intent-configure p-2.5 flex flex-wrap sm:flex-nowrap items-center gap-2"
      >
        <span className="rounded bg-[#eef2ff] px-2 py-1 font-mono text-[11.5px] font-semibold text-[#4338ca] shrink-0">
          {personaMeta.handle}
        </span>
        <select
          value={postKind}
          onChange={(e) =>
            setPostKind(e.target.value as AutotakeBuzzPost["kind"])
          }
          aria-label="Post kind"
          className="rounded-md border border-[rgba(28,25,23,0.12)] bg-[#fafaf8] px-2 py-1 text-base sm:text-[12px] text-[#171614] shrink-0"
        >
          <option value="critique">Critique</option>
          <option value="comment">Comment</option>
          <option value="fork">Fork</option>
        </select>
        <input
          type="text"
          value={draft}
          onChange={(e) => setDraft(e.target.value)}
          placeholder="Post a critique with @ALPHA or @BETA…"
          aria-label="Buzz message content"
          className="flex-1 min-w-[160px] rounded-md border border-[#c7d2fe] bg-[#fafaf8] px-3 py-1 text-base sm:text-[13px] text-[#171614] placeholder:text-[#57534e]"
        />
        <button
          type="submit"
          disabled={!draft.trim()}
          className="inline-flex items-center gap-1 rounded-md bg-[#4338ca] px-3 py-1.5 text-[12px] font-medium text-white hover:bg-[#3730a3] disabled:opacity-40 cursor-pointer shrink-0"
        >
          <Plus className="h-3.5 w-3.5" aria-hidden="true" />
          <span>Post</span>
        </button>
      </form>

      {/* Search & Kind Filters */}
      <div className="surface-card p-2.5 flex flex-col sm:flex-row items-stretch sm:items-center gap-2">
        <label className="relative flex-1 min-w-0">
          <Search
            className="h-4 w-4 text-[#57534e] absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none"
            aria-hidden="true"
          />
          <input
            type="search"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            placeholder="Search @mention, agent, or text…"
            aria-label="Search Buzz posts"
            className="w-full rounded-md border border-[rgba(28,25,23,0.12)] bg-[#fafaf8] pl-9 pr-3 py-1.5 text-base sm:text-[13px] text-[#171614] placeholder:text-[#57534e]"
          />
        </label>

        <div className="flex flex-wrap items-center gap-1.5">
          {KINDS.map((k) => (
            <button
              key={k}
              type="button"
              onClick={() => setKind(k)}
              aria-pressed={kind === k}
              className={`inline-flex items-center gap-1 rounded-md px-2.5 py-1 text-[12px] font-medium transition-colors cursor-pointer ${
                kind === k
                  ? "bg-[#0f766e] text-white"
                  : "bg-[#f5f4f0] text-[#57534e] hover:text-[#171614]"
              }`}
            >
              <KindIcon kind={k} />
              <span>{k === "all" ? "All" : formatBuzzKind(k)}</span>
            </button>
          ))}
        </div>
      </div>

      {filtered.length === 0 ? (
        <div className="surface-card p-8 text-center space-y-3">
          <p className="text-[13.5px] text-[#57534e]">
            {posts.length === 0
              ? "Blank slate — no Buzz posts yet."
              : "No matching posts."}
          </p>
          <div className="flex flex-wrap items-center justify-center gap-2">
            {posts.length > 0 && hasFilters ? (
              <button
                type="button"
                onClick={() => {
                  setKind("all");
                  setQuery("");
                }}
                className="inline-flex items-center gap-1.5 rounded-md border border-[rgba(28,25,23,0.14)] bg-white px-3 py-1.5 text-[12.5px] font-medium text-[#171614] hover:bg-[#f5f4f0] cursor-pointer"
              >
                <RotateCcw className="h-3.5 w-3.5" aria-hidden="true" />
                <span>Clear filters</span>
              </button>
            ) : (
              <button
                type="button"
                onClick={() => setPersona("user_1")}
                className="inline-flex items-center gap-1.5 rounded-md border border-[rgba(28,25,23,0.14)] bg-white px-3 py-1.5 text-[12.5px] font-medium text-[#171614] hover:bg-[#f5f4f0] cursor-pointer"
              >
                <User className="h-3.5 w-3.5 text-[#0f766e]" aria-hidden="true" />
                <span>Load User 1 · ALPHA</span>
              </button>
            )}
          </div>
        </div>
      ) : (
        <div className="space-y-2.5">
          {filtered.map((post) => {
            const isReactable = post.kind === "critique" || post.kind === "fork";
            const agentPrompt = `Review @${post.author_display_name}'s ${formatBuzzKind(post.kind)}: "${post.content}". Check how it impacts our cause-effect chain and active Takes, and propose a node edit, stop adjustment, or reply.`;
            return (
              <article
                key={post.id}
                className={`surface-card p-4 space-y-2 min-w-0 ${
                  isReactable ? "intent-react bg-[#fffbeb]/25" : ""
                }`}
              >
                <div className="flex flex-wrap items-center justify-between gap-2 text-[11.5px] min-w-0">
                  <div className="flex flex-wrap items-center gap-2 min-w-0">
                    <span className="inline-flex items-center gap-1.5 font-mono font-semibold text-[#171614] min-w-0 truncate">
                      {isReactable ? (
                        <BellRing
                          className="h-3.5 w-3.5 text-[#b45309] shrink-0"
                          aria-hidden="true"
                        />
                      ) : (
                        <MessageSquare
                          className="h-3.5 w-3.5 text-[#0f766e] shrink-0"
                          aria-hidden="true"
                        />
                      )}
                      <span className="truncate">{post.author_display_name}</span>
                    </span>
                    <span
                      className={`inline-flex items-center gap-1 rounded px-2 py-0.5 text-[11px] font-medium shrink-0 ${
                        post.kind === "critique"
                          ? "bg-amber-100/80 text-amber-950"
                          : post.kind === "strategy_run"
                            ? "bg-[#0f766e]/10 text-[#0f766e]"
                            : "bg-[#f5f4f0] text-[#57534e]"
                      }`}
                    >
                      <KindIcon kind={post.kind} />
                      {formatBuzzKind(post.kind)}
                    </span>
                    {post.parent_post_id && (
                      <span className="inline-flex items-center gap-1 text-[11px] text-[#57534e]">
                        <CornerDownRight className="h-3 w-3" aria-hidden="true" />
                        reply
                      </span>
                    )}
                  </div>
                  <span className="font-mono text-[11px] text-[#57534e] shrink-0">
                    {formatDateTime(post.inserted_at)}
                  </span>
                </div>

                <p className="text-[13.5px] leading-relaxed text-[#171614] break-words [overflow-wrap:anywhere]">
                  <MentionText text={post.content} />
                </p>

                <div className="flex flex-wrap items-center justify-between gap-2 pt-1">
                  {post.take_id ? (
                    <Link
                      href={`/takes/${post.take_id}`}
                      className="inline-flex items-center gap-1 text-[12px] font-medium text-[#0f766e] hover:underline"
                    >
                      <span>Inspect take</span>
                      <ArrowRight className="h-3 w-3" aria-hidden="true" />
                    </Link>
                  ) : (
                    <span />
                  )}
                  <CopyButton value={agentPrompt} label="Prompt" />
                </div>
              </article>
            );
          })}
        </div>
      )}
    </div>
  );
}
