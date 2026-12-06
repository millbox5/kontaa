/**
 * PocketBase-backed activation: one boolean and a seat count on the school.
 *
 * The panel writes these fields directly with its superuser client. The same
 * shape is read by the licensing service when a computer checks in, so a school
 * never receives a key or a code to type.
 */

import type PocketBase from "pocketbase";

import { pbFilter, pocketbaseMessage, type UnknownRecord } from "../pocketbase";
import { number, text } from "../records";

export const SCHOOL_ACTIVE_FIELD = "licence_active";
export const SCHOOL_SEATS_FIELD = "licence_seats";
export const SCHOOL_PLAN_FIELD = "licence_plan";
export const LICENCE_DEVICES_COLLECTION = "licence_devices";

export interface SchoolDeviceRow extends UnknownRecord {
  school?: unknown;
  install_id?: string;
  machine_id?: string;
  device_label?: string;
  app_version?: string;
  kind?: string;
  status?: string;
  last_seen_at?: string;
}

type FieldSpec = {
  name: string;
  type: "bool" | "number" | "text" | "date" | "relation";
  onlyInt?: boolean;
  min?: number;
  max?: number;
  collectionId?: string;
  maxSelect?: number;
  cascadeDelete?: boolean;
};

type CollectionMeta = {
  id: string;
  name?: string;
  fields?: unknown[];
  listRule?: string | null;
  viewRule?: string | null;
  createRule?: string | null;
  updateRule?: string | null;
  deleteRule?: string | null;
};

const SCHOOL_FIELDS: FieldSpec[] = [
  { name: SCHOOL_ACTIVE_FIELD, type: "bool" },
  { name: SCHOOL_SEATS_FIELD, type: "number", onlyInt: true, min: 0, max: 500 },
  { name: SCHOOL_PLAN_FIELD, type: "text" },
];

const DEVICE_FIELDS: FieldSpec[] = [
  { name: "install_id", type: "text" },
  { name: "machine_id", type: "text" },
  { name: "device_label", type: "text" },
  { name: "app_version", type: "text" },
  { name: "kind", type: "text" },
  { name: "status", type: "text" },
  { name: "last_seen_at", type: "date" },
];

const RULE_FIELDS = [
  "listRule",
  "viewRule",
  "createRule",
  "updateRule",
  "deleteRule",
] as const;

const COLLECTION_BODY = {
  type: "base",
  listRule: null,
  viewRule: null,
  createRule: null,
  updateRule: null,
  deleteRule: null,
};

function spec(field: FieldSpec): Record<string, unknown> {
  return {
    type: field.type,
    name: field.name,
    ...(field.onlyInt ? { onlyInt: true } : {}),
    ...(field.min !== undefined ? { min: field.min } : {}),
    ...(field.max !== undefined ? { max: field.max } : {}),
    ...(field.collectionId ? { collectionId: field.collectionId } : {}),
    ...(field.maxSelect !== undefined ? { maxSelect: field.maxSelect } : {}),
    ...(field.cascadeDelete !== undefined ? { cascadeDelete: field.cascadeDelete } : {}),
  };
}

function statusOf(error: unknown): number | undefined {
  return (error as { status?: number } | null | undefined)?.status;
}

async function readMeta(pb: PocketBase, name: string): Promise<CollectionMeta> {
  try {
    return (await pb.send(`/api/collections/${encodeURIComponent(name)}`, {})) as CollectionMeta;
  } catch (error) {
    if (statusOf(error) === 404) {
      throw new Error(
        `The panel could not find the "${name}" collection on PocketBase. ` +
          "Restore the collection before changing a school licence.",
      );
    }
    throw new Error(
      `The panel could not read the "${name}" collection from PocketBase: ` +
        `${error instanceof Error ? error.message : "the request failed"}.`,
    );
  }
}

function fieldNames(meta: CollectionMeta): Set<string> {
  if (!Array.isArray(meta.fields)) return new Set();
  return new Set(
    meta.fields
      .map((field) => (field as { name?: unknown }).name)
      .filter((name): name is string => typeof name === "string"),
  );
}

