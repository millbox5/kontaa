/**
 * Coupons and licence payments, read and changed through the licensing
 * authority with the shared admin token. The panel never sees gateway
 * credentials or activation codes.
 */

import { call } from "@/lib/licence/server";

export interface Coupon {
  id: string;
  code: string;
  percentOff: number;
  maxUses: number | null;
  usedCount: number;
  active: boolean;
  notes: string;
  createdBy: string;
  validFrom: string | null;
  validUntil: string | null;
  createdAt: string | null;
}

export interface Payment {
  id: string;
  request_txn_id: string;
  kind: string;
  status: string;
  school_code: string;
  school_name: string;
  phone: string;
  months: number;
  subtotal: number;
  coupon_code: string | null;
  discount_percent: number;
  discount: number;
  amount: number;
  currency: string;
  licence_id: string | null;
  provider_txn_id: string | null;
  provider_ref: string | null;
  provider_code: string | null;
  provider_message: string | null;
  created_at: string | null;
  paid_at: string | null;
  fulfilled_at: string | null;
}

export async function listCoupons(): Promise<Coupon[]> {
  return (await call<{ coupons: Coupon[] }>("/api/v1/admin/coupons")).coupons;
}

export async function createCoupon(
  request: {
    code: string;
    percentOff: number;
    maxUses: number | null;
    validFrom: string | null;
    validUntil: string | null;
    notes: string;
  },
  actor: string,
): Promise<Coupon> {
  return call<Coupon>("/api/v1/admin/coupons", { body: request, actor });
}

export async function setCouponActive(
  couponId: string,
  active: boolean,
  actor: string,
): Promise<Coupon> {
  return call<Coupon>(
    `/api/v1/admin/coupons/${encodeURIComponent(couponId)}/${active ? "activate" : "deactivate"}`,
    { body: {}, actor },
  );
}

export async function listPayments(): Promise<Payment[]> {
  return (await call<{ payments: Payment[] }>("/api/v1/admin/payments?limit=200")).payments;
}

/** Re-checks every unsettled payment of the last [days] with InTouchPay. */
export async function reconcilePayments(
  actor: string,
  days = 90,
): Promise<{ checked: number; paid: number; failed: number; fulfilled: number }> {
  return call(`/api/v1/admin/payments/reconcile?days=${days}`, { body: {}, actor });
}

export async function markPaymentPaid(
  paymentId: string,
  reference: string,
  actor: string,
): Promise<Payment> {
  return call<Payment>(
    `/api/v1/admin/payments/${encodeURIComponent(paymentId)}/mark-paid`,
    { body: { reference }, actor },
  );
}

export interface Plan {
  code: string;
  name: string;
  tier: "basic" | "standard" | "premium";
  features: string[];
  monthlyPrice: number;
  currency: string;
  seats: number;
  maxMonths: number;
  description: string;
  active: boolean;
  isDefault: boolean;
  sortOrder: number;
}

export async function listPlans(): Promise<Plan[]> {
  return (await call<{ plans: Plan[] }>("/api/v1/admin/plans")).plans;
}

export async function savePlan(plan: Omit<Plan, "features" | "currency">, actor: string): Promise<Plan> {
  return (await call<{ plan: Plan }>("/api/v1/admin/plans", { method: "PUT", body: plan, actor })).plan;
}
