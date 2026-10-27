"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";

import { ConfirmDialog } from "@/components/confirm-dialog";
import { Button, Notice } from "@/components/ui";
import { ApiError, api } from "@/lib/api-client";
import { TRUNCATE_CONFIRMATION, type TruncateOutcome } from "@/lib/system-shared";

/**
 * The button that empties both stores.
 *
 * The dialog asks for the exact phrase the route insists on and a written
 * reason, which becomes the first row of the audit trail the wipe creates.
 * Nothing here is recoverable from the panel, so the warning above the button
 * says to take a backup first rather than leaving that to the confirmation text.
 */
export function TruncatePanel() {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [outcome, setOutcome] = useState<TruncateOutcome | null>(null);

  async function run(note?: string) {
    setBusy(true);
    setError("");
    try {
      const result = await api<TruncateOutcome>("/api/system/truncate", {
        body: { confirm: TRUNCATE_CONFIRMATION, note },
      });
      setOutcome(result);
      setOpen(false);
      router.refresh();
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "The wipe did not go through.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="space-y-4">
      <div className="rounded-[12px] bg-danger/10 px-4 py-3 text-[13.5px] text-danger ring-1 ring-danger/20">
        This cannot be undone from the panel. Take a whole-instance backup first if
        there is any chance you will want this data again.
      </div>

      {error ? <Notice tone="error">{error}</Notice> : null}
      {outcome ? <Notice tone="ok">{summary(outcome)}</Notice> : null}

      <div className="flex flex-wrap items-center gap-3">
        <Button type="button" tone="danger" disabled={busy} onClick={() => setOpen(true)}>
          {busy ? "Working…" : "Erase all system data"}
        </Button>
        <span className="text-[12.5px] text-ink-faint">
          You will type <span className="font-mono text-ink-soft">{TRUNCATE_CONFIRMATION}</span>{" "}
          and a reason.
        </span>
      </div>

      {open ? (
        <ConfirmDialog
          title="Erase all system data"
          detail={
            "Every school, app user, sign-in session and synced record (items, " +
            "departments, approvals, stores, requisitions, stock takes, movements, " +
            "devices), licence, licence code, payment and coupon is deleted from " +
            "PocketBase and, when configured, the licensing server. The panel's " +
            "audit trail is cleared too. Superusers, backups, app releases and " +
            "plans stay."
          }
          expect={TRUNCATE_CONFIRMATION}
          confirmLabel="Erase everything"
          busy={busy}
          note={{
            label: "Why are you clearing this data?",
            placeholder: "e.g. removing demo records before go-live",
            minLength: 5,
          }}
          onCancel={() => setOpen(false)}
          onConfirm={run}
        />
      ) : null}
    </div>
  );
}

function summary(outcome: TruncateOutcome): string {
  const removed = outcome.collections.reduce((sum, row) => sum + row.deleted, 0);
  const collections = outcome.collections.filter((row) => row.deleted > 0).length;
  const base =
    `Removed ${removed.toLocaleString()} records from ${collections} ` +
    `${collections === 1 ? "collection" : "collections"}`;
  if (!outcome.server) {
    return `${base}. The licensing server is not configured, so nothing was sent there.`;
  }
  const server = Object.values(outcome.server).reduce((sum, count) => sum + count, 0);
  return `${base} and ${server.toLocaleString()} rows from the licensing server.`;
}
