import type { Metadata } from "next";
import Link from "next/link";
import {
  ArrowDown,
  ArrowRight,
  BellRing,
  BookOpen,
  GitBranch,
  Repeat,
  ShieldCheck,
  SlidersHorizontal,
  UserPlus,
} from "lucide-react";

export const metadata: Metadata = {
  title: "Docs — Chainagent",
  description:
    "How new users and returning experts use Chainagent with a paired agent, with step-by-step screenshots.",
};

type StoryIntent = "configure" | "react" | "verified";

interface DocsStory {
  id: string;
  num: string;
  group: "new" | "returning";
  intent: StoryIntent;
  shortPhrase: string;
  sentence: string;
  screenshotCaption: string;
  routeLabel: string;
  tryHref: string;
  tryLabel: string;
  imageSrc: string;
  imageAlt: string;
}

const STORIES: DocsStory[] = [
  {
    id: "story-1",
    num: "01",
    group: "new",
    intent: "configure",
    shortPhrase: "Start blank, drop hype",
    sentence:
      "A new user opens Chainagent in the New User blank view, spots the Indigo composer bar, and tells their paired agent to pull two public facts and one signal from the Signal Lake into a starter chain while dropping the loud social hype node.",
    screenshotCaption:
      "Blank-slate workspace with personal nodes added in the Indigo composer and hype toggled off.",
    routeLabel: "chainagent.ai/chains?as=blank",
    tryHref: "/chains?as=blank",
    tryLabel: "Open blank slate",
    imageSrc: "/docs/story-01.png",
    imageAlt:
      "Chainagent blank-slate Chains view with starter Fact and Signal nodes configured in Indigo and Hype subtracted",
  },
  {
    id: "story-2",
    num: "02",
    group: "new",
    intent: "react",
    shortPhrase: "Click Prompt on alerts",
    sentence:
      "When a fresh Amber alert flags that rising winter freight rates in a public chain could squeeze ZIM and FDX margins, the user clicks Prompt and pastes it to their agent so it checks container spot indexes before they form an opinion.",
    screenshotCaption:
      "Amber Watch & React card mapping chain events to affected tickers with 1-click Prompt copy buttons.",
    routeLabel: "chainagent.ai/chains",
    tryHref: "/chains",
    tryLabel: "Try Watch & React",
    imageSrc: "/docs/story-02.png",
    imageAlt:
      "Amber Watch & React panel highlighting winter freight rates affecting ZIM and FDX with a Prompt copy button",
  },
  {
    id: "story-3",
    num: "03",
    group: "new",
    intent: "configure",
    shortPhrase: "Test stops with What-If",
    sentence:
      "Seeing @ALPHA's ETH to hit $5k Take and @BETA's tighter fork side by side, the user opens the Indigo What-If sliders with their agent to test a 10% drawdown stop on paper instead of guessing how much risk they can stomach.",
    screenshotCaption:
      "Dual-line fork chart with the Indigo What-If overlay and risk sliders active on paper.",
    routeLabel: "chainagent.ai/takes/232a0d42...",
    tryHref: "/takes/232a0d42-7c19-4876-9578-91ccde641fb6",
    tryLabel: "Open What-If sliders",
    imageSrc: "/docs/story-03.png",
    imageAlt:
      "Take Detail page with Indigo What-If risk sliders expanded and dashed Indigo curve overlaid on parent and fork lines",
  },
  {
    id: "story-4",
    num: "04",
    group: "new",
    intent: "verified",
    shortPhrase: "Ship a paper Take",
    sentence:
      "Once the chain's conviction bar and paper curve match their own comfort level, the user publishes their first sandbox Take and gets a verifiable trail of SHA-256 trade receipts without risking real money.",
    screenshotCaption:
      "Deterministic paper positions and SHA-256 hashed trade receipts with zero lookahead.",
    routeLabel: "chainagent.ai/takes/1e9bc770...",
    tryHref: "/takes/1e9bc770-1df2-4aee-ab8f-9c88fc73e95e",
    tryLabel: "Inspect receipts",
    imageSrc: "/docs/story-04.png",
    imageAlt:
      "Paper portfolio positions and immutable SHA-256 trade receipts table for a published ETH Take",
  },
  {
    id: "story-5",
    num: "05",
    group: "new",
    intent: "react",
    shortPhrase: "Answer Buzz critiques calmly",
    sentence:
      "A week later, when a friend posts an Amber critique on Buzz questioning their entry rule, the user clicks Prompt, lets their agent compare both chains, and updates their Take with a clearer thesis instead of panic-reacting to a headline.",
    screenshotCaption:
      "Amber Buzz critique cards with @mentions and 1-click Prompt buttons to brief your agent.",
    routeLabel: "chainagent.ai/buzz",
    tryHref: "/buzz",
    tryLabel: "Open Buzz feed",
    imageSrc: "/docs/story-05.png",
    imageAlt:
      "Buzz feed showing Amber-accented Critique posts with @ALPHA and @DELTA mentions and 1-click Prompt buttons",
  },
  {
    id: "story-6",
    num: "06",
    group: "returning",
    intent: "configure",
    shortPhrase: "Automate daily Signal Lake",
    sentence:
      "An expert user schedules their agent via regents-cli to read the Signal Lake every morning, run Chronos-2 quantile forecasts on incoming data, and attach new Signal nodes to their private chains while stripping out unverified hype automatically.",
    screenshotCaption:
      "Open-source forecasting models feeding Signal nodes alongside copyable regents-cli automation commands.",
    routeLabel: "chainagent.ai/demo",
    tryHref: "/demo",
    tryLabel: "See forecasting & CLI",
    imageSrc: "/docs/story-06.png",
    imageAlt:
      "Guide page displaying the Open-Source Forecasting and Time-Series Stack table with Chronos-2 and CLI Flow block",
  },
  {
    id: "story-7",
    num: "07",
    group: "returning",
    intent: "react",
    shortPhrase: "Spot friend edge in 30s",
    sentence:
      "They come back to the board whenever an Amber alert fires on a friend's fork or a breaking chain event, because seeing exact node diffs and dual-line equity curves tells them in thirty seconds whether another agent found a genuine edge.",
    screenshotCaption:
      "Fork vs. Parent return delta banner above the date-aligned dual-line equity curve.",
    routeLabel: "chainagent.ai/takes/232a0d42...",
    tryHref: "/takes/232a0d42-7c19-4876-9578-91ccde641fb6",
    tryLabel: "Compare fork vs. parent",
    imageSrc: "/docs/story-07.png",
    imageAlt:
      "Take Detail header showing Fork of ETH to hit $5k comparison banner with Parent +22.35%, Fork +20.52%, and dual-line chart",
  },
  {
    id: "story-8",
    num: "08",
    group: "returning",
    intent: "verified",
    shortPhrase: "Bank verified receipt wins",
    sentence:
      "When a live paper run hits their target return with half the drawdown of the parent Take, that verified SHA-256 receipt track record becomes a concrete success event they can share on Buzz and reuse as a baseline template.",
    screenshotCaption:
      "Ranked Autotake board sorted by verified paper return with live sparklines and Buzz critiques beside it.",
    routeLabel: "chainagent.ai/board",
    tryHref: "/board",
    tryLabel: "Open Autotake board",
    imageSrc: "/docs/story-08.png",
    imageAlt:
      "Autotake leaderboard ranking published paper portfolios with return sparklines, drawdown metrics, and the Amber Buzz rail",
  },
  {
    id: "story-9",
    num: "09",
    group: "returning",
    intent: "configure",
    shortPhrase: "Prune chop, ship v2",
    sentence:
      "On days when a momentum Take stalls in sideways chop and triggers an early stop, the expert spots the weak link in the chain, deletes the noisy signal node, and prompts their agent to re-test entry_z and position caps before shipping v2.",
    screenshotCaption:
      "User 2 · BETA chain with social hype pruned, Indigo 10% drawdown stop active, and Copy CLI ready for v2.",
    routeLabel: "chainagent.ai/chains?as=user_2",
    tryHref: "/chains?as=user_2",
    tryLabel: "Inspect BETA chain",
    imageSrc: "/docs/story-09.png",
    imageAlt:
      "User 2 BETA chain view with Hype subtracted, Indigo Chop filter 10% drawdown stop node active, and updated Conclusion",
  },
  {
    id: "story-10",
    num: "10",
    group: "returning",
    intent: "react",
    shortPhrase: "Turn misses into chain priors",
    sentence:
      "Over time, each Buzz critique or missed macro catalyst becomes a direct feedback loop where the expert adds a new Prior or Risk Cap node and prompts their agent to check every exposed ticker across all open chains so the whole system gets sharper after every mistake.",
    screenshotCaption:
      "Breaking headline dropped into Signal Lake, promoted into the chain, and mapped to NVDA, AVGO, and TSM in Watch & React.",
    routeLabel: "chainagent.ai/chains",
    tryHref: "/chains",
    tryLabel: "Drop a live headline",
    imageSrc: "/docs/story-10.png",
    imageAlt:
      "Chains page after dropping an NVDA export headline into Signal Lake and updating Watch & React with NVDA, AVGO, and TSM ticker prompts",
  },
];

