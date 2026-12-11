"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";

import { ConfirmDialog } from "@/components/confirm-dialog";
import { Button } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";

/**
 * One switch: pause/resume a school, or deactivate/reactivate an account.
 * Blocking asks for the school code or the account's email to be typed, so a
 * stray click cannot lock a school out; restoring is one click.
 */
export function AccessSwitch({
  kind,
  target,
  label,
  confirmText,
  school,
  blocked,
}: {
  kind: "school" | "user";
  target: string;
  label: string;
  /** What must be typed to block: the school code or the account's email. */
  confirmText: string;
  school?: string;
  blocked: boolean;
}) {
  const router = useRouter();
  const [asking, setAsking] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [done, setDone] = useState("");

  async function run(active: boolean) {
    setBusy(true);
    setError("");
    setDone("");
    try {
      const action =
        kind === "school" ? (active ? "resume-school" : "pause-school") : active ? "activate-user" : "deactivate-user";
      await api("/api/access", { body: { action, target, label, school } });
      setAsking(false);
      setDone(
        active
          ? "Restored. Locked computers open within 15 seconds, or at once on Check again."
          : "Blocked. Online computers lock within 2 minutes.",
      );
      router.refresh();
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "That did not go through.");
    } finally {
      setBusy(false);
    }
  }

  const blockLabel = kind === "school" ? "Pause school" : "Deactivate";
  const restoreLabel = kind === "school" ? "Resume school" : "Reactivate";

  return (
    <div className="flex flex-col items-end gap-1">
      {blocked ? (
        <Button tone="primary" className="min-h-[34px] px-3 text-[13px]" disabled={busy} onClick={() => run(true)}>
          {busy ? "Restoring…" : restoreLabel}
        </Button>
      ) : (
        <Button tone="danger" className="min-h-[34px] px-3 text-[13px]" disabled={busy} onClick={() => setAsking(true)}>
          {blockLabel}
        </Button>
      )}
      {done ? (
        <span className="max-w-[260px] text-right text-[12.5px] text-success" role="status">
          {done}
        </span>
      ) : null}
      {error ? (
        <span className="max-w-[260px] text-right text-[12.5px] text-danger" role="status">
          {error}
        </span>
      ) : null}
      {asking ? (
        <ConfirmDialog
          title={kind === "school" ? `Pause ${label}` : `Deactivate ${label}`}
          detail={
            kind === "school"
              ? "Every computer of this school locks within two minutes of being online, for every account, and syncing stops. A computer that is offline locks as soon as it reconnects and stays locked offline after that. Data on the computers is kept. Resume is one click."
              : "This person's app locks within two minutes of being online and their syncing stops. Other people at the school are not affected. Data is kept. Reactivate is one click."
          }
          expect={confirmText}
          confirmLabel={blockLabel}
          busy={busy}
          onCancel={() => {
            setAsking(false);
            setError("");
          }}
          onConfirm={() => run(false)}
        />
      ) : null}
    </div>
  );
}
