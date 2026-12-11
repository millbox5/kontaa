import { Forbidden, json, jsonError, requireAdminIdentity } from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import { savePlan } from "@/lib/payments/server";

const TIERS = new Set(["basic", "standard", "premium"]);

function wholeNumber(value: unknown, label: string, min: number, max: number): number {
  const n = Number(value);
  if (!Number.isInteger(n) || n < min || n > max) {
    throw new Forbidden(400, `${label} must be a whole number from ${min} to ${max}.`);
  }
  return n;
}

/**
 * Creates or updates a price plan on the licensing server, which owns the
 * plans table and charges schools from it.
 */
export async function POST(request: Request) {
  try {
    if (!licenceServerConfigured()) {
      throw new Forbidden(400, "The licensing server is not configured on this panel.");
    }
    const { email } = requireAdminIdentity(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;

    const code = String(body.code ?? "").trim().toLowerCase();
    if (!/^[a-z0-9][a-z0-9_-]{1,31}$/.test(code)) {
      throw new Forbidden(400, "Use 2–32 lowercase letters, digits, - or _ for the plan code.");
    }
    const name = String(body.name ?? "").trim();
    if (!name) throw new Forbidden(400, "Give the plan a name.");
    const tier = String(body.tier ?? "standard");
    if (!TIERS.has(tier)) throw new Forbidden(400, "Choose basic, standard or premium features.");

    const plan = await savePlan(
      {
        code,
        name: name.slice(0, 96),
        tier: tier as "basic" | "standard" | "premium",
        monthlyPrice: wholeNumber(body.monthlyPrice, "The monthly price", 0, 100_000_000),
        seats: wholeNumber(body.seats, "Seats", 1, 500),
        maxMonths: wholeNumber(body.maxMonths, "Months per payment", 1, 60),
        description: String(body.description ?? "").slice(0, 255),
        active: body.active !== false,
        isDefault: body.isDefault === true,
        sortOrder: wholeNumber(body.sortOrder ?? 0, "The order", 0, 1000),
      },
      email,
    );
    return json(plan);
  } catch (error) {
    return jsonError(error);
  }
}
