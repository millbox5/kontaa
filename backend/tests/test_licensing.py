from __future__ import annotations

from datetime import datetime, timedelta, timezone

import pytest
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from app import db
from app.licensing import errors as E
from app.licensing.codes import AttemptLimiter, code_hash, normalize_code, unique_codes
from app.licensing.errors import LicenceFailure
from app.licensing.service import LicenceService
from app.licensing.tokens import TokenSigner, iso, verify_token


def test_code_normalisation_accepts_spaces_and_dashes():
    assert normalize_code(" 123 456 ") == "123456"
    assert normalize_code("123-456") == "123456"
    with pytest.raises(LicenceFailure) as caught:
        normalize_code("12345")
    assert caught.value.code == E.MALFORMED_CODE


def test_code_hash_is_stable_and_never_the_plaintext():
    first = code_hash("123456")
    assert first == code_hash("123 456")
    assert len(first) == 64
    assert "123456" not in first


def test_generated_codes_are_six_digits_and_distinct():
    codes = unique_codes(50)
    assert len(set(codes)) == 50
    assert all(len(code) == 6 and code.isdigit() for code in codes)


def test_attempt_limiter_refuses_after_the_limit():
    limiter = AttemptLimiter(limit=2, window_seconds=60)
    limiter.check("ip:1")
    limiter.fail("ip:1")
    limiter.fail("ip:1")
    with pytest.raises(LicenceFailure) as caught:
        limiter.check("ip:1")
    assert caught.value.code == "rate_limited"


def test_signing_key_accepts_a_single_line_pem():
    from cryptography.hazmat.primitives import serialization

    from app.licensing.tokens import normalize_pem

    key = Ed25519PrivateKey.generate()
    pem = key.private_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption(),
    ).decode()
    escaped = pem.strip().replace("\n", "\\n")

    assert "\n" not in escaped
    restored = normalize_pem(escaped)
    assert restored.count("\n") >= 2
    loaded = serialization.load_pem_private_key(restored.encode("utf-8"), None)
    assert isinstance(loaded, Ed25519PrivateKey)


def test_token_round_trips_and_verifies_with_the_public_half():
    key = Ed25519PrivateKey.generate()
    signer = TokenSigner(key)
    payload = {
        "licence_id": "KON-TEST",
        "school_id": "RW-001",
        "school_name": "École Test",
        "plan": "standard",
        "seats": 3,
        "expires_at": iso(datetime.now(timezone.utc) + timedelta(days=30)),
    }
    token = signer.sign(payload)

    decoded = verify_token(token, signer.public_key_pem())

    assert decoded["licence_id"] == "KON-TEST"
    assert decoded["school_name"] == "École Test"
    assert decoded["kid"] == signer.kid
    assert decoded["v"] == 1
    assert decoded["signature"]


def test_tampering_with_a_token_breaks_the_signature():
    key = Ed25519PrivateKey.generate()
    signer = TokenSigner(key)
    token = signer.sign({"licence_id": "KON-TEST", "seats": 3})
    # Flip one character of the payload body, not the signature.
    tampered = ("A" if token[0] != "A" else "B") + token[1:]
    with pytest.raises(Exception):
        verify_token(tampered, signer.public_key_pem())


def test_licence_state_anchors_to_the_licence_term_not_now():
    service = LicenceService(signer=TokenSigner(Ed25519PrivateKey.generate()))
    issued = datetime(2026, 1, 1, tzinfo=timezone.utc)
    expires = issued + timedelta(days=30)
    row = {"status": "active", "issued_at": issued, "expires_at": expires}

    assert service._state(row, issued + timedelta(days=10)) == "active"
    assert service._state(row, expires + timedelta(days=1)) == "in_grace"
    assert (
        service._state(row, expires + timedelta(days=15))
        == "expired"
    )


def test_duration_label_speaks_in_seconds_and_minutes_below_a_day():
    service = LicenceService(signer=TokenSigner(Ed25519PrivateKey.generate()))
    issued = datetime(2026, 1, 1, tzinfo=timezone.utc)

    def label(seconds: int) -> str:
        return service._duration_label(
            {"issued_at": issued, "expires_at": issued + timedelta(seconds=seconds)}
        )

    assert label(30) == "30 seconds"
    assert label(60) == "1 minute"
    assert label(5 * 60) == "5 minutes"
    assert label(3600) == "1 hour"
    assert label(6 * 3600) == "6 hours"
    assert label(86_400) == "1 day"
    assert label(30 * 86_400) == "30 days"


def _mysql_available() -> bool:
    try:
        return db.ping()
    except Exception:
        return False


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_issue_activate_heartbeat_and_seat_limit():
    service = LicenceService(signer=TokenSigner(Ed25519PrivateKey.generate()))
    issued = service.issue(
        school_code="__PYTEST_LICENCE__",
        school_name="Pytest School",
        plan="standard",
        seats=1,
        issued_to="pytest",
        actor="pytest",
    )
    licence_id = issued["licence"]["licenceId"]
    code = issued["codes"][0]["code"]

    try:
        session = service.activate(
            code=code,
            fingerprint="pytest-fp-1",
            machine_id="pytest-fp-1",
            install_id="pytest-install",
            app_version="test",
            ip="127.0.0.1",
        )
        assert session["accepted"] is True
        assert session["licence"]["seatsUsed"] == 1
        assert session["token"]

        heartbeat = service.heartbeat(
            refresh_token=session["refreshToken"],
            fingerprint="pytest-fp-1",
            app_version="test",
            ip="127.0.0.1",
        )
        assert heartbeat["accepted"] is True
        assert heartbeat["token"] != session["token"]

        with pytest.raises(LicenceFailure) as caught:
            service.activate(
                code=issued["codes"][0]["code"],
                fingerprint="pytest-fp-2",
                machine_id="pytest-fp-2",
                ip="127.0.0.1",
            )
        assert caught.value.code == E.CODE_USED

        detail = service.get_licence(licence_id)
        assert detail["seatsUsed"] == 1
        assert detail["devices"][0]["status"] == "active"

        with pytest.raises(LicenceFailure) as changed:
            service.heartbeat(
                refresh_token=heartbeat["refreshToken"],
                fingerprint="pytest-fp-2",
                app_version="test",
                ip="127.0.0.1",
            )
        assert changed.value.code == E.DEVICE_MISMATCH
        detail = service.get_licence(licence_id)
        assert detail["devices"][0]["status"] == "pending_approval"

        service.approve_device(
            licence_id,
            detail["devices"][0]["deviceId"],
            actor="pytest",
        )
        approved = service.heartbeat(
            refresh_token=heartbeat["refreshToken"],
            fingerprint="pytest-fp-2",
            app_version="test",
            ip="127.0.0.1",
        )
        assert approved["accepted"] is True

        detail = service.get_licence(licence_id)
        revoked = service.revoke_device(
            licence_id,
            detail["devices"][0]["deviceId"],
            reason="pytest cleanup",
            actor="pytest",
        )
        assert revoked["seatsUsed"] == 0
    finally:
        with db.transaction() as conn:
            with conn.cursor() as cur:
                for table in (
                    "licence_events",
                    "licence_token_jti",
                    "licence_sessions",
                    "licence_codes",
                    "licence_devices",
                ):
                    cur.execute(f"DELETE FROM {table} WHERE licence_id=%s", (licence_id,))
                cur.execute("DELETE FROM licences WHERE licence_id=%s", (licence_id,))
