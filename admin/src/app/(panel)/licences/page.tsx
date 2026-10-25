import { CopyButton } from "@/components/copy-button";
import { IssueForm } from "@/components/licences/issue-form";
import { RevokeAction } from "@/components/licences/revoke-action";
import { VerifyForm } from "@/components/licences/verify-form";
import { Cell, Empty, Panel, Pill, Row, Table } from "@/components/ui";
import { currentAdmin } from "@/lib/current-admin";
import { day, isPast, number, text } from "@/lib/records";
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

  return (
    <div className="space-y-6">
      <header>
        <h1 className="text-[32px] font-bold leading-tight">Licences</h1>
        <p className="mt-1 max-w-prose text-[15px] text-ink-soft">
          Every key this panel has minted, and the school it belongs to. A key is
          signed with your own Ed25519 secret and checked by the app at startup;
          nothing here needs the app to be online.
        </p>
      </header>

      <Panel
        title="Issue a licence"
        description="The school pastes the result into Settings → Licence and writes are enabled at once."
      >
        <IssueForm schools={schools.map((s) => ({ code: text(s, "code"), name: text(s, "name") }))} />
      </Panel>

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
