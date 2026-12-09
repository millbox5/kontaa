/**
 * The SMTP form. Saving writes the account to the backend; "Send test" asks the
 * backend to deliver a sample code so the operator can confirm it works before
 * a real school depends on it.
 */

"use client";

import { useState } from "react";

import { Button, Field, Input, Notice, Select } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";

export interface SmtpState {
  host: string;
  port: number;
  username: string;
  passwordSet: boolean;
  sender: string;
  starttls: boolean;
  timeoutSeconds: number;
  configured: boolean;
  deliveryChannel: string;
}

export function SmtpForm({ initial }: { initial: SmtpState }) {
  const [state, setState] = useState<SmtpState>(initial);
  const [host, setHost] = useState(initial.host);
  const [port, setPort] = useState(String(initial.port));
  const [username, setUsername] = useState(initial.username);
  const [password, setPassword] = useState("");
  const [sender, setSender] = useState(initial.sender);
  const [starttls, setStarttls] = useState(initial.starttls);
  const [timeoutSeconds, setTimeoutSeconds] = useState(String(initial.timeoutSeconds));

  const [testTo, setTestTo] = useState("");
  const [busy, setBusy] = useState<null | "save" | "test">(null);
  const [error, setError] = useState("");
  const [ok, setOk] = useState("");

  async function save() {
    setBusy("save");
    setError("");
    setOk("");
    try {
      const result = await api<{ ok: boolean; smtp: SmtpState }>("/api/settings/smtp", {
        method: "PUT",
        body: {
          host,
          port: Number(port) || 587,
          username,
          ...(password ? { password } : {}),
          sender,
          starttls,
          timeoutSeconds: Number(timeoutSeconds) || 15,
        },
      });
      setState(result.smtp);
      setPassword("");
      setOk("Saved. New codes will be emailed with this account.");
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "That did not save.");
    } finally {
      setBusy(null);
    }
  }

  async function sendTest() {
    setBusy("test");
    setError("");
    setOk("");
    try {
      const result = await api<{ ok: boolean; message: string }>("/api/settings/smtp", {
        method: "PUT",
        body: { action: "test", to: testTo },
      });
      if (result.ok) setOk(result.message);
      else setError(result.message);
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "The test did not run.");
    } finally {
      setBusy(null);
    }
  }

  return (
    <div className="flex flex-col gap-4">
      <Notice tone={state.configured ? "ok" : "neutral"}>
        {state.configured
          ? `Email is active — codes are delivered over SMTP (${state.deliveryChannel}).`
          : "Email is not set yet — codes are written to the server log until you save a host and 'from' address."}
      </Notice>

      <div className="grid gap-4 sm:grid-cols-2">
        <Field label="SMTP host" hint="e.g. smtp.gmail.com">
          <Input value={host} onChange={(e) => setHost(e.target.value)} placeholder="smtp.gmail.com" />
        </Field>
        <Field label="Port" hint="587 for STARTTLS, 465 for SSL">
          <Input value={port} onChange={(e) => setPort(e.target.value)} inputMode="numeric" />
        </Field>
        <Field label="Username" hint="Usually the full email address">
          <Input value={username} onChange={(e) => setUsername(e.target.value)} autoComplete="off" />
        </Field>
        <Field
          label="Password"
          hint={state.passwordSet ? "A password is saved — leave blank to keep it" : "App password or SMTP key"}
        >
          <Input
            type="password"
            value={password}
            onChange={(e) => setPassword(e.target.value)}
            placeholder={state.passwordSet ? "••••••••" : ""}
            autoComplete="new-password"
          />
        </Field>
        <Field label="From address" hint="What recipients see as the sender">
          <Input value={sender} onChange={(e) => setSender(e.target.value)} placeholder="no-reply@school.rw" />
        </Field>
        <Field label="Encryption">
          <Select value={starttls ? "starttls" : "none"} onChange={(e) => setStarttls(e.target.value === "starttls")}>
            <option value="starttls">STARTTLS (587)</option>
            <option value="none">None</option>
          </Select>
        </Field>
        <Field label="Timeout (seconds)">
          <Input value={timeoutSeconds} onChange={(e) => setTimeoutSeconds(e.target.value)} inputMode="numeric" />
        </Field>
      </div>

      {error ? <Notice tone="error">{error}</Notice> : null}
      {ok ? <Notice tone="ok">{ok}</Notice> : null}

      <div className="flex flex-wrap items-end gap-3 border-t border-line pt-4">
        <Button onClick={save} disabled={busy !== null}>
          {busy === "save" ? "Saving…" : "Save SMTP settings"}
        </Button>
        <div className="flex items-end gap-2">
          <Field label="Send a test code to">
            <Input
              value={testTo}
              onChange={(e) => setTestTo(e.target.value)}
              placeholder="you@example.com"
              inputMode="email"
            />
          </Field>
          <Button tone="quiet" onClick={sendTest} disabled={busy !== null}>
            {busy === "test" ? "Sending…" : "Send test"}
          </Button>
        </div>
      </div>
    </div>
  );
}
