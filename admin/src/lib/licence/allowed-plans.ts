/**
 * Which plans the panel will put on a school, and what a one-click activation
 * should pick when the operator has not chosen.
 *
 * Both the Schools page and the issue fixes go through here so there is one
 * answer, and so the switch keeps working when the billing server is down.
 */

import { licenceServerConfigured } from "@/lib/env";
import { LICENCE_PLANS } from "@/lib/licence/plans";
import { listPlans } from "@/lib/payments/server";

export interface PlanOption {
  code: string;
  name: string;
  seats: number;
  isDefault: boolean;
}

function titled(code: string): string {
  return code.slice(0, 1).toUpperCase() + code.slice(1);
}

/** Built-in tiers, used when the licensing server has nothing better to say. */
export function fallbackPlanOptions(): PlanOption[] {
  return LICENCE_PLANS.map((code) => ({
    code,
    name: titled(code),
    seats: 1,
    isDefault: code === "standard",
  }));
}

/** Active plans from the licensing server, or the built-in tiers. */
export async function planOptions(): Promise<PlanOption[]> {
  if (!licenceServerConfigured()) return fallbackPlanOptions();
  try {
    const plans = (await listPlans())
      .filter((plan) => plan.active && plan.code)
      .map((plan) => ({
        code: plan.code,
        name: plan.name || titled(plan.code),
        seats: plan.seats,
        isDefault: plan.isDefault,
      }));
    return plans.length ? plans : fallbackPlanOptions();
  } catch {
    return fallbackPlanOptions();
  }
}

/** Plan codes accepted on a school: the built-in tiers plus any custom active plan. */
export async function allowedPlans(): Promise<string[]> {
  const codes = new Set<string>(LICENCE_PLANS);
  if (!licenceServerConfigured()) return [...codes];
  try {
    for (const plan of await listPlans()) {
      if (plan.active && plan.code) codes.add(plan.code);
    }
  } catch {
    // The activation switch must keep working when billing is unreachable.
  }
  return [...codes];
}

/**
 * The plan and seat count a one-click activation uses.
 *
 * A school that already has a plan keeps it and never loses seats; a brand new
 * one gets the default plan with that plan's seats.
 */
export function activationDefaults(
  current: { plan: string; seats: number },
  options: PlanOption[],
): { plan: string; seats: number } {
  const own = options.find((option) => option.code === current.plan);
  const chosen = own ?? options.find((option) => option.isDefault) ?? options[0];
  const plan = chosen?.code ?? (current.plan || "standard");
  const seats = Math.max(current.seats, chosen?.seats ?? 1, 1);
  return { plan, seats: Math.min(seats, 500) };
}
