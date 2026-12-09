import { describe, expect, it } from "vitest";

import { buildOffice } from "./office";
import type { UnknownRecord } from "./pocketbase";

const now = Date.parse("2026-12-09T20:00:00Z");
const stamp = (minutesAgo: number) => new Date(now - minutesAgo * 60_000).toISOString();

describe("buildOffice", () => {
  it("joins active user sessions to school computers and reports presence", () => {
    const offices = buildOffice(
      [{ id: "school-1", code: "KON-1", name: "Kigali School" }],
      [
        {
          id: "user-1",
          school: "school-1",
          full_name: "Aline Uwase",
          email: "aline@example.test",
          role: "admin",
          status: "active",
          is_active: true,
        },
        {
          id: "user-2",
          school: "school-1",
          full_name: "Bob Ndayisaba",
          status: "suspended",
          is_active: false,
        },
      ],
      [
        {
          id: "session-1",
          school: "school-1",
          user: "user-1",
          install_id: "install-1",
          device_label: "Office laptop",
          app_version: "2.1.0",
          last_seen_at: stamp(3),
          started_at: stamp(60),
          revoked_at: "",
        },
        {
          id: "session-2",
          school: "school-1",
          user: "user-2",
          install_id: "install-2",
          device_label: "Old laptop",
          last_seen_at: stamp(45),
          started_at: stamp(180),
          revoked_at: "",
        },
      ],
      [
        {
          id: "device-1",
          school: "school-1",
          install_id: "install-1",
          device_label: "Office laptop",
          app_version: "2.1.0",
          last_seen_at: stamp(3),
        },
        {
          id: "device-2",
          school: "school-1",
          install_id: "install-2",
          device_label: "Old laptop",
          app_version: "2.0.0",
          last_seen_at: stamp(45),
        },
        {
          id: "device-3",
          school: "school-1",
          install_id: "install-3",
          device_label: "Shared terminal",
          last_seen_at: stamp(4),
        },
      ] as UnknownRecord[],
      now,
    );

    expect(offices).toHaveLength(1);
    expect(offices[0].name).toBe("Kigali School");
    expect(offices[0].people.map((person) => person.name)).toEqual([
      "Aline Uwase",
      "Bob Ndayisaba",
    ]);
    expect(offices[0].people[0]).toMatchObject({
      online: true,
      enabled: true,
      computers: [{ label: "Office laptop", online: true }],
    });
    expect(offices[0].people[1]).toMatchObject({
      online: false,
      enabled: false,
      accountStatus: "suspended",
      computers: [{ label: "Old laptop", online: false }],
    });
    expect(offices[0].unassignedComputers).toMatchObject([
      { label: "Shared terminal", online: true },
    ]);
  });

  it("keeps an active session visible when no sync-device row exists", () => {
    const [school] = buildOffice(
      [],
      [{ id: "user-1", full_name: "Aline" }],
      [
        {
          id: "session-1",
          user: "user-1",
          install_id: "install-1",
          last_seen_at: stamp(2),
          started_at: stamp(10),
        },
      ],
      [],
      now,
    );

    expect(school.people[0]).toMatchObject({
      online: true,
      computers: [{ installId: "install-1", online: true }],
    });
  });
});
