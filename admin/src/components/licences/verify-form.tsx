"use client";

import { useState, type FormEvent } from "react";

import { Button, Notice } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";

interface VerifyResponse {
  ok: boolean;
  note?: string;
  payload?: Record<string, unknown>;
}

const FACTS: [string, string][] = [
  ["School", "school_name"],
  ["Code", "school_id"],
  ["Plan", "plan"],
  ["Seats", "seats"],
  ["Term", "duration_label"],
  ["Issued", "issued_at"],
  ["Expires", "expires_at"],
  ["Licence id", "licence_id"],
  ["Machine", "machine_id"],
];

/**
 * Checks a key a school is holding, before they type it into the app.
 *
 * Verification is done with the public half the app ships, so this answers the
 * school's actual question — "will this activate?" — rather than "did we sign
 * this?".
 */
export function VerifyForm() {
  const [busy, setBusy] = useState(false);
  const [result, setResult] = useState<VerifyResponse | null>(null);
  const [error, setError] = useState("");

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    setError("");
    const form = new FormData(event.currentTarget);
    try {
      setResult(await api<VerifyResponse>("/api/licences/verify", { body: { key: String(form.get("key") ?? "") } }));
    } catch (cause) {
      setResult(null);
      setError(cause instanceof ApiError ? cause.message : "The key could not be checked.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="space-y-4">
      <form onSubmit={submit} className="space-y-3">
        <textarea
          name="key"
          rows={3}
          required
          spellCheck={false}
          placeholder="Paste a licence key here"
          className="w-full rounded-[10px] bg-inset p-3 text-ink ring-1 ring-line outline-none focus:ring-2 focus:ring-primary/70 font-mono text-[13px]"
        />
        <Button type="submit" tone="default" disabled={busy}>
          {busy ? "Checking…" : "Check this key"}
        </Button>
      </form>

      {error ? <Notice tone="error">{error}</Notice> : null}

      {result ? (
        result.ok ? (
          <div className="space-y-3">
            <Notice tone="ok">
              {result.note ?? "This key is signed by your system and the app will accept it."}
            </Notice>
            <dl className="grid gap-x-6 sm:grid-cols-2">
              {FACTS.map(([label, field]) => {
                const value = result.payload?.[field];
                if (value === undefined || value === null || value === "") return null;
                return (
                  <div key={label} className="flex justify-between gap-4 border-b border-line py-1">
                    <dt className="text-[13px] uppercase tracking-wide text-ink-soft">{label}</dt>
                    <dd className="text-right text-[15px]">{String(value)}</dd>
                  </div>
                );
              })}
            </dl>
          </div>
        ) : (
          <Notice tone="error">{result.note ?? "This key will not activate."}</Notice>
        )
      ) : null}
    </div>
  );
}
