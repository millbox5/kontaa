import { Forbidden, json, jsonError, requireAdminIdentity, requireConfirmation } from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import { markPaymentPaid, reconcilePayments } from "@/lib/payments/server";

/**
 * Marks a payment as paid when InTouchPay confirmed it but its callback never
 * reached the server. This issues or extends the licence, so it needs the
 * payment id typed back as confirmation and a reference from the statement.
 */
export async function POST(request: Request) {
  try {
    if (!licenceServerConfigured()) {
      throw new Forbidden(400, "The licensing server is not configured on this panel.");
    }
    const { email } = requireAdminIdentity(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;
    if (body.action === "reconcile") {
      try {
        return json(await reconcilePayments(email));
      } catch (error) {
        if (error instanceof Error && /not found/i.test(error.message)) {
          throw new Forbidden(
            502,
            "The licence server is older than this panel and cannot check payments yet. Redeploy it from main.",
          );
        }
        throw error;
      }
    }
    const paymentId = String(body.paymentId ?? "").trim();
    if (!paymentId) throw new Forbidden(400, "The payment was not named.");
    requireConfirmation(body, paymentId);
    const reference = String(body.reference ?? "").trim();
    if (reference.length < 3) {
      throw new Forbidden(400, "Give the InTouchPay or mobile money reference.");
    }
    return json(await markPaymentPaid(paymentId, reference, email));
  } catch (error) {
    return jsonError(error);
  }
}
