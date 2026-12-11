"use client";

import { useState, type FormEvent } from "react";

import { Button, Field, Input, Notice } from "./ui";

export function AcceptInviteForm({ challengeId: initialChallengeId }: { challengeId: string }) {
  const [email, setEmail] = useState("");
  const [challengeId, setChallengeId] = useState(initialChallengeId);
  const [code, setCode] = useState("");
  const [password, setPassword] = useState("");
  const [confirm, setConfirm] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [done, setDone] = useState(false);

  async function submit(event: FormEvent) {
    event.preventDefault();
    if (password !== confirm) {
      setError("The passwords do not match.");
      return;
    }
    setBusy(true);
    setError("");
    try {
      const response = await fetch("/api/auth/invite/accept", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ email, challengeId, code, password }),
        cache: "no-store",
      });
      const payload = (await response.json().catch(() => ({}))) as { error?: string };
      if (!response.ok) throw new Error(payload.error ?? "Could not accept this invitation.");
      setDone(true);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Could not accept this invitation.");
    } finally {
      setBusy(false);
    }
  }

  if (done) {
    return (
      <div className="space-y-4 p-6">
        <Notice tone="neutral">Invitation accepted. Sign in with your email and new password.</Notice>
        <a className="text-[13px] font-semibold text-primary hover:underline" href="/login">
          Go to sign in
        </a>
      </div>
    );
  }

  return (
    <form onSubmit={submit} className="space-y-4 p-6">
      <Field label="Invited email">
        <Input type="email" autoComplete="email" value={email} onChange={(event) => setEmail(event.target.value)} required />
      </Field>
      <Field label="Invitation code">
        <Input inputMode="numeric" autoComplete="one-time-code" value={code} onChange={(event) => setCode(event.target.value.replace(/\D/g, "").slice(0, 6))} required />
      </Field>
      <Field label="Invitation reference" hint="Included in the invitation link.">
        <Input value={challengeId} onChange={(event) => setChallengeId(event.target.value)} required />
      </Field>
      <Field label="Choose password" hint="Use at least 12 characters.">
        <Input type="password" autoComplete="new-password" minLength={12} value={password} onChange={(event) => setPassword(event.target.value)} required />
      </Field>
      <Field label="Confirm password">
        <Input type="password" autoComplete="new-password" minLength={12} value={confirm} onChange={(event) => setConfirm(event.target.value)} required />
      </Field>
      {error ? <Notice tone="error">{error}</Notice> : null}
      <Button type="submit" tone="primary" className="w-full" disabled={busy || code.length !== 6}>
        {busy ? "Accepting…" : "Accept invitation"}
      </Button>
    </form>
  );
}
