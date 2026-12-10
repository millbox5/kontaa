"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { PixelCard } from "@/components/effects/pixel-card";
import { Button, Field, Input, Notice, Pill, Select } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";
import type { Plan } from "@/lib/payments/server";

type Draft = {
  code: string;
  name: string;
  tier: string;
  monthlyPrice: string;
  seats: string;
  maxMonths: string;
  description: string;
  active: boolean;
  isDefault: boolean;
  sortOrder: string;
};

const EMPTY: Draft = {
  code: "",
  name: "",
  tier: "standard",
  monthlyPrice: "60000",
  seats: "1",
  maxMonths: "12",
  description: "",
  active: true,
  isDefault: false,
  sortOrder: "0",
};

function toDraft(plan: Plan): Draft {
  return {
    code: plan.code,
    name: plan.name,
    tier: plan.tier,
    monthlyPrice: String(plan.monthlyPrice),
    seats: String(plan.seats),
    maxMonths: String(plan.maxMonths),
    description: plan.description,
    active: plan.active,
    isDefault: plan.isDefault,
    sortOrder: String(plan.sortOrder),
  };
}

const money = new Intl.NumberFormat("en-RW");

/** Keeps a plan code to the shape the server accepts, as it is typed. */
function normaliseCode(value: string): string {
  return value
    .toLowerCase()
    .trim()
    .replace(/[^a-z0-9_-]+/g, "-")
    .replace(/-{2,}/g, "-")
    .replace(/^[-_]+/, "")
    .slice(0, 32);
}

/** A whole number from a form field, or null when it is not one. */
function whole(value: string): number | null {
  const n = Number(value);
  return Number.isInteger(n) ? n : null;
}

