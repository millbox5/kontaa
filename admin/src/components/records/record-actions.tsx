"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";

import { ConfirmDialog } from "@/components/confirm-dialog";
import { Button } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";

type Pending = null | "remove" | "purge";

/**
 * Remove, restore, or permanently delete one record — from any screen.
 *
 * The three actions are deliberately unequal, because the row they act on is
 * somebody's school data:
 *
 * * **Remove** stamps `deleted_at`. Nothing else changes, no relation is
 *   touched, and the row is restorable — so it asks only for the label typed
 *   in, as every destructive POST in this panel does.
 * * **Restore** clears the tombstone and needs no ceremony.
 * * **Delete permanently** is the one action the server cannot undo. It types
 *   the label, demands a written reason, and the route still refuses it while
 *   any live record points at the row — the blockers come back in the error
 *   and are shown verbatim, so an operator learns what to delete first instead
 *   of meeting PocketBase's opaque relation sentence.
 */
export function RecordActions({
  collection,
  id,
  label,
  removed = false,
  tombstone = true,
}: {
  collection: string;
  id: string;
  label: string;
  /** The row carries a tombstone today — offer Restore instead of Remove. */
  removed?: boolean;
  /** Whether this collection has a `deleted_at` field. */
  tombstone?: boolean;
}) {
  const router = useRouter();
  const [pending, setPending] = useState<Pending>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function run(action: "remove" | "restore" | "purge", note?: string) {
    setBusy(true);
    setError("");
    try {
      await api("/api/records", {
        body: { collection, id, action, confirm: label, note: note ?? "" },
      });
      setPending(null);
      router.refresh();
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "That did not go through.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="flex flex-col items-end gap-1">
      <span className="flex flex-wrap justify-end gap-2">
        {removed ? (
          <Button
            type="button"
            tone="default"
            className="min-h-[36px] px-3 text-[13px]"
            disabled={busy}
            onClick={() => run("restore")}
          >
            Restore
          </Button>
        ) : tombstone ? (
          <Button
            type="button"
            tone="default"
            className="min-h-[36px] px-3 text-[13px]"
            disabled={busy}
            onClick={() => setPending("remove")}
          >
            Remove
          </Button>
        ) : null}
        <Button
          type="button"
          tone="danger"
          className="min-h-[36px] px-3 text-[13px]"
          disabled={busy}
          onClick={() => setPending("purge")}
        >
          {tombstone && !removed ? "Delete permanently" : "Delete"}
        </Button>
      </span>
      {error ? (
        <span className="max-w-[320px] text-right text-[12.5px] leading-snug text-danger" role="status">
          {error}
        </span>
      ) : null}

      {pending ? (
        <ConfirmDialog
          title={pending === "purge" ? `Delete ${label} permanently?` : `Remove ${label}?`}
          detail={
            pending === "purge"
              ? "This is the only action the panel cannot undo: the row leaves PocketBase, and any app " +
                "that pulls will keep its local copy until the sync layer clears it. The server refuses " +
                "the delete while another live record still points at this one — remove those first, " +
                "or use Remove (a reversible tombstone) instead."
              : "Removal is a tombstone: the row stays, every relation stays intact, nothing cascades, " +
                "and the school's apps are told at their next sync. Restore clears it with one click."
          }
          expect={label}
          confirmLabel={pending === "purge" ? "Delete permanently" : "Remove record"}
          tone={pending === "purge" ? "danger" : "primary"}
          note={
            pending === "purge"
              ? { label: "Reason", placeholder: "Why is this row going for good?", minLength: 5 }
              : undefined
          }
          busy={busy}
          onCancel={() => {
            setPending(null);
            setError("");
          }}
          onConfirm={(note) => run(pending, note)}
        />
      ) : null}
    </div>
  );
}
