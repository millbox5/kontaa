import { PlatformIcon, platformLabel, platformOf } from "@/components/platform-icon";
import { Cell, Empty, Panel, Row, Table } from "@/components/ui";
import { currentAdmin } from "@/lib/current-admin";
import { type UnknownRecord } from "@/lib/pocketbase";
import { moment, text, withinLastDay } from "@/lib/records";
import { listSchools } from "@/lib/schools";

/**
 * Which installations have been talking to the server.
 *
 * A row here is written by the sync hook on every pull
 * (`pb_hooks/sync.js:854`), so it is the closest thing to a live picture of the
 * devices a school has. There is nothing to change: a stale row is not a fault,
 * it is a laptop that has not been opened, and the app re-registers itself the
 * next time it syncs.
 */
export default async function DevicesPage() {
  const { pb } = await currentAdmin();
  const [schools, list] = await Promise.all([
    listSchools(pb),
    pb.collection("sync_devices").getList<UnknownRecord>(1, 300, { sort: "-last_seen_at" }),
  ]);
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
          <Table head={["Device", "System", "School", "Machine", "App", "Last seen", "Last pull"]}>
            {list.items.map((row) => {
              const platform = platformOf(
                text(row, "platform"),
                text(row, "device_label"),
                text(row, "app_version"),
              );
              return (
                <Row key={row.id}>
                  <Cell>
                    <span className="block text-[15px]">{text(row, "device_label") || "unnamed"}</span>
                    <span className="block font-mono text-[13px] text-ink-faint">
                      {text(row, "install_id")}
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
                </Row>
              );
            })}
          </Table>
        )}
      </Panel>
    </div>
  );
}
