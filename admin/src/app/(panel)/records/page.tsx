import Link from "next/link";

import { RecordActions } from "@/components/records/record-actions";
import { Cell, Empty, Notice, Panel, Pill, Row, Select, Table, pillTone } from "@/components/ui";
import { currentAdmin } from "@/lib/current-admin";
import {
  DELETABLE_COLLECTIONS,
  isRemoved,
  loadCollectionMetas,
  recordLabel,
  type CollectionMeta,
} from "@/lib/deletions";
import { pbFilter, pocketbaseMessage, type UnknownRecord } from "@/lib/pocketbase";
import { moment, text } from "@/lib/records";
import { listSchools } from "@/lib/schools";

/**
 * Every synced record, removable without breaking anything.
 *
 * Operators used to reach for PocketBase's own dashboard for this and meet two
 * bad answers: a delete refused by some relation they could not see, or — worse,
 * with cascade switched on to make the error go away — a requisition deleted
 * because an approver left. This screen cannot do either: Remove is a tombstone
 * (`deleted_at`, reversible, synced to devices exactly like the app's own
 * deletes), and Delete permanently is offered only after the panel has run the
 * dependency scan PocketBase should have: if any live row still points here,
 * the delete is refused and the error names the collection, field and ids.
 *
 * The list is one collection at a time, filtered by school, because a call
 * arrives as "delete item XYZ at GS Kigarama", never as "show me everything".
 */

const SEARCHABLE = ["code", "username", "name", "device_label", "install_id", "client_id"];

