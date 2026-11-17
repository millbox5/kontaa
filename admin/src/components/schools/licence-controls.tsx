"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";

import { Button, Input, Pill, Select } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";
import { formatMoment } from "@/lib/records";

export interface PlanChoice {
  code: string;
  name: string;
  seats: number;
}

export interface DeviceChoice {
  id: string;
  label: string;
  machineId: string;
  kind: string;
  status: string;
  appVersion: string;
  lastSeenAt: string;
}

/**
 * The activation switch for one school.
 *
 * Choosing a plan and pressing Activate is the whole flow: no key is minted and
 * nothing is emailed. The seat count starts from the plan, but an operator can
 * lower it for a small school before the first computer checks in.
 */
export function SchoolLicenceControls({
  schoolId,
  schoolCode,
  active,
  seats,
  plan,
  used,
  plans,
  devices,
}: {
  schoolId: string;
  schoolCode: string;
  active: boolean;
  seats: number;
  plan: string;
  used: number;
  plans: PlanChoice[];
  devices: DeviceChoice[];
}) {
  const router = useRouter();
  const choices: PlanChoice[] = plans.some((choice) => choice.code === plan)
    ? plans
    : plan
      ? [{ code: plan, name: plan, seats: seats || 1 }, ...plans]
      : plans;
  const fallbackPlan = choices.find((choice) => choice.code === plan) ?? choices[0];
  const [planCode, setPlanCode] = useState(fallbackPlan?.code ?? "standard");
  const [seatCount, setSeatCount] = useState(String(seats || fallbackPlan?.seats || 1));
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  const chosen = choices.find((choice) => choice.code === planCode);

  async function run(body: Record<string, unknown>, success: string) {
    setBusy(true);
    setError("");
    setNotice("");
    try {
      await api("/api/schools/licence", { body: { schoolId, ...body } });
      setNotice(success);
      router.refresh();
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "The licence could not be changed.");
    } finally {
      setBusy(false);
    }
  }

  function activate() {
    const count = Number(seatCount);
    if (!Number.isInteger(count) || count < 1 || count > 500) {
      setError("Seats must be a whole number from 1 to 500.");
      return;
    }
    if (!planCode) {
      setError("Choose a plan.");
      return;
    }
    run(
      { action: "activate", plan: planCode, seats: count },
      active
        ? `Updated ${schoolCode}: ${chosen?.name ?? planCode}, ${count} seat${count === 1 ? "" : "s"}.`
        : `Activated ${schoolCode}: ${chosen?.name ?? planCode}, ${count} seat${count === 1 ? "" : "s"}.`,
    );
  }

  function deactivate() {
    if (!window.confirm(`Deactivate ${schoolCode}? Its computers become read-only at the next check-in.`)) {
      return;
    }
    run(
      { action: "deactivate", plan: planCode, seats: Number(seatCount) || seats },
      `Deactivated ${schoolCode}. The seats are kept for when it comes back.`,
    );
  }

  async function removeDevice(device: DeviceChoice) {
    if (!window.confirm(`Remove ${device.label || "this computer"}? Its seat becomes free.`)) return;
    setBusy(true);
    setError("");
    setNotice("");
    try {
      await api("/api/schools/licence", {
        body: { action: "removeDevice", schoolId, deviceId: device.id },
      });
      setNotice(`Removed ${device.label || "the device"}.`);
      router.refresh();
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "The device could not be removed.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="w-full min-w-0 space-y-2.5 sm:min-w-[230px]">
      <div className="flex flex-wrap items-center gap-2">
        <Pill tone={active ? "active" : "neutral"}>{active ? "Active" : "Inactive"}</Pill>
        <span className="text-[12.5px] text-ink-soft">
          {used}/{active ? seats : "—"} seats
          {plan ? ` · ${chosen?.name ?? plan}` : ""}
        </span>
      </div>

      <div className="grid gap-2 sm:grid-cols-[minmax(0,1fr)_86px]">
        <Select
          aria-label={`Plan for ${schoolCode}`}
          value={planCode}
          disabled={busy || choices.length === 0}
          onChange={(event) => {
            const next = event.target.value;
            setPlanCode(next);
            const choice = choices.find((item) => item.code === next);
            if (choice && choice.seats > 0) setSeatCount(String(choice.seats));
          }}
        >
          {choices.length === 0 ? <option value="">No plans configured</option> : null}
          {choices.map((choice) => (
            <option key={choice.code} value={choice.code}>
              {choice.name} · {choice.seats} seat{choice.seats === 1 ? "" : "s"}
            </option>
          ))}
        </Select>
        <Input
          aria-label={`Seats for ${schoolCode}`}
          type="number"
          min={1}
          max={500}
          value={seatCount}
          disabled={busy}
          onChange={(event) => setSeatCount(event.target.value)}
        />
      </div>

      <div className="flex flex-wrap items-center gap-2">
        <Button type="button" tone={active ? "default" : "primary"} disabled={busy} onClick={activate}>
          {busy ? "Saving…" : active ? "Update" : "Activate"}
        </Button>
        {active ? (
          <Button type="button" tone="quiet" className="px-2 text-danger" disabled={busy} onClick={deactivate}>
            Deactivate
          </Button>
        ) : null}
      </div>

      {notice ? (
        <p className="text-[12.5px] text-success" role="status">
          {notice}
        </p>
      ) : null}
      {error ? (
        <p className="text-[12.5px] text-danger" role="alert">
          {error}
        </p>
      ) : null}

      {devices.length > 0 ? (
        <details className="rounded-[10px] bg-surface-alt/60 px-2.5 py-1.5 ring-1 ring-line">
          <summary className="cursor-pointer text-[12.5px] text-ink-soft">
            {devices.length} device{devices.length === 1 ? "" : "s"}
          </summary>
          <ul className="mt-1.5 space-y-1.5">
            {devices.map((device) => (
              <li key={device.id} className="flex items-start justify-between gap-2">
                <span className="min-w-0">
                  <span className="block truncate text-[12.5px]">
                    {device.label || device.machineId || "Unnamed"}
                    {device.kind === "phone" ? " · phone" : ""}
                  </span>
                  <span className="block text-[11.5px] text-ink-faint">
                    {device.status === "active" ? "last seen " : `${device.status} · `}
                    {formatMoment(device.lastSeenAt) || "never"}
                    {device.appVersion ? ` · ${device.appVersion}` : ""}
                  </span>
                </span>
                {device.status === "active" ? (
                  <Button
                    type="button"
                    tone="quiet"
                    className="shrink-0 px-1 text-[12px] text-danger"
                    disabled={busy}
                    onClick={() => removeDevice(device)}
                  >
                    Remove
                  </Button>
                ) : null}
              </li>
            ))}
          </ul>
        </details>
      ) : null}
    </div>
  );
}
