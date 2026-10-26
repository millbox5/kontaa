"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";

import { ConfirmDialog } from "@/components/confirm-dialog";
import { Button } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";

/**
 * Restore or delete one backup file.
 *
 * A restore replaces the live database for every school with the contents of the
 * zip, and a delete is permanent, so both want the file name typed out. The
 * buttons are separate from the download link on purpose: taking a copy off the
 * server is safe, putting one back is not.
 */
export function BackupActions({ fileKey }: { fileKey: string }) {
  const router = useRouter();
  const [pending, setPending] = useState<null | "restore" | "delete">(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function run(action: "restore" | "delete") {
    setBusy(true);
    setError("");
    try {
      await api("/api/backups", { body: { action, key: fileKey, confirm: fileKey } });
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
        <a
          href={`/api/backups/download?key=${encodeURIComponent(fileKey)}`}
          className="inline-flex min-h-[34px] items-center rounded-[8px] bg-surface-alt px-3 text-[13px] ring-1 ring-line transition-colors hover:ring-primary/60"
        >
          Download
        </a>
        <Button
          type="button"
          tone="default"
          className="min-h-[36px] px-3 text-[13px]"
          disabled={busy}
          onClick={() => setPending("restore")}
        >
          Restore
        </Button>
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
          title={pending === "restore" ? `Restore ${fileKey}` : `Delete ${fileKey}`}
          detail={
            pending === "restore"
              ? "Restoring replaces the live database and every stored file with this " +
                "backup, for all schools at once. Anyone using the app while it runs will " +
                "see their data roll back to the moment the backup was taken. Do it when no " +
                "school is working."
              : "Deleting removes this zip from the server permanently. The panel cannot " +
                "recover it, and PocketBase only keeps the number of backups the host allows."
          }
          expect={fileKey}
          confirmLabel={pending === "restore" ? "Restore over live data" : "Delete backup"}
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
