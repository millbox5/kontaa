"use client";

import { useState, type FormEvent } from "react";

import { Button, Field, Input, Notice } from "./ui";

const OWNER_EMAIL = "tuyishimireemmanuel24@gmail.com";

export function OwnerSetupForm() {
  const [challengeId, setChallengeId] = useState("");
  const [code, setCode] = useState("");
  const [password, setPassword] = useState("");
  const [confirm, setConfirm] = useState("");
  const [started, setStarted] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");

  async function requestCode(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError("");
    try {
      const response = await fetch("/api/auth/setup/request", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ email: OWNER_EMAIL }),
        cache: "no-store",
      });
      const data = (await response.json().catch(() => ({}))) as {
        challengeId?: string;
        devCode?: string;
        error?: string;
      };
      if (!response.ok) throw new Error(data.error ?? "Could not request owner setup.");
      if (data.challengeId) {
        setChallengeId(data.challengeId);
        if (data.devCode) setCode(data.devCode);
        setStarted(true);
        setMessage("A one-time setup code has been sent to the owner email.");
      } else {
        setMessage("If first-time setup is available, a code has been sent to the owner email.");
      }
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Could not request owner setup.");
    } finally {
      setBusy(false);
    }
  }

  async function complete(event: FormEvent) {
    event.preventDefault();
    if (password !== confirm) {
      setError("The passwords do not match.");
      return;
    }
    setBusy(true);
    setError("");
    try {
      const response = await fetch("/api/auth/setup/complete", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ email: OWNER_EMAIL, challengeId, code, password }),
        cache: "no-store",
      });
      const data = (await response.json().catch(() => ({}))) as { error?: string };
      if (!response.ok) throw new Error(data.error ?? "Could not set the owner password.");
      setStarted(false);
      setChallengeId("");
      setCode("");
      setPassword("");
      setConfirm("");
      setMessage("Password set. You can now sign in with your email and password.");
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Could not set the owner password.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="space-y-4 border-t border-line px-6 py-5">
      <h2 className="text-[15px] font-semibold">First-time owner setup</h2>
      <p className="text-[13px] text-ink-soft">
        Owner: {OWNER_EMAIL}. Setup requires access to that inbox. Choose a password yourself;
        none is pre-created.
      </p>
      {message ? <Notice tone="neutral">{message}</Notice> : null}
      {error ? <Notice tone="error">{error}</Notice> : null}
      {!started ? (
        <form onSubmit={requestCode}>
          <Button type="submit" className="w-full" disabled={busy}>
            {busy ? "Sending code…" : "Set up owner password"}
          </Button>
        </form>
      ) : (
        <form onSubmit={complete} className="space-y-3">
          <Field label="Email verification code">
            <Input
              inputMode="numeric"
              autoComplete="one-time-code"
              value={code}
              onChange={(event) => setCode(event.target.value.replace(/\D/g, "").slice(0, 6))}
              required
            />
          </Field>
          <Field label="New password" hint="Use at least 12 characters.">
            <Input
              type="password"
              autoComplete="new-password"
              minLength={12}
              value={password}
              onChange={(event) => setPassword(event.target.value)}
              required
            />
          </Field>
          <Field label="Confirm password">
            <Input
              type="password"
              autoComplete="new-password"
              minLength={12}
              value={confirm}
              onChange={(event) => setConfirm(event.target.value)}
              required
            />
          </Field>
          <Button type="submit" tone="primary" className="w-full" disabled={busy || code.length !== 6}>
            {busy ? "Saving…" : "Set password"}
          </Button>
        </form>
      )}
    </section>
  );
}
