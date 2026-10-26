"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { Button, Field, Input, Notice, Select } from "@/components/ui";
import { api, ApiError, CSRF_HEADER, csrfToken } from "@/lib/api-client";

const PLATFORMS: { value: string; label: string; accept: string; hint: string }[] = [
  { value: "windows", label: "Windows", accept: ".zip,.exe,.msix", hint: "kontaa-windows-x64.zip" },
  { value: "linux", label: "Linux", accept: ".gz,.AppImage,.deb", hint: "kontaa-linux-x64.tar.gz" },
  { value: "android", label: "Android", accept: ".apk", hint: "kontaa-android.apk" },
];

function guessPlatform(name: string): string | null {
  const lower = name.toLowerCase();
  if (lower.endsWith(".apk")) return "android";
  if (lower.includes("windows") || lower.endsWith(".exe") || lower.endsWith(".msix")) return "windows";
  if (lower.includes("linux") || lower.endsWith(".tar.gz") || lower.endsWith(".appimage")) return "linux";
  return null;
}

function guessVersion(name: string): string {
  return name.match(/(\d+\.\d+\.\d+)/)?.[1] ?? "";
}

/** Uploads one build with a progress bar; the server renames it for updates. */
export function UploadReleaseForm({ suggestedVersion }: { suggestedVersion: string }) {
  const router = useRouter();
  const [platform, setPlatform] = useState("windows");
  const [version, setVersion] = useState(suggestedVersion);
  const [file, setFile] = useState<File | null>(null);
  const [progress, setProgress] = useState<number | null>(null);
  const [error, setError] = useState("");
  const [done, setDone] = useState("");

  function pick(chosen: File | null) {
    setFile(chosen);
    setError("");
    setDone("");
    if (!chosen) return;
    const p = guessPlatform(chosen.name);
    if (p) setPlatform(p);
    const v = guessVersion(chosen.name);
    if (v) setVersion(v);
  }

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!file) {
      setError("Choose the build file.");
      return;
    }
    if (!/^\d+\.\d+\.\d+$/.test(version.trim())) {
      setError("Give the version as three numbers, e.g. 1.5.0.");
      return;
    }
    setError("");
    setDone("");
    setProgress(0);
    const params = new URLSearchParams({
      platform,
      version: version.trim(),
      filename: file.name,
    });
    const xhr = new XMLHttpRequest();
    xhr.open("PUT", `/api/releases/upload?${params.toString()}`);
    xhr.setRequestHeader(CSRF_HEADER, csrfToken());
    xhr.setRequestHeader("content-type", "application/octet-stream");
    xhr.upload.onprogress = (e) => {
      if (e.lengthComputable) setProgress(Math.round((e.loaded / e.total) * 100));
    };
    xhr.onload = () => {
      setProgress(null);
      let payload: { filename?: string; error?: string } = {};
      try {
        payload = JSON.parse(xhr.responseText || "{}");
      } catch {
        payload = { error: xhr.responseText.slice(0, 200) };
      }
      if (xhr.status >= 200 && xhr.status < 300) {
        setDone(`Published ${payload.filename}. Apps update at their next check.`);
        setFile(null);
        router.refresh();
      } else {
        setError(payload.error ?? `Upload failed (${xhr.status}).`);
      }
    };
    xhr.onerror = () => {
      setProgress(null);
      setError("The upload was interrupted. Check the connection and try again.");
    };
    xhr.send(file);
  }

  const chosen = PLATFORMS.find((p) => p.value === platform)!;
  const busy = progress !== null;
  return (
    <form onSubmit={submit} className="space-y-4">
      <div className="grid gap-4 sm:grid-cols-3">
        <Field label="Platform">
          <Select value={platform} onChange={(e) => setPlatform(e.target.value)} disabled={busy}>
            {PLATFORMS.map((p) => (
              <option key={p.value} value={p.value}>
                {p.label}
              </option>
            ))}
          </Select>
        </Field>
        <Field label="Version" hint="Must be higher than what schools run">
          <Input
            value={version}
            onChange={(e) => setVersion(e.target.value)}
            placeholder="1.5.0"
            disabled={busy}
          />
        </Field>
        <Field label="Build file" hint={`e.g. ${chosen.hint} from the GitHub release`}>
          <Input
            type="file"
            accept={chosen.accept}
            onChange={(e) => pick(e.target.files?.[0] ?? null)}
            disabled={busy}
          />
        </Field>
      </div>
      {busy ? (
        <div className="space-y-1">
          <div className="h-2 w-full overflow-hidden rounded-full bg-surface-alt">
            <div className="h-2 rounded-full bg-gradient-to-r from-primary to-primary-2 transition-[width]" style={{ width: `${progress}%` }} />
          </div>
          <p className="text-[13px] text-ink-soft">Uploading… {progress}%</p>
        </div>
      ) : null}
      {error ? <Notice tone="error">{error}</Notice> : null}
      {done ? <Notice tone="ok">{done}</Notice> : null}
      <Button type="submit" tone="primary" disabled={busy || !file}>
        {busy ? "Uploading…" : "Publish this build"}
      </Button>
    </form>
  );
}

/** Copies a GitHub release's ready builds onto the server, server to server. */
export function ImportReleaseForm({ enabled }: { enabled: boolean }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [done, setDone] = useState("");

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const tag = String(new FormData(event.currentTarget).get("tag") ?? "").trim();
    setBusy(true);
    setError("");
    setDone("");
    try {
      const result = await api<{ tag: string; imported: { filename: string }[] }>(
        "/api/releases",
        { body: { action: "import", tag } },
      );
      setDone(
        `Imported ${result.imported.length} build(s) from ${result.tag}: ` +
          result.imported.map((r) => r.filename).join(", "),
      );
      router.refresh();
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "The import failed.");
    } finally {
      setBusy(false);
    }
  }

  if (!enabled) {
    return (
      <Notice tone="neutral">
        Set GITHUB_RELEASES_REPO (and GITHUB_TOKEN for a private repository) on the licence
        server to import a release in one step. Uploading below works without it.
      </Notice>
    );
  }
  return (
    <form onSubmit={submit} className="space-y-3">
      <div className="flex flex-wrap items-end gap-3">
        <div className="w-56">
          <Field label="Release tag" hint="As on GitHub, e.g. v1.5.0">
            <Input name="tag" placeholder="v1.5.0" required disabled={busy} />
          </Field>
        </div>
        <Button type="submit" tone="primary" disabled={busy}>
          {busy ? "Importing… (this can take a minute)" : "Import builds"}
        </Button>
      </div>
      {error ? <Notice tone="error">{error}</Notice> : null}
      {done ? <Notice tone="ok">{done}</Notice> : null}
    </form>
  );
}

export function DeleteReleaseButton({ filename }: { filename: string }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function remove() {
    const confirm = window.prompt(
      `Remove ${filename}? Apps will no longer be offered it. Type the file name to confirm:`,
    );
    if (!confirm) return;
    setBusy(true);
    setError("");
    try {
      await api("/api/releases", { body: { action: "delete", filename, confirm: confirm.trim() } });
      router.refresh();
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "Could not remove it.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <span className="inline-flex flex-wrap items-center gap-2">
      <Button type="button" tone="quiet" className="px-0 text-[13px] text-danger" disabled={busy} onClick={remove}>
        Remove
      </Button>
      {error ? <span className="text-[13px] text-danger">{error}</span> : null}
    </span>
  );
}
