import { IssueForm } from "@/components/licences/issue-form";
import {
  ServerCodeActions,
  ServerDeviceActions,
  ServerLicenceActions,
} from "@/components/licences/server-actions";
import { PlatformIcon, platformLabel, platformOf } from "@/components/platform-icon";
import { Cell, Empty, Notice, Panel, Pill, Row, Table, pillTone } from "@/components/ui";
import { currentAdminAccount } from "@/lib/admin-session";
import { accessSchools } from "@/lib/access/server";
import { licenceServerConfigured } from "@/lib/env";
import {
  listServerEvents,
  listServerLicences,
  type ServerEvent,
  type ServerLicence,
} from "@/lib/licence/server";
import { formatMoment } from "@/lib/records";

export default async function LicencesPage() {
  await currentAdminAccount();
  const configured = licenceServerConfigured();
  let schools: { code: string; name: string }[] = [];
  let licences: ServerLicence[] = [];
  let events: ServerEvent[] = [];
  let error = "";

  if (configured) {
    try {
      const [schoolRows, serverRows, serverEvents] = await Promise.all([
        accessSchools(),
        listServerLicences(),
        listServerEvents().catch(() => [] as ServerEvent[]),
      ]);
      schools = schoolRows.map(({ code, name }) => ({ code, name }));
      licences = serverRows;
      events = serverEvents;
    } catch (cause) {
      error = cause instanceof Error ? cause.message : "The licensing backend could not be reached.";
    }
  }

  return (
    <div className="space-y-6">
      <header>
        <h1 className="text-[28px] font-bold leading-tight text-ink">Licences</h1>
        <p className="mt-1.5 max-w-3xl text-[14px] text-ink-soft">
          Issue and manage school access, activation codes, seats, and registered devices through the Python backend.
        </p>
      </header>

      {!configured ? (
        <Notice tone="error">Set LICENCE_SERVER_URL to the Python backend to manage licences.</Notice>
      ) : (
        <>
          {error ? <Notice tone="error">{error}</Notice> : null}
          <Panel title="Issue a licence" description="The backend creates one single-use activation code per seat.">
            <IssueForm
              schools={schools}
              server
            />
          </Panel>

          <Panel title={`Server licences · ${licences.length}`}>
            {licences.length === 0 ? (
              error ? null : <Empty>No server-managed licences have been issued yet.</Empty>
            ) : (
              <div className="space-y-4">
                {licences.map((licence) => (
                  <article key={licence.licenceId} className="rounded-[14px] bg-surface-alt/40 ring-1 ring-line">
                    <header className="flex flex-wrap items-start justify-between gap-3 border-b border-line px-4 py-3">
                      <div>
                        <h3 className="text-[18px] font-medium">{licence.schoolName}</h3>
                        <p className="font-mono text-[13px] text-ink-faint">
                          {licence.schoolCode} · {licence.licenceId}
                        </p>
                      </div>
                      <div className="flex flex-wrap items-center gap-3">
                        <Pill tone={pillTone(licence.status)}>{licence.status}</Pill>
                        <span className="text-[13px] text-ink-soft">
                          {licence.seatsUsed}/{licence.seats} seats · {licence.planCode ?? licence.plan}
                        </span>
                        <ServerLicenceActions
                          licenceId={licence.licenceId}
                          status={licence.status}
                          seats={licence.seats}
                          expiresAt={licence.expiresAt}
                        />
                      </div>
                    </header>
                    <div className="grid gap-x-6 gap-y-1 border-b border-line px-3 py-2 text-[13px] sm:grid-cols-3">
                      <span>Issued {formatMoment(licence.issuedAt)}</span>
                      <span>Expires {formatMoment(licence.expiresAt)}</span>
                      <span>Term {licence.durationLabel || "—"}</span>
                      {licence.revokedReason ? (
                        <span className="text-danger sm:col-span-3">Revoked: {licence.revokedReason}</span>
                      ) : null}
                      {licence.suspendedReason ? (
                        <span className="text-warning sm:col-span-3">Suspended: {licence.suspendedReason}</span>
                      ) : null}
                    </div>
                    <div className="grid gap-4 p-3 lg:grid-cols-2">
                      <div>
                        <h4 className="mb-2 text-[13px] font-medium uppercase tracking-wide text-ink-soft">Codes</h4>
                        <Table head={["Seat", "Status", "Device", "Last seen", ""]}>
                          {licence.codes.map((code) => (
                            <Row key={code.codeId}>
                              <Cell>{code.seatNo}</Cell>
                              <Cell><Pill tone={pillTone(code.status)}>{code.status}</Pill></Cell>
                              <Cell>{code.deviceName || "—"}</Cell>
                              <Cell>{code.lastSeenAt ? formatMoment(code.lastSeenAt) : "—"}</Cell>
                              <Cell>
                                <ServerCodeActions
                                  licenceId={licence.licenceId}
                                  codeId={code.codeId}
                                  status={code.status}
                                />
                              </Cell>
                            </Row>
                          ))}
                        </Table>
                      </div>
                      <div>
                        <h4 className="mb-2 text-[13px] font-medium uppercase tracking-wide text-ink-soft">Devices</h4>
                        <Table head={["Name", "Status", "Last seen", ""]}>
                          {licence.devices.map((device) => (
                            <Row key={device.deviceId}>
                              <Cell>
                                <span className="flex items-center gap-2">
                                  <PlatformIcon platform={platformOf("", device.name, device.appVersion)} />
                                  <span>
                                    <span className="block">{device.name || "Unnamed"}</span>
                                    <span className="block text-[12px] text-ink-faint">
                                      {device.kind === "phone"
                                        ? `Phone · paired from ${device.pairedBy || "a computer"} · no seat`
                                        : platformLabel(platformOf("", device.name, device.appVersion))}
                                    </span>
                                  </span>
                                </span>
                              </Cell>
                              <Cell><Pill tone={pillTone(device.status)}>{device.status}</Pill></Cell>
                              <Cell>{formatMoment(device.lastSeenAt ?? "") || "—"}</Cell>
                              <Cell>
                                <ServerDeviceActions
                                  licenceId={licence.licenceId}
                                  deviceId={device.deviceId}
                                  status={device.status}
                                  kind={device.kind}
                                />
                              </Cell>
                            </Row>
                          ))}
                        </Table>
                      </div>
                    </div>
                    <LicenceActivity events={events.filter((event) => event.licenceId === licence.licenceId)} />
                  </article>
                ))}
              </div>
            )}
          </Panel>
        </>
      )}
    </div>
  );
}

