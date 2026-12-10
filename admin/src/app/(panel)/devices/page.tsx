import { PlatformIcon, platformOf } from "@/components/platform-icon";
import { Cell, Empty, PageHeader, Panel, Row, Table } from "@/components/ui";
import { officeSnapshot } from "@/lib/office-server";
import { formatMoment } from "@/lib/records";

export default async function DevicesPage() {
  const { devices, generatedAt } = await officeSnapshot();
  const now = Date.parse(generatedAt);
  const seenToday = devices.filter((device) => {
    const seen = Date.parse(device.lastSeenAt);
    return Number.isFinite(seen) && now - seen < 24 * 60 * 60 * 1000;
  }).length;

  return (
    <div className="space-y-6">
      <PageHeader
        title="Devices"
        description={
          devices.length === 0
            ? "Nothing has synced yet."
            : `${devices.length} installation${devices.length === 1 ? "" : "s"} registered${
                seenToday === devices.length ? "" : `, ${seenToday} seen in the last day`
              }.`
        }
      />

      <Panel title="Installations" description="Sorted by the most recent contact first.">
        {devices.length === 0 ? (
          <Empty>
            A device appears here the first time it pushes or pulls. If a school
            says it has synced and the list is empty, the sync route on the host
            is the thing to check.
          </Empty>
        ) : (
          <Table head={["Device", "School", "Machine", "App", "Last seen", "Last pull"]}>
            {devices.map((device) => (
              <Row key={device.id}>
                <Cell>
                  <span className="flex items-center gap-3">
                    <PlatformIcon platform={platformOf("", device.label, device.appVersion)} />
                    <span className="min-w-0">
                      <span className="block truncate text-[15px]">{device.label || "unnamed"}</span>
                      <span className="block truncate font-mono text-[13px] text-ink-faint">
                        {device.installId}
                      </span>
                    </span>
                  </span>
                </Cell>
                <Cell className="text-[13px]">{device.schoolName || device.schoolCode || "—"}</Cell>
                <Cell className="font-mono text-[13px]">{device.machineId || "—"}</Cell>
                <Cell className="text-[13px]">{device.appVersion || "—"}</Cell>
                <Cell className="text-[13px]">
                  {device.lastSeenAt ? formatMoment(device.lastSeenAt) : "—"}
                </Cell>
                <Cell className="text-[13px]">
                  {device.lastPullAt ? formatMoment(device.lastPullAt) : "never"}
                </Cell>
              </Row>
            ))}
          </Table>
        )}
      </Panel>
    </div>
  );
}
