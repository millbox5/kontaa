"use client";

import { useEffect, useState } from "react";

/** Fired by anything that changes what is on the board, so the badge updates at once. */
export const ISSUES_CHANGED = "kontaa-issues-changed";

const POLL_MS = 30_000;

/** How many problems are blocking someone right now, kept fresh while the panel is open. */
export function useIssueCount(): number {
  const [count, setCount] = useState(0);

  useEffect(() => {
    let alive = true;

    async function read() {
      try {
        const response = await fetch("/api/issues/count", { cache: "no-store" });
        if (!response.ok) return;
        const body = (await response.json()) as { attention?: number };
        if (alive && typeof body.attention === "number") setCount(body.attention);
      } catch {
        // The badge is a convenience; a failed poll just keeps the last number.
      }
    }

    void read();
    const timer = window.setInterval(read, POLL_MS);
    window.addEventListener(ISSUES_CHANGED, read);
    return () => {
      alive = false;
      window.clearInterval(timer);
      window.removeEventListener(ISSUES_CHANGED, read);
    };
  }, []);

  return count;
}
