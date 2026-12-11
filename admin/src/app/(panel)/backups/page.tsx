import { GoogleDriveBackups } from "@/components/backups/google-drive-backups";
import { PageHeader } from "@/components/ui";
import { currentAdminAccount } from "@/lib/admin-session";
import { licenceServerConfigured } from "@/lib/env";
import { call } from "@/lib/licence/server";
import type { GoogleDrivePayload } from "@/lib/google-drive";

export default async function BackupsPage({
  searchParams,
}: {
  searchParams?: Promise<{ googleDrive?: string }>;
}) {
  await currentAdminAccount();
  let drive: GoogleDrivePayload | null = null;
  let driveError = "";
  if (licenceServerConfigured()) {
    try {
      drive = await call<GoogleDrivePayload>("/api/v1/admin/google-drive/backups");
    } catch (cause) {
      driveError = cause instanceof Error ? cause.message : "Google Drive backup status is unavailable.";
    }
  } else {
    driveError = "Set LICENCE_SERVER_URL to the Python backend to manage backups.";
  }

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Infrastructure"
        title="Backups"
        description="Create and restore encrypted MySQL backups in Google Drive."
      />
      <GoogleDriveBackups
        initial={drive}
        initialError={driveError}
        callbackResult={(await searchParams)?.googleDrive ?? ""}
      />
    </div>
  );
}
