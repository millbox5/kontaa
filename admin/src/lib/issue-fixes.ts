/**
 * The one-click fixes behind the Issues board.
 *
 * Each fix does what an operator would otherwise do by hand on the Schools
 * page, with sensible defaults, writes the same audit row, and then closes the
 * recorded issues it cured so they leave the board immediately instead of
 * waiting for the school's next check-in.
 */

import type PocketBase from "pocketbase";

import { Forbidden } from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import {
  listLicenceDevices,
  removeLicenceDevice,
  restoreLicenceDevice,
  schoolLicence,
  seatsUsed,
  setSchoolLicence,
} from "@/lib/licence/activation";
import { activationDefaults, allowedPlans, planOptions } from "@/lib/licence/allowed-plans";
import { call } from "@/lib/licence/server";
import { invalidateIssues } from "@/lib/issues";
import { logAction } from "@/lib/registry";
import { text } from "@/lib/records";
import { pocketbaseMessage } from "@/lib/pocketbase";

export const FIXES = [
  "activate",
  "addSeat",
  "restoreDevices",
  "freeSeats",
  "dismiss",
  "reopen",
] as const;
export type Fix = (typeof FIXES)[number];

export interface FixRequest {
  fix: Fix;
  schoolId: string;
  deviceIds: string[];
  recordedIds: number[];
}

const MAX_SEATS = 500;

/** Narrows an untrusted JSON body to a request, or says what is wrong with it. */
export function parseFixRequest(body: Record<string, unknown>): FixRequest {
  const fix = String(body.fix ?? "") as Fix;
  if (!FIXES.includes(fix)) {
    throw new Forbidden(400, `Choose one of ${FIXES.join(", ")}.`);
  }
  const strings = (value: unknown): string[] =>
    Array.isArray(value)
      ? value
          .filter((item): item is string => typeof item === "string" && item.trim() !== "")
          .map((item) => item.trim())
          .slice(0, 100)
      : [];
  const numbers = (value: unknown): number[] =>
    Array.isArray(value)
      ? value.filter((item): item is number => Number.isInteger(item) && item > 0).slice(0, 500)
      : [];
  return {
    fix,
    schoolId: String(body.schoolId ?? "").trim(),
    deviceIds: strings(body.deviceIds),
    recordedIds: numbers(body.recordedIds),
  };
}

function plural(count: number, one: string, many = `${one}s`): string {
  return `${count} ${count === 1 ? one : many}`;
}

/** Closes what the fix cured. Never fails the fix itself: the school is already fixed. */
async function closeReported(
  schoolCode: string,
  reasons: string[],
  actor: string,
  resolution: string,
): Promise<void> {
  if (!licenceServerConfigured()) return;
  try {
    await call("/api/v1/admin/support-issues/resolve-school", {
      body: { schoolCode, reasons, resolution },
      actor,
    });
  } catch {
    // The check-in that follows closes them anyway.
  }
}

async function loadSchool(pb: PocketBase, schoolId: string) {
  if (!schoolId) throw new Forbidden(400, "Choose a school first.");
  try {
    const school = await pb.collection("schools").getOne(schoolId);
    return {
      school,
      id: school.id,
      code: text(school, "code") || school.id,
      name: text(school, "name") || text(school, "code") || school.id,
      licence: schoolLicence(school),
    };
  } catch (error) {
    throw new Forbidden(404, pocketbaseMessage(error, "That school no longer exists."));
  }
}

export async function runFix(
  pb: PocketBase,
  actor: string,
  request: FixRequest,
): Promise<{ message: string }> {
  try {
    return await perform(pb, actor, request);
  } finally {
    invalidateIssues();
  }
}

