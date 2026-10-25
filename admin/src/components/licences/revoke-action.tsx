"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";

import { ConfirmDialog } from "@/components/confirm-dialog";
import { Button } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";

/**
 * Revokes one registry row.
 *
 * The reason is required and stored: a key that simply says "revoked" tells a
 * caller nothing about why the school's app stopped accepting writes, and that
 * call is the reason this screen exists.
 */
export function RevokeAction({ id, licenceId }: { id: string; licenceId: string }) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function revoke(reason: string) {
    setBusy(true);
    setError("");
    try {
      await api("/api/licences/revoke", { body: { id, reason, confirm: licenceId } });
      setOpen(false);
      router.refresh();
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "The revocation failed.");
      setBusy(false);
    }
  }

  return (
    <>
      <Button type="button" tone="quiet" className="px-0 text-[13px]" onClick={() => setOpen(true)}>
        Revoke
      </Button>
      {open ? (
        <ConfirmDialog
          title="Revoke this licence"
          detail={
            "This marks the key revoked in the registry so support can explain a " +
            "failed activation. The app itself keeps running on its own clock and " +
            "the signature, so a school already offline is not reached by this."
          }
          expect={licenceId}
          confirmLabel="Revoke key"
          note={{
            label: "Reason",
            placeholder: "Term replaced, school closed, key sent to the wrong school…",
            minLength: 3,
          }}
          busy={busy}
          onCancel={() => {
            setOpen(false);
            setError("");
          }}
          onConfirm={(reason) => revoke(String(reason ?? ""))}
        />
      ) : null}
      {error ? (
        <p className="mt-1 text-[13px] text-danger" role="status">
          {error}
        </p>
      ) : null}
    </>
  );
}
