import { CouponForm } from "@/components/payments/coupon-form";
import { NetworkLogo, networkLabel } from "@/components/payments/network-logo";
import {
  CouponToggle,
  MarkPaidAction,
  ReconcileButton,
} from "@/components/payments/payment-actions";
import { Cell, Empty, Notice, Panel, Pill, Row, Table } from "@/components/ui";
import { currentAdminAccount } from "@/lib/admin-session";
import { licenceServerConfigured } from "@/lib/env";
import { listCoupons, listPayments, type Coupon, type Payment } from "@/lib/payments/server";
import { formatMoment } from "@/lib/records";

function money(value: number, currency = "RWF"): string {
  return `${new Intl.NumberFormat("en-RW").format(value)} ${currency}`;
}

function statusTone(status: string): "active" | "revoked" | "pending" | "neutral" {
  if (status === "paid") return "active";
  if (status === "failed" || status === "expired") return "revoked";
  if (status === "pending") return "pending";
  return "neutral";
}

/**
 * Licence payments made from the app with mobile money, and the coupons that
 * discount them. Schools pay at the monthly price; a coupon takes a percentage
 * off at checkout.
 */
export default async function PaymentsPage() {
  await currentAdminAccount();
  const enabled = licenceServerConfigured();

  let coupons: Coupon[] = [];
  let payments: Payment[] = [];
  let error = "";
  if (enabled) {
    try {
      [coupons, payments] = await Promise.all([listCoupons(), listPayments()]);
    } catch (cause) {
      error = cause instanceof Error ? cause.message : "The licensing server could not be read.";
    }
  }

  return (
    <div className="space-y-6">
      <header>
        <h1 className="text-[28px] font-bold leading-tight text-ink">Payments</h1>
        <p className="mt-1.5 max-w-3xl text-[14px] text-ink-soft">
          Schools buy or renew their licence in the app with MTN MoMo or Airtel Money through
          InTouchPay. The licence turns on by itself once the payment is approved.
        </p>
      </header>

      {!enabled ? (
        <Notice tone="error">
          Set LICENCE_SERVER_URL to the Python backend to manage payments and coupons.
        </Notice>
      ) : null}
      {error ? <Notice tone="error">{error}</Notice> : null}

      <Panel
        title="Create a coupon"
        description="A coupon takes a percentage off the price. Give the code to a school; they enter it at checkout."
      >
        <CouponForm />
      </Panel>

      <Panel title="Coupons" description="Uses count only payments that went through.">
        {coupons.length === 0 ? (
          <Empty>No coupons yet.</Empty>
        ) : (
          <Table head={["Code", "Discount", "Used", "Valid", "Status", "Notes", ""]}>
            {coupons.map((coupon) => (
              <Row key={coupon.id}>
                <Cell className="font-mono">{coupon.code}</Cell>
                <Cell>{coupon.percentOff}%</Cell>
                <Cell>
                  {coupon.usedCount}
                  {coupon.maxUses ? ` / ${coupon.maxUses}` : ""}
                </Cell>
                <Cell className="text-[13px]">
                  {coupon.validFrom ? formatMoment(coupon.validFrom) : "Now"} →{" "}
                  {coupon.validUntil ? formatMoment(coupon.validUntil) : "no end"}
                </Cell>
                <Cell>
                  <Pill tone={coupon.active ? "active" : "neutral"}>
                    {coupon.active ? "on" : "off"}
                  </Pill>
                </Cell>
                <Cell className="text-[13px] text-ink-soft">{coupon.notes || "—"}</Cell>
                <Cell>
                  <CouponToggle couponId={coupon.id} active={coupon.active} />
                </Cell>
              </Row>
            ))}
          </Table>
        )}
      </Panel>

      <Panel
        title="Payments"
        description="Newest first. The server confirms unsettled payments with InTouchPay every minute; Mark paid is only for one InTouchPay cannot confirm."
        actions={enabled ? <ReconcileButton /> : undefined}
      >
        {payments.length === 0 ? (
          <Empty>No payments yet.</Empty>
        ) : (
          <Table head={["When", "School", "Phone", "Months", "Amount", "Coupon", "Status", "Licence", ""]}>
            {payments.map((payment) => (
              <Row key={payment.id}>
                <Cell className="text-[13px]">
                  {payment.created_at ? formatMoment(payment.created_at) : "—"}
                </Cell>
                <Cell>
                  <span className="block">{payment.school_name}</span>
                  <span className="block font-mono text-[13px] text-ink-faint">
                    {payment.school_code} · {payment.kind}
                  </span>
                </Cell>
                <Cell>
                  <span className="flex items-center gap-2">
                    <NetworkLogo phone={payment.phone} size={26} />
                    <span className="font-mono text-[13px]">{payment.phone}</span>
                  </span>
                  <span className="mt-1 block text-[12px] text-ink-faint">
                    {networkLabel(payment.phone)}
                  </span>
                </Cell>
                <Cell>{payment.months}</Cell>
                <Cell>
                  {money(payment.amount, payment.currency)}
                  {payment.discount > 0 ? (
                    <span className="block text-[13px] text-ink-faint">
                      was {money(payment.subtotal, payment.currency)}
                    </span>
                  ) : null}
                </Cell>
                <Cell className="font-mono text-[13px]">
                  {payment.coupon_code ? `${payment.coupon_code} (${payment.discount_percent}%)` : "—"}
                </Cell>
                <Cell>
                  <Pill tone={statusTone(payment.status)}>{payment.status}</Pill>
                  {payment.provider_message && payment.status !== "paid" ? (
                    <span className="block text-[13px] text-ink-faint">{payment.provider_message}</span>
                  ) : null}
                </Cell>
                <Cell className="font-mono text-[13px]">{payment.licence_id ?? "—"}</Cell>
                <Cell>
                  {["pending", "expired", "failed"].includes(payment.status) ? (
                    <MarkPaidAction paymentId={payment.id} />
                  ) : null}
                </Cell>
              </Row>
            ))}
          </Table>
        )}
      </Panel>
    </div>
  );
}
