"""The activation rules shared by check-in and payment fulfilment.

A school is active when PocketBase says ``licence_active`` is true. A computer
holds one of ``licence_seats``; phones do not hold a seat. There is no code to
remember, so the only way to be refused is that the school is off, the device
was removed, or every seat is already in use.
"""

from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Any

from app.licensing.issues import IssueRecorder, IssueReport
from app.pocketbase import PocketBaseClient, relation_id


log = logging.getLogger(__name__)


class ActivationError(RuntimeError):
    """A school or user record needed for activation was missing."""


def _int(value: Any, default: int = 0) -> int:
    try:
        return int(value)
    except (TypeError, ValueError):
        return default


class ActivationService:
    def __init__(
        self,
        store: PocketBaseClient,
        *,
        now=None,
        issues: IssueRecorder | None = None,
    ) -> None:
        self.store = store
        self.now = now or (lambda: datetime.now(timezone.utc))
        self.issues = issues

    def check_in(
        self,
        *,
        user_id: str,
        token: str,
        school_code: str,
        install_id: str,
        machine_id: str,
        device_label: str,
        app_version: str,
        kind: str,
        ip: str = "",
    ) -> dict[str, Any]:
        # Nothing is recorded before the token is verified: an anonymous caller
        # must not be able to write rows into the support table.
        user = self.store.verify_user_token(user_id, token)
        who = {
            "user_id": user_id,
            "install_id": install_id,
            "machine_id": machine_id,
            "device_label": device_label,
            "app_version": app_version,
            "kind": kind,
            "ip": ip,
        }
        school_id = relation_id(user.get("school"))
        if not school_id:
            return self._refuse(
                "no_school",
                "This account is not linked to a school. Ask an administrator to link it.",
                who={**who, "school_code": school_code},
            )

        school = self.store.get_school(school_id)
        if school is None:
            self._note(
                IssueReport(
                    reason="school_missing",
                    school_id=school_id,
                    school_code=school_code,
                    message="The school record no longer exists.",
                    **who,
                )
            )
            raise ActivationError("The school record no longer exists.")

        code = str(school.get("code") or school_code or "")
        seats = max(0, _int(school.get("licence_seats")))
        plan = str(school.get("licence_plan") or "standard")
        active = bool(school.get("licence_active"))
        context = {**who, "school_id": school_id, "school_code": code, "plan": plan}

        if not active:
            used = self.store.count_computers(school_id)
            return self._refuse(
                "inactive",
                "This school's licence is not active. Choose a plan and pay, or ask the supplier.",
                who=context,
                seats=seats,
                used=used,
                code=code,
                plan=plan,
            )

        device = self.store.find_device(school_id, install_id)
        if device is not None and str(device.get("status")) == "revoked":
            return self._refuse(
                "device_revoked",
                "This computer was removed from the school licence. Ask the supplier to free or "
                "restore its seat.",
                who=context,
                seats=seats,
                used=self.store.count_computers(school_id),
                code=code,
                plan=plan,
            )

        computer = kind != "phone"
        if computer and device is None:
            used = self.store.count_computers(school_id)
            if used >= seats:
                return self._refuse(
                    "seat_limit",
                    f"All {seats} seat{'s' if seats != 1 else ''} are in use. Ask the supplier for "
                    "another seat, or remove a computer that is no longer used.",
                    who=context,
                    seats=seats,
                    used=used,
                    code=code,
                    plan=plan,
                )

        self.store.upsert_device(
            school_id=school_id,
            install_id=install_id,
            machine_id=machine_id,
            device_label=device_label,
            app_version=app_version,
            kind=kind,
        )
        self._close(install_id)
        used = self.store.count_computers(school_id)
        return {
            "active": True,
            "seats": seats,
            "used": used,
            "schoolCode": code,
            "plan": plan,
            "reason": "",
            "message": (
                f"Activated. {used} of {seats} seats are in use."
                if seats
                else "Activated."
            ),
            "serverTime": self.now().isoformat().replace("+00:00", "Z"),
        }

    def activate_paid(
        self,
        school_code: str,
        *,
        seats: int,
        plan: str = "",
        extend: bool = False,
    ) -> dict[str, Any]:
        """Turns a school on after a confirmed payment.

        A renewal never takes seats away from a school that already bought more,
        which is why [extend] keeps the larger number.
        """
        school = self.store.get_school_by_code(school_code)
        if school is None:
            raise ActivationError(f'No PocketBase school has the code "{school_code}".')

        current = max(0, _int(school.get("licence_seats")))
        wanted = max(1, _int(seats, 1))
        final = max(current, wanted) if extend else wanted
        chosen_plan = plan or str(school.get("licence_plan") or "standard")
        updated = self.store.update_school_licence(
            str(school["id"]),
            active=True,
            seats=final,
            plan=chosen_plan,
        )
        return {
            "active": True,
            "seats": final,
            "plan": chosen_plan,
            "schoolCode": str(school.get("code") or school_code),
            "school": updated,
        }

    def _note(self, report: IssueReport) -> None:
        # Writing the support table is a courtesy; it can never change the answer.
        if self.issues is None:
            return
        try:
            self.issues.record(report)
        except Exception:  # noqa: BLE001
            log.warning("Support issue not recorded", exc_info=True)

    def _close(self, install_id: str) -> None:
        if self.issues is None:
            return
        try:
            self.issues.resolve_device(install_id)
        except Exception:  # noqa: BLE001
            log.warning("Support issue not closed", exc_info=True)

    def _refuse(
        self,
        reason: str,
        message: str,
        *,
        who: dict[str, Any],
        seats: int = 0,
        used: int = 0,
        code: str = "",
        plan: str = "",
    ) -> dict[str, Any]:
        """Answer a refused computer and remember that it was refused."""
        self._note(
            IssueReport(
                reason=reason,
                message=message,
                seats=seats,
                seats_used=used,
                **{**who, "plan": plan or who.get("plan", ""), "school_code": code or who.get("school_code", "")},
            )
        )
        return self._denied(reason, message, seats=seats, used=used, code=code, plan=plan)

    def _denied(
        self,
        reason: str,
        message: str,
        *,
        seats: int = 0,
        used: int = 0,
        code: str = "",
        plan: str = "",
    ) -> dict[str, Any]:
        return {
            "active": False,
            "seats": seats,
            "used": used,
            "schoolCode": code,
            "plan": plan,
            "reason": reason,
            "message": message,
            "serverTime": self.now().isoformat().replace("+00:00", "Z"),
        }
