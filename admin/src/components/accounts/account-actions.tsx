/**
 * Removing an account, in the two modes this panel supports.
 *
 * Disabling is the reversible everyday answer and is what the sync hooks
 * enforce. Removal is a tombstone (`deleted_at`), the same thing the app does
 * when a school deletes a user from inside it, so it propagates to devices and
 * can be restored. Permanent deletion is available too but the server refuses
 * it while any live record — requisitions, approvals, sessions, memberships —
 * still points at the account, which is the production-safe answer to the
 * relation error PocketBase raises by itself.
 */

"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";

import { ConfirmDialog } from "@/components/confirm-dialog";
import { RecordActions } from "@/components/records/record-actions";
import { Button } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";

export function AccountActions({
  id,
  name,
  status,
  role,
  removed = false,
  tombstone = true,
}: {
  id: string;
  name: string;
  status: string;
  role: string;
  removed?: boolean;
  tombstone?: boolean;
}) {
  const router = useRouter();
  const [pending, setPending] = useState<null | "disable">(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function run(action: "disable" | "enable") {
    setBusy(true);
    setError("");
    try {
      await api("/api/accounts", { body: { id, action, confirm: name } });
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
        {status === "active" ? (
          <Button
            type="button"
            tone="default"
            className="min-h-[36px] px-3 text-[13px]"
            disabled={busy}
            onClick={() => setPending("disable")}
          >
            Disable
          </Button>
        ) : (
          <Button
            type="button"
            tone="default"
            className="min-h-[36px] px-3 text-[13px]"
            disabled={busy}
            onClick={() => run("enable")}
          >
            Re-enable
          </Button>
        )}
        <RecordActions
          collection="users"
          id={id}
          label={name}
          removed={removed}
          tombstone={tombstone}
        />
      </span>
      {error ? (
        <span className="text-right text-[13px] text-danger" role="status">
          {error}
        </span>
      ) : null}

      {pending ? (
        <ConfirmDialog
          title={`Disable ${name}`}
          detail={
            "Suspending stops this account from syncing or pushing on its next call, and " +
            "the app tells them their account is not active. Re-enabling is one click. A " +
            "request already in flight with an older token still completes." +
            (role === "admin" ? " This account is an admin." : "")
          }
          expect={name}
          confirmLabel="Disable account"
          tone="primary"
          busy={busy}
          onCancel={() => {
            setPending(null);
            setError("");
          }}
          onConfirm={() => run("disable")}
        />
      ) : null}
    </div>
  );
}
