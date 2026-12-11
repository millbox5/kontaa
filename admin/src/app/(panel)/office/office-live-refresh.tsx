"use client";

import { useEffect } from "react";
import { useRouter } from "next/navigation";

export function OfficeLiveRefresh() {
  const router = useRouter();

  useEffect(() => {
    const timer = window.setInterval(() => router.refresh(), 60_000);
    return () => window.clearInterval(timer);
  }, [router]);

  return <span className="text-[12px] text-ink-faint">Refreshes every minute</span>;
}
