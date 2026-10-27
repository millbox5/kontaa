import { TruncatePanel } from "@/components/system/truncate-panel";
import { Cell, Empty, Notice, PageHeader, Panel, Row, StatCard, Table } from "@/components/ui";
import { currentAdmin } from "@/lib/current-admin";
import { licenceServerConfigured } from "@/lib/env";
import { tallyCollections } from "@/lib/system";

/**
 * The one page whose whole purpose is to destroy data.
 *
 * It exists because the alternative — clearing collections by hand in the
 * PocketBase dashboard and forgetting the licensing server — leaves the next
 * school inheriting test licences. The counts are read first and shown, so the
 * operator sees what is about to go rather than a generic warning.
 */
export default async function DangerPage() {
  const { pb } = await currentAdmin();
  const counts = await tallyCollections(pb).catch(() => null);
  const total = counts?.reduce((sum, row) => sum + row.count, 0) ?? 0;
  const server = licenceServerConfigured();

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Irreversible"
        title="Danger zone"
        description="Remove every school, account, licence and synced record so a fresh deployment starts clean. Read the two lists below before using it."
      />

      <StatCard
        label="Records on PocketBase"
        value={counts ? total.toLocaleString() : "—"}
        note={
          counts
            ? "Across the synced collections and the panel's licence registry."
            : "The panel could not count them just now. The action below still reports what it removes."
        }
        tone="danger"
      />

      <Panel
        title="What will be erased"
        description="Everything the product treats as a school's data, plus the panel's licence registry and audit trail."
      >
        {counts ? (
          <Table head={["Collection", "Records"]}>
            {counts.map((row) => (
              <Row key={row.collection}>
                <Cell className="font-mono text-[13px]">{row.collection}</Cell>
                <Cell>{row.count.toLocaleString()}</Cell>
              </Row>
            ))}
          </Table>
        ) : (
          <Empty>
            The panel could not read the collections to count them. That does not stop
            the wipe; it reports how many rows each collection lost.
          </Empty>
        )}
        <p className="mt-3 text-[12.5px] text-ink-faint">
          Collections are emptied children first, so no relation holds a row back.
        </p>
        {server ? null : (
          <div className="mt-4">
            <Notice>
              LICENCE_SERVER_URL is not set, so only PocketBase will be cleared.
            </Notice>
          </div>
        )}
      </Panel>

      <Panel
        title="What is kept"
        description="Configuration and the way back in, so this reset does not lock anyone out or lose the release files."
      >
        <ul className="list-disc space-y-1.5 pl-5 text-[13.5px] text-ink-soft">
          <li>PocketBase superusers, including the account you are signed in as.</li>
          <li>Whole-instance and per-school backups already on the PocketBase host.</li>
          <li>App releases and their files, on the licensing server and GitHub.</li>
          <li>
            <span className="font-mono text-[13px]">plans</span> on the licensing
            server — prices and seat rules, not school data.
          </li>
        </ul>
      </Panel>

      <Panel
        title="Erase all system data"
        description="Use this before handover, after testing, or whenever the panel should look like a new install."
      >
        <TruncatePanel />
      </Panel>
    </div>
  );
}
