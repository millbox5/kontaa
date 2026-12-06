import Link from "next/link";
import type { ReactNode } from "react";

import { QuickActivate } from "@/components/issues/quick-activate";
import { Cell, Empty, Notice, Panel, Pill, Row, Table, pillTone } from "@/components/ui";
import { SchoolLicenceControls, type PlanChoice } from "@/components/schools/licence-controls";
import { RecordActions } from "@/components/records/record-actions";
import { currentAdmin } from "@/lib/current-admin";
import { licenceServerConfigured } from "@/lib/env";
import {
  ensureSchoolLicenceSchema,
  listLicenceDevices,
  schoolLicence,
  seatsUsed,
  type SchoolDeviceRow,
} from "@/lib/licence/activation";
import { LICENCE_PLANS } from "@/lib/licence/plans";
import { listPlans } from "@/lib/payments/server";
import { isRemoved, loadCollectionMetas } from "@/lib/deletions";
import { pocketbaseMessage } from "@/lib/pocketbase";
import { day, flag, formatMoment, text } from "@/lib/records";
import { listSchools, type SchoolRow } from "@/lib/schools";

/**
 * The tenants.
 *
 * Each row is a school the app talks to. Exporting one is the portable, per
 * school backup — the whole-instance zip on the Backups screen is the other one,
 * and this page links to both so an operator does not have to know which is
 * which from memory.
 */
function planName(code: string): string {
  return code.slice(0, 1).toUpperCase() + code.slice(1);
}

/** Defaults when the licensing server has no plans, so activation still works. */
function fallbackPlans(): PlanChoice[] {
  return LICENCE_PLANS.map((code) => ({ code, name: planName(code), seats: 1 }));
}

async function planChoices(): Promise<PlanChoice[]> {
  if (!licenceServerConfigured()) return fallbackPlans();
  try {
    const plans = (await listPlans())
      .filter((plan) => plan.active)
      .map((plan) => ({ code: plan.code, name: plan.name, seats: plan.seats }));
    return plans.length ? plans : fallbackPlans();
  } catch {
    return fallbackPlans();
  }
}

/**
 * A read-only PocketBase is a host problem, not a bad click.
 *
 * The raw SQLite sentence is useless to the operator on its own, so name the
 * writable path they need to repair. Existing fields still work: the controls
 * stay usable and the update itself is the final answer.
 */
function schemaNotice(error: unknown): string {
  const message = pocketbaseMessage(error, "Licensing fields could not be prepared.");
  if (/readonly database/i.test(message)) {
    return (
      `${message} PocketBase cannot write its data directory or WAL file. ` +
      "Fix ownership/permissions on the PocketBase host (pb_data) and restart " +
      "it. The controls below will still work when the licence fields already exist."
    );
  }
  return `${message} The controls below will still work when the licence fields already exist.`;
}

function schoolIdOf(device: SchoolDeviceRow): string {
  return Array.isArray(device.school)
    ? String(device.school[0] ?? "")
    : String(device.school ?? "");
}

function schoolView(
  school: SchoolRow,
  schoolDevices: SchoolDeviceRow[],
  plans: PlanChoice[],
) {
  const code = text(school, "code") || school.id;
  return {
    id: school.id,
    name: text(school, "name") || "—",
    type: text(school, "type"),
    code,
    removed: isRemoved(school),
    location: [
      text(school, "village"),
      text(school, "cell"),
      text(school, "sector"),
      text(school, "district"),
    ]
      .filter(Boolean)
      .join(" · "),
    phone: text(school, "phone"),
    email: text(school, "email"),
    headTeacher: text(school, "head_teacher_name", "headTeacherName"),
    year: text(school, "academic_year"),
    configured: flag(school, "is_configured"),
    created: day(school, "created"),
    licence: {
      schoolId: school.id,
      schoolCode: code,
      ...schoolLicence(school),
      used: seatsUsed(schoolDevices),
      plans,
      devices: schoolDevices.map((device) => ({
        id: device.id,
        label: text(device, "device_label"),
        machineId: text(device, "machine_id"),
        kind: text(device, "kind") || "computer",
        status: text(device, "status") || "active",
        appVersion: text(device, "app_version"),
        lastSeenAt: text(device, "last_seen_at"),
      })),
    },
  };
}

/** The most recent contact among a school's computers, as PocketBase stored it. */
function lastContact(devices: { lastSeenAt: string }[]): string {
  return devices
    .map((device) => device.lastSeenAt)
    .filter(Boolean)
    .sort()
    .at(-1) ?? "";
}