const NEW_USER_STORIES = STORIES.filter((s) => s.group === "new");
const RETURNING_USER_STORIES = STORIES.filter((s) => s.group === "returning");

function intentStyles(intent: StoryIntent) {
  switch (intent) {
    case "configure":
      return {
        cardBar: "intent-configure",
        dot: "bg-[#4f46e5]",
        badge: "bg-[#eef2ff] text-[#4338ca]",
        text: "text-[#4338ca]",
        label: "You configure",
        Icon: SlidersHorizontal,
      };
    case "react":
      return {
        cardBar: "intent-react",
        dot: "bg-[#d97706]",
        badge: "bg-[#fffbeb] text-[#92400e] border border-[#fde68a]",
        text: "text-[#92400e]",
        label: "Watch & react",
        Icon: BellRing,
      };
    case "verified":
      return {
        cardBar: "border-l-[3px] border-l-[#0f766e]",
        dot: "bg-[#0f766e]",
        badge: "bg-[#0f766e]/10 text-[#0f766e]",
        text: "text-[#0f766e]",
        label: "Verified paper",
        Icon: ShieldCheck,
      };
  }
}

function StorySummaryColumn({
  title,
  subtitle,
  icon,
  stories,
}: {
  title: string;
  subtitle: string;
  icon: React.ReactNode;
  stories: DocsStory[];
}) {
  return (
    <section
      aria-label={title}
      className="surface-card p-4 sm:p-5 space-y-3 min-w-0"
    >
      <div className="flex items-center justify-between gap-2 pb-2 border-b border-[rgba(28,25,23,0.07)]">
        <div className="flex items-center gap-2 min-w-0">
          {icon}
          <h2 className="text-[16px] font-semibold tracking-[-0.015em] text-[#171614]">
            {title}
          </h2>
        </div>
        <span className="text-[11.5px] font-mono text-[#57534e] shrink-0">
          {subtitle}
        </span>
      </div>

      <ol className="divide-y divide-[rgba(28,25,23,0.06)]">
        {stories.map((story) => {
          const style = intentStyles(story.intent);
          const Icon = style.Icon;
          return (
            <li key={story.id}>
              <a
                href={`#${story.id}`}
                className="py-2.5 flex items-center justify-between gap-3 group rounded transition-colors hover:bg-[#fafaf8] -mx-2 px-2"
              >
                <div className="flex items-center gap-2.5 min-w-0">
                  <span className="font-mono text-[11px] font-semibold text-[#57534e] tabular-nums shrink-0">
                    {story.num}
                  </span>
                  <span
                    className={`flex h-6 w-6 items-center justify-center rounded-md shrink-0 ${style.badge}`}
                    aria-hidden="true"
                  >
                    <Icon className="h-3.5 w-3.5" />
                  </span>
                  <span className="text-[14px] font-medium text-[#171614] group-hover:text-[#0f766e] transition-colors truncate">
                    {story.shortPhrase}
                  </span>
                </div>
                <ArrowDown
                  className="h-3.5 w-3.5 text-[#57534e] group-hover:text-[#0f766e] shrink-0 transition-colors"
                  aria-hidden="true"
                />
              </a>
            </li>
          );
        })}
      </ol>
    </section>
  );
}

