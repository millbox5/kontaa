"use client";

import { useEffect } from "react";

import { Button } from "@/components/ui";

/**
 * One failure screen for every panel page.
 *
 * The common cause is not a bug in the panel: it is PocketBase being
 * unreachable, the licence key file missing, or a collection that does not exist
 * yet. Those all arrive as an Error with a sentence written for an operator, so
 * the sentence is shown rather than swallowed by a generic stack.
 */
export default function PanelError({
  error,
  reset,
}: {
  error: Error & { digest?: string };
  reset: () => void;
}) {
  useEffect(() => {
    console.error(error);
  }, [error]);

  return (
    <div className="space-y-4">
      <h1 className="text-[28px] font-bold leading-tight text-ink">This page could not be loaded</h1>
      <p className="max-w-prose rounded-[12px] bg-danger/10 ring-1 ring-danger/20 px-3 py-2 text-[15px] text-danger">
        {error.message || "The panel did not say why."}
      </p>
      {error.digest ? (
        <p className="text-[13px] text-ink-faint">Reference {error.digest}</p>
      ) : null}
      <Button type="button" tone="default" onClick={reset}>
        Try again
      </Button>
    </div>
  );
}
