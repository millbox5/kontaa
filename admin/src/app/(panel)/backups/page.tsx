import { BackupActions } from "@/components/backups/backup-actions";
import { CreateBackupForm } from "@/components/backups/create-backup-form";
import { GoogleDriveBackups } from "@/components/backups/google-drive-backups";
import { Cell, Empty, Panel, Row, Table } from "@/components/ui";
import { currentAdmin } from "@/lib/current-admin";
import { formatSize, listBackups } from "@/lib/backups";
import { licenceServerConfigured } from "@/lib/env";
import { call } from "@/lib/licence/server";
import type { GoogleDrivePayload } from "@/lib/google-drive";
import { formatMoment, moment, text } from "@/lib/records";
import { recentActions } from "@/lib/registry";
import { listSchools } from "@/lib/schools";

/**
 * The available backup and export paths, on one page, because they answer
 * different recovery questions.
 *
 * PocketBase's own zip is the whole instance — fast, complete, and the thing to
 * reach for before an upgrade. A per-school export is JSON the panel reads back
 * through the same walk it writes, which is what you hand a school or compare
 * against their dashboard. Neither replaces the other: only the zip restores.
 */
export default async function BackupsPage({
  searchParams,
}: {
  searchParams?: Promise<{ googleDrive?: string }>;
}) {
  const { pb } = await currentAdmin();
  const [files, schools, actions] = await Promise.all([
    listBackups(pb).catch(() => []),
    listSchools(pb),
    recentActions(pb, 15).catch(() => []),
  ]);
  let drive: GoogleDrivePayload | null = null;
  let driveError = "";
  if (licenceServerConfigured()) {
    try {
      drive = await call<GoogleDrivePayload>("/api/v1/admin/google-drive/backups");
    } catch (cause) {
      driveError = cause instanceof Error ? cause.message : "Google Drive backup status is unavailable.";
    }
  } else {
    driveError = "Set LICENCE_SERVER_URL and LICENCE_ADMIN_TOKEN to use managed Google Drive backups.";
  }
  const callbackResult = (await searchParams)?.googleDrive ?? "";

  return (
    <div className="space-y-6">
      <header>
        <h1 className="text-[28px] font-bold leading-tight text-ink">Backups</h1>
        <p className="mt-1.5 max-w-3xl text-[14px] text-ink-soft">
          Encrypted cloud system backups, PocketBase archives, per-school exports,
          and the record of what this panel has changed.
        </p>
      </header>

      <GoogleDriveBackups
        initial={drive}
        initialError={driveError}
        callbackResult={callbackResult}
      />

      <Panel
        title="Whole instance"
        description="A zip of the database and every stored file, all schools together. Restoring one rolls everybody back, so keep it for the moment no school is working."
      >
        <div className="space-y-4">
          <CreateBackupForm />
          {files.length === 0 ? (
            <Empty>
              No archives on the server yet. Where they are kept, and how many are
              kept, is a PocketBase host setting.
            </Empty>
          ) : (
            <Table head={["File", "Size", "Taken", ""]}>
              {files.map((file) => (
                <Row key={file.key}>
                  <Cell className="font-mono text-[13px]">{file.key}</Cell>
                  <Cell>{formatSize(file.size)}</Cell>
                  <Cell className="text-[13px]">{formatMoment(file.modified)}</Cell>
                  <Cell>
                    <BackupActions fileKey={file.key} />
                  </Cell>
                </Row>
              ))}
            </Table>
          )}
        </div>
      </Panel>

      <Panel
        title="One school"
        description="Every row in every synced collection, in the order a restore can apply it. Use this to give a school their data back, or to check an export against what their app shows."
      >
        {schools.length === 0 ? (
          <Empty>No schools to export yet.</Empty>
        ) : (
          <Table head={["School", "Code", "Export"]}>
            {schools.map((school) => {
              const code = text(school, "code") || school.id;
              return (
                <Row key={school.id}>
                  <Cell>{text(school, "name") || "—"}</Cell>
                  <Cell className="font-mono text-[13px]">{code}</Cell>
                  <Cell>
                    <a
                      href={`/api/export/school?school=${encodeURIComponent(code)}`}
                      className="text-[13px] text-primary hover:underline"
                    >
                      Download JSON
                    </a>
                  </Cell>
                </Row>
              );
            })}
          </Table>
        )}
      </Panel>

      <Panel
        title="Recent panel actions"
        description="Issued and revoked keys, accounts disabled or deleted, backups taken, restored and removed. Every entry names the operator who did it."
      >
        {actions.length === 0 ? (
          <Empty>Nothing has been done through this panel yet.</Empty>
        ) : (
          <Table head={["When", "Operator", "Action", "Target", "School", "Note"]}>
            {actions.map((action) => (
              <Row key={action.id}>
                <Cell className="text-[13px]">{moment(action, "created")}</Cell>
                <Cell className="text-[13px]">{text(action, "actor")}</Cell>
                <Cell className="text-[13px]">{text(action, "action")}</Cell>
                <Cell className="font-mono text-[13px]">{text(action, "target")}</Cell>
                <Cell className="text-[13px]">{text(action, "school") || "—"}</Cell>
                <Cell className="text-[13px] text-ink-soft">{text(action, "note")}</Cell>
              </Row>
            ))}
          </Table>
        )}
      </Panel>
    </div>
  );
}
