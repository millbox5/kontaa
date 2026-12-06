"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";

import { api, ApiError } from "@/lib/api-client";
import type { FixId } from "@/lib/issues-model";

import { ISSUES_CHANGED } from "./use-issue-count";

export interface FixInput {
  fix: FixId;
  schoolId?: string;
  deviceIds?: string[];
  recordedIds?: number[];
}

/**
 * Runs one click on the board and keeps the page honest afterwards: the server
 * drops what it cured, the page refetches, and the sidebar badge re-counts.
 */
export function useIssueFix(onDone?: (message: string) => void) {
  const router = useRouter();
  const [busy, setBusy] = useState<FixId | null>(null);
  const [error, setError] = useState("");

  async function run(input: FixInput): Promise<boolean> {
    setBusy(input.fix);
    setError("");
    try {
      const result = await api<{ message?: string }>("/api/issues/fix", { body: input });
      onDone?.(result.message ?? "Done.");
      window.dispatchEvent(new Event(ISSUES_CHANGED));
      router.refresh();
      return true;
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "That did not work. Try again.");
      return false;
    } finally {
      setBusy(null);
    }
  }

  return { busy, error, run, clearError: () => setError("") };
}
