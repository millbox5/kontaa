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
  seats,
  expiresAt,
}: {
  licenceId: string;
  status: string;
  seats?: number;
  expiresAt?: string;
}) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [codes, setCodes] = useState<{ code: string; seatNo: number }[]>([]);

  async function run(body: Record<string, unknown>) {
    setBusy(true);
    setError("");
    try {
      const result = await post({ licenceId, confirm: licenceId, ...body });
      const fresh = (result as { newCodes?: { code: string; seatNo: number }[] }).newCodes;
      setCodes(Array.isArray(fresh) ? fresh : []);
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
    const ends = expiresAt ? new Date(expiresAt) : null;
    const left =
      ends && ends.getTime() > Date.now()
        ? ` It has ${Math.ceil((ends.getTime() - Date.now()) / 86_400_000)} days left; they are kept.`
        : " It has ended, so the days count from today.";
    const days = window.prompt(`Add how many days to this licence?${left}`, "365");
    if (days && Number(days) > 0) run({ action: "extend", days: Math.round(Number(days)) });
  }

  function changeSeats() {
    const value = window.prompt(
      `How many computers may use this licence? Now: ${seats ?? "?"}. More seats create new ` +
        "activation codes, shown once. Fewer seats take back unused codes only.",
      String(seats ?? 1),
    );
    if (value && Number(value) > 0) run({ action: "seats", seats: Math.round(Number(value)) });
  }

  return (
    <div className="flex flex-wrap items-center gap-2">
      <Button type="button" tone="quiet" className="px-2 text-[13px]" disabled={busy} onClick={extend}>
        Add days
      </Button>
      {status !== "revoked" ? (
        <Button type="button" tone="quiet" className="px-2 text-[13px]" disabled={busy} onClick={changeSeats}>
          Seats
        </Button>
      ) : null}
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
        <Button type="button" tone="quiet" className="px-2 text-[13px]" disabled={busy} onClick={suspend}>
          Suspend
        </Button>
      ) : null}
      {status !== "revoked" ? (
        <Button type="button" tone="quiet" className="px-2 text-[13px] text-danger" disabled={busy} onClick={revoke}>
          Revoke
        </Button>
      ) : null}
      {error ? (
        <span className="block text-[13px] text-danger" role="status">
          {error}
        </span>
      ) : null}
      {codes.length ? (
        <div className="mt-2 w-full space-y-1.5 rounded-[12px] bg-success/10 p-3 ring-1 ring-success/20">
          <p className="text-[12.5px] text-success">
            New activation codes — copy them now, they are not shown again:
          </p>
          {codes.map((item) => (
            <div key={item.seatNo} className="flex items-center gap-2">
              <span className="text-[12px] text-ink-faint">Seat {item.seatNo}</span>
              <code className="font-mono text-[14px] text-ink">{item.code}</code>
              <CopyButton text={item.code} label="Copy" />
            </div>
          ))}
        </div>
      ) : null}
    </div>
  );
}

export function ServerDeviceActions({
  licenceId,
  deviceId,
  status,
  kind = "computer",
}: {
  licenceId: string;
  deviceId: string;
  status: string;
  kind?: string;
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

  if (status === "revoked" && kind === "phone") {
    // A removed phone cannot pair itself back; this lets it scan a QR again.
    return (
      <div className="flex flex-wrap gap-2">
        <Button
          type="button"
          tone="quiet"
          className="px-0 text-[13px]"
          disabled={busy}
          onClick={() => run({ action: "approveDevice" })}
        >
          Allow again
        </Button>
        {error ? <span className="text-[13px] text-danger">{error}</span> : null}
      </div>
    );
  }
  if (status === "revoked" || status === "released") {
    return <span className="text-[13px] text-ink-faint">—</span>;
  }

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
        <span className="flex items-center gap-2 rounded-[8px] bg-success/10 ring-1 ring-success/20 px-2 py-1">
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
