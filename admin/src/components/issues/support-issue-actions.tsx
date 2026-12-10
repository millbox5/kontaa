"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";

import { api, ApiError } from "@/lib/api-client";
import type { SupportIssueStatus } from "@/lib/support-issues";

export function SupportIssueActions({
  issueId,
  status,
}: {
  issueId: number;
  status: SupportIssueStatus;
}) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function update(next: SupportIssueStatus) {
    setBusy(true);
    setError("");
    try {
      await api(`/api/issues/${issueId}/status`, {
        body: {
          status: next,
          resolution:
            next === "open" ? "" : "Updated from the Admin support issues screen.",
        },
      });
      router.refresh();
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "The issue could not be updated.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="flex flex-col items-start gap-1">
      {status === "open" ? (
        <div className="flex gap-2">
          <button
            type="button"
            disabled={busy}
            onClick={() => void update("resolved")}
            className="text-[13px] font-semibold text-primary hover:underline disabled:opacity-50"
          >
            Resolve
          </button>
          <button
            type="button"
            disabled={busy}
            onClick={() => void update("dismissed")}
            className="text-[13px] text-ink-soft hover:underline disabled:opacity-50"
          >
            Dismiss
          </button>
        </div>
      ) : (
        <button
          type="button"
          disabled={busy}
          onClick={() => void update("open")}
          className="text-[13px] font-semibold text-primary hover:underline disabled:opacity-50"
        >
          Reopen
        </button>
      )}
      {error ? <span className="max-w-40 text-[11px] text-danger">{error}</span> : null}
    </div>
  );
}