async function perform(
  pb: PocketBase,
  actor: string,
  request: FixRequest,
): Promise<{ message: string }> {
  switch (request.fix) {
    case "activate": {
      const target = await loadSchool(pb, request.schoolId);
      if (target.licence.active) {
        await closeReported(target.code, ["inactive"], actor, "Already active.");
        return { message: `${target.name} is already active.` };
      }
      const want = activationDefaults(target.licence, await planOptions());
      await setSchoolLicence(
        pb,
        { schoolId: target.id, active: true, seats: want.seats, plan: want.plan },
        await allowedPlans(),
      );
      await logAction(pb, {
        actor,
        action: "licence.activate",
        target: target.id,
        school: target.code,
        note: `One click · plan ${want.plan} · ${plural(want.seats, "seat")}`,
      });
      await closeReported(target.code, ["inactive"], actor, "Activated from the issues board.");
      return {
        message: `Activated ${target.name} on ${want.plan} with ${plural(want.seats, "seat")}. Its computers unlock at their next check-in.`,
      };
    }

    case "addSeat": {
      const target = await loadSchool(pb, request.schoolId);
      if (!target.licence.active) {
        throw new Forbidden(409, `${target.name} is switched off. Activate it first.`);
      }
      const seats = target.licence.seats + 1;
      if (seats > MAX_SEATS) throw new Forbidden(409, `A school can have at most ${MAX_SEATS} seats.`);
      const allowed = await allowedPlans();
      const plan = allowed.includes(target.licence.plan)
        ? target.licence.plan
        : activationDefaults(target.licence, await planOptions()).plan;
      await setSchoolLicence(
        pb,
        { schoolId: target.id, active: true, seats, plan },
        allowed,
      );
      await logAction(pb, {
        actor,
        action: "licence.seat.add",
        target: target.id,
        school: target.code,
        note: `One click · ${target.licence.seats} → ${seats} seats`,
      });
      await closeReported(target.code, ["seat_limit"], actor, "A seat was added.");
      return { message: `${target.name} now has ${plural(seats, "seat")}. The blocked computer can sign in.` };
    }

    case "restoreDevices": {
      const target = await loadSchool(pb, request.schoolId);
      if (request.deviceIds.length === 0) {
        throw new Forbidden(400, "There is no computer to restore.");
      }
      for (const deviceId of request.deviceIds) {
        await restoreLicenceDevice(pb, { schoolId: target.id, deviceId });
      }
      await logAction(pb, {
        actor,
        action: "licence.device.restore",
        target: request.deviceIds.join(","),
        school: target.code,
        note: "One click · computer put back on the licence",
      });
      await closeReported(target.code, ["device_revoked"], actor, "The computer was restored.");

      const used = seatsUsed(await listLicenceDevices(pb, target.id));
      const over =
        target.licence.active && used > target.licence.seats
          ? ` The school now uses ${used} of ${target.licence.seats} seats; add a seat if it paid for more.`
          : "";
      return {
        message: `Restored ${plural(request.deviceIds.length, "computer")} for ${target.name}.${over}`,
      };
    }

    case "freeSeats": {
      const target = await loadSchool(pb, request.schoolId);
      if (request.deviceIds.length === 0) {
        throw new Forbidden(400, "There is no computer to remove.");
      }
      for (const deviceId of request.deviceIds) {
        await removeLicenceDevice(pb, { schoolId: target.id, deviceId });
      }
      await logAction(pb, {
        actor,
        action: "licence.device.remove",
        target: request.deviceIds.join(","),
        school: target.code,
        note: "One click · seats of unused computers freed",
      });
      return {
        message: `Freed ${plural(request.deviceIds.length, "seat")} at ${target.name}. A computer that is still in use takes one back when it next checks in.`,
      };
    }

    case "dismiss":
    case "reopen": {
      if (request.recordedIds.length === 0) {
        throw new Forbidden(400, "Only reported problems can be dismissed.");
      }
      if (!licenceServerConfigured()) {
        throw new Forbidden(503, "The licensing server is not configured.");
      }
      const status = request.fix === "dismiss" ? "dismissed" : "open";
      for (const id of request.recordedIds) {
        await call(`/api/v1/admin/support-issues/${id}/status`, {
          body: {
            status,
            resolution: status === "dismissed" ? "Dismissed from the issues board." : "",
          },
          actor,
        });
      }
      return {
        message:
          status === "dismissed"
            ? "Dismissed. It will not come back unless you reopen it."
            : "Reopened.",
      };
    }
  }
}