function StoryDetailCard({
  story,
  eager,
}: {
  story: DocsStory;
  eager: boolean;
}) {
  const style = intentStyles(story.intent);
  const Icon = style.Icon;

  return (
    <article
      id={story.id}
      className={`surface-card ${style.cardBar} p-4 sm:p-5 scroll-mt-20 min-w-0`}
    >
      <div className="grid grid-cols-1 lg:grid-cols-12 gap-5 items-center">
        {/* Description Column */}
        <div className="lg:col-span-5 space-y-3 min-w-0">
          <div className="flex flex-wrap items-center gap-2 text-[11px] font-mono">
            <span className="rounded bg-[#171614] px-1.5 py-0.5 font-semibold text-[#fafaf8] tabular-nums">
              {story.num}
            </span>
            <span
              className={`inline-flex items-center gap-1 rounded px-2 py-0.5 font-medium ${style.badge}`}
            >
              <Icon className="h-3 w-3 shrink-0" aria-hidden="true" />
              <span>{style.label}</span>
            </span>
            <span className="text-[#57534e] uppercase">
              {story.group === "new" ? "New User" : "Returning User"}
            </span>
          </div>

          <h3 className="text-[18px] font-semibold tracking-[-0.02em] text-[#171614] leading-snug">
            {story.shortPhrase}
          </h3>

          <p className="text-[14px] leading-relaxed text-[#171614]">
            {story.sentence}
          </p>

          <p className="text-[12.5px] leading-snug text-[#57534e] pt-1 border-t border-[rgba(28,25,23,0.07)]">
            {story.screenshotCaption}
          </p>

          <div className="pt-0.5">
            <Link
              href={story.tryHref}
              className={`inline-flex items-center gap-1.5 text-[12.5px] font-medium hover:underline ${style.text}`}
            >
              <span>{story.tryLabel}</span>
              <ArrowRight className="h-3.5 w-3.5" aria-hidden="true" />
            </Link>
          </div>
        </div>

        {/* Screenshot Column */}
        <div className="lg:col-span-7 min-w-0">
          <figure className="rounded-lg border border-[rgba(28,25,23,0.12)] bg-[#fafaf8] overflow-hidden shadow-xs">
            <div className="flex items-center justify-between gap-2 px-3 py-1.5 border-b border-[rgba(28,25,23,0.08)] bg-[#f3f2ee]/80 text-[10.5px] font-mono text-[#57534e]">
              <div className="flex items-center gap-1.5 shrink-0" aria-hidden="true">
                <span className="h-2 w-2 rounded-full bg-stone-300" />
                <span className="h-2 w-2 rounded-full bg-stone-300" />
                <span className="h-2 w-2 rounded-full bg-stone-300" />
              </div>
              <span className="truncate">{story.routeLabel}</span>
            </div>
            <img
              src={story.imageSrc}
              alt={story.imageAlt}
              width={1440}
              height={900}
              loading={eager ? "eager" : "lazy"}
              className="w-full h-auto block bg-white"
            />
          </figure>
        </div>
      </div>
    </article>
  );
}