const EVENT_LABELS: Record<string, string> = {
  licence_issued: "Licence issued",
  device_activated: "Computer activated",
  activation_refused: "Activation refused",
  heartbeat_refused: "Check-in refused",
  code_reissued: "Code reissued",
  device_revoked: "Device removed",
  device_approved: "Hardware change approved",
  device_mismatch: "Hardware changed",
  phone_pairing_started: "QR code shown for a phone",
  phone_paired: "Phone paired",
  phone_pairing_refused: "Phone pairing refused",
  phone_released: "Phone allowed to pair again",
  licence_revoked: "Licence revoked",
  licence_suspended: "Licence suspended",
  licence_resumed: "Licence resumed",
  licence_extended: "Licence extended",
  seats_changed: "Seats changed",
};

function LicenceActivity({ events }: { events: ServerEvent[] }) {
  if (events.length === 0) return null;
  return (
    <details className="border-t border-line px-3 py-2">
      <summary className="cursor-pointer text-[13px] font-medium uppercase tracking-wide text-ink-soft">
        Recent activity ({events.length})
      </summary>
      <ul className="mt-2 space-y-1.5">
        {events.slice(0, 25).map((event) => (
          <li key={event.id} className="flex flex-wrap gap-x-3 text-[13px]">
            <span className="w-36 shrink-0 text-ink-faint">{formatMoment(event.createdAt)}</span>
            <span className="font-medium">{EVENT_LABELS[event.event] ?? event.event.replaceAll("_", " ")}</span>
            <span className="min-w-0 text-ink-soft">{event.detail}</span>
          </li>
        ))}
      </ul>
    </details>
  );
}
