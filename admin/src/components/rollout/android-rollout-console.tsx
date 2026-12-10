"use client";

import { useState } from "react";
import { Copy, ExternalLink, Link2, ShieldCheck, Smartphone, ToggleLeft, ToggleRight } from "lucide-react";
import type { ReactNode } from "react";

import { Button, Field, Input, Notice, Panel } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";
import type { AndroidRolloutState } from "@/lib/android-rollout";

function errorText(cause: unknown): string {
  return cause instanceof ApiError || cause instanceof Error
    ? cause.message
    : "The Android rollout setting could not be saved.";
}

export function AndroidRolloutConsole({ initial }: { initial: AndroidRolloutState }) {
  const [state, setState] = useState(initial);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [recipient, setRecipient] = useState("");
  const basePath = state.shareToken
    ? `/share/android-install/${encodeURIComponent(state.shareToken)}`
    : "";
  const publicPath = recipient.trim()
    ? `${basePath}?name=${encodeURIComponent(recipient.trim())}`
    : basePath;

  async function update(enabled: boolean, rotateLink = false) {
    if (rotateLink && !window.confirm("Rotate the public URL? Existing shared links will stop working.")) {
      return;
    }
    setBusy(true);
    setError("");
    setNotice("");
    try {
      const next = await api<AndroidRolloutState>("/api/android-rollout", {
        method: "PUT",
        body: { enabled, rotateLink },
      });
      setState(next);
      setNotice(
        rotateLink
          ? "A new public link is ready. The previous link has been invalidated."
          : enabled
            ? "The public updating guide is enabled."
            : "The public updating guide is disabled.",
      );
    } catch (cause) {
      setError(errorText(cause));
    } finally {
      setBusy(false);
    }
  }

  async function copyLink() {
    if (!publicPath) return;
    try {
      await navigator.clipboard.writeText(`${window.location.origin}${publicPath}`);
      setNotice("Public updating guide link copied.");
      setError("");
    } catch (cause) {
      setError(`Could not copy the link: ${errorText(cause)}`);
    }
  }

  return (
    <div className="space-y-5">
      <Panel
        title="Public updating guide"
        description="A clean, branded guide that walks school staff through updating Kontaa on Android, Windows and Linux. You decide whether the link is live."
        actions={
          <span
            className={`inline-flex items-center gap-1.5 rounded-full px-3 py-1.5 text-[12px] font-semibold ${
              state.enabled ? "bg-success/12 text-success" : "bg-surface-alt text-ink-soft"
            }`}
          >
            <span className={`size-2 rounded-full ${state.enabled ? "bg-success" : "bg-ink-faint"}`} />
            {state.enabled ? "Public link is live" : "Public link is off"}
          </span>
        }
      >
        <div className="grid gap-3 md:grid-cols-3">
          <Feature icon={<Smartphone size={17} />} title="Guided steps">
            Staff choose their device and follow short, numbered steps written for non-technical users.
          </Feature>
          <Feature icon={<ShieldCheck size={17} />} title="Always current">
            One maintained guide for every device, so you never send outdated instructions again.
          </Feature>
          <Feature icon={<Link2 size={17} />} title="Revocable link">
            Turn the page off whenever it is no longer needed, or rotate its URL to invalidate old links.
          </Feature>
        </div>

        {state.shareToken ? (
          <div className="mt-5 rounded-xl bg-inset p-4 ring-1 ring-line">
            <Field
              label="Send to"
              hint="Shown as “Hello, name” and “School administrator” on the guide."
            >
              <Input
                value={recipient}
                onChange={(event) => setRecipient(event.target.value)}
                placeholder="e.g. Amina"
                maxLength={60}
              />
            </Field>
            <p className="mt-4 text-[11px] font-semibold uppercase tracking-wide text-ink-faint">
              Share URL
            </p>
            <p className="mt-1 break-all font-mono text-[13px] text-ink">
              {publicPath}
            </p>
            <div className="mt-3 flex flex-wrap gap-2">
              <Button onClick={copyLink} disabled={!state.enabled}>
                <Copy size={15} />
                Copy public URL
              </Button>
              {state.enabled ? (
                <a
                  className="inline-flex min-h-[40px] items-center justify-center gap-2 rounded-[10px] bg-surface-alt px-4 text-[14px] font-semibold text-ink ring-1 ring-line hover:bg-surface-raised"
                  href={publicPath}
                  target="_blank"
                  rel="noreferrer"
                >
                  <ExternalLink size={15} />
                  Preview public page
                </a>
              ) : null}
            </div>
            {!state.enabled ? (
              <p className="mt-2 text-[12px] text-ink-faint">
                The URL stays the same when disabled, but visitors cannot open the rollout guide.
              </p>
            ) : null}
          </div>
        ) : null}

        {error ? <div className="mt-4"><Notice tone="error">{error}</Notice></div> : null}
        {notice ? <div className="mt-4"><Notice tone="ok">{notice}</Notice></div> : null}

        <div className="mt-5 flex flex-wrap items-center gap-3 border-t border-line pt-4">
          <Button
            tone={state.enabled ? "danger" : "primary"}
            disabled={busy}
            onClick={() => update(!state.enabled)}
          >
            {state.enabled ? <ToggleRight size={17} /> : <ToggleLeft size={17} />}
            {busy ? "Saving…" : state.enabled ? "Disable public page" : "Enable public page"}
          </Button>
          {state.shareToken ? (
            <Button tone="quiet" disabled={busy} onClick={() => update(state.enabled, true)}>
              <Link2 size={15} />
              Rotate share URL
            </Button>
          ) : null}
          <p className="text-[12px] text-ink-faint">
            The public page never exposes the admin panel or its credentials.
          </p>
        </div>
      </Panel>
      {state.enabled ? (
        <Notice tone="neutral">
        Anyone with the URL can open the updating guide. Only share it with trusted school staff.
      </Notice>
      ) : null}
    </div>
  );
}

function Feature({
  icon,
  title,
  children,
}: {
  icon: ReactNode;
  title: string;
  children: ReactNode;
}) {
  return (
    <div className="rounded-xl bg-surface-alt/60 p-4 ring-1 ring-line/70">
      <div className="flex items-center gap-2 text-primary">
        {icon}
        <h3 className="text-[13px] font-bold text-ink">{title}</h3>
      </div>
      <p className="mt-2 text-[12px] leading-relaxed text-ink-soft">{children}</p>
    </div>
  );
}
