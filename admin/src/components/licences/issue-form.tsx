"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { CopyButton } from "@/components/copy-button";
import { Button, Field, Input, Notice, Select, Textarea } from "@/components/ui";
import { DURATION_PRESETS, LICENCE_PLANS } from "@/lib/licence/signer";
import { api, ApiError } from "@/lib/api-client";

interface IssueResponse {
  key: string;
  id: string;
  payload: Record<string, unknown>;
}

/**
 * Mints a key for a school.
 *
 * The form asks for what a licence means in words — school, plan, seats, term —
 * and never for the school's secret or password. `machine_id` is left blank by
 * default because the shipping app does not check one; binding a key to a
 * machine would lock a school out the day they replace a laptop, so it stays an
 * advanced option an operator has to choose deliberately.
 */
export function IssueForm({ schools }: { schools: { code: string; name: string }[] }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [result, setResult] = useState<IssueResponse | null>(null);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    setError("");
    const form = new FormData(event.currentTarget);
    try {
      const data = await api<IssueResponse>("/api/licences", {
        body: {
          schoolCode: String(form.get("schoolCode") ?? ""),
          schoolName: String(form.get("schoolName") ?? ""),
          plan: String(form.get("plan") ?? "standard"),
          seats: Number(form.get("seats") ?? 0),
          duration: String(form.get("duration") ?? "1y"),
          issuedTo: String(form.get("issuedTo") ?? ""),
          notes: String(form.get("notes") ?? ""),
          machineId: String(form.get("machineId") ?? ""),
        },
      });
      setResult(data);
      router.refresh();
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "The key could not be issued.");
    } finally {
      setBusy(false);
    }
  }

  if (result) return <Issued key={result.id} issued={result} onAnother={() => setResult(null)} />;

  return (
    <form onSubmit={submit} className="grid gap-4 sm:grid-cols-2">
      <Field
        label="School code"
        hint="Exactly as it is in the app, for example GH-9558."
        error={error || undefined}
      >
        <Input name="schoolCode" list="school-codes" required autoFocus spellCheck={false} />
      </Field>
      <Field label="School name" hint="Shown on the licence; defaults to the code.">
        <Input name="schoolName" placeholder="Optional" />
      </Field>
      <datalist id="school-codes">
        {schools.map((school) => (
          <option key={school.code} value={school.code}>
            {school.name}
          </option>
        ))}
      </datalist>

      <Field label="Plan">
        <Select name="plan" defaultValue="standard">
          {LICENCE_PLANS.map((plan) => (
            <option key={plan} value={plan}>
              {plan}
            </option>
          ))}
        </Select>
      </Field>
      <Field label="Seats" hint="How many accounts may sign in.">
        <Input name="seats" type="number" min={1} defaultValue={25} required />
      </Field>

      <Field label="Term">
        <Select name="duration" defaultValue="1y">
          {DURATION_PRESETS.map((preset) => (
            <option key={preset.id} value={preset.id}>
              {preset.label}
            </option>
          ))}
        </Select>
      </Field>
      <Field label="Issued to" hint="Whoever the school can name when they call.">
        <Input name="issuedTo" placeholder="Head teacher, bursar, district" />
      </Field>

      <div className="sm:col-span-2">
        <Field label="Notes" hint="Anything a future reader should know about this key.">
          <Textarea name="notes" placeholder="Optional" />
        </Field>
      </div>

      <details className="sm:col-span-2">
        <summary className="cursor-pointer text-[15px] text-ink-soft">
          Advanced: bind to one machine
        </summary>
        <p className="mt-2 text-[13px] text-ink-faint">
          The app does not check a machine binding today, so leaving this blank is
          the normal choice. A bound key stops working on any other device, which
          is a school locked out after a laptop fails.
        </p>
        <div className="mt-3">
          <Field label="Machine id">
            <Input name="machineId" placeholder="Blank means no binding" spellCheck={false} />
          </Field>
        </div>
      </details>

      <div className="flex items-center gap-3 sm:col-span-2">
        <Button type="submit" tone="primary" disabled={busy}>
          {busy ? "Issuing…" : "Issue licence key"}
        </Button>
        <p className="text-[13px] text-ink-faint">
          The key is written to the registry with your address as its author.
        </p>
      </div>
    </form>
  );
}

/**
 * The result screen: the pasteable key, and what it says.
 *
 * The key is shown once here and stored in the registry, so an operator who
 * closes this without copying can still read it from the table below — the
 * warning is about the message to the school, not about losing the value.
 */
function Issued({ issued, onAnother }: { issued: IssueResponse; onAnother: () => void }) {
  const payload = issued.payload;
  const facts = [
    ["School", String(payload.school_name ?? "")],
    ["Code", String(payload.school_id ?? "")],
    ["Plan", String(payload.plan ?? "")],
    ["Seats", String(payload.seats ?? "")],
    ["Term", String(payload.duration_label ?? "")],
    ["Expires", payload.expires_at ? String(payload.expires_at) : "Never"],
    ["Licence id", String(payload.licence_id ?? "")],
  ].filter(([, value]) => value);

  return (
    <div className="space-y-4">
      <Notice tone="ok">This key is ready to send. It activates in the app immediately.</Notice>
      <div>
        <p className="mb-2 font-mono text-[13px] break-all border border-line bg-surface-alt p-3">
          {issued.key}
        </p>
        <div className="flex flex-wrap gap-2">
          <CopyButton text={issued.key} />
          <DownloadButton name={`${String(payload.school_id)}-${String(payload.plan)}.key`} text={issued.key} />
        </div>
      </div>
      <dl className="grid gap-x-6 gap-y-1 sm:grid-cols-2">
        {facts.map(([label, value]) => (
          <div key={label} className="flex justify-between gap-4 border-b border-line py-1">
            <dt className="text-[13px] uppercase tracking-wide text-ink-soft">{label}</dt>
            <dd className="text-[15px]">{value}</dd>
          </div>
        ))}
      </dl>
      <Button type="button" tone="default" onClick={onAnother}>
        Issue another
      </Button>
    </div>
  );
}

function DownloadButton({ name, text }: { name: string; text: string }) {
  function download() {
    const blob = new Blob([text], { type: "text/plain" });
    const url = URL.createObjectURL(blob);
    const anchor = document.createElement("a");
    anchor.href = url;
    anchor.download = name;
    anchor.click();
    URL.revokeObjectURL(url);
  }
  return (
    <Button type="button" tone="default" onClick={download}>
      Download .key
    </Button>
  );
}
