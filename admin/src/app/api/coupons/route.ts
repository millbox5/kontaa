import { Forbidden, json, jsonError, requireAdminIdentity } from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import { toIsoInstant } from "@/lib/records";
import { createCoupon, setCouponActive } from "@/lib/payments/server";

/**
 * Creates a coupon, or switches one on or off.
 *
 * The panel session and CSRF check gate this route; the shared admin token
 * gates the hop to the licensing service, which owns the coupon table.
 */
export async function POST(request: Request) {
  try {
    if (!licenceServerConfigured()) {
      throw new Forbidden(400, "The licensing server is not configured on this panel.");
    }
    const { email } = requireAdminIdentity(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;

    if (body.action === "activate" || body.action === "deactivate") {
      const couponId = String(body.couponId ?? "").trim();
      if (!couponId) throw new Forbidden(400, "The coupon was not named.");
      return json(await setCouponActive(couponId, body.action === "activate", email));
    }

    const code = String(body.code ?? "").trim().toUpperCase();
    const percentOff = Number(body.percentOff ?? 0);
    if (!/^[A-Z0-9_-]{2,64}$/.test(code)) {
      throw new Forbidden(400, "Use 2–64 letters, numbers, - or _ for the code.");
    }
    if (!Number.isFinite(percentOff) || percentOff <= 0 || percentOff > 100) {
      throw new Forbidden(400, "The discount must be more than 0% and at most 100%.");
    }
    const rawMax = String(body.maxUses ?? "").trim();
    const maxUses = rawMax === "" ? null : Number(rawMax);
    if (maxUses !== null && (!Number.isInteger(maxUses) || maxUses < 1)) {
      throw new Forbidden(400, "Leave the use limit empty, or set a whole number of 1 or more.");
    }
    const validFrom = String(body.validFrom ?? "").trim();
    const validUntil = String(body.validUntil ?? "").trim();

    const coupon = await createCoupon(
      {
        code,
        percentOff,
        maxUses,
        validFrom: validFrom ? toIsoInstant(validFrom) : null,
        // A plain date means "through the end of that day".
        validUntil: validUntil
          ? toIsoInstant(
              /^\d{4}-\d{2}-\d{2}$/.test(validUntil) ? `${validUntil}T23:59:59Z` : validUntil,
            )
          : null,
        notes: String(body.notes ?? "").slice(0, 255),
      },
      email,
    );
    return json(coupon);
  } catch (error) {
    return jsonError(error);
  }
}