/** Every plan as a card, with one form to add a plan or edit the chosen one. */
export function PlanEditor({ plans }: { plans: Plan[] }) {
  const router = useRouter();
  const [draft, setDraft] = useState<Draft>(EMPTY);
  const [editing, setEditing] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [saved, setSaved] = useState("");

  function edit(plan: Plan) {
    setEditing(plan.code);
    setDraft(toDraft(plan));
    setError("");
    setSaved("");
  }

  function reset() {
    setEditing(null);
    setDraft(EMPTY);
    setError("");
  }

  function set<K extends keyof Draft>(key: K, value: Draft[K]) {
    setDraft((current) => ({ ...current, [key]: value }));
  }

  async function submit(event: FormEvent) {
    event.preventDefault();
    setError("");
    setSaved("");

    if (draft.code.length < 2) {
      setError("Give the plan a code of at least 2 letters, digits, - or _.");
      return;
    }
    const monthlyPrice = whole(draft.monthlyPrice);
    const seats = whole(draft.seats);
    const maxMonths = whole(draft.maxMonths);
    const sortOrder = whole(draft.sortOrder || "0");
    if (monthlyPrice === null || seats === null || maxMonths === null || sortOrder === null) {
      setError("Price, seats, months and order must be whole numbers.");
      return;
    }

    setBusy(true);
    try {
      await api("/api/plans", {
        body: {
          ...draft,
          code: normaliseCode(draft.code),
          monthlyPrice,
          seats,
          maxMonths,
          sortOrder,
        },
      });
      setSaved(`${draft.name} saved. Schools see it the next time they open “Pay”.`);
      reset();
      router.refresh();
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "The plan could not be saved.");
    } finally {
      setBusy(false);
    }
  }

  const monthly = Number(draft.monthlyPrice) || 0;
  const months = Number(draft.maxMonths) || 1;

  return (
    <div className="grid gap-6 xl:grid-cols-[minmax(0,1fr)_400px]">
      <div className="grid content-start gap-4 sm:grid-cols-2">
        {plans.map((plan) => (
          <PixelCard
            key={plan.code}
            trigger="hover"
            clickPulse
            intro
            persistent
            radius={10}
            opacity={0.5}
            spotlight={0.7}
            className={`h-full bg-surface p-5 shadow-card ring-1 transition-colors ${
              editing === plan.code ? "ring-primary/60" : "ring-line hover:ring-line-strong"
            } ${plan.active ? "" : "opacity-60"}`}
            style={{
              backgroundImage:
                "radial-gradient(130% 110% at 100% 0%, color-mix(in srgb, var(--th-accent) 20%, transparent), transparent 62%)",
            }}
          >
            <div className="flex items-start justify-between gap-3">
              <div className="min-w-0">
                <h3 className="truncate text-[16px] font-bold text-ink">{plan.name}</h3>
                <p className="font-mono text-[12px] text-ink-faint">{plan.code}</p>
              </div>
              <div className="flex flex-wrap justify-end gap-1.5">
                {plan.isDefault ? <Pill tone="active">default</Pill> : null}
                {!plan.active ? <Pill tone="neutral">off</Pill> : null}
              </div>
            </div>
            <p className="mt-4 font-[family-name:var(--font-display)] text-[26px] font-bold leading-none text-ink">
              {money.format(plan.monthlyPrice)}
              <span className="ml-1 text-[13px] font-medium text-ink-soft">RWF / month</span>
            </p>
            <dl className="mt-4 grid grid-cols-3 gap-2 text-[12px]">
              <div className="rounded-[10px] bg-surface-alt px-2.5 py-2">
                <dt className="text-ink-faint">Computers</dt>
                <dd className="text-[15px] font-medium text-ink">{plan.seats}</dd>
              </div>
              <div className="rounded-[10px] bg-surface-alt px-2.5 py-2">
                <dt className="text-ink-faint">Up to</dt>
                <dd className="text-[15px] font-medium text-ink">{plan.maxMonths} mo</dd>
              </div>
              <div className="rounded-[10px] bg-surface-alt px-2.5 py-2">
                <dt className="text-ink-faint">Features</dt>
                <dd className="text-[15px] font-medium capitalize text-ink">{plan.tier}</dd>
              </div>
            </dl>
            {plan.description ? (
              <p className="mt-3 text-[12.5px] text-ink-soft">{plan.description}</p>
            ) : null}
            <Button type="button" className="mt-4 w-full" onClick={() => edit(plan)}>
              Edit plan
            </Button>
          </PixelCard>
        ))}
      </div>

      <form
        onSubmit={submit}
        className="h-fit space-y-4 rounded-[14px] bg-surface p-5 shadow-card ring-1 ring-card-bd xl:sticky xl:top-20"
      >
        <div>
          <h2 className="text-[16px] font-bold text-ink">
            {editing ? `Edit ${draft.name || editing}` : "New plan"}
          </h2>
          <p className="mt-1 text-[12.5px] text-ink-soft">
            Seats are the computers a new licence on this plan can activate. A
            renewal keeps the school&apos;s own seats and adds the months it pays for.
          </p>
        </div>

        <div className="grid grid-cols-2 gap-3">
          <Field label="Name">
            <Input value={draft.name} onChange={(e) => set("name", e.target.value)} required />
          </Field>
          <Field label="Code" hint={editing ? "Cannot change" : "e.g. lab-5"}>
            <Input
              value={draft.code}
              onChange={(e) => set("code", normaliseCode(e.target.value))}
              readOnly={editing !== null}
              maxLength={32}
              required
              className="font-mono"
            />
          </Field>
          <Field label="Price per month (RWF)">
            <Input
              type="number"
              min={0}
              value={draft.monthlyPrice}
              onChange={(e) => set("monthlyPrice", e.target.value)}
              required
            />
          </Field>
          <Field label="Seats (computers)">
            <Input
              type="number"
              min={1}
              max={500}
              value={draft.seats}
              onChange={(e) => set("seats", e.target.value)}
              required
            />
          </Field>
          <Field label="Most months at once">
            <Input
              type="number"
              min={1}
              max={60}
              value={draft.maxMonths}
              onChange={(e) => set("maxMonths", e.target.value)}
              required
            />
          </Field>
          <Field label="Features">
            <Select value={draft.tier} onChange={(e) => set("tier", e.target.value)}>
              <option value="basic">Basic</option>
              <option value="standard">Standard — reports, sync</option>
              <option value="premium">Premium — multi-store, audit</option>
            </Select>
          </Field>
        </div>
        <Field label="Description" hint="Shown to schools under the plan name.">
          <Input value={draft.description} onChange={(e) => set("description", e.target.value)} />
        </Field>

        <div className="flex flex-wrap gap-4 text-[13px] text-ink-soft">
          <label className="inline-flex items-center gap-2">
            <input
              type="checkbox"
              checked={draft.active}
              onChange={(e) => set("active", e.target.checked)}
              className="size-4 accent-[var(--primary)]"
            />
            Offered to schools
          </label>
          <label className="inline-flex items-center gap-2">
            <input
              type="checkbox"
              checked={draft.isDefault}
              onChange={(e) => set("isDefault", e.target.checked)}
              className="size-4 accent-[var(--primary)]"
            />
            Default plan
          </label>
        </div>

        <p className="rounded-[10px] bg-surface-alt px-3 py-2 text-[12.5px] text-ink-soft">
          {months} months on this plan cost{" "}
          <span className="font-medium text-ink">{money.format(monthly * months)} RWF</span>.
        </p>

        {error ? <Notice tone="error">{error}</Notice> : null}
        {saved ? <Notice tone="ok">{saved}</Notice> : null}

        <div className="flex gap-2">
          <Button type="submit" tone="primary" className="flex-1" disabled={busy}>
            {busy ? "Saving…" : editing ? "Save changes" : "Add plan"}
          </Button>
          {editing ? (
            <Button type="button" tone="quiet" onClick={reset}>
              Cancel
            </Button>
          ) : null}
        </div>
      </form>
    </div>
  );
}
