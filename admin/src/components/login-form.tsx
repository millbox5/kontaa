"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { Button, Field, Input, Notice } from "./ui";

/**
 * The sign-in form. Only a password: the account is fixed by `PB_ADMIN_EMAIL`
 * on the server, so there is nothing else to type and nothing to phish.
 */
export function LoginForm({
  email,
  target,
  notice,
}: {
  email: string;
  target: string;
  notice?: string;
}) {
  const router = useRouter();
  const [password, setPassword] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  async function submit(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError("");
    try {
      const response = await fetch("/api/auth/login", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ password }),
        cache: "no-store",
      });
      const data = (await response.json().catch(() => ({}))) as {
        next?: string;
        error?: string;
      };
      if (!response.ok) {
        setError(data.error ?? `Sign-in failed (${response.status}).`);
        setBusy(false);
        return;
      }
      setPassword("");
      router.replace(target);
      router.refresh();
    } catch {
      setError("The panel could not be reached. Check the server and try again.");
      setBusy(false);
    }
  }

  return (
    <form onSubmit={submit} className="space-y-4 p-6">
      {notice ? <Notice tone="neutral">{notice}</Notice> : null}
      <Field label="Administrator" hint="Set by PB_ADMIN_EMAIL on the server.">
        <Input value={email} readOnly aria-readonly />
      </Field>
      <Field label="Password">
        <Input
          type="password"
          value={password}
          autoFocus
          autoComplete="current-password"
          onChange={(event) => setPassword(event.target.value)}
          required
        />
      </Field>
      {error ? <Notice tone="error">{error}</Notice> : null}
      <Button type="submit" tone="primary" className="w-full" disabled={busy || !password}>
        {busy ? "Signing in…" : "Sign in"}
      </Button>
      <p className="text-[13px] text-ink-faint">
        Sessions last eight hours and are stored sealed on this server only.
      </p>
    </form>
  );
}