async function addFields(
  pb: PocketBase,
  meta: CollectionMeta,
  fields: FieldSpec[],
  closeRules = false,
): Promise<CollectionMeta> {
  const present = fieldNames(meta);
  const missing = fields.filter((field) => !present.has(field.name));
  const openRules = closeRules
    ? RULE_FIELDS.filter((rule) => meta[rule] !== null && meta[rule] !== undefined)
    : [];
  if (!missing.length && !openRules.length) return meta;

  await pb.send(`/api/collections/${encodeURIComponent(meta.id)}`, {
    method: "PATCH",
    body: {
      fields: [
        ...(Array.isArray(meta.fields) ? meta.fields : []),
        ...missing.map(spec),
      ],
      ...Object.fromEntries(openRules.map((rule) => [rule, null])),
    },
  });
  return readMeta(pb, meta.name ?? meta.id);
}

async function createDevices(pb: PocketBase, schoolCollectionId: string): Promise<CollectionMeta> {
  const fields: FieldSpec[] = [
    {
      name: "school",
      type: "relation",
      collectionId: schoolCollectionId,
      maxSelect: 1,
      cascadeDelete: false,
    },
    ...DEVICE_FIELDS,
  ];
  try {
    await pb.send("/api/collections", {
      method: "POST",
      body: {
        ...COLLECTION_BODY,
        name: LICENCE_DEVICES_COLLECTION,
        fields: fields.map(spec),
      },
    });
  } catch (error) {
    throw new Error(
      `The panel needs a "${LICENCE_DEVICES_COLLECTION}" collection and could not create it: ` +
        `${error instanceof Error ? error.message : "the request failed"}. ` +
        "Give this account permission to create collections, or add it from the PocketBase dashboard.",
    );
  }
  return readMeta(pb, LICENCE_DEVICES_COLLECTION);
}

let ensuring: Promise<void> | null = null;

/**
 * Makes sure the two school fields and the device collection exist.
 *
 * Memoised per process like the panel registry: the writes are cheap but not
 * free, and every schools page load should not pay for them.
 */
export function ensureSchoolLicenceSchema(pb: PocketBase): Promise<void> {
  ensuring ??= (async () => {
    const schools = await readMeta(pb, "schools");
    const withFields = await addFields(pb, schools, SCHOOL_FIELDS);

    let devices: CollectionMeta;
    try {
      devices = await readMeta(pb, LICENCE_DEVICES_COLLECTION);
    } catch (error) {
      if (!/could not find/.test(error instanceof Error ? error.message : "")) throw error;
      devices = await createDevices(pb, withFields.id);
    }

    const relation: FieldSpec = {
      name: "school",
      type: "relation",
      collectionId: withFields.id,
      maxSelect: 1,
      cascadeDelete: false,
    };
    await addFields(pb, devices, [relation, ...DEVICE_FIELDS], true);
  })().catch((error) => {
    ensuring = null;
    throw error;
  });
  return ensuring;
}

export function resetSchoolLicenceSchemaCache(): void {
  ensuring = null;
}

/** Relation fields can arrive as an id or as a one-item array. */
function relationId(value: unknown): string {
  if (Array.isArray(value)) return String(value[0] ?? "");
  return typeof value === "string" ? value : "";
}

export async function listLicenceDevices(
  pb: PocketBase,
  schoolId?: string,
): Promise<SchoolDeviceRow[]> {
  const list = await pb.collection(LICENCE_DEVICES_COLLECTION).getList<SchoolDeviceRow>(
    1,
    500,
    {
      ...(schoolId ? { filter: pbFilter("school", schoolId) } : {}),
      sort: "-last_seen_at",
    },
  );
  return list.items;
}

/** Active computers, which is the number a seat limit applies to. */
export function seatsUsed(devices: SchoolDeviceRow[]): number {
  return devices.filter(
    (device) =>
      text(device, "status") === "active" && text(device, "kind") !== "phone",
  ).length;
}

export class LicenceInputError extends Error {}

export interface SchoolLicenceUpdate {
  schoolId: string;
  active: boolean;
  seats: number;
  plan: string;
}

/**
 * Checks what an operator sent before anything reaches PocketBase.
 *
 * An active school with zero seats would lock out every computer, and a typo in
 * the plan name would leave the app showing a tier the school did not buy. Both
 * are refused here rather than repaired silently.
 */
