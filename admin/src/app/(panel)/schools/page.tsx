import Link from "next/link";

import { Cell, Empty, Notice, Panel, Row, Table } from "@/components/ui";
import { SchoolLicenceControls, type PlanChoice } from "@/components/schools/licence-controls";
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
import { pocketbaseMessage } from "@/lib/pocketbase";
import { day, flag, text } from "@/lib/records";
import { listSchools } from "@/lib/schools";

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

export default async function SchoolsPage() {
  const { pb } = await currentAdmin();
  const [schools, plans] = await Promise.all([listSchools(pb), planChoices()]);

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

      <Panel title={`${schools.length} school${schools.length === 1 ? "" : "s"}`}>
        {schools.length === 0 ? (
          <Empty>
            No schools yet. The app creates one when a school signs up; if you
            expected rows here, the signup route on the host is not writing them.
          </Empty>
        ) : (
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
            {schools.map((school) => {
              const code = text(school, "code") || school.id;
              const location = [
                text(school, "village"),
                text(school, "cell"),
                text(school, "sector"),
                text(school, "district"),
              ]
                .filter(Boolean)
                .join(" · ");
              return (
                <Row key={school.id}>
                  <Cell>
                    <span className="block text-[15px]">{text(school, "name") || "—"}</span>
                    <span className="block text-[13px] text-ink-faint">{text(school, "type")}</span>
                  </Cell>
                  <Cell className="font-mono text-[13px]">{code}</Cell>
                  <Cell className="text-[13px]">{location || "—"}</Cell>
                  <Cell className="text-[13px]">
                    {text(school, "phone") || "—"}
                    {text(school, "email") ? (
                      <span className="block text-ink-faint">{text(school, "email")}</span>
                    ) : null}
                  </Cell>
                  <Cell>{text(school, "head_teacher_name", "headTeacherName") || "—"}</Cell>
                  <Cell>{text(school, "academic_year") || "—"}</Cell>
                  <Cell>
                    <span className="text-[13px]">
                      {flag(school, "is_configured") ? "configured" : "not configured"}
                    </span>
                  </Cell>
                  <Cell>
                    <SchoolLicenceControls
                      schoolId={school.id}
                      schoolCode={code}
                      {...schoolLicence(school)}
                      used={seatsUsed(devicesBySchool.get(school.id) ?? [])}
                      plans={plans}
                      devices={(devicesBySchool.get(school.id) ?? []).map((device) => ({
                        id: device.id,
                        label: text(device, "device_label"),
                        machineId: text(device, "machine_id"),
                        kind: text(device, "kind") || "computer",
                        status: text(device, "status") || "active",
                        appVersion: text(device, "app_version"),
                        lastSeenAt: text(device, "last_seen_at"),
                      }))}
                    />
                  </Cell>
                  <Cell className="text-[13px]">{day(school, "created") || "—"}</Cell>
                  <Cell>
                    <span className="flex flex-col gap-1">
                      <Link
                        href={`/accounts?school=${encodeURIComponent(school.id)}`}
                        className="text-[13px] text-primary hover:underline"
                      >
                        Accounts
                      </Link>
                      <a
                        href={`/api/export/school?school=${encodeURIComponent(code)}`}
                        className="text-[13px] text-primary hover:underline"
                      >
                        Export data
                      </a>
                    </span>
                  </Cell>
                </Row>
              );
            })}
          </Table>
        )}
      </Panel>
    </div>
  );
}
