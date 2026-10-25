"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";

import { ConfirmDialog } from "@/components/confirm-dialog";
import { Button } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";

/**
 * Disable, re-enable, or delete one account.
 *
 * Disabling is the reversible answer and is what the sync hooks enforce. Delete
 * is offered because a PocketBase token is signed rather than looked up, so a
 * disabled user's existing bearer token stays valid until it expires — removing
 * the record is the only thing that ends a session immediately. Both ask for the
 * username typed in; delete says so in its own words.
 */
export function AccountActions({
  id,
  name,
  status,
  role,
}: {
  id: string;
  name: string;
  status: string;
  role: string;
}) {
  const router = useRouter();
  const [pending, setPending] = useState<null | "disable" | "delete">(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function run(action: "disable" | "enable" | "delete") {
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
      <span className="flex gap-2">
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
        <Button
          type="button"
          tone="danger"
          className="min-h-[36px] px-3 text-[13px]"
          disabled={busy}
          onClick={() => setPending("delete")}
        >
          Delete
        </Button>
      </span>
      {error ? (
        <span className="text-right text-[13px] text-danger" role="status">
          {error}
        </span>
      ) : null}

      {pending ? (
        <ConfirmDialog
          title={pending === "delete" ? `Delete ${name}` : `Disable ${name}`}
          detail={
            pending === "delete"
              ? `Deleting removes this account record, and any session it is carrying ends ` +
                `because its token no longer resolves to a record. The panel cannot undo it, ` +
                `and the school's stock, requisitions and movements are not touched.` +
                `${role === "admin" ? " This account is an admin." : ""}`
              : "Suspending stops this account from syncing or pushing on its next call, and " +
                "the app tells them their account is not active. Re-enabling is one click. A " +
                "request already in flight with an older token still completes."
          }
          expect={name}
          confirmLabel={pending === "delete" ? "Delete account" : "Disable account"}
          busy={busy}
          onCancel={() => {
            setPending(null);
            setError("");
          }}
          onConfirm={() => run(pending)}
        />
      ) : null}
    </div>
  );
}