export function parseSchoolLicenceUpdate(
  input: Record<string, unknown>,
  plans: readonly string[],
): SchoolLicenceUpdate {
  const schoolId = String(input.schoolId ?? "").trim();
  if (!schoolId) throw new LicenceInputError("Choose a school first.");

  if (typeof input.active !== "boolean") {
    throw new LicenceInputError("Say whether the school should be active.");
  }
  const active = input.active;

  const seats = Number(input.seats);
  if (!Number.isInteger(seats) || seats < 0 || seats > 500) {
    throw new LicenceInputError("Seats must be a whole number from 0 to 500.");
  }
  if (active && seats < 1) {
    throw new LicenceInputError("An active school needs at least one seat.");
  }

  const plan = String(input.plan ?? "").trim().toLowerCase();
  if (active && !plan) throw new LicenceInputError("Choose a plan.");
  if (active && !plans.includes(plan)) {
    throw new LicenceInputError(`Choose one of these plans: ${plans.join(", ")}.`);
  }
  if (plan && !/^[a-z0-9][a-z0-9_-]{1,63}$/.test(plan)) {
    throw new LicenceInputError("The plan code must be lowercase letters, digits, - or _.");
  }

  return { schoolId, active, seats, plan };
}

export async function setSchoolLicence(
  pb: PocketBase,
  input: Record<string, unknown>,
  plans: readonly string[],
): Promise<UnknownRecord> {
  const update = parseSchoolLicenceUpdate(input, plans);
  const schemaProblem = await repairSchema(pb);

  const school = await pb.collection("schools").getOne<UnknownRecord>(update.schoolId);
  const currentPlan = text(school, SCHOOL_PLAN_FIELD);
  const body: Record<string, unknown> = {
    [SCHOOL_ACTIVE_FIELD]: update.active,
    [SCHOOL_SEATS_FIELD]: update.seats,
  };
  if (update.plan) body[SCHOOL_PLAN_FIELD] = update.plan;
  else if (!currentPlan) body[SCHOOL_PLAN_FIELD] = "standard";

  try {
    return await pb.collection("schools").update(update.schoolId, body);
  } catch (error) {
    throw withSchemaProblem(error, schemaProblem);
  }
}

export function removeLicenceDevice(
  pb: PocketBase,
  input: Record<string, unknown>,
): Promise<UnknownRecord> {
  return setDeviceStatus(pb, input, "revoked");
}

/**
 * Puts a removed computer back on its school's licence.
 *
 * Check-in only refuses a computer that is currently `revoked`, and an already
 * known computer is never turned away for a full seat list, so flipping the
 * status is the whole fix.
 */
export function restoreLicenceDevice(
  pb: PocketBase,
  input: Record<string, unknown>,
): Promise<UnknownRecord> {
  return setDeviceStatus(pb, input, "active");
}

async function setDeviceStatus(
  pb: PocketBase,
  input: Record<string, unknown>,
  status: "active" | "revoked",
): Promise<UnknownRecord> {
  const schoolId = String(input.schoolId ?? "").trim();
  const deviceId = String(input.deviceId ?? "").trim();
  if (!schoolId || !deviceId) {
    throw new LicenceInputError("Choose a device first.");
  }

  const schemaProblem = await repairSchema(pb);
  try {
    const device = await pb.collection(LICENCE_DEVICES_COLLECTION).getOne<UnknownRecord>(deviceId);
    if (relationId(device.school) !== schoolId) {
      throw new LicenceInputError("That device belongs to another school.");
    }
    if (text(device, "status") === status) return device;

    return await pb.collection(LICENCE_DEVICES_COLLECTION).update(deviceId, { status });
  } catch (error) {
    if (error instanceof LicenceInputError) throw error;
    throw withSchemaProblem(error, schemaProblem);
  }
}

/**
 * The schema repair is a convenience, not a gate.
 *
 * A PocketBase host can refuse collection changes (read-only data directory,
 * restricted superuser) while still accepting record updates. In that case the
 * operator should still be able to activate a school whose fields already
 * exist; the update itself gives the final answer.
 */
async function repairSchema(pb: PocketBase): Promise<string> {
  try {
    await ensureSchoolLicenceSchema(pb);
    return "";
  } catch (error) {
    return pocketbaseMessage(error, "The activation fields could not be prepared.");
  }
}

function withSchemaProblem(error: unknown, schemaProblem: string): unknown {
  if (!schemaProblem || error instanceof LicenceInputError) return error;
  const reason = pocketbaseMessage(error, "PocketBase refused the change.");
  return new Error(
    `${reason} The activation fields could not be prepared first: ${schemaProblem}`,
  );
}

/** Seats and plan straight off a school record, for the page and the API. */
export function schoolLicence(school: UnknownRecord) {
  return {
    active: school[SCHOOL_ACTIVE_FIELD] === true || school[SCHOOL_ACTIVE_FIELD] === 1,
    seats: number(school, SCHOOL_SEATS_FIELD) ?? 0,
    plan: text(school, SCHOOL_PLAN_FIELD) || "standard",
  };
}
