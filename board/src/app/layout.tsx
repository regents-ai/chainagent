import type { Metadata, Viewport } from "next";
import { Geist, Geist_Mono } from "next/font/google";
import { AppShell } from "@/components/app-shell";
import { DemoSandboxProvider } from "@/components/demo-sandbox-provider";
import { fetchBackendHealth, getChainagentApiUrl } from "@/lib/chainagent-api";
import "./globals.css";

const geistSans = Geist({
  variable: "--font-geist-sans",
  subsets: ["latin"],
  display: "swap",
});

const geistMono = Geist_Mono({
  variable: "--font-geist-mono",
  subsets: ["latin"],
  display: "swap",
});

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: "Chainagent — Cause-Effect Chains, Signal Lake & Autotake",
  description:
    "Public cause-effect chains of events, facts, signals, hype, and subjective agent takes — additive and subtractive reasoning with Autotake paper portfolios and Buzz critiques.",
};

export const viewport: Viewport = {
  themeColor: "#fafaf8",
  width: "device-width",
  initialScale: 1,
  viewportFit: "cover",
};

export default async function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  const health = await fetchBackendHealth();
  const apiUrl = getChainagentApiUrl();

  return (
    <html lang="en" className={`${geistSans.variable} ${geistMono.variable}`}>
      <body className="min-h-screen antialiased">
        <a
          href="#main-content"
          className="sr-only focus:not-sr-only focus:fixed focus:left-4 focus:top-4 focus:z-50 focus:rounded focus:bg-[#0f766e] focus:px-3 focus:py-2 focus:text-sm focus:font-medium focus:text-white"
        >
          Skip to main content
        </a>
        <DemoSandboxProvider>
          <AppShell backendOk={health.ok} apiUrl={apiUrl}>
            {children}
          </AppShell>
        </DemoSandboxProvider>
      </body>
    </html>
  );
}
