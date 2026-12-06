"use client";

import { BadgeCheck, LoaderCircle, Zap } from "lucide-react";
import { useState } from "react";

import { Button } from "@/components/ui";

import { useIssueFix } from "./use-issue-fix";

/**
 * Switches a school on with its plan's default seats: one click, no form.
 *
 * Anything unusual (a custom plan or seat count) still goes through the full
 * controls on the Schools page; this is for the common case.
 */
export function QuickActivate({
  schoolId,
  schoolName,
  size = "default",
}: {
  schoolId: string;
  schoolName: string;
  size?: "default" | "compact";
}) {
  const [done, setDone] = useState(false);
  const fix = useIssueFix(() => setDone(true));
  const compact = size === "compact";

  if (done) {
    return (
      <span className="inline-flex items-center gap-1.5 text-[13px] font-semibold text-success" role="status">
        <BadgeCheck size={16} /> Activated
      </span>
    );
  }

  return (
    <span className="inline-flex flex-col items-start gap-1">
      <Button
        type="button"
        tone="primary"
        className={compact ? "min-h-[34px] px-3 text-[13px]" : ""}
        disabled={fix.busy !== null}
        aria-label={`Activate ${schoolName}`}
        onClick={() => void fix.run({ fix: "activate", schoolId })}
      >
        {fix.busy ? <LoaderCircle size={15} className="animate-spin" /> : <Zap size={15} />}
        {fix.busy ? "Activating…" : "Activate"}
      </Button>
      {fix.error ? (
        <span className="max-w-[240px] text-[12px] text-danger" role="alert">
          {fix.error}
        </span>
      ) : null}
    </span>
  );
}
