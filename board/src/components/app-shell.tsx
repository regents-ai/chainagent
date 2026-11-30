"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import {
  BookOpen,
  ExternalLink,
  FileText,
  GitBranch,
  LineChart,
  MessageSquare,
  RotateCcw,
  ShieldCheck,
  Terminal,
  User,
} from "lucide-react";
import {
  PERSONAS,
  useDemoSandbox,
  type DemoPersonaId,
} from "./demo-sandbox-provider";
import { WebMcpBridge } from "./webmcp-bridge";

const NAV_ITEMS = [
  { href: "/chains", label: "Chains", mobileLabel: "Chains", icon: GitBranch },
  { href: "/board", label: "Autotake", mobileLabel: "Takes", icon: LineChart },
  { href: "/buzz", label: "Buzz", mobileLabel: "Buzz", icon: MessageSquare },
  { href: "/docs", label: "Docs", mobileLabel: "Docs", icon: FileText },
  { href: "/demo", label: "Guide", mobileLabel: "Guide", icon: BookOpen },
];

export function AppShell({
  children,
  backendOk,
  apiUrl,
}: {
  children: React.ReactNode;
  backendOk: boolean;
  apiUrl: string;
}) {
  const pathname = usePathname();
  const { persona, setPersona, isDirty, resetSandbox, announcement } =
    useDemoSandbox();

  const currentSection =
    NAV_ITEMS.find(
      (item) =>
        pathname === item.href ||
        pathname.startsWith(`${item.href}/`) ||
        (item.href === "/board" && pathname.startsWith("/takes/")),
    )?.label ?? "Chains";

  return (
    <div className="min-h-dvh flex flex-col lg:flex-row">
      <WebMcpBridge />
      {/* Persistent polite live region for sandbox actions & resets */}
      <div
        role="status"
        aria-live="polite"
        aria-atomic="true"
        className="sr-only"
      >
        {announcement}
      </div>

      {/* Sidebar */}
      <aside className="hidden lg:flex lg:w-56 lg:flex-col lg:fixed lg:inset-y-0 bg-[#f3f2ee] border-r border-[rgba(28,25,23,0.09)] overscroll-contain">
        <div className="px-4 pt-5 pb-4 border-b border-[rgba(28,25,23,0.07)]">
          <Link href="/chains" className="flex items-center gap-2.5">
            <span className="flex h-7 w-7 items-center justify-center rounded bg-[#0f766e] text-white shrink-0">
              <GitBranch className="h-4 w-4" aria-hidden="true" />
            </span>
            <div className="min-w-0">
              <span className="block text-[15px] font-semibold tracking-[-0.02em] text-[#171614]">
                Chainagent
              </span>
              <span className="block text-[11px] text-[#57534e]">
                Chains · Autotake
              </span>
            </div>
          </Link>
        </div>

        <nav
          aria-label="Main navigation"
          className="flex-1 px-2.5 py-4 space-y-1"
        >
          {NAV_ITEMS.map((item) => {
            const Icon = item.icon;
            const active =
              pathname === item.href ||
              pathname.startsWith(`${item.href}/`) ||
              (item.href === "/board" && pathname.startsWith("/takes/"));
            return (
              <Link
                key={item.href}
                href={item.href}
                aria-current={active ? "page" : undefined}
                className={`flex items-center gap-2.5 rounded-lg px-3 py-2 text-[14px] font-medium transition-colors duration-150 ${
                  active
                    ? "bg-[#0f766e]/10 text-[#0f766e]"
                    : "text-[#57534e] hover:bg-black/[0.04] hover:text-[#171614]"
                }`}
              >
                <Icon className="h-4 w-4 shrink-0" aria-hidden="true" />
                <span>{item.label}</span>
              </Link>
            );
          })}
        </nav>

        <div className="px-4 py-4 border-t border-[rgba(28,25,23,0.07)] space-y-2.5 text-[11.5px] text-[#57534e]">
          <div className="space-y-1 pb-2 border-b border-[rgba(28,25,23,0.07)]">
            <div className="flex items-center gap-2 text-[#4338ca] font-medium">
              <span
                className="h-2 w-2 rounded-full bg-[#4f46e5] shrink-0"
                aria-hidden="true"
              />
              <span>You configure</span>
            </div>
            <div className="flex items-center gap-2 text-[#92400e] font-medium">
              <span
                className="h-2 w-2 rounded-full bg-[#d97706] shrink-0"
                aria-hidden="true"
              />
              <span>Watch &amp; react</span>
            </div>
          </div>

          <div className="flex items-center gap-2 text-[#171614] font-medium">
            <span
              className={`h-2 w-2 rounded-full shrink-0 ${
                backendOk ? "bg-[#0f766e]" : "bg-[#0369a1]"
              }`}
              aria-hidden="true"
            />
            <span>{backendOk ? "API live" : "Demo snapshot"}</span>
          </div>
          <div className="flex items-center gap-1.5">
            <ShieldCheck className="h-3.5 w-3.5 text-[#57534e] shrink-0" aria-hidden="true" />
            <span>Sandbox · Not saved to DB</span>
          </div>
          {backendOk && (
            <a
              href={`${apiUrl}/agents.md`}
              target="_blank"
              rel="noreferrer"
              className="inline-flex items-center gap-1.5 font-medium text-[#0f766e] hover:text-[#115e59] pt-0.5"
            >
              <Terminal className="h-3.5 w-3.5" aria-hidden="true" />
              <span>regents-cli</span>
              <ExternalLink className="h-3 w-3" aria-hidden="true" />
            </a>
          )}
        </div>
      </aside>

      {/* Content Area */}
      <div className="flex-1 flex flex-col lg:pl-56 min-w-0">
        <header className="sticky top-0 z-30 bg-[#fafaf8]/95 backdrop-blur-sm border-b border-[rgba(28,25,23,0.08)]">
          <div className="flex items-center justify-between gap-2 px-3 sm:px-6 h-12">
            {/* Mobile Top Row */}
            <div className="flex items-center justify-between gap-1.5 lg:hidden w-full min-w-0">
              <Link
                href="/chains"
                className="flex items-center gap-1.5 font-semibold text-[13px] sm:text-[13.5px] tracking-[-0.02em] text-[#171614] shrink-0"
              >
                <span className="flex h-6 w-6 items-center justify-center rounded bg-[#0f766e] text-white">
                  <GitBranch className="h-3.5 w-3.5" aria-hidden="true" />
                </span>
                <span>Chainagent</span>
              </Link>
              <nav
                aria-label="Mobile navigation"
                className="flex items-center gap-0.5 sm:gap-1 min-w-0 shrink-0"
              >
                {NAV_ITEMS.map((item) => {
                  const active =
                    pathname === item.href ||
                    pathname.startsWith(`${item.href}/`) ||
                    (item.href === "/board" && pathname.startsWith("/takes/"));
                  return (
                    <Link
                      key={item.href}
                      href={item.href}
                      aria-current={active ? "page" : undefined}
                      className={`rounded px-1.5 py-1 text-[11px] sm:text-[12px] font-medium whitespace-nowrap ${
                        active
                          ? "bg-[#0f766e]/10 text-[#0f766e]"
                          : "text-[#57534e] hover:text-[#171614]"
                      }`}
                    >
                      {item.mobileLabel}
                    </Link>
                  );
                })}
              </nav>
            </div>

            {/* Desktop Breadcrumb */}
            <div className="hidden lg:flex items-center gap-2 text-[12px] text-[#57534e]">
              <span className="font-medium text-[#171614]">
                {currentSection}
              </span>
              <span aria-hidden="true" className="text-[#d6d3d1]">·</span>
              <span className="inline-flex items-center gap-1.5">
                <ShieldCheck className="h-3.5 w-3.5 text-[#0f766e]" aria-hidden="true" />
                <span>Interactive sandbox</span>
              </span>
            </div>

            {/* Desktop View-as Persona Switcher + OpenAPI */}
            <div className="hidden lg:flex items-center gap-2 shrink-0">
              <label className="inline-flex items-center gap-1.5 rounded-lg border border-[rgba(28,25,23,0.14)] bg-white px-2.5 py-1 text-[12px] text-[#57534e] has-[:focus-visible]:outline-2 has-[:focus-visible]:outline-[#0f766e] has-[:focus-visible]:outline-offset-2">
                <User className="h-3.5 w-3.5 text-[#0f766e] shrink-0" aria-hidden="true" />
                <span className="text-[#57534e]">View as</span>
                <select
                  value={persona}
                  onChange={(e) => setPersona(e.target.value as DemoPersonaId)}
                  aria-label="View as demo user"
                  className="bg-transparent font-medium text-[#171614] focus:outline-none cursor-pointer"
                >
                  {PERSONAS.map((p) => (
                    <option key={p.id} value={p.id}>
                      {p.label}
                    </option>
                  ))}
                </select>
              </label>

              {isDirty && (
                <button
                  type="button"
                  onClick={resetSandbox}
                  title="Reset unsaved sandbox edits"
                  className="inline-flex items-center gap-1 rounded-lg border border-amber-300/90 bg-amber-50 px-2.5 py-1 text-[12px] font-medium text-amber-950 hover:bg-amber-100 cursor-pointer"
                >
                  <RotateCcw className="h-3 w-3" aria-hidden="true" />
                  <span>Reset</span>
                </button>
              )}

              {backendOk && (
                <a
                  href={`${apiUrl}/openapi.json`}
                  target="_blank"
                  rel="noreferrer"
                  className="inline-flex items-center gap-1.5 rounded-lg border border-[rgba(28,25,23,0.14)] bg-white px-2.5 py-1 text-[12px] font-medium text-[#171614] hover:bg-[#f5f4f0] whitespace-nowrap"
                >
                  <span>OpenAPI</span>
                  <ExternalLink className="h-3 w-3 text-[#57534e]" aria-hidden="true" />
                </a>
              )}
            </div>
          </div>

          {/* Mobile View-as Strip */}
          <div className="flex lg:hidden items-center justify-between gap-2 px-3 sm:px-4 py-1.5 border-t border-[rgba(28,25,23,0.06)] bg-[#f3f2ee]/70 text-[12px]">
            <label className="inline-flex items-center gap-1.5 text-[#57534e] min-w-0 flex-1 rounded has-[:focus-visible]:outline-2 has-[:focus-visible]:outline-[#0f766e] has-[:focus-visible]:outline-offset-2">
              <User className="h-3.5 w-3.5 text-[#0f766e] shrink-0" aria-hidden="true" />
              <span className="text-[#57534e] shrink-0">View as</span>
              <select
                value={persona}
                onChange={(e) => setPersona(e.target.value as DemoPersonaId)}
                aria-label="View as demo user (mobile)"
                className="bg-transparent font-medium text-[#171614] text-base sm:text-[12.5px] focus:outline-none truncate min-w-0 flex-1"
              >
                {PERSONAS.map((p) => (
                  <option key={p.id} value={p.id}>
                    {p.label}
                  </option>
                ))}
              </select>
            </label>
            {isDirty ? (
              <button
                type="button"
                onClick={resetSandbox}
                className="inline-flex items-center gap-1 rounded bg-amber-100 px-2 py-0.5 text-[11.5px] font-medium text-amber-950 shrink-0 cursor-pointer"
              >
                <RotateCcw className="h-3 w-3" aria-hidden="true" />
                <span>Reset</span>
              </button>
            ) : (
              <span className="text-[11px] text-[#57534e] shrink-0">Unsaved</span>
            )}
          </div>
        </header>

        <main
          id="main-content"
          className="flex-1 w-full max-w-6xl mx-auto px-3 sm:px-6 py-6 sm:py-8 min-w-0"
        >
          {children}
        </main>
      </div>
    </div>
  );
}
