"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";

import { Button, Field, Input, Notice, Pill } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";
import { formatMoment } from "@/lib/records";
import type { PlayCredentialField, PlayCredentialState } from "@/lib/play/server";

function readFile(file: File): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onerror = () => reject(new Error(`Could not read "${file.name}".`));
    reader.onload = () => {
      const bytes = new Uint8Array(reader.result as ArrayBuffer);
      let binary = "";
      for (let offset = 0; offset < bytes.length; offset += 8192) {
        binary += String.fromCharCode(...bytes.subarray(offset, offset + 8192));
      }
      resolve(btoa(binary));
    };
    reader.readAsArrayBuffer(file);
  });
}

/**
 * OAuth connection for Play and one-time entry for the Android upload keystore.
 *
 * Every box is write-only: values are encrypted in transit to the licensing
 * server, then again for GitHub, and stored as Actions secrets that cannot be
 * read back. A filled row therefore shows only "set <when>" — replacing a
 * credential means entering it again, which is exactly how secret stores work.
 */
export function PlayCredentialsForm({
  initial,
  repo,
  enabled,
}: {
  initial: PlayCredentialState[];
  repo: string;
  enabled: boolean;
}) {
  const router = useRouter();
  const [states, setStates] = useState<PlayCredentialState[]>(initial);
  const [values, setValues] = useState<Partial<Record<PlayCredentialField, string>>>({});
  const [files, setFiles] = useState<Partial<Record<PlayCredentialField, string>>>({});
  const [busy, setBusy] = useState(false);
  const [connecting, setConnecting] = useState(false);
  const [error, setError] = useState("");
  const [done, setDone] = useState("");

  const byField = new Map(states.map((state) => [state.field, state]));

  function setField(field: PlayCredentialField, value: string) {
    setValues((current) => ({ ...current, [field]: value }));
    setError("");
    setDone("");
  }

  async function chooseFile(field: PlayCredentialField, file: File | undefined) {
    if (!file) return;
    try {
      const content = await readFile(file);
      setField(field, content);
      setFiles((current) => ({ ...current, [field]: `${file.name} (${Math.max(1, Math.round(file.size / 1024))} KB)` }));
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "That file could not be read.");
    }
  }

  async function submit() {
    const payload = Object.fromEntries(
      Object.entries(values).filter(([, value]) => value && value.trim() !== ""),
    );
    if (!Object.keys(payload).length) {
      setError("Type or choose a file first — empty fields are left untouched.");
      return;
    }
    setBusy(true);
    setError("");
    setDone("");
    try {
      const status = await api<{ credentials: PlayCredentialState[] }>("/api/play/credentials", {
        body: payload,
      });
      setStates(status.credentials);
      setValues({});
      setFiles({});
      setDone(
        `Saved to ${repo}. GitHub keeps secrets write-only — this panel cannot show them back, ` +
          "so keep your own copy of the key file and keystore.",
      );
      router.refresh();
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "The credentials could not be saved.");
    } finally {
      setBusy(false);
    }
  }

  async function connectGoogle() {
    setConnecting(true);
    setError("");
    setDone("");
    try {
      const result = await api<{ url: string }>("/api/play/connect", { body: {} });
      window.location.assign(result.url);
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "Google Play could not be connected.");
      setConnecting(false);
    }
  }

  const state = (field: PlayCredentialField) => byField.get(field);
  const setStatus = (field: PlayCredentialField) => {
    const current = state(field);
    if (!current) return "unknown";
    return current.present ? `set ${formatMoment(current.updatedAt ?? "")}` : "not set";
  };

  return (
    <div className="space-y-4">
      <Notice tone="neutral">
        Connect the Google account that has access to this app in Play Console. The refresh token
        is encrypted into GitHub Actions secrets and cannot be read back. The Android upload
        keystore remains a separate one-time setup below.
      </Notice>

      <div className="space-y-4">
        <div className="flex flex-wrap items-center gap-3">
          <Button
            type="button"
            tone="primary"
            onClick={() => void connectGoogle()}
            disabled={connecting || busy || !enabled}
          >
            {connecting ? "Opening Google…" : "Connect Google Play"}
          </Button>
          <Pill tone={state("oauth_credentials_json")?.present ? "active" : "pending"}>
            {state("oauth_credentials_json")?.present ? "Google account connected" : "not connected"}
          </Pill>
          {state("oauth_credentials_json")?.present ? (
            <span className="text-[12.5px] text-ink-faint">
              Connected {formatMoment(state("oauth_credentials_json")?.updatedAt ?? "")}
            </span>
          ) : null}
        </div>

        <Field label="Upload keystore" hint={`${setStatus("keystore_base64")} — the .jks file; it is base64-encoded here`}>
          <div className="space-y-2">
            <input
              type="file"
              accept=".jks,.keystore,application/octet-stream"
              disabled={busy}
              onChange={(e) => void chooseFile("keystore_base64", e.target.files?.[0])}
              className="block text-[13px] text-ink-soft file:mr-3 file:rounded-[8px] file:border-0 file:bg-surface-alt file:px-3 file:py-1.5 file:text-[13px] file:text-ink"
            />
            {files.keystore_base64 ? (
              <p className="text-[12.5px] text-ink-faint">Ready to save: {files.keystore_base64}</p>
            ) : null}
          </div>
        </Field>

        <div className="grid gap-4 sm:grid-cols-3">
          <Field label="Keystore password" hint={setStatus("keystore_password")}>
            <Input
              type="password"
              value={values.keystore_password ?? ""}
              onChange={(e) => setField("keystore_password", e.target.value)}
              disabled={busy}
              autoComplete="new-password"
            />
          </Field>
          <Field
            label="Key alias"
            hint={`${setStatus("key_alias")} — must exactly match the alias inside the uploaded keystore`}
          >
            <Input
              value={values.key_alias ?? ""}
              onChange={(e) => setField("key_alias", e.target.value)}
              disabled={busy}
              placeholder="kontaa-upload"
            />
          </Field>
          <Field label="Key password" hint={setStatus("key_password")}>
            <Input
              type="password"
              value={values.key_password ?? ""}
              onChange={(e) => setField("key_password", e.target.value)}
              disabled={busy}
              autoComplete="new-password"
            />
          </Field>
        </div>
      </div>

      {error ? <Notice tone="error">{error}</Notice> : null}
      {done ? <Notice tone="ok">{done}</Notice> : null}

      <div className="flex items-center gap-3">
        <Button type="button" tone="primary" onClick={() => void submit()} disabled={busy || connecting || !enabled}>
          {busy ? "Saving…" : "Save signing credentials"}
        </Button>
        {states.some((s) => s.field !== "service_account_json" && s.present) ? (
          <Pill tone="active">
            {states.filter((s) => s.field !== "service_account_json" && s.present).length} of{" "}
            {states.filter((s) => s.field !== "service_account_json").length} set
          </Pill>
        ) : (
          <Pill tone="pending">signing key not configured</Pill>
        )}
      </div>
    </div>
  );
}
