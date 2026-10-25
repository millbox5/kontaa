#!/usr/bin/env python3
"""Regenerates the licence fixture the admin panel signs against.

`admin/src/lib/licence/signer.ts` must produce byte-identical output to this CLI,
so the test compares it with recorded bytes rather than with a description. Those
bytes come from here.

    python3 tool/make_licence_fixture.py

Writes admin/src/lib/licence/signer.fixture.json. Run it whenever the licence
format changes — and only then, because every stored fixture is a key a school
could already hold.
"""

from __future__ import annotations

import base64
import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools" / "rssms-license"))

import rssms_license as cli  # noqa: E402

TARGET = ROOT / "admin" / "src" / "lib" / "licence" / "signer.fixture.json"

# Fixed on purpose: a fixture that changes every time it is regenerated cannot
# fail a test for the right reason.
PAYLOAD = {
    "v": cli.VERSION,
    "licence_id": "00000000-0000-4000-8000-000000000130",
    "school_id": "GH-9558",
    "school_name": "École Primaire Mukiza",
    "plan": "premium",
    "seats": 25,
    "issued_at": "2026-01-01T00:00:00Z",
    "expires_at": "2027-01-01T00:00:00Z",
    "duration_label": "1 year",
    "machine_id": None,
    "issued_to": "QuantumBytes",
    "notes": "golden fixture - é non-ascii",
}


def main() -> int:
    private_key = cli.load_private(ROOT / "tools" / "rssms-license" / "keys" / "private.pem")
    public_pem = (ROOT / "assets" / "keys" / "public.pem").read_text(encoding="utf-8")

    payload = dict(PAYLOAD)
    payload["signature"] = cli.sign(payload, private_key)

    fixture = {
        "_comment": (
            "Golden fixture from tools/rssms-license (the reference CLI). "
            "Regenerate with tool/make_licence_fixture.py; never hand-edit — "
            "these bytes are what the Node signer must reproduce."
        ),
        "payload": payload,
        "key": cli.encode_key(payload),
        "canonical_b64": base64.b64encode(cli.canonical(payload)).decode(),
        "public_key_pem": public_pem,
    }

    TARGET.write_text(
        json.dumps(fixture, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    print(f"Wrote {TARGET}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
