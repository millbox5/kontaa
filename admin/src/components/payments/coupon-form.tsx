"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { Button, Field, Input, Notice } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";

/**
 * Creates a percentage coupon. Schools type the code at checkout in the app
 * and the discount comes off the monthly price.
 */
export function CouponForm() {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [created, setCreated] = useState("");

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const formElement = event.currentTarget;
    setBusy(true);
    setError("");
    setCreated("");
    const form = new FormData(formElement);
    try {
      const coupon = await api<{ code: string; percentOff: number }>("/api/coupons", {
        body: {
          code: String(form.get("code") ?? ""),
          percentOff: Number(form.get("percentOff") ?? 0),
          maxUses: String(form.get("maxUses") ?? ""),
          validFrom: String(form.get("validFrom") ?? ""),
          validUntil: String(form.get("validUntil") ?? ""),
          notes: String(form.get("notes") ?? ""),
        },
      });
      setCreated(`${coupon.code} gives ${coupon.percentOff}% off.`);
      formElement.reset();
      router.refresh();
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "The coupon could not be created.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <form onSubmit={submit} className="space-y-4">
      <div className="grid gap-4 sm:grid-cols-3">
        <Field label="Code" hint="What the school types, e.g. TERM1-20">
          <Input name="code" required maxLength={64} placeholder="TERM1-20" autoComplete="off" />
        </Field>
        <Field label="Discount %" hint="1 to 100. 100 makes it free.">
          <Input name="percentOff" type="number" min={1} max={100} step="0.5" required />
        </Field>
        <Field label="Use limit" hint="Empty for unlimited">
          <Input name="maxUses" type="number" min={1} step={1} />
        </Field>
        <Field label="Valid from" hint="Optional">
          <Input name="validFrom" type="date" />
        </Field>
        <Field label="Valid until" hint="Optional, through the end of that day">
          <Input name="validUntil" type="date" />
        </Field>
        <Field label="Notes" hint="Who it is for, why">
          <Input name="notes" maxLength={255} />
        </Field>
      </div>
      {error ? <Notice tone="error">{error}</Notice> : null}
      {created ? <Notice tone="ok">{created}</Notice> : null}
      <Button type="submit" tone="primary" disabled={busy}>
        {busy ? "Creating…" : "Create coupon"}
      </Button>
    </form>
  );
}
