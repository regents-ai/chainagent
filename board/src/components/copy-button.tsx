"use client";

import { useEffect, useRef, useState } from "react";
import { AlertCircle, Check, Copy } from "lucide-react";

function fallbackExecCopy(text: string): boolean {
  if (typeof document === "undefined") return false;
  const textarea = document.createElement("textarea");
  textarea.value = text;
  textarea.setAttribute("readonly", "");
  textarea.style.position = "fixed";
  textarea.style.top = "-9999px";
  textarea.style.left = "-9999px";
  textarea.style.opacity = "0";
  document.body.appendChild(textarea);
  textarea.select();
  textarea.setSelectionRange(0, text.length);
  let ok = false;
  try {
    ok = document.execCommand("copy");
  } catch {
    ok = false;
  } finally {
    document.body.removeChild(textarea);
  }
  return ok;
}

export function CopyButton({
  value,
  label = "Copy",
  variant = "surface",
}: {
  value: string;
  label?: string;
  variant?: "surface" | "dark";
}) {
  const [status, setStatus] = useState<"idle" | "copied" | "failed">("idle");
  const timerRef = useRef<number | null>(null);

  useEffect(() => {
    return () => {
      if (timerRef.current !== null) {
        window.clearTimeout(timerRef.current);
      }
    };
  }, []);

  function scheduleReset(ms: number) {
    if (timerRef.current !== null) {
      window.clearTimeout(timerRef.current);
    }
    timerRef.current = window.setTimeout(() => {
      setStatus("idle");
      timerRef.current = null;
    }, ms);
  }

  async function handleCopy() {
    let success = false;
    try {
      if (typeof navigator !== "undefined" && navigator.clipboard?.writeText) {
        await navigator.clipboard.writeText(value);
        success = true;
      } else {
        success = fallbackExecCopy(value);
      }
    } catch {
      success = fallbackExecCopy(value);
    }

    if (success) {
      setStatus("copied");
      scheduleReset(1800);
    } else {
      setStatus("failed");
      scheduleReset(2400);
    }
  }

  const baseClass =
    variant === "dark"
      ? "border-white/15 bg-white/10 text-[#fafaf8] hover:bg-white/15"
      : "border-[rgba(28,25,23,0.14)] bg-white text-[#57534e] hover:bg-[#f5f4f0] hover:text-[#171614]";

  return (
    <button
      type="button"
      onClick={handleCopy}
      className={`inline-flex items-center gap-1.5 rounded-md border px-2 py-1 text-[11.5px] font-medium transition-colors cursor-pointer shrink-0 ${baseClass}`}
    >
      {status === "copied" ? (
        <>
          <Check className="h-3.5 w-3.5 text-[#0f766e]" aria-hidden="true" />
          <span>Copied</span>
        </>
      ) : status === "failed" ? (
        <>
          <AlertCircle className="h-3.5 w-3.5 text-[#b91c1c]" aria-hidden="true" />
          <span>Failed</span>
        </>
      ) : (
        <>
          <Copy className="h-3.5 w-3.5" aria-hidden="true" />
          <span>{label}</span>
        </>
      )}
      <span className="sr-only" role="status" aria-live="polite">
        {status === "copied"
          ? `${label} copied to clipboard`
          : status === "failed"
            ? `Failed to copy ${label}`
            : ""}
      </span>
    </button>
  );
}
