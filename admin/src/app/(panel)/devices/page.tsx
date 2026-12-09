import { PlatformIcon, platformLabel, platformOf } from "@/components/platform-icon";
import { DeviceArtwork } from "@/components/device-artwork";
import { RecordActions } from "@/components/records/record-actions";
import { Cell, Empty, Panel, Row, Table } from "@/components/ui";
import { currentAdmin } from "@/lib/current-admin";
import { isRemoved, loadCollectionMetas } from "@/lib/deletions";
import { type UnknownRecord } from "@/lib/pocketbase";
import { moment, text, withinLastDay } from "@/lib/records";
import { listSchools } from "@/lib/schools";

/**
 * Which installations have been talking to the server.
 *
 * A row here is written by the sync hook on every pull
 * (`pb_hooks/sync.js:854`), so it is the closest thing to a live picture of the
 * devices a school has. Removal is offered for stale rows: Remove tombstones
 * the registration (the app re-registers itself on its next sync, so this is
 * cosmetic housekeeping), and Delete permanently runs only when the row
 * carries no tombstone and nothing points at it — sessions reference devices
 * by text, not relation, so an old install can actually be purged once it is
 * no longer needed for seat accounting.
 */
export default async function DevicesPage() {
  const { pb } = await currentAdmin();
  const [schools, metas, list] = await Promise.all([
    listSchools(pb),
    loadCollectionMetas(pb),
    pb.collection("sync_devices").getList<UnknownRecord>(1, 300, { sort: "-last_seen_at" }),
  ]);
  const devicesTombstone = metas.find((meta) => meta.name === "sync_devices")?.hasDeletedAt ?? false;
  const names = new Map(schools.map((school) => [school.id, text(school, "name") || text(school, "code")]));

  const seenToday = list.items.filter((row) => withinLastDay(text(row, "last_seen_at"))).length;

  return (
    <div className="space-y-6">
      <header>
        <h1 className="text-[28px] font-bold leading-tight text-ink">Devices</h1>
        <p className="mt-1.5 max-w-3xl text-[14px] text-ink-soft">
          {list.items.length === 0
            ? "Nothing has synced yet."
            : `${list.items.length} installation${list.items.length === 1 ? "" : "s"} registered${
                seenToday === list.items.length ? "" : `, ${seenToday} seen in the last day`
              }.`}
        </p>
      </header>

      <Panel title="Installations" description="Sorted by the most recent contact first.">
        {list.items.length === 0 ? (
          <Empty>
            A device appears here the first time it pushes or pulls. If a school
            says it has synced and the list is empty, the sync route on the host
            is the thing to check.
          </Empty>
        ) : (
          <Table head={["Device", "System", "School", "Machine", "App", "Last seen", "Last pull", ""]}>
            {list.items.map((row) => {
              const platform = platformOf(
                text(row, "platform"),
                text(row, "device_label"),
                text(row, "app_version"),
              );
              return (
                <Row key={row.id}>
                  <Cell>
                    <span className="flex items-center gap-3">
                      <DeviceArtwork platform={platform} />
                      <span className="min-w-0">
                        <span className="block truncate text-[15px]">
                          {text(row, "device_label") || (isRemoved(row) ? "removed" : "unnamed")}
                        </span>
                        <span className="block truncate font-mono text-[13px] text-ink-faint">
                          {text(row, "install_id")}
                        </span>
                      </span>
                    </span>
                  </Cell>
                  <Cell>
                    <span className="flex items-center gap-2">
                      <PlatformIcon platform={platform} size={15} />
                      <span className="text-[13px]">{platformLabel(platform)}</span>
                    </span>
                  </Cell>
                  <Cell className="text-[13px]">{names.get(text(row, "school")) || "—"}</Cell>
                  <Cell className="font-mono text-[13px]">{text(row, "machine_id") || "—"}</Cell>
                  <Cell className="text-[13px]">{text(row, "app_version") || "—"}</Cell>
                  <Cell className="text-[13px]">{moment(row, "last_seen_at") || "—"}</Cell>
                  <Cell className="text-[13px]">{moment(row, "last_pull_at") || "never"}</Cell>
                  <Cell>
                    <RecordActions
                      collection="sync_devices"
                      id={row.id}
                      label={text(row, "device_label") || text(row, "install_id") || row.id}
                      removed={isRemoved(row)}
                      tombstone={devicesTombstone}
                    />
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
