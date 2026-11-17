"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";

import { Button, Field, Input, Notice, Pill, Textarea } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";
import { formatMoment } from "@/lib/records";
import type { PlayCredentialField, PlayCredentialState } from "@/lib/play/server";

function readFile(file: File): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onerror = () => reject(new Error(`Could not read "${file.name}".`));
    if (file.type === "application/json" || file.name.endsWith(".json")) {
      reader.onload = () => resolve(String(reader.result ?? ""));
      reader.readAsText(file);
    } else {
      reader.onload = () => {
        const bytes = new Uint8Array(reader.result as ArrayBuffer);
        let binary = "";
        for (let offset = 0; offset < bytes.length; offset += 8192) {
          binary += String.fromCharCode(...bytes.subarray(offset, offset + 8192));
        }
        resolve(btoa(binary));
      };
      reader.readAsArrayBuffer(file);
    }
  });
}

/**
 * One-time entry for the Play service account and the upload keystore.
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

  const state = (field: PlayCredentialField) => byField.get(field);
  const setStatus = (field: PlayCredentialField) => {
    const current = state(field);
    if (!current) return "unknown";
    return current.present ? `set ${formatMoment(current.updatedAt ?? "")}` : "not set";
  };

  return (
    <div className="space-y-4">
      <Notice tone="neutral">
        These are the secrets the publish workflow reads from GitHub Actions. Filling a row here
        replaces that secret on <span className="font-mono">{repo || "the repository"}</span> —
        encrypted, write-only, never shown again. Leave a row empty to keep what is already set.
      </Notice>

      <div className="space-y-4">
        <Field
          label="Play service account key"
          hint={`${setStatus("service_account_json")} — the JSON key from Google Cloud, uploaded or pasted`}
        >
          <div className="space-y-2">
            <input
              type="file"
              accept="application/json,.json"
              disabled={busy}
              onChange={(e) => void chooseFile("service_account_json", e.target.files?.[0])}
              className="block text-[13px] text-ink-soft file:mr-3 file:rounded-[8px] file:border-0 file:bg-surface-alt file:px-3 file:py-1.5 file:text-[13px] file:text-ink"
            />
            {files.service_account_json ? (
              <p className="text-[12.5px] text-ink-faint">Ready to save: {files.service_account_json}</p>
            ) : (
              <Textarea
                value={values.service_account_json ?? ""}
                onChange={(e) => setField("service_account_json", e.target.value)}
                rows={3}
                disabled={busy}
                placeholder='{"type": "service_account", "client_email": …, "private_key": …}'
                className="font-mono text-[12.5px]"
              />
            )}
          </div>
        </Field>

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
          <Field label="Key alias" hint={setStatus("key_alias")}>
            <Input
              value={values.key_alias ?? ""}
              onChange={(e) => setField("key_alias", e.target.value)}
              disabled={busy}
              placeholder="kontaa"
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
        <Button type="button" tone="primary" onClick={() => void submit()} disabled={busy || !enabled}>
          {busy ? "Saving…" : "Save credentials to GitHub"}
        </Button>
        {states.some((s) => s.present) ? (
          <Pill tone="active">{states.filter((s) => s.present).length} of {states.length} set</Pill>
        ) : (
          <Pill tone="pending">no credentials yet</Pill>
        )}
      </div>
    </div>
  );
}
