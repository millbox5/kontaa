"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";

import { Button } from "@/components/ui";
import { CopyButton } from "@/components/copy-button";
import { api, ApiError } from "@/lib/api-client";

async function post(body: Record<string, unknown>) {
  return api<Record<string, unknown>>("/api/licences/server", { body });
}

function message(error: unknown): string {
  return error instanceof ApiError ? error.message : "The action failed.";
}

export function ServerLicenceActions({
  licenceId,
  status,
}: {
  licenceId: string;
  status: string;
}) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function run(body: Record<string, unknown>) {
    setBusy(true);
    setError("");
    try {
      await post({ licenceId, confirm: licenceId, ...body });
      router.refresh();
    } catch (cause) {
      setError(message(cause));
    } finally {
      setBusy(false);
    }
  }

  function revoke() {
    const reason = window.prompt(
      "Why is this licence being revoked? The school will lose writes at its next check-in.",
    );
    if (reason && reason.trim().length >= 3) run({ action: "revoke", reason });
  }

  function suspend() {
    const reason = window.prompt("Why is this licence being suspended?");
    if (reason && reason.trim().length >= 3) run({ action: "suspend", reason });
  }

  function extend() {
    const days = window.prompt("Extend from today by how many days?", "365");
    if (days && Number(days) > 0) run({ action: "extend", days: Number(days) });
  }

  return (
    <div className="flex flex-wrap items-center gap-2">
      <Button type="button" tone="quiet" className="px-0 text-[13px]" disabled={busy} onClick={extend}>
        Extend
      </Button>
      {status === "suspended" ? (
        <Button
          type="button"
          tone="quiet"
          className="px-0 text-[13px]"
          disabled={busy}
          onClick={() => run({ action: "resume" })}
        >
          Resume
        </Button>
      ) : status !== "revoked" ? (
        <Button type="button" tone="quiet" className="px-0 text-[13px]" disabled={busy} onClick={suspend}>
          Suspend
        </Button>
      ) : null}
      {status !== "revoked" ? (
        <Button type="button" tone="quiet" className="px-0 text-[13px] text-danger" disabled={busy} onClick={revoke}>
          Revoke
        </Button>
      ) : null}
      {error ? (
        <span className="block text-[13px] text-danger" role="status">
          {error}
        </span>
      ) : null}
    </div>
  );
}

export function ServerDeviceActions({
  licenceId,
  deviceId,
  status,
}: {
  licenceId: string;
  deviceId: string;
  status: string;
}) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function run(body: Record<string, unknown>) {
    setBusy(true);
    setError("");
    try {
      await post({ licenceId, deviceId, ...body });
      router.refresh();
    } catch (cause) {
      setError(message(cause));
    } finally {
      setBusy(false);
    }
  }

  if (status === "revoked") return <span className="text-[13px] text-ink-faint">—</span>;

  return (
    <div className="flex flex-wrap gap-2">
      {status === "pending_approval" ? (
        <Button
          type="button"
          tone="quiet"
          className="px-0 text-[13px]"
          disabled={busy}
          onClick={() => run({ action: "approveDevice" })}
        >
          Approve
        </Button>
      ) : null}
      <Button
        type="button"
        tone="quiet"
        className="px-0 text-[13px] text-danger"
        disabled={busy}
        onClick={() => {
          const reason = window.prompt("Why is this device being revoked?");
          if (reason && reason.trim().length >= 3) {
            run({ action: "revokeDevice", reason });
          }
        }}
      >
        Revoke
      </Button>
      {error ? <span className="text-[13px] text-danger">{error}</span> : null}
    </div>
  );
}

export function ServerCodeActions({
  licenceId,
  codeId,
  status,
}: {
  licenceId: string;
  codeId: string;
  status: string;
}) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [reissued, setReissued] = useState<{
    code: string;
    seatNo: number;
  } | null>(null);

  async function run(body: Record<string, unknown>) {
    setBusy(true);
    setError("");
    setReissued(null);
    try {
      const result = await post({ licenceId, codeId, ...body });
      if (body.action === "reissueCode" && typeof result.code === "string") {
        setReissued({
          code: result.code,
          seatNo: Number(result.seatNo ?? 0),
        });
      }
      router.refresh();
    } catch (cause) {
      setError(message(cause));
    } finally {
      setBusy(false);
    }
  }

  if (status === "revoked" && !reissued) {
    return <span className="text-[13px] text-ink-faint">—</span>;
  }

  return (
    <div className="flex flex-wrap items-center gap-2">
      {status !== "revoked" ? (
        <>
          <Button
            type="button"
            tone="quiet"
            className="px-0 text-[13px]"
            disabled={busy}
            onClick={() => run({ action: "reissueCode" })}
          >
            Reissue
          </Button>
          <Button
            type="button"
            tone="quiet"
            className="px-0 text-[13px] text-danger"
            disabled={busy}
            onClick={() => {
              if (window.confirm("Cancel this activation code?")) {
                run({ action: "revokeCode" });
              }
            }}
          >
            Cancel
          </Button>
        </>
      ) : null}
      {reissued ? (
        <span className="flex items-center gap-2 border border-success bg-success/5 px-2 py-1">
          <span className="text-[12px] uppercase tracking-wide text-ink-soft">
            New code
          </span>
          <span className="font-mono text-[15px] tracking-[0.2em]">
            {reissued.code}
          </span>
          <CopyButton text={reissued.code} label="Copy" />
          <span className="text-[12px] text-ink-faint">
            computer {reissued.seatNo} · shown once
          </span>
        </span>
      ) : null}
      {error ? <span className="text-[13px] text-danger">{error}</span> : null}
    </div>
  );
}
