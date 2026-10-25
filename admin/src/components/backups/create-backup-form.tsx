"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { Button, Field, Input, Notice } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";

/**
 * Starts a whole-instance backup.
 *
 * PocketBase writes a zip of the database plus every stored file — all schools
 * at once. The name is optional because the useful default is a timestamp, and
 * an operator pressing a button in a hurry should not have to invent one.
 */
export function CreateBackupForm() {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [done, setDone] = useState("");

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    setError("");
    setDone("");
    const form = new FormData(event.currentTarget);
    try {
      const result = await api<{ key: string }>("/api/backups", {
        body: { action: "create", name: String(form.get("name") ?? "") },
      });
      setDone(result.key);
      router.refresh();
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "The backup did not start.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <form onSubmit={submit} className="flex flex-wrap items-end gap-3">
      <div className="min-w-[16rem] flex-1">
        <Field
          label="Backup name"
          hint="Letters, digits, dot, dash and underscore. .zip is added if you leave it off."
        >
          <Input name="name" placeholder="leave blank for a timestamped name" spellCheck={false} />
        </Field>
      </div>
      <Button type="submit" tone="primary" disabled={busy}>
        {busy ? "Running…" : "Back up now"}
      </Button>
      {done ? <Notice tone="ok">{done} is on the server.</Notice> : null}
      {error ? <Notice tone="error">{error}</Notice> : null}
    </form>
  );
}