function Detail({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="min-w-0">
      <dt className="text-[11px] font-medium uppercase tracking-[0.1em] text-ink-faint">
        {label}
      </dt>
      <dd className="mt-0.5 text-[13.5px] leading-snug text-ink">{children}</dd>
    </div>
  );
}

export default async function SchoolsPage() {
  const { pb } = await currentAdmin();
  const [schools, plans, metas] = await Promise.all([
    listSchools(pb),
    planChoices(),
    loadCollectionMetas(pb),
  ]);
  const schoolsTombstone = metas.find((meta) => meta.name === "schools")?.hasDeletedAt ?? false;

  let devices: SchoolDeviceRow[] = [];
  let schemaError = "";
  try {
    await ensureSchoolLicenceSchema(pb);
  } catch (error) {
    schemaError = schemaNotice(error);
  }
  try {
    devices = await listLicenceDevices(pb);
  } catch (error) {
    if (!schemaError) schemaError = schemaNotice(error);
  }

  const devicesBySchool = new Map<string, SchoolDeviceRow[]>();
  for (const device of devices) {
    const id = schoolIdOf(device);
    const list = devicesBySchool.get(id) ?? [];
    list.push(device);
    devicesBySchool.set(id, list);
  }
  const rows = schools.map((school) =>
    schoolView(school, devicesBySchool.get(school.id) ?? [], plans),
  );

  const waiting = rows.filter((school) => !school.removed && !school.licence.active);

  return (
    <div className="space-y-6">
      <header>
        <h1 className="text-[28px] font-bold leading-tight text-ink">Schools</h1>
        <p className="mt-1.5 max-w-3xl text-[14px] text-ink-soft">
          Every tenant on this PocketBase, with the contact details the app keeps
          for them.
        </p>
      </header>

      {schemaError ? (
        <Notice tone="error">Licensing controls need attention: {schemaError}</Notice>
      ) : null}

      <section id="waiting" className="scroll-mt-6">
        <Panel
          title={`Waiting for activation${waiting.length ? ` · ${waiting.length}` : ""}`}
          description="Schools whose licence is switched off, so their computers are read-only. Activating gives the plan's default seats; open the controls below for a custom plan or seat count."
        >
          {waiting.length === 0 ? (
            <Empty>Every school is active. A new sign-up that needs switching on will appear here.</Empty>
          ) : (
            <ul className="-mx-5 divide-y divide-divider">
              {waiting.map((school) => {
                const seen = lastContact(school.licence.devices);
                return (
                  <li
                    key={school.id}
                    className="flex flex-wrap items-center justify-between gap-x-6 gap-y-3 px-5 py-3.5"
                  >
                    <div className="min-w-0">
                      <p className="truncate text-[15px] font-semibold text-ink">{school.name}</p>
                      <p className="mt-0.5 flex flex-wrap items-center gap-x-3 gap-y-0.5 text-[12.5px] text-ink-faint">
                        <span className="font-mono">{school.code}</span>
                        {school.phone ? <span>{school.phone}</span> : null}
                        {school.email ? <span className="break-all">{school.email}</span> : null}
                        <span>
                          {school.licence.devices.length === 0
                            ? "no computers yet"
                            : `${school.licence.devices.length} computer${
                                school.licence.devices.length === 1 ? "" : "s"
                              } registered${seen ? `, last seen ${formatMoment(seen)}` : ""}`}
                        </span>
                      </p>
                    </div>
                    <QuickActivate schoolId={school.id} schoolName={school.name} />
                  </li>
                );
              })}
            </ul>
          )}
        </Panel>
      </section>

      <Panel title={`${schools.length} school${schools.length === 1 ? "" : "s"}`}>
        {schools.length === 0 ? (
          <Empty>
            No schools yet. The app creates one when a school signs up; if you
            expected rows here, the signup route on the host is not writing them.
          </Empty>
        ) : (
          <>
            <div className="hidden xl:block">
              <Table
                head={[
                  "School",
                  "Code",
                  "Location",
                  "Contact",
                  "Head teacher",
                  "Year",
                  "Setup",
                  "Licence",
                  "Created",
                  "Data",
                ]}
              >
                {rows.map((school) => (
                  <Row key={school.id}>
                    <Cell>
                      <span className="block text-[15px]">{school.name}</span>
                      <span className="block text-[13px] text-ink-faint">{school.type}</span>
                      {school.removed ? (
                        <span className="mt-1 block">
                          <Pill tone={pillTone("expired")}>removed</Pill>
                        </span>
                      ) : null}
                    </Cell>
                    <Cell className="font-mono text-[13px]">{school.code}</Cell>
                    <Cell className="text-[13px]">{school.location || "—"}</Cell>
                    <Cell className="text-[13px]">
                      {school.phone || "—"}
                      {school.email ? (
                        <span className="block text-ink-faint">{school.email}</span>
                      ) : null}
                    </Cell>
                    <Cell>{school.headTeacher || "—"}</Cell>
                    <Cell>{school.year || "—"}</Cell>
                    <Cell>
                      <span className="text-[13px]">
                        {school.configured ? "configured" : "not configured"}
                      </span>
                    </Cell>
                    <Cell>
                      <SchoolLicenceControls {...school.licence} />
                    </Cell>
                    <Cell className="text-[13px]">{school.created || "—"}</Cell>
                    <Cell>
                      <span className="flex flex-col gap-1">
                        <Link
                          href={`/accounts?school=${encodeURIComponent(school.id)}`}
                          className="text-[13px] text-primary hover:underline"
                        >
                          Accounts
                        </Link>
                        <a
                          href={`/api/export/school?school=${encodeURIComponent(school.code)}`}
                          className="text-[13px] text-primary hover:underline"
                        >
                          Export data
                        </a>
                        <RecordActions
                          collection="schools"
                          id={school.id}
                          label={school.code}
                          removed={school.removed}
                          tombstone={schoolsTombstone}
                        />
                      </span>
                    </Cell>
                  </Row>
                ))}
              </Table>
            </div>

            <div className="space-y-3 xl:hidden">
              {rows.map((school) => (
                <article
                  key={school.id}
                  className="rounded-[14px] bg-surface-alt/50 p-4 ring-1 ring-line"
                >
                  <div className="flex flex-wrap items-start justify-between gap-3">
                    <div className="min-w-0">
                      <h3 className="truncate text-[16px] font-semibold leading-tight text-ink">
                        {school.name}
                      </h3>
                      <p className="mt-1 flex flex-wrap items-center gap-x-2 gap-y-1 text-[12.5px] text-ink-faint">
                        {school.type ? <span>{school.type}</span> : null}
                        <span className="font-mono text-ink-soft">{school.code}</span>
                      </p>
                    </div>
                    <span className="flex shrink-0 flex-col items-end gap-1">
                      {school.removed ? <Pill tone={pillTone("expired")}>removed</Pill> : null}
                      <span
                        className={`rounded-full px-2.5 py-0.5 text-[12px] font-medium ring-1 ${
                          school.configured
                            ? "bg-success/12 text-success ring-success/25"
                            : "bg-surface text-ink-soft ring-line"
                        }`}
                      >
                        {school.configured ? "Configured" : "Not configured"}
                      </span>
                    </span>
                  </div>

                  <dl className="mt-3 grid gap-x-4 gap-y-2.5 sm:grid-cols-2">
                    <Detail label="Location">{school.location || "—"}</Detail>
                    <Detail label="Contact">
                      <span className="block">{school.phone || "—"}</span>
                      {school.email ? (
                        <span className="block break-all text-ink-soft">{school.email}</span>
                      ) : null}
                    </Detail>
                    <Detail label="Head teacher">{school.headTeacher || "—"}</Detail>
                    <Detail label="Academic year">{school.year || "—"}</Detail>
                    <Detail label="Created">{school.created || "—"}</Detail>
                  </dl>

                  <div className="mt-4 border-t border-divider pt-3">
                    <p className="mb-2 text-[11px] font-medium uppercase tracking-[0.1em] text-ink-faint">
                      Licence
                    </p>
                    <SchoolLicenceControls {...school.licence} />
                  </div>

                  <div className="mt-3 flex flex-wrap items-center justify-between gap-x-4 gap-y-2 border-t border-divider pt-3">
                    <span className="flex flex-wrap gap-x-4 gap-y-2">
                      <Link
                        href={`/accounts?school=${encodeURIComponent(school.id)}`}
                        className="text-[13px] text-primary hover:underline"
                      >
                        Accounts
                      </Link>
                      <a
                        href={`/api/export/school?school=${encodeURIComponent(school.code)}`}
                        className="text-[13px] text-primary hover:underline"
                      >
                        Export data
                      </a>
                    </span>
                    <RecordActions
                      collection="schools"
                      id={school.id}
                      label={school.code}
                      removed={school.removed}
                      tombstone={schoolsTombstone}
                    />
                  </div>
                </article>
              ))}
            </div>
          </>
        )}
      </Panel>
    </div>
  );
}
