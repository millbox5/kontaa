import { CopyButton } from "@/components/copy-button";
import { IssueForm } from "@/components/licences/issue-form";
import { RevokeAction } from "@/components/licences/revoke-action";
import {
  ServerCodeActions,
  ServerDeviceActions,
  ServerLicenceActions,
} from "@/components/licences/server-actions";
import { VerifyForm } from "@/components/licences/verify-form";
import { PlatformIcon, platformLabel, platformOf } from "@/components/platform-icon";
import { Cell, Empty, Notice, Panel, Pill, Row, Table, pillTone } from "@/components/ui";
import { currentAdmin } from "@/lib/current-admin";
import { licenceServerConfigured } from "@/lib/env";
import {
  listServerEvents,
  listServerLicences,
  type ServerEvent,
  type ServerLicence,
} from "@/lib/licence/server";
import { day, formatMoment, isPast, number, text } from "@/lib/records";
import { listLicences } from "@/lib/registry";
import { listSchools } from "@/lib/schools";

/**
 * The licence screen: mint a key, read the registry, check a key a school is
 * holding.
 *
 * A licence key is the product's paywall and its support ticket at the same
 * time, so all three live on one page — issuing without reading back what is
 * already out there is how a school ends up with two terms.
 */
export default async function LicencesPage() {
  const { pb } = await currentAdmin();
  const [rows, schools] = await Promise.all([listLicences(pb), listSchools(pb)]);

  const serverEnabled = licenceServerConfigured();
  let serverRows: ServerLicence[] = [];
  let serverEvents: ServerEvent[] = [];
  let serverError = "";
  if (serverEnabled) {
    try {
      [serverRows, serverEvents] = await Promise.all([
        listServerLicences(),
        // The audit trail is a nice-to-have: never fail the page over it.
        listServerEvents().catch(() => [] as ServerEvent[]),
      ]);
    } catch (error) {
      serverError =
        error instanceof Error ? error.message : "The licensing server could not be read.";
    }
  }

  return (
    <div className="space-y-6">
      <header>
        <h1 className="text-[28px] font-bold leading-tight text-ink">Licences</h1>
        <p className="mt-1.5 max-w-3xl text-[14px] text-ink-soft">
          {serverEnabled
            ? "Server-managed licences, their single-use codes, seats and devices. The app verifies each signed token locally and checks in every few hours."
            : "Every key this panel has minted, and the school it belongs to. A key is signed with your own Ed25519 secret and checked by the app at startup; nothing here needs the app to be online."}
        </p>
      </header>

      <Notice tone={serverEnabled ? "ok" : "error"}>
        {serverEnabled
          ? "Six-digit activation is on. Issue a licence with the number of computers, then send each code to the school."
          : "Six-digit activation is off because LICENCE_SERVER_URL or LICENCE_ADMIN_TOKEN is missing. The form below can only mint an offline key. Set both values and restart the panel to issue activation codes."}
      </Notice>

      <Panel
        title="Issue a licence"
        description={
          serverEnabled
            ? "Choose how many computers need access. Each computer gets one six-digit code; the school types it under Settings → Licence and it works once."
            : "The school pastes the offline result into Settings → Licence and writes are enabled at once."
        }
      >
        <IssueForm
          schools={schools.map((s) => ({
            code: text(s, "code"),
            name: text(s, "name"),
            email: text(s, "email"),
          }))}
          server={serverEnabled}
        />
      </Panel>

      {serverEnabled ? (
        <Panel
          title="Server licences"
          description="Seats, codes and devices held by the licensing authority. A revoked device loses writes at its next heartbeat."
        >
          {serverError ? (
            <Notice tone="error">{serverError}</Notice>
          ) : serverRows.length === 0 ? (
            <Empty>No server-managed licences have been issued yet.</Empty>
          ) : (
            <div className="space-y-4">
              {serverRows.map((licence) => (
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
                        {licence.seatsUsed}/{licence.seats} seats
                        {licence.phonesUsed ? ` · ${licence.phonesUsed} phone${licence.phonesUsed === 1 ? "" : "s"}` : ""}
                        {" · "}
                        {licence.planCode ?? licence.plan}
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
                      <span className="text-danger sm:col-span-3">
                        Revoked: {licence.revokedReason}
                      </span>
                    ) : null}
                    {licence.suspendedReason ? (
                      <span className="text-warning sm:col-span-3">
                        Suspended: {licence.suspendedReason}
                      </span>
                    ) : null}
                  </div>
                  <div className="grid gap-4 p-3 lg:grid-cols-2">
                    <div>
                      <h4 className="mb-2 text-[13px] font-medium uppercase tracking-wide text-ink-soft">
                        Codes
                      </h4>
                      <Table head={["Seat", "Status", "Device", "Last seen", ""]}>
                        {licence.codes.map((code) => (
                          <Row key={code.codeId}>
                            <Cell>{code.seatNo}</Cell>
                            <Cell>
                              <Pill tone={pillTone(code.status)}>{code.status}</Pill>
                            </Cell>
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
                      <h4 className="mb-2 text-[13px] font-medium uppercase tracking-wide text-ink-soft">
                        Devices
                      </h4>
                      <Table head={["Name", "Status", "Last seen", ""]}>
                        {licence.devices.map((device) => (
                          <Row key={device.deviceId}>
                            <Cell>
                              <span className="flex items-center gap-2">
                                <PlatformIcon
                                  platform={platformOf("", device.name, device.appVersion)}
                                />
                                <span className="min-w-0">
                                  <span className="block">{device.name || "Unnamed"}</span>
                                  <span className="block text-[12px] text-ink-faint">
                                    {device.kind === "phone"
                                      ? `Phone · paired from ${device.pairedBy || "a computer"} · no seat`
                                      : platformLabel(platformOf("", device.name, device.appVersion))}
                                  </span>
                                  <span className="block font-mono text-[13px] text-ink-faint">
                                    {device.machineId.slice(0, 18)}…
                                  </span>
                                </span>
                              </span>
                            </Cell>
                            <Cell>
                              <Pill tone={pillTone(device.status)}>{device.status}</Pill>
                            </Cell>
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
                  <LicenceActivity
                    events={serverEvents.filter((event) => event.licenceId === licence.licenceId)}
                  />
                </article>
              ))}
            </div>
          )}
        </Panel>
      ) : null}

      <Panel title="Check a key" description="Verifies against the public key the app ships with.">
        <VerifyForm />
      </Panel>

      <Panel
        title="Registry"
        description="Keys are stored with the operator who issued them. Revoking is bookkeeping for support, not a remote kill switch."
      >
        {rows.length === 0 ? (
          <Empty>Nothing has been issued from this panel yet.</Empty>
        ) : (
          <Table
            head={[
              "School",
              "Plan",
              "Seats",
              "Term",
              "Issued",
              "Expires",
              "Status",
              "Key",
              "",
            ]}
          >
            {rows.map((row) => {
              const status = text(row, "status") || "active";
              const expires = text(row, "expires_at");
              const expired = status === "active" && expires && isPast(expires);
              const key = text(row, "key");
              return (
                <Row key={row.id}>
                  <Cell>
                    <span className="block text-[15px]">{text(row, "school_name") || "—"}</span>
                    <span className="block font-mono text-[13px] text-ink-faint">
                      {text(row, "school_id")}
                    </span>
                  </Cell>
                  <Cell>{text(row, "plan")}</Cell>
                  <Cell>{number(row, "seats") ?? "—"}</Cell>
                  <Cell>{text(row, "duration_label") || "lifetime"}</Cell>
                  <Cell>{day(row, "issued_at", "created") || "—"}</Cell>
                  <Cell>{expires ? day(row, "expires_at") : "Never"}</Cell>
                  <Cell>
                    <Pill tone={status === "revoked" ? "revoked" : expired ? "pending" : "active"}>
                      {status === "revoked"
                        ? "revoked"
                        : expired
                          ? "expired"
                          : status}
                    </Pill>
                    {status === "revoked" ? (
                      <span className="mt-1 block max-w-[24ch] text-[13px] text-ink-faint">
                        {text(row, "revoked_reason")}
                      </span>
                    ) : null}
                  </Cell>
                  <Cell className="max-w-[16ch]">
                    {key ? (
                      <span className="flex items-center gap-2">
                        <span className="truncate font-mono text-[13px]" title={key}>
                          {key.slice(0, 12)}…
                        </span>
                        <CopyButton text={key} label="Copy" />
                      </span>
                    ) : (
                      <span className="text-[13px] text-ink-faint">
                        issued before keys were stored
                      </span>
                    )}
                  </Cell>
                  <Cell>
                    {status === "revoked" ? null : (
                      <RevokeAction id={row.id} licenceId={text(row, "licence_id") || row.id} />
                    )}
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

/** Plain wording for the licensing server's audit events. */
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
            <span
              className={
                event.event.startsWith("phone_") ? "font-medium text-primary" : "font-medium"
              }
            >
              {EVENT_LABELS[event.event] ?? event.event.replaceAll("_", " ")}
            </span>
            <span className="min-w-0 text-ink-soft">{event.detail}</span>
          </li>
        ))}
      </ul>
    </details>
  );
}
