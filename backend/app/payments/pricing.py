"""Licence pricing and coupon maths, kept pure so it is easy to test."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime
from decimal import ROUND_HALF_UP, Decimal
from typing import Any

from app.settings import settings


class PricingError(ValueError):
    """A quote that cannot be made, with a message the school can act on."""


@dataclass(frozen=True)
class Quote:
    months: int
    unit_price: int
    subtotal: int
    discount_percent: Decimal
    discount: int
    amount: int
    currency: str = "RWF"
    coupon_code: str | None = None
    coupon_id: str | None = None
    plan_code: str = ""
    plan_name: str = ""
    seats: int = 1

    def to_json(self) -> dict[str, Any]:
        return {
            "months": self.months,
            "unitPrice": self.unit_price,
            "subtotal": self.subtotal,
            "discountPercent": float(self.discount_percent),
            "discount": self.discount,
            "amount": self.amount,
            "currency": self.currency,
            "couponCode": self.coupon_code,
            "plan": self.plan_code or settings.plan_code,
            "planName": self.plan_name,
            "seats": self.seats,
        }


def normalize_coupon(code: str | None) -> str:
    return "".join((code or "").split()).upper()


def coupon_problem(coupon: dict[str, Any] | None, now: datetime) -> str | None:
    """Why a coupon cannot be used right now, or None when it can."""
    if coupon is None:
        return "That coupon code does not exist."
    if not coupon.get("active"):
        return "That coupon is no longer active."
    valid_from = coupon.get("valid_from")
    if valid_from is not None and now < valid_from:
        return "That coupon cannot be used yet."
    valid_until = coupon.get("valid_until")
    if valid_until is not None and now > valid_until:
        return "That coupon has expired."
    max_uses = coupon.get("max_uses")
    if max_uses is not None and int(coupon.get("used_count") or 0) >= int(max_uses):
        return "That coupon has been used up."
    return None


def quote(
    months: int,
    coupon: dict[str, Any] | None = None,
    plan: Any = None,
) -> Quote:
    """Price for [months] of [plan] (the configured plan when None), with an
    optional (already valid) coupon."""
    max_months = int(plan.max_months) if plan is not None else settings.plan_max_months
    try:
        months = int(months)
    except (TypeError, ValueError) as exc:
        raise PricingError("Choose how many months to pay for.") from exc
    if months < 1 or months > max_months:
        raise PricingError(f"You can pay for 1 to {max_months} months at a time.")

    unit = (
        int(plan.monthly_price)
        if plan is not None
        else int(settings.plan_monthly_price_rwf)
    )
    subtotal = unit * months
    percent = Decimal("0")
    if coupon is not None:
        percent = Decimal(str(coupon.get("percent_off") or 0))
        percent = max(Decimal("0"), min(Decimal("100"), percent))
    # Whole francs: mobile money has no cents.
    discount = int(
        (Decimal(subtotal) * percent / Decimal(100)).quantize(
            Decimal("1"), rounding=ROUND_HALF_UP
        )
    )
    return Quote(
        months=months,
        unit_price=unit,
        subtotal=subtotal,
        discount_percent=percent,
        discount=discount,
        amount=max(0, subtotal - discount),
        coupon_code=coupon.get("code") if coupon else None,
        coupon_id=coupon.get("id") if coupon else None,
        plan_code=plan.code if plan is not None else settings.plan_code,
        plan_name=plan.name if plan is not None else "",
        seats=int(plan.seats) if plan is not None else max(1, int(settings.plan_seats)),
    )
