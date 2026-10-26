import { PlanEditor } from "@/components/payments/plan-editor";
import { Notice, PageHeader } from "@/components/ui";
import { licenceServerConfigured } from "@/lib/env";
import { listPlans, type Plan } from "@/lib/payments/server";

export const metadata = { title: "Plans & seats" };

/**
 * The plans schools can buy: price per month, computers per licence, months
 * per payment and the features unlocked. Seats on a licence that already
 * exists are changed from the Licences screen.
 */
export default async function PlansPage() {
  const enabled = licenceServerConfigured();
  let plans: Plan[] = [];
  let failure = "";
  if (enabled) {
    try {
      plans = await listPlans();
    } catch (error) {
      failure = error instanceof Error ? error.message : "The plans could not be read.";
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Billing"
        title="Plans & seats"
        description="What schools pay each month, how many computers a new licence covers, and how many months they may pay at once. Renewals always add time to what a school has left."
      />
      {!enabled ? (
        <Notice tone="error">
          Plans live on the licensing server. Set LICENCE_SERVER_URL and LICENCE_ADMIN_TOKEN
          and restart the panel.
        </Notice>
      ) : failure ? (
        <Notice tone="error">
          {failure}
          {failure.includes("404") || failure.includes("Not Found")
            ? " — the licensing server needs the latest version for plans."
            : ""}
        </Notice>
      ) : (
        <PlanEditor plans={plans} />
      )}
    </div>
  );
}
