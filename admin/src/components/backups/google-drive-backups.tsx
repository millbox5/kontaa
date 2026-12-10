"use client";

import { useCallback, useEffect, useState, type ReactNode } from "react";
import { CheckCircle2, CloudUpload, HardDriveDownload, RefreshCw, ShieldCheck } from "lucide-react";

import { ConfirmDialog } from "@/components/confirm-dialog";
import { GoogleDriveLogo } from "@/components/google-drive-logo";
import { Button, Notice, Panel } from "@/components/ui";
import { api } from "@/lib/api-client";
import { formatMoment } from "@/lib/records";
import type { GoogleDriveBackup, GoogleDrivePayload, GoogleDriveState } from "@/lib/google-drive";
import { formatSize } from "@/lib/backups";

function messageOf(cause: unknown, fallback: string): string {
  return cause instanceof Error ? cause.message : fallback;
}

export function GoogleDriveBackups({
  initial,
  initialError = "",
  callbackResult = "",
}: {
  initial: GoogleDrivePayload | null;
  initialError?: string;
  callbackResult?: string;
}) {
  const [payload, setPayload] = useState(initial);
  const [error, setError] = useState(initialError);
  const [notice, setNotice] = useState(
    callbackResult === "connected"
      ? "Google Drive is connected."
      : callbackResult === "error"
        ? "Google Drive authorization did not complete. Check the Google account and OAuth configuration, then try again."
        : "",
  );
  const [noticeIsError, setNoticeIsError] = useState(callbackResult === "error");
  const [busy, setBusy] = useState(false);
  const [restoreTarget, setRestoreTarget] = useState<GoogleDriveBackup | null>(null);

  const state = payload?.status;
  const jobRunning = state?.job.state === "running";

  const refresh = useCallback(async () => {
    const next = await api<GoogleDrivePayload>("/api/google-drive");
    setPayload(next);
    setError("");
  }, []);

  useEffect(() => {
    if (!jobRunning) return;
    const timer = window.setInterval(() => {
      void refresh().catch((cause) => setError(messageOf(cause, "Could not check the backup status.")));
    }, 3500);
    return () => window.clearInterval(timer);
  }, [jobRunning, refresh]);

  async function connect() {
    setBusy(true);
    setError("");
    try {
      const result = await api<{ url: string }>("/api/google-drive", {
        body: { action: "connect" },
      });
      window.location.assign(result.url);
    } catch (cause) {
      setError(messageOf(cause, "Google Drive could not be connected."));
      setBusy(false);
    }
  }

  async function disconnect() {
    if (!window.confirm("Disconnect Google Drive? Automatic backups will be turned off.")) return;
    setBusy(true);
    setError("");
    try {
      await api("/api/google-drive", { method: "DELETE" });
      await refresh();
      setNotice("Google Drive has been disconnected. Existing Drive backups were not deleted.");
      setNoticeIsError(false);
    } catch (cause) {
      setError(messageOf(cause, "Google Drive could not be disconnected."));
    } finally {
      setBusy(false);
    }
  }

  async function startBackup() {
    setBusy(true);
    setError("");
    setNotice("");
    try {
      const result = await api<{ job: GoogleDriveState["job"] }>("/api/google-drive", {
        body: { action: "backup" },
      });
      setPayload((current) => current ? { ...current, status: { ...current.status, job: result.job } } : current);
      setNotice("Full system backup started. This page will show its result when it finishes.");
      setNoticeIsError(false);
    } catch (cause) {
      setError(messageOf(cause, "The system backup could not be started."));
    } finally {
      setBusy(false);
    }
  }

  async function setAutomatic(enabled: boolean, retentionDays: number) {
    setBusy(true);
    setError("");
    try {
      const result = await api<{ status: GoogleDriveState }>("/api/google-drive", {
        body: { action: "auto", enabled, retentionDays },
      });
      setPayload((current) => current ? { ...current, status: result.status } : current);
      setNotice(enabled
        ? "Automatic full-system backups are enabled for 02:00 UTC each day."
        : "Automatic full-system backups are disabled.");
      setNoticeIsError(false);
    } catch (cause) {
      setError(messageOf(cause, "The automatic backup setting could not be saved."));
    } finally {
      setBusy(false);
    }
  }

  async function restore(backup: GoogleDriveBackup) {
    setBusy(true);
    setError("");
    setNotice("");
    try {
      const result = await api<{ job: GoogleDriveState["job"] }>("/api/google-drive", {
        body: { action: "restore", backupId: backup.id, confirmName: backup.name },
      });
      setPayload((current) => current ? { ...current, status: { ...current.status, job: result.job } } : current);
      setRestoreTarget(null);
      setNotice("Restore started. The system first saves a safety backup to Drive.");
      setNoticeIsError(false);
    } catch (cause) {
      setError(messageOf(cause, "The system restore could not be started."));
    } finally {
      setBusy(false);
    }
  }

  return (
    <Panel
      title="Google Drive system backup"
      description="Encrypted backups of the Python backend database, backend files and published releases."
      actions={
        <div className="flex items-center gap-2">
          <GoogleDriveLogo className="size-7" />
          <span className={`rounded-full px-3 py-1 text-[12px] font-semibold ${state?.connected ? "bg-success/12 text-success" : "bg-surface-alt text-ink-soft"}`}>
            {state?.connected ? "Connected" : "Not connected"}
          </span>
        </div>
      }
    >
      <div className="space-y-4">
        <div className="grid gap-3 md:grid-cols-3">
          <Info icon={<HardDriveDownload size={17} />} title="Full coverage">
            Python backend MySQL tables, backend data volumes and app releases in one restore point.
          </Info>
          <Info icon={<ShieldCheck size={17} />} title="Encrypted before upload">
            Backup archives use AES-256-GCM encryption. The encryption key stays in the backend environment, not Drive.
          </Info>
          <Info icon={<RefreshCw size={17} />} title="Safe restore">
            Restores require typing the exact filename and automatically save a pre-restore safety copy first.
          </Info>
        </div>

        {state?.configurationError ? (
          <Notice tone="neutral">
            {state.configurationError} Configure the Google Drive OAuth client and backup encryption key on the backend, then reload this page.
          </Notice>
        ) : null}
        {state?.driveError ? <Notice tone="error">{state.driveError} Try reconnecting the Google account.</Notice> : null}
        {state && !state.databaseConfigured ? (
          <Notice tone="error">
            Full system backups need the Python backend MySQL database. Configure the backend database connection, then reload this page.
          </Notice>
        ) : null}
        {error ? <Notice tone="error">{error}</Notice> : null}
        {notice ? <Notice tone={noticeIsError ? "error" : "ok"}>{notice}</Notice> : null}
        {state?.lastBackupError ? <Notice tone="error">Last automatic or manual backup failed: {state.lastBackupError}</Notice> : null}
        <Notice tone="neutral">
          MySQL is snapshotted consistently; backend data and release files are captured afterward. Pause school writes during a backup for the closest point-in-time snapshot, and always pause them before restoring.
        </Notice>

        {state?.connected ? (
          <div className="flex flex-wrap items-center justify-between gap-3 rounded-xl bg-surface-alt/60 p-4 ring-1 ring-line/70">
            <div className="flex items-center gap-2 text-[13px] text-ink">
              <CheckCircle2 size={17} className="text-success" />
              Connected to <strong>{state.email || "Google account"}</strong>
            </div>
            <div className="flex flex-wrap gap-2">
              <Button type="button" tone="primary" onClick={() => void startBackup()} disabled={busy || jobRunning || !state.databaseConfigured}>
                <CloudUpload size={16} />
                {jobRunning ? (state.job.action === "restore" ? "Restore running…" : "Backup running…") : "Back up system now"}
              </Button>
              <Button type="button" tone="quiet" onClick={() => void disconnect()} disabled={busy || jobRunning}>
                Disconnect
              </Button>
              <Button type="button" tone="quiet" onClick={() => void connect()} disabled={busy || jobRunning}>
                Reconnect Google
              </Button>
            </div>
          </div>
        ) : (
          <div className="flex flex-wrap items-center justify-between gap-3 rounded-xl bg-surface-alt/60 p-4 ring-1 ring-line/70">
            <p className="max-w-2xl text-[13px] leading-relaxed text-ink-soft">
              Authorize the Google account where Kontaa should store encrypted system backups. Access is limited to files created by this app.
            </p>
            <Button type="button" tone="primary" onClick={() => void connect()} disabled={busy || !state?.configured}>
              <GoogleDriveLogo className="size-4" />
              {busy ? "Opening Google…" : "Connect Google Drive"}
            </Button>
          </div>
        )}

        {state?.connected ? (
          <div className="flex flex-wrap items-center gap-4 rounded-xl border border-line p-4">
            <label className="inline-flex items-center gap-2 text-[13px] font-semibold text-ink">
              <input
                type="checkbox"
                checked={state.autoBackup}
                disabled={busy || jobRunning || !state.databaseConfigured}
                onChange={(event) => void setAutomatic(event.target.checked, state.retentionDays)}
                className="size-4 accent-primary"
              />
              Automatic daily backup (02:00 UTC)
            </label>
            <label className="flex items-center gap-2 text-[12px] text-ink-soft">
              Keep backups for
              <select
                value={state.retentionDays}
                disabled={busy || jobRunning}
                onChange={(event) => void setAutomatic(state.autoBackup, Number(event.target.value))}
                className="rounded-md bg-inset px-2 py-1.5 text-ink ring-1 ring-line"
              >
                {[7, 14, 30, 60, 90, 180, 365].map((days) => <option key={days} value={days}>{days} days</option>)}
              </select>
            </label>
            {state.lastBackupAt ? <span className="text-[12px] text-ink-faint">Last backup: {formatMoment(state.lastBackupAt)}</span> : null}
          </div>
        ) : null}

        {state?.job.state === "running" ? (
          <div role="status" className="rounded-lg bg-primary/8 px-4 py-3 text-[13px] text-ink-soft">
            {state.job.action === "restore" ? "Restoring the full system. Keep this page open; large databases can take several minutes." : "Preparing the full-system archive and uploading it to Drive…"}
          </div>
        ) : null}
        {state?.job.state === "succeeded" ? (
          <Notice tone="ok">
            {state.job.action === "restore"
              ? `Restore completed for ${state.job.name ?? state.job.backupName ?? "the selected backup"}.`
              : `Full system backup saved as ${state.job.name ?? "a new Drive file"}.`}
          </Notice>
        ) : null}
        {state?.job.state === "succeeded" && state.job.warning ? (
          <Notice tone="neutral">{state.job.warning}</Notice>
        ) : null}
        {state?.job.state === "failed" ? <Notice tone="error">{state.job.error || "The system backup operation failed."}</Notice> : null}

        <div className="overflow-x-auto rounded-lg ring-1 ring-line">
          <table className="w-full text-left text-[13px]">
            <thead className="bg-surface-alt text-[11px] uppercase tracking-wide text-ink-faint">
              <tr><th className="px-3 py-2.5">Drive backup</th><th className="px-3 py-2.5">Created</th><th className="px-3 py-2.5">Size</th><th className="px-3 py-2.5">Restore</th></tr>
            </thead>
            <tbody className="divide-y divide-line">
              {payload?.backups.map((backup) => (
                <tr key={backup.id}>
                  <td className="max-w-[22rem] break-all px-3 py-3 font-mono text-[12px]">{backup.name}</td>
                  <td className="whitespace-nowrap px-3 py-3 text-ink-soft">{formatMoment(backup.createdTime)}</td>
                  <td className="whitespace-nowrap px-3 py-3 text-ink-soft">{formatSize(Number(backup.size))}</td>
                  <td className="px-3 py-3">
                    <Button type="button" tone="default" className="min-h-8 px-3 text-[12px]" disabled={busy || jobRunning || !state?.databaseConfigured} onClick={() => setRestoreTarget(backup)}>Restore</Button>
                  </td>
                </tr>
              ))}
              {!payload?.backups.length ? (
                <tr><td colSpan={4} className="px-3 py-5 text-center text-ink-faint">{state?.connected ? "No Drive backups found yet." : "Connect Google Drive to see and create backups."}</td></tr>
              ) : null}
            </tbody>
          </table>
        </div>
        {restoreTarget ? (
          <ConfirmDialog
            title="Restore the complete system?"
            detail={
              "This replaces Python backend MySQL data, backend data files and published releases. MySQL rows are restored into the currently deployed compatible schema; application code and migrations are not rolled back. Older backups may contain PocketBase data, which is not restored by the Python backend. Pause school activity first. A safety backup of the current system is saved to Drive before restoration; keep the backend running and do not close this page until the job finishes."
            }
            expect={restoreTarget.name}
            confirmLabel="Restore all system data"
            busy={busy}
            onCancel={() => setRestoreTarget(null)}
            onConfirm={() => void restore(restoreTarget)}
          />
        ) : null}
      </div>
    </Panel>
  );
}

function Info({ icon, title, children }: { icon: ReactNode; title: string; children: ReactNode }) {
  return (
    <div className="rounded-xl bg-surface-alt/60 p-4 ring-1 ring-line/70">
      <div className="flex items-center gap-2 text-primary">{icon}<h3 className="text-[13px] font-bold text-ink">{title}</h3></div>
      <p className="mt-2 text-[12px] leading-relaxed text-ink-soft">{children}</p>
    </div>
  );
}
