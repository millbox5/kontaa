"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";

import { Button } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";

function message(error: unknown, fallback: string): string {
  return error instanceof ApiError ? error.message : fallback;
}

export function CouponToggle({ couponId, active }: { couponId: string; active: boolean }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function toggle() {
    setBusy(true);
    setError("");
    try {
      await api("/api/coupons", {
        body: { action: active ? "deactivate" : "activate", couponId },
      });
      router.refresh();
    } catch (cause) {
      setError(message(cause, "The coupon could not be changed."));
    } finally {
      setBusy(false);
    }
  }

  return (
    <span className="inline-flex flex-wrap items-center gap-2">
      <Button
        type="button"
        tone="quiet"
        className={`px-0 text-[13px] ${active ? "text-danger" : ""}`}
        disabled={busy}
        onClick={toggle}
      >
        {active ? "Turn off" : "Turn on"}
      </Button>
      {error ? <span className="text-[13px] text-danger">{error}</span> : null}
    </span>
  );
}

/**
 * For a payment the gateway took but whose callback never arrived. Issues or
 * extends the licence, so it asks for the reference and a typed confirmation.
 */
export function MarkPaidAction({ paymentId }: { paymentId: string }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function markPaid() {
    const reference = window.prompt(
      "Mobile money or InTouchPay reference for this payment (from the statement):",
    );
    if (!reference || reference.trim().length < 3) return;
    const confirm = window.prompt(
      `This issues or extends the school's licence. Type the payment id to confirm:\n${paymentId}`,
    );
    if (!confirm) return;
    setBusy(true);
    setError("");
    try {
      await api("/api/payments", { body: { paymentId, reference, confirm: confirm.trim() } });
      router.refresh();
    } catch (cause) {
      setError(message(cause, "The payment could not be marked as paid."));
    } finally {
      setBusy(false);
    }
  }

  return (
    <span className="inline-flex flex-wrap items-center gap-2">
      <Button type="button" tone="quiet" className="px-0 text-[13px]" disabled={busy} onClick={markPaid}>
        Mark paid
      </Button>
      {error ? <span className="text-[13px] text-danger">{error}</span> : null}
    </span>
  );
}
