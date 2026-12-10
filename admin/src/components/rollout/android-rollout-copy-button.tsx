"use client";

import { useState } from "react";
import { Check, Copy } from "lucide-react";

export function AndroidRolloutCopyButton({ script }: { script: string }) {
  const [copied, setCopied] = useState(false);
  const [error, setError] = useState("");

  async function copy() {
    try {
      await navigator.clipboard.writeText(script);
      setCopied(true);
      setError("");
      window.setTimeout(() => setCopied(false), 2200);
    } catch (cause) {
      setCopied(false);
      setError(
        cause instanceof Error
          ? `Could not copy the script: ${cause.message}`
          : "Could not copy the script. Select and copy the script manually.",
      );
    }
  }

  return (
    <div className="flex flex-col items-end gap-1">
      <button
        type="button"
        onClick={copy}
        className="inline-flex min-h-9 items-center gap-2 rounded-[9px] bg-white/10 px-3 text-[12px] font-semibold text-white ring-1 ring-white/15 transition hover:bg-white/15 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#aeb7ff]"
        aria-live="polite"
      >
        {copied ? <Check size={14} /> : <Copy size={14} />}
        {copied ? "Copied" : "Copy script"}
      </button>
      {error ? <span role="alert" className="max-w-72 text-right text-[11px] text-red-200">{error}</span> : null}
    </div>
  );
}
