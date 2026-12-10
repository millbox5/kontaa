"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { Button, Field, Input, Notice } from "./ui";

export function LoginForm({
  target,
  notice,
}: {
  target: string;
  notice?: string;
}) {
  const router = useRouter();
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [code, setCode] = useState("");
  const [challengeId, setChallengeId] = useState("");
  const [phase, setPhase] = useState<"login" | "verify">("login");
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
        body: JSON.stringify({ email, password }),
        cache: "no-store",
      });
      const data = (await response.json().catch(() => ({}))) as {
        challengeId?: string;
        error?: string;
        devCode?: string;
      };
      if (!response.ok) {
        setError(data.error ?? `Sign-in failed (${response.status}).`);
        setBusy(false);
        return;
      }
      setPassword("");
      if (!data.challengeId) {
        setError("The backend did not start two-step verification.");
        setBusy(false);
        return;
      }
      setChallengeId(data.challengeId);
      setPhase("verify");
      if (data.devCode) setCode(data.devCode);
      setBusy(false);
    } catch {
      setError("The panel could not be reached. Check the server and try again.");
      setBusy(false);
    }
  }

  async function verify(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError("");
    try {
      const response = await fetch("/api/auth/login/verify", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ challengeId, code }),
        cache: "no-store",
      });
      const data = (await response.json().catch(() => ({}))) as { error?: string };
      if (!response.ok) {
        setError(data.error ?? `Verification failed (${response.status}).`);
        setBusy(false);
        return;
      }
      router.replace(target);
      router.refresh();
    } catch {
      setError("The panel could not be reached. Check the server and try again.");
      setBusy(false);
    }
  }

  return (
    <>
      {phase === "login" ? (
        <form onSubmit={submit} className="space-y-4 p-6">
          {notice ? <Notice tone="neutral">{notice}</Notice> : null}
          <Field label="Email">
            <Input
              type="email"
              value={email}
              autoFocus
              autoComplete="username"
              onChange={(event) => setEmail(event.target.value)}
              required
            />
          </Field>
          <Field label="Password">
            <Input
              type="password"
              value={password}
              autoComplete="current-password"
              onChange={(event) => setPassword(event.target.value)}
              required
            />
          </Field>
          {error ? <Notice tone="error">{error}</Notice> : null}
          <Button type="submit" tone="primary" className="w-full" disabled={busy || !password}>
            {busy ? "Signing in…" : "Continue"}
          </Button>
          <p className="text-[13px] text-ink-faint">
            A one-time verification code is required after your password.
          </p>
        </form>
      ) : (
        <form onSubmit={verify} className="space-y-4 p-6">
          <Notice tone="neutral">Enter the verification code sent to {email}.</Notice>
          <Field label="Verification code">
            <Input
              inputMode="numeric"
              autoComplete="one-time-code"
              value={code}
              onChange={(event) => setCode(event.target.value.replace(/\D/g, "").slice(0, 6))}
              required
            />
          </Field>
          {error ? <Notice tone="error">{error}</Notice> : null}
          <Button type="submit" tone="primary" className="w-full" disabled={busy || code.length !== 6}>
            {busy ? "Verifying…" : "Verify and sign in"}
          </Button>
          <Button
            type="button"
            tone="quiet"
            className="w-full"
            onClick={() => {
              setPhase("login");
              setChallengeId("");
              setCode("");
            }}
          >
            Back to sign in
          </Button>
        </form>
      )}
    </>
  );
}
