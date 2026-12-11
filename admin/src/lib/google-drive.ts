export interface GoogleDriveBackup {
  id: string;
  name: string;
  createdTime: string;
  size: string | number;
}

export interface GoogleDriveJob {
  id?: string;
  action?: "backup" | "restore";
  state?: "running" | "succeeded" | "failed";
  startedAt?: string;
  finishedAt?: string;
  backupName?: string;
  name?: string;
  warning?: string;
  error?: string;
  automatic?: boolean;
}

export interface GoogleDriveState {
  configured: boolean;
  configurationError: string;
  driveError?: string;
  databaseConfigured: boolean;
  connected: boolean;
  email: string;
  autoBackup: boolean;
  retentionDays: number;
  lastBackupAt: string;
  lastBackupError: string;
  job: GoogleDriveJob;
}

export interface GoogleDrivePayload {
  status: GoogleDriveState;
  backups: GoogleDriveBackup[];
}
