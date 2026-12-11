import Link from "next/link";

import { Cell, Empty, Notice, Panel, Pill, Row, Select, Table, pillTone } from "@/components/ui";
import { accessSchools } from "@/lib/access/server";
import { call } from "@/lib/licence/server";
import { moment } from "@/lib/records";

const ENTITIES = [
  "roles",
  "categories",
  "departments",
  "stores",
  "suppliers",
  "items",
  "users",
  "department_approvers",
  "requisitions",
  "requisition_lines",
  "requisition_approvals",
  "stock_takes",
  "stock_take_lines",
  "stock_movements",
] as const;

interface AdminRecord {
  id: string;
  label: string;
  schoolCode: string;
  status: string;
  updatedAt: string;
  removed: boolean;
}

interface RecordsResult {
  entities: string[];
  records: AdminRecord[];
  total: number;
  page: number;
  limit: number;
}

export default async function RecordsPage({
  searchParams,
}: {
  searchParams: Promise<{
    collection?: string;
    school?: string;
    q?: string;
    removed?: string;
    page?: string;
  }>;
}) {
  const { collection, school, q, removed, page } = await searchParams;
  const chosen = ENTITIES.includes(collection as (typeof ENTITIES)[number])
    ? collection!
    : "items";
  const currentPage = Math.max(1, Math.min(Number(page) || 1, 100_000));
  const params = new URLSearchParams({
    entity: chosen,
    page: String(currentPage),
    limit: "100",
  });
  if (school) params.set("school", school);
  if (q?.trim()) params.set("q", q.trim());
  if (removed === "1") params.set("removed", "true");

  let result: RecordsResult | null = null;
  let schools: Awaited<ReturnType<typeof accessSchools>> = [];
  let error = "";
  try {
    [result, schools] = await Promise.all([
      call<RecordsResult>(`/api/v1/admin/records?${params.toString()}`),
      accessSchools(),
    ]);
  } catch (cause) {
    error = cause instanceof Error ? cause.message : "The backend could not load records.";
  }
  const records = result?.records ?? [];
  const total = result?.total ?? 0;
  const totalPages = Math.max(1, Math.ceil(total / (result?.limit ?? 100)));

  const href = (override: Record<string, string | null>) => {
    const values: Record<string, string | null> = {
      collection: chosen,
      school: school ?? null,
      q: q?.trim() || null,
      removed: removed === "1" ? "1" : null,
      page: currentPage > 1 ? String(currentPage) : null,
      ...override,
    };
    const next = new URLSearchParams();
    for (const [key, value] of Object.entries(values)) {
      if (value) next.set(key, value);
    }
    return `/records${next.size ? `?${next.toString()}` : ""}`;
  };

  return (
    <div className="space-y-6">
      <header>
        <h1 className="text-[28px] font-bold leading-tight text-ink">Records</h1>
        <p className="mt-1.5 max-w-3xl text-[14px] text-ink-soft">
          Read-only view of records stored in the Python backend and MySQL. Use the
          app to make changes; this screen does not delete or alter records.
        </p>
      </header>

      <form method="GET" action="/records" className="flex flex-wrap items-end gap-2">
        <label className="block">
          <span className="mb-1 block text-[12px] font-medium text-ink-soft">Collection</span>
          <Select name="collection" defaultValue={chosen} className="min-w-[180px]">
            {ENTITIES.map((name) => (
              <option key={name} value={name}>{name}</option>
            ))}
          </Select>
        </label>
        <label className="block">
          <span className="mb-1 block text-[12px] font-medium text-ink-soft">School</span>
          <Select name="school" defaultValue={school ?? ""} className="min-w-[180px]">
            <option value="">All schools</option>
            {schools.map((row) => (
              <option key={row.code} value={row.code}>{row.name}</option>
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
        <label className="flex min-h-[40px] items-center gap-2 px-2 text-[13px] text-ink-soft">
          <input type="checkbox" name="removed" value="1" defaultChecked={removed === "1"} />
          Include removed
        </label>
        <button
          type="submit"
          className="min-h-[40px] rounded-[10px] bg-surface-alt px-4 text-[14px] font-medium text-ink ring-1 ring-line hover:bg-surface-raised"
        >
          Search
        </button>
      </form>

      {error ? <Notice tone="error">{error}</Notice> : null}

      <Panel
        title={`${chosen}${total ? ` — ${total} record${total === 1 ? "" : "s"}` : ""}`}
        description={`Page ${currentPage} of ${totalPages}; up to 100 records per page.`}
      >
        {records.length === 0 && !error ? (
          <Empty>Nothing matches these filters.</Empty>
        ) : records.length > 0 ? (
          <Table head={["Record", "School", "State", "Updated"]}>
            {records.map((record) => (
              <Row key={`${record.schoolCode}:${record.id}`}>
                <Cell>
                  <span className="block text-[15px]">{record.label || record.id}</span>
                  <span className="block font-mono text-[12px] text-ink-faint">{record.id}</span>
                </Cell>
                <Cell className="font-mono text-[13px]">{record.schoolCode || "—"}</Cell>
                <Cell>
                  {record.removed ? (
                    <Pill tone="revoked">removed</Pill>
                  ) : record.status ? (
                    <Pill tone={pillTone(record.status)}>{record.status}</Pill>
                  ) : (
                    <Pill tone="active">live</Pill>
                  )}
                </Cell>
                <Cell className="text-[13px]">
                  {moment({ updated: record.updatedAt }, "updated") || "—"}
                </Cell>
              </Row>
            ))}
          </Table>
        ) : null}
        <div className="mt-4 flex items-center justify-between text-[13px]">
          <Link
            href={href({ page: currentPage > 1 ? String(currentPage - 1) : null })}
            aria-disabled={currentPage <= 1}
            className={currentPage <= 1 ? "pointer-events-none text-ink-faint" : "text-primary hover:underline"}
          >
            Previous
          </Link>
          <span className="text-ink-faint">{currentPage} / {totalPages}</span>
          <Link
            href={href({ page: currentPage < totalPages ? String(currentPage + 1) : null })}
            aria-disabled={currentPage >= totalPages}
            className={currentPage >= totalPages ? "pointer-events-none text-ink-faint" : "text-primary hover:underline"}
          >
            Next
          </Link>
        </div>
      </Panel>
    </div>
  );
}