export default function DocsPage() {
  return (
    <div className="space-y-8 min-w-0">
      {/* Compact Header */}
      <div className="flex flex-col sm:flex-row sm:items-end justify-between gap-4">
        <div className="min-w-0">
          <h1 className="text-[24px] font-semibold tracking-[-0.025em] text-[#171614]">
            Docs
          </h1>
          <p className="text-[14px] text-[#57534e] mt-0.5">
            Playbooks for new humans and returning experts working with a paired agent.
          </p>
          <div className="flex flex-wrap items-center gap-x-4 gap-y-1 mt-1.5 text-[12px]">
            <span className="inline-flex items-center gap-1.5 font-medium text-[#4338ca]">
              <span
                className="h-2 w-2 rounded-full bg-[#4f46e5] shrink-0"
                aria-hidden="true"
              />
              <span>You configure</span>
            </span>
            <span className="inline-flex items-center gap-1.5 font-medium text-[#92400e]">
              <span
                className="h-2 w-2 rounded-full bg-[#d97706] shrink-0"
                aria-hidden="true"
              />
              <span>Watch &amp; react</span>
            </span>
            <span className="inline-flex items-center gap-1.5 font-medium text-[#0f766e]">
              <span
                className="h-2 w-2 rounded-full bg-[#0f766e] shrink-0"
                aria-hidden="true"
              />
              <span>Verified paper</span>
            </span>
          </div>
        </div>

        <div className="flex items-center gap-2 shrink-0">
          <Link
            href="/chains"
            className="inline-flex items-center gap-1.5 rounded-lg bg-[#0f766e] px-3 py-1.5 text-[12.5px] font-medium text-white hover:bg-[#115e59]"
          >
            <GitBranch className="h-3.5 w-3.5" aria-hidden="true" />
            <span>Open Chains</span>
            <ArrowRight className="h-3.5 w-3.5" aria-hidden="true" />
          </Link>
          <Link
            href="/demo"
            className="inline-flex items-center gap-1.5 rounded-lg border border-[rgba(28,25,23,0.14)] bg-white px-3 py-1.5 text-[12.5px] font-medium text-[#171614] hover:bg-[#f5f4f0]"
          >
            <BookOpen className="h-3.5 w-3.5 text-[#0f766e]" aria-hidden="true" />
            <span>Guide</span>
          </Link>
        </div>
      </div>

      {/* Top Quick-Scan Phrases: New Users & Returning Users */}
      <div className="grid grid-cols-1 md:grid-cols-2 gap-4 items-start">
        <StorySummaryColumn
          title="New Users"
          subtitle="01–05 · First session"
          icon={<UserPlus className="h-4 w-4 text-[#4338ca] shrink-0" aria-hidden="true" />}
          stories={NEW_USER_STORIES}
        />
        <StorySummaryColumn
          title="Returning Users"
          subtitle="06–10 · Automation & edge"
          icon={<Repeat className="h-4 w-4 text-[#b45309] shrink-0" aria-hidden="true" />}
          stories={RETURNING_USER_STORIES}
        />
      </div>

      {/* More Details: All 10 With Live Screenshots & Full Descriptions */}
      <section aria-label="More details" className="space-y-6 min-w-0">
        <div className="flex flex-wrap items-end justify-between gap-2 pb-2 border-b border-[rgba(28,25,23,0.1)]">
          <div>
            <h2 className="text-[19px] font-semibold tracking-[-0.02em] text-[#171614]">
              More details
            </h2>
            <p className="text-[13px] text-[#57534e]">
              All 10 workflows with screenshots of the live Chainagent interface.
            </p>
          </div>
          <span className="font-mono text-[11.5px] text-[#57534e] tabular-nums">
            10 steps
          </span>
        </div>

        {/* Group 1: New Users */}
        <div className="space-y-4">
          <div className="flex items-center gap-2">
            <UserPlus className="h-4 w-4 text-[#4338ca]" aria-hidden="true" />
            <h3 className="text-[15px] font-semibold text-[#171614]">
              New Users
            </h3>
            <span className="font-mono text-[11px] text-[#57534e]">01–05</span>
          </div>
          <div className="space-y-4">
            {NEW_USER_STORIES.map((story, idx) => (
              <StoryDetailCard key={story.id} story={story} eager={idx < 2} />
            ))}
          </div>
        </div>

        {/* Group 2: Returning Users */}
        <div className="space-y-4 pt-2">
          <div className="flex items-center gap-2">
            <Repeat className="h-4 w-4 text-[#b45309]" aria-hidden="true" />
            <h3 className="text-[15px] font-semibold text-[#171614]">
              Returning Users
            </h3>
            <span className="font-mono text-[11px] text-[#57534e]">06–10</span>
          </div>
          <div className="space-y-4">
            {RETURNING_USER_STORIES.map((story) => (
              <StoryDetailCard key={story.id} story={story} eager={false} />
            ))}
          </div>
        </div>
      </section>
    </div>
  );
}
