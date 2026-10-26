"""Price plans schools can buy, edited from the admin panel.

A plan is a price per month, the number of computers (seats) a new licence
gets, how many months may be paid at once, and the feature tier the licence
unlocks. Exactly one active plan is the default: the one shown first and the
one old app builds (which know only one plan) are charged.

The first time the table is read it is seeded from the PLAN_* settings, so a
deployment that never opened the plans screen keeps charging what it did.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from typing import Any

from app import db
from app.licence_registry import PLAN_LABELS, PLANS
from app.settings import settings

_CODE = re.compile(r"^[a-z0-9][a-z0-9_-]{1,31}$")


class PlanError(ValueError):
    """A plan that cannot be saved, with a message for the admin."""


@dataclass(frozen=True)
class Plan:
    code: str
    name: str
    tier: str
    monthly_price: int
    seats: int
    max_months: int
    description: str = ""
    active: bool = True
    is_default: bool = False
    sort_order: int = 0

    def to_json(self) -> dict[str, Any]:
        return {
            "code": self.code,
            "name": self.name,
            "tier": self.tier,
            "features": PLANS.get(self.tier, PLANS["standard"]),
            "monthlyPrice": self.monthly_price,
            "currency": "RWF",
            "seats": self.seats,
            "maxMonths": self.max_months,
            "description": self.description,
            "active": self.active,
            "isDefault": self.is_default,
            "sortOrder": self.sort_order,
        }

    @staticmethod
    def from_row(row: dict[str, Any]) -> "Plan":
        return Plan(
            code=row["code"],
            name=row["name"],
            tier=row["tier"],
            monthly_price=int(row["monthly_price"]),
            seats=int(row["seats"]),
            max_months=int(row["max_months"]),
            description=row.get("description") or "",
            active=bool(row["active"]),
            is_default=bool(row["is_default"]),
            sort_order=int(row.get("sort_order") or 0),
        )


def _settings_plan() -> Plan:
    tier = settings.plan_code if settings.plan_code in PLANS else "standard"
    return Plan(
        code=tier,
        name=PLAN_LABELS.get(tier, tier.title()),
        tier=tier,
        monthly_price=int(settings.plan_monthly_price_rwf),
        seats=max(1, int(settings.plan_seats)),
        max_months=max(1, int(settings.plan_max_months)),
        active=True,
        is_default=True,
    )


class PlanStore:
    """Plans in MySQL. Every method opens its own short connection unless
    given one, so callers inside a transaction can pass theirs."""

    def _seed(self, conn: Any) -> None:
        with conn.cursor() as cur:
            cur.execute("SELECT COUNT(*) AS n FROM plans")
            if int(cur.fetchone()["n"]) > 0:
                return
            plan = _settings_plan()
            now = db._to_naive_utc(db.now_utc())
            cur.execute(
                "INSERT IGNORE INTO plans (code, name, tier, monthly_price, seats, "
                "max_months, description, active, is_default, sort_order, "
                "created_at, updated_at) VALUES (%s,%s,%s,%s,%s,%s,%s,1,1,0,%s,%s)",
                (
                    plan.code,
                    plan.name,
                    plan.tier,
                    plan.monthly_price,
                    plan.seats,
                    plan.max_months,
                    "",
                    now,
                    now,
                ),
            )

    def list(self, *, active_only: bool = False, conn: Any = None) -> list[Plan]:
        def run(c: Any) -> list[Plan]:
            self._seed(c)
            with c.cursor() as cur:
                cur.execute(
                    "SELECT * FROM plans"
                    + (" WHERE active=1" if active_only else "")
                    + " ORDER BY is_default DESC, sort_order, monthly_price, code"
                )
                return [Plan.from_row(row) for row in cur.fetchall()]

        if conn is not None:
            return run(conn)
        with db.transaction() as c:
            return run(c)

    def get(self, code: str | None, *, conn: Any = None) -> Plan | None:
        wanted = (code or "").strip().lower()
        if not wanted:
            return None
        for plan in self.list(conn=conn):
            if plan.code == wanted:
                return plan
        return None

    def default(self, *, conn: Any = None) -> Plan:
        plans = self.list(active_only=True, conn=conn)
        for plan in plans:
            if plan.is_default:
                return plan
        if plans:
            return plans[0]
        # Every plan was switched off: fall back to the configured one rather
        # than refusing every payment.
        return _settings_plan()

    def for_purchase(self, code: str | None, *, conn: Any = None) -> Plan:
        """The plan a school asked for, or the default when none was named."""
        if not (code or "").strip():
            return self.default(conn=conn)
        plan = self.get(code, conn=conn)
        if plan is None or not plan.active:
            raise PlanError("That plan is not available. Choose another one.")
        return plan

    def save(self, data: dict[str, Any]) -> Plan:
        """Creates or updates a plan from the admin form."""
        code = str(data.get("code") or "").strip().lower()
        if not _CODE.match(code):
            raise PlanError(
                "Give the plan a short code: lowercase letters, digits, - or _ "
                "(2 to 32 characters)."
            )
        name = str(data.get("name") or "").strip()[:96]
        if not name:
            raise PlanError("Give the plan a name.")
        tier = str(data.get("tier") or "standard").strip().lower()
        if tier not in PLANS:
            raise PlanError("Choose the features: basic, standard or premium.")
        try:
            price = int(data.get("monthlyPrice"))
            seats = int(data.get("seats"))
            max_months = int(data.get("maxMonths"))
            sort_order = int(data.get("sortOrder") or 0)
        except (TypeError, ValueError) as exc:
            raise PlanError("Price, seats and months must be whole numbers.") from exc
        if price < 0 or price > 100_000_000:
            raise PlanError("The monthly price must be between 0 and 100,000,000 RWF.")
        if seats < 1 or seats > 500:
            raise PlanError("Seats must be between 1 and 500 computers.")
        if max_months < 1 or max_months > 60:
            raise PlanError("Schools can pay for 1 to 60 months at a time.")
        active = bool(data.get("active", True))
        make_default = bool(data.get("isDefault", False))
        if make_default and not active:
            raise PlanError("The default plan must be active.")
        description = str(data.get("description") or "").strip()[:255]

        now = db._to_naive_utc(db.now_utc())
        with db.transaction() as conn:
            self._seed(conn)
            existing = self.get(code, conn=conn)
            if existing and existing.is_default and not active:
                raise PlanError(
                    "This is the default plan. Make another plan the default "
                    "before switching this one off."
                )
            with conn.cursor() as cur:
                if make_default:
                    cur.execute("UPDATE plans SET is_default=0")
                cur.execute(
                    "INSERT INTO plans (code, name, tier, monthly_price, seats, "
                    "max_months, description, active, is_default, sort_order, "
                    "created_at, updated_at) "
                    "VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s) "
                    "ON DUPLICATE KEY UPDATE name=VALUES(name), tier=VALUES(tier), "
                    "monthly_price=VALUES(monthly_price), seats=VALUES(seats), "
                    "max_months=VALUES(max_months), description=VALUES(description), "
                    "active=VALUES(active), sort_order=VALUES(sort_order), "
                    "is_default=IF(VALUES(is_default)=1, 1, is_default), "
                    "updated_at=VALUES(updated_at)",
                    (
                        code,
                        name,
                        tier,
                        price,
                        seats,
                        max_months,
                        description,
                        1 if active else 0,
                        1 if make_default else 0,
                        sort_order,
                        now,
                        now,
                    ),
                )
                # There is always exactly one default among active plans.
                cur.execute("SELECT COUNT(*) AS n FROM plans WHERE is_default=1 AND active=1")
                if int(cur.fetchone()["n"]) == 0:
                    cur.execute(
                        "UPDATE plans SET is_default=1 WHERE active=1 "
                        "ORDER BY sort_order, monthly_price LIMIT 1"
                    )
            saved = self.get(code, conn=conn)
        assert saved is not None
        return saved