function searchFilter(q: string, meta: CollectionMeta | undefined): string {
  const fields = SEARCHABLE.filter((name) => meta?.fields.includes(name));
  if (!fields.length || !q) return "";
  const value = q.replace(/\\/g, "\\\\").replace(/'/g, "\\'");
  return `(${fields.map((name) => `${name} ~ '${value}'`).join(" || ")})`;
}

export default async function RecordsPage({
  searchParams,
}: {
  searchParams: Promise<{ collection?: string; school?: string; q?: string; removed?: string }>;
}) {
  const { collection: wanted, school, q, removed } = await searchParams;
  const { pb } = await currentAdmin();

  const chosen = DELETABLE_COLLECTIONS.includes(wanted as (typeof DELETABLE_COLLECTIONS)[number])
    ? (wanted as string)
    : "items";

  const [schools, metas] = await Promise.all([listSchools(pb), loadCollectionMetas(pb)]);
  const meta = metas.find((item) => item.name === chosen);
  const names = new Map(
    schools.map((row) => [row.id, text(row, "name") || text(row, "code") || row.id]),
  );

  const filters: string[] = [];
  if (school && meta?.fields.includes("school")) filters.push(pbFilter("school", school));
  const search = searchFilter((q ?? "").trim(), meta);
  if (search) filters.push(search);
  if (meta?.hasDeletedAt) {
    filters.push(removed === "1" ? "deleted_at != ''" : "deleted_at = ''");
  }

  let rows: UnknownRecord[] = [];
  let total = 0;
  let error = "";
  const query = { filter: filters.join(" && ") };
  try {
    try {
      const page = await pb.collection(chosen).getList<UnknownRecord>(1, 100, {
        ...query,
        sort: "-updated",
      });
      rows = page.items;
      total = page.totalItems;
    } catch (cause) {
      // A refused sort is the server saying "that field is not here", not a fault.
      const refusal = pocketbaseMessage(cause);
      if (!/something went wrong/i.test(refusal)) throw cause;
      const page = await pb.collection(chosen).getList<UnknownRecord>(1, 100, query);
      rows = page.items;
      total = page.totalItems;
    }
  } catch (cause) {
    error = pocketbaseMessage(cause, `The panel could not read "${chosen}".`);
  }

  const showSchoolChips = Boolean(meta?.fields.includes("school"));
  const href = (override: Record<string, string | null>) => {
    const params = new URLSearchParams();
    const merged = { collection: chosen, school: school ?? "", q: q ?? "", removed: removed ?? "", ...override };
    for (const [key, value] of Object.entries(merged)) if (value) params.set(key, value);
    return `/records?${params.toString()}`;
  };

  return (
    <div className="space-y-6">
      <header>
        <h1 className="text-[28px] font-bold leading-tight text-ink">Records</h1>
        <p className="mt-1.5 max-w-3xl text-[14px] text-ink-soft">
          Remove, restore, or permanently delete one row at a time. Removal is a
          reversible tombstone that never breaks a relation; permanent deletion
          only runs once nothing alive points at the row any more.
        </p>
      </header>

      <div className="flex flex-wrap items-end gap-3">
        <form method="GET" action="/records" className="flex flex-wrap items-end gap-2">
          <input type="hidden" name="collection" value={chosen} />
          {school ? <input type="hidden" name="school" value={school} /> : null}
          {removed === "1" ? <input type="hidden" name="removed" value="1" /> : null}
          <label className="block">
            <span className="mb-1 block text-[12px] font-medium text-ink-soft">Collection</span>
            <Select name="collection" defaultValue={chosen} className="min-w-[180px]">
              {DELETABLE_COLLECTIONS.map((name) => (
                <option key={name} value={name}>
                  {name}
                </option>
              ))}
            </Select>
          </label>
          <label className="block">
            <span className="mb-1 block text-[12px] font-medium text-ink-soft">Search</span>
            <input
              name="q"
              defaultValue={q ?? ""}
              placeholder="code, name, username…"
              className="min-h-[40px] w-[220px] rounded-[10px] bg-inset px-3 text-[14px] text-ink ring-1 ring-line outline-none focus:ring-2 focus:ring-primary/70"
            />
          </label>
          <button
            type="submit"
            className="min-h-[40px] rounded-[10px] bg-surface-alt px-4 text-[14px] font-medium text-ink ring-1 ring-line hover:bg-surface-raised"
          >
            Search
          </button>
        </form>
        <Link
          href={href({ removed: removed === "1" ? null : "1" })}
          className={`min-h-[40px] rounded-full px-4 py-2 text-[13px] font-medium ring-1 ${
            removed === "1"
              ? "bg-warning/15 text-warning ring-warning/30"
              : "text-ink-soft ring-line hover:bg-surface-alt hover:text-ink"
          }`}
        >
          {removed === "1" ? "Showing removed — back to live" : "Show removed rows"}
        </Link>
      </div>

      {showSchoolChips ? (
        <nav className="flex flex-wrap gap-2 text-[15px]">
          <Link
            href={href({ school: null })}
            className={`rounded-full px-3 py-1 text-[13px] font-medium ring-1 transition-colors ${
              school ? "text-ink-soft ring-line hover:bg-surface-alt" : "bg-primary/15 text-primary ring-primary/30"
            }`}
          >
            All schools
          </Link>
          {schools.map((row) => {
            const active = school === row.id;
            return (
              <Link
                key={row.id}
                href={href({ school: active ? null : row.id })}
                className={`rounded-full px-3 py-1 text-[13px] font-medium ring-1 transition-colors ${
                  active
                    ? "bg-primary/15 text-primary ring-primary/30"
                    : "text-ink-soft ring-line hover:bg-surface-alt hover:text-ink"
                }`}
              >
                {text(row, "name") || text(row, "code") || row.id}
              </Link>
            );
          })}
        </nav>
      ) : null}

      {error ? <Notice tone="error">{error}</Notice> : null}

      <Panel
        title={`${chosen}${total ? ` — ${total} record${total === 1 ? "" : "s"}` : ""}`}
        description="One page of up to 100 rows, newest first. The actions column explains itself on click."
      >
        {rows.length === 0 && !error ? (
          <Empty>
            Nothing matches. {removed === "1" ? "No removed rows here. " : ""}
            Switch collection, clear the school filter, or change the search.
          </Empty>
        ) : (
          <Table head={["Record", "School", "State", "Updated", ""]}>
            {rows.map((row) => {
              const gone = isRemoved(row);
              const status = text(row, "status");
              return (
                <Row key={String(row.id)}>
                  <Cell>
                    <span className="block text-[15px]">{recordLabel(row)}</span>
                    <span className="block font-mono text-[12px] text-ink-faint">{String(row.id)}</span>
                  </Cell>
                  <Cell className="text-[13px]">
                    {names.get(text(row, "school")) || (meta?.fields.includes("school") ? "—" : "")}
                  </Cell>
                  <Cell>
                    {gone ? (
                      <Pill tone="revoked">removed</Pill>
                    ) : status ? (
                      <Pill tone={pillTone(status)}>{status}</Pill>
                    ) : (
                      <Pill tone="active">live</Pill>
                    )}
                  </Cell>
                  <Cell className="text-[13px]">{moment(row, "updated", "updated_at") || "—"}</Cell>
                  <Cell>
                    <RecordActions
                      collection={chosen}
                      id={String(row.id)}
                      label={recordLabel(row)}
                      removed={gone}
                      tombstone={Boolean(meta?.hasDeletedAt)}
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
