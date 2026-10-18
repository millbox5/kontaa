#!/usr/bin/env python3
"""kontaa — licence manager.

An admin-facing terminal tool (TUI) for issuing and managing school licences.
It writes to the same JSON registry the backend reads, so a licence minted here
is immediately valid on the server.

Run it from the backend directory:

    python kontaa_cli.py

Convenience flags:

    python kontaa_cli.py --registry data/licences.json --secret ...
    python kontaa_cli.py --list

The tool needs the `rich` package:  pip install rich
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

BACKEND_ROOT = Path(__file__).resolve().parent
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from app import licence_registry as lr  # noqa: E402

try:
    from rich import box
    from rich.align import Align
    from rich.console import Console, Group
    from rich.panel import Panel
    from rich.prompt import Confirm, IntPrompt, Prompt
    from rich.table import Table
    from rich.text import Text
except ImportError:  # pragma: no cover - depends on environment
    print(
        "The kontaa licence manager needs the 'rich' package.\n"
        "Install it with:  pip install rich",
        file=sys.stderr,
    )
    raise SystemExit(1)


# --------------------------------------------------------------------------- #
# Brand
# --------------------------------------------------------------------------- #

GREEN = "#72BA1D"
WHITE = "#FFFFFF"
DIM = "grey58"
RED = "#D64545"
AMBER = "#E0A11B"

_LETTERS = {
    "K": ["█   █", "█  █ ", "███  ", "█  █ ", "█   █"],
    "O": [" ███ ", "█   █", "█   █", "█   █", " ███ "],
    "N": ["█   █", "██  █", "█ █ █", "█  ██", "█   █"],
    "T": ["█████", "  █  ", "  █  ", "  █  ", "  █  "],
    "A": [" ███ ", "█   █", "█████", "█   █", "█   █"],
}

# The wordmark mirrors the app splash: "kont" is green, "aa" is white.
_WORD = [("K", GREEN), ("O", GREEN), ("N", GREEN), ("T", GREEN), ("A", WHITE), ("A", WHITE)]

_STATE_STYLE = {
    "active": GREEN,
    "grace": AMBER,
    "expired": RED,
    "revoked": RED,
    "invalid": RED,
}


def logo_lines() -> list[Text]:
    lines: list[Text] = []
    for row in range(5):
        line = Text()
        for index, (letter, colour) in enumerate(_WORD):
            if index:
                line.append(" ", style=WHITE)
            line.append(_LETTERS[letter][row], style=colour)
        lines.append(line)
    return lines


def banner() -> Panel:
    body = Group(
        *logo_lines(),
        Text(""),
        Align.center(Text("kontaa · licence manager", style=GREEN)),
        Align.center(
            Text("Rwandan Schools Stock Management System", style=DIM)
        ),
    )
    return Panel(
        Align.center(body),
        border_style=GREEN,
        box=box.ROUNDED,
        padding=(1, 4),
    )


# --------------------------------------------------------------------------- #
# Configuration
# --------------------------------------------------------------------------- #


def _load_dotenv() -> None:
    """Fold backend/.env into the environment without overriding real vars."""
    path = BACKEND_ROOT / ".env"
    if not path.is_file():
        return
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, _, value = line.partition("=")
        key = key.strip()
        value = value.strip().strip('"').strip("'")
        if key and key not in os.environ:
            os.environ[key] = value


class Config:
    def __init__(self, registry: Path, secret: str):
        self.registry = registry
        self.secret = secret

    def store(self) -> lr.LicenceRegistry:
        return lr.LicenceRegistry(self.registry)

    def masked_secret(self) -> str:
        if len(self.secret) <= 6:
            return "*" * len(self.secret)
        return f"{self.secret[:3]}{'*' * 8}{self.secret[-3:]}"


# --------------------------------------------------------------------------- #
# Helpers
# --------------------------------------------------------------------------- #


def state_text(state: str) -> Text:
    label = {
        "active": "active",
        "grace": "in grace",
        "expired": "expired",
        "revoked": "revoked",
        "invalid": "invalid",
    }.get(state, state)
    return Text(label, style=_STATE_STYLE.get(state, WHITE))


def as_dt(value: str) -> datetime | None:
    return lr.parse_iso(value)


def pretty_date(value: str | None) -> str:
    dt = lr.parse_iso(value)
    return dt.date().isoformat() if dt else "—"


def confirm_key(console: Console, key: str) -> None:
    console.print()
    console.print(
        Panel(
            Text(key, style="bold " + WHITE),
            title=f"[{GREEN}]licence key[/]",
            subtitle=f"[{DIM}]paste this into the app under Settings → Licence[/]",
            border_style=GREEN,
            box=box.ROUNDED,
            padding=(1, 2),
        )
    )


def pause(console: Console) -> None:
    console.print()
    Prompt.ask(f"[{DIM}]press Enter to continue[/]", default="")


DURATION_UNITS = ["days", "weeks", "months", "years", "until a date"]


def ask_expiry(console: Console) -> datetime:
    """Ask for a duration or an explicit date and return the expiry instant."""
    unit = Prompt.ask(
        f"[{WHITE}]Valid for[/]",
        choices=DURATION_UNITS,
        default="months",
    )
    now = datetime.now(timezone.utc)
    if unit == "until a date":
        while True:
            raw = Prompt.ask(f"[{WHITE}]Expiry date[/] [{DIM}](YYYY-MM-DD)[/]")
            try:
                day = datetime.strptime(raw.strip(), "%Y-%m-%d").replace(
                    tzinfo=timezone.utc
                )
            except ValueError:
                console.print(f"[{RED}]Use the form 2027-06-30.[/]")
                continue
            if not day > now - timedelta(days=1):
                console.print(f"[{RED}]Pick a date in the future.[/]")
                continue
            return lr.expiry_from_now(on_date=day, now=now)

    amount = IntPrompt.ask(f"[{WHITE}]How many[/] [dim]{unit}[/]", default=12)
    if amount <= 0:
        console.print(f"[{RED}]Enter a positive number.[/]")
        return ask_expiry(console)

    kwargs: dict[str, int] = {}
    if unit == "days":
        kwargs["days"] = amount
    elif unit == "weeks":
        kwargs["days"] = amount * 7
    elif unit == "months":
        kwargs["months"] = amount
    else:
        kwargs["years"] = amount
    return lr.expiry_from_now(now=now, **kwargs)


def ask_plan(console: Console) -> str:
    for name, features in lr.PLANS.items():
        console.print(
            f"  [{GREEN}]{name:9}[/] [{DIM}]{lr.PLAN_LABELS[name]:9} · {', '.join(features)}[/]"
        )
    return Prompt.ask(
        f"[{WHITE}]Plan[/]",
        choices=list(lr.PLANS.keys()),
        default="standard",
    )


# --------------------------------------------------------------------------- #
# Screen: dashboard
# --------------------------------------------------------------------------- #


def show_header(console: Console, config: Config) -> None:
    console.print(banner())
    registry = config.store()
    summary = registry.summary()
    table = Table(box=box.SIMPLE, show_header=False, padding=(0, 2))
    table.add_column(justify="right")
    table.add_column()
    table.add_row(f"[{DIM}]registry[/]", f"[{WHITE}]{config.registry}[/]")
    table.add_row(f"[{DIM}]secret[/]", f"[{WHITE}]{config.masked_secret()}[/]")
    counts = (
        f"[{WHITE}]{summary['total']}[/] total   "
        f"[{GREEN}]{summary['active']}[/] active   "
        f"[{AMBER}]{summary['grace']}[/] grace   "
        f"[{RED}]{summary['expired']}[/] expired   "
        f"[{RED}]{summary['revoked']}[/] revoked"
    )
    table.add_row(f"[{DIM}]licences[/]", counts)
    console.print(table)


def menu(console: Console) -> str:
    options = [
        ("A", "Activate a school"),
        ("1", "New licence"),
        ("2", "List licences"),
        ("3", "Search by school"),
        ("4", "Renew / extend"),
        ("5", "Revoke"),
        ("6", "Verify a key"),
        ("7", "Show full key"),
        ("8", "Export registry"),
        ("9", "Registry & settings"),
        ("0", "Quit"),
    ]
    table = Table(box=box.SIMPLE, show_header=False, padding=(0, 2))
    table.add_column(style=GREEN, justify="right")
    table.add_column(style=WHITE)
    for key, label in options:
        table.add_row(f"[{GREEN}]{key}[/]", label)
    console.print(Panel(table, title=f"[{WHITE}]menu[/]", border_style=DIM, box=box.ROUNDED))
    return Prompt.ask(
        f"[{WHITE}]Choose[/]",
        choices=[k for k, _ in options],
        default="A",
    )


# --------------------------------------------------------------------------- #
# Actions
# --------------------------------------------------------------------------- #


def _school_catalog(config: Config) -> list[tuple[str, str]]:
    """Known schools as (code, name) pairs.

    Schools registered in the backend database are the primary source; any
    school that only appears in the licence registry is topped up so the list
    still works on a machine without MySQL.
    """
    catalog: dict[str, str] = {}
    for record in config.store().all():
        catalog.setdefault(record.schoolCode, record.schoolName)
    try:
        from app import db  # noqa: WPS433

        if db.enabled():
            for row in db.list_schools():
                code = str(row.get("code", "")).strip()
                if code:
                    catalog[code] = str(row.get("name", "")).strip() or code
    except Exception:  # pragma: no cover - database optional
        pass
    return sorted(catalog.items(), key=lambda pair: pair[1].lower())


def _remember_school(code: str, name: str) -> None:
    """Store a school in the backend database when one is available."""
    try:
        from app import db  # noqa: WPS433

        if db.enabled():
            db.upsert_school(code, name)
    except Exception:  # pragma: no cover - database optional
        pass


def _sync_licence(record: lr.LicenceRecord | None) -> None:
    """Mirror a licence into MySQL so registrations survive locally.

    The JSON registry stays the source of truth for signing; the ``licences``
    table is the durable copy the backend validates against. Failures must be
    visible rather than silent, so they are reported to the operator.
    """
    if record is None:
        return
    from app import db  # noqa: WPS433

    if not db.enabled():
        raise lr.LicenceError(
            "MySQL is not configured; the licence was written only to the "
            "local file. Configure MYSQL_* and re-issue so it reaches the "
            "server."
        )
    try:
        db.upsert_licence(record.to_dict())
    except Exception as exc:  # pragma: no cover - network errors
        raise lr.LicenceError(
            f"Could not save the licence to MySQL: {exc}."
        ) from exc


def _active_licence_for(config: Config, code: str) -> lr.LicenceRecord | None:
    now = datetime.now(timezone.utc)
    candidates = [
        record
        for record in config.store().by_school(code)
        if record.state(now) in ("active", "grace")
    ]
    if not candidates:
        return None
    candidates.sort(key=lambda record: record.expiresAt)
    return candidates[-1]


def action_activate(console: Console, config: Config) -> None:
    """Choose a school, then activate it and print the licence key."""
    console.print(
        f"\n[bold {GREEN}]Activate a school[/] "
        f"[{DIM}](pick a school, then get its licence key)[/]\n"
    )

    schools = _school_catalog(config)
    if schools:
        table = Table(
            box=box.SIMPLE,
            show_header=True,
            header_style=f"bold {WHITE}",
            border_style=DIM,
        )
        table.add_column("#", style=DIM, justify="right", no_wrap=True)
        table.add_column("Code", style=WHITE, no_wrap=True)
        table.add_column("School", style=WHITE)
        for index, (code, name) in enumerate(schools, start=1):
            table.add_row(str(index), code, name)
        console.print(table)
        console.print(f"[{DIM}]Enter a number, or 'n' for a new school.[/]")
    else:
        console.print(f"[{DIM}]No schools on record yet; add the first one.[/]")

    raw = Prompt.ask(
        f"[{WHITE}]School[/]", default=("n" if not schools else "1")
    ).strip()

    if raw.lower() in ("", "n", "new"):
        code = Prompt.ask(f"[{WHITE}]School code[/] [{DIM}](e.g. RW-001)[/]").strip()
        name = Prompt.ask(f"[{WHITE}]School name[/]").strip()
        if not code or not name:
            console.print(f"[{RED}]A school code and name are required.[/]")
            return
        _remember_school(code, name)
    else:
        try:
            index = int(raw)
        except ValueError:
            console.print(f"[{RED}]Enter a number from the list.[/]")
            return
        if not 1 <= index <= len(schools):
            console.print(f"[{RED}]There is no school number {index}.[/]")
            return
        code, name = schools[index - 1]

    console.print(f"\n[{WHITE}]{name}[/] [{DIM}]({code})[/]")

    existing = _active_licence_for(config, code)
    if existing is not None:
        console.print(
            f"[{DIM}]This school already holds {existing.licenceId}, "
            f"expires {pretty_date(existing.expiresAt)}.[/]"
        )
        if not Confirm.ask(f"[{WHITE}]Reissue a fresh licence?[/]", default=False):
            console.print(f"\n[{GREEN}]Here is the current licence key.[/]")
            confirm_key(console, existing.key)
            return

    plan = Prompt.ask(
        f"[{WHITE}]Plan[/]", choices=list(lr.PLANS.keys()), default="standard"
    )
    default_seats = {"basic": 10, "standard": 25, "premium": 100}[plan]
    seats = IntPrompt.ask(f"[{WHITE}]Seats[/]", default=default_seats)
    expires_at = ask_expiry(console)

    if not Confirm.ask(
        f"[{WHITE}]Activate {name} now?[/]", default=True
    ):
        console.print(f"[{DIM}]cancelled[/]")
        return

    try:
        record = lr.issue(
            config.store(),
            secret=config.secret,
            school_code=code,
            school_name=name,
            plan=plan,
            seats=seats,
            expires_at=expires_at,
        )
    except lr.LicenceError as exc:
        console.print(f"[{RED}]{exc}[/]")
        return

    console.print(f"\n[{GREEN}]School activated · licence {record.licenceId}.[/]")
    _sync_licence(record)
    confirm_key(console, record.key)


def action_new(console: Console, config: Config) -> None:
    console.print(f"\n[bold {GREEN}]New licence[/]\n")
    school_code = Prompt.ask(f"[{WHITE}]School code[/] [{DIM}](e.g. RW-001)[/]").strip()
    if not school_code:
        console.print(f"[{RED}]A school code is required.[/]")
        return
    school_name = Prompt.ask(f"[{WHITE}]School name[/]").strip()
    if not school_name:
        console.print(f"[{RED}]A school name is required.[/]")
        return

    plan = ask_plan(console)
    default_seats = {"basic": 10, "standard": 25, "premium": 100}[plan]
    seats = IntPrompt.ask(f"[{WHITE}]Seats[/] [{DIM}](max active users)[/]", default=default_seats)

    expires_at = ask_expiry(console)

    console.print(
        f"\n[{DIM}]Optional: bind the licence to one computer's machine ID.[/]"
    )
    machine_id = Prompt.ask(f"[{WHITE}]Machine ID[/] [{DIM}](blank = any machine)[/]", default="").strip()
    issued_to = Prompt.ask(f"[{WHITE}]Issued to[/] [{DIM}](blank = school name)[/]", default="").strip()
    notes = Prompt.ask(f"[{WHITE}]Notes[/] [{DIM}](blank)[/]", default="").strip()

    console.print()
    summary = Table(box=box.SIMPLE, show_header=False, padding=(0, 2))
    summary.add_column(style=DIM, justify="right")
    summary.add_column(style=WHITE)
    summary.add_row("school", f"{school_name} ({school_code})")
    summary.add_row("plan", f"{lr.PLAN_LABELS[plan]} · {seats} seats")
    summary.add_row("expires", f"{expires_at.date().isoformat()} (UTC)")
    summary.add_row("machine", machine_id or "any")
    console.print(summary)

    if not Confirm.ask(f"[{WHITE}]Issue this licence?[/]", default=True):
        console.print(f"[{DIM}]cancelled[/]")
        return

    try:
        record = lr.issue(
            config.store(),
            secret=config.secret,
            school_code=school_code,
            school_name=school_name,
            plan=plan,
            seats=seats,
            expires_at=expires_at,
            machine_id=machine_id or None,
            issued_to=issued_to,
            notes=notes,
        )
    except lr.LicenceError as exc:
        console.print(f"[{RED}]{exc}[/]")
        return

    console.print(f"\n[{GREEN}]Licence {record.licenceId} issued.[/]")
    _sync_licence(record)
    confirm_key(console, record.key)


def _licence_table(records: list[lr.LicenceRecord]) -> Table:
    table = Table(box=box.SIMPLE_HEAVY, header_style=f"bold {WHITE}", border_style=DIM)
    table.add_column("#", style=DIM, justify="right", no_wrap=True)
    table.add_column("Licence ID", style=WHITE, no_wrap=True)
    table.add_column("School", style=WHITE)
    table.add_column("Plan", style=DIM)
    table.add_column("Seats", justify="right", style=DIM)
    table.add_column("Expires", justify="right", style=WHITE, no_wrap=True)
    table.add_column("Days", justify="right", style=DIM, no_wrap=True)
    table.add_column("State", no_wrap=True)
    now = datetime.now(timezone.utc)
    for index, record in enumerate(records, start=1):
        state = record.state(now)
        days = record.days_remaining(now)
        table.add_row(
            str(index),
            record.licenceId,
            f"{record.schoolName} [dim]({record.schoolCode})[/]",
            lr.PLAN_LABELS.get(record.plan, record.plan),
            str(record.seats),
            pretty_date(record.expiresAt),
            str(days) if state in ("active", "grace") else "—",
            state_text(state),
        )
    return table


def action_list(console: Console, config: Config) -> None:
    records = config.store().all()
    if not records:
        console.print(f"[{DIM}]No licences yet. Use 'New licence'.[/]")
        return
    records.sort(key=lambda r: r.expiresAt)
    console.print()
    console.print(_licence_table(records))


def action_search(console: Console, config: Config) -> None:
    code = Prompt.ask(f"[{WHITE}]School code[/]").strip()
    records = config.store().by_school(code)
    if not records:
        console.print(f"[{DIM}]No licences for '{code}'.[/]")
        return
    console.print()
    console.print(_licence_table(records))


def _pick_licence(
    console: Console, config: Config, action: str
) -> lr.LicenceRecord | None:
    records = config.store().all()
    if not records:
        console.print(f"[{DIM}]No licences yet.[/]")
        return None
    records.sort(key=lambda r: r.expiresAt)
    console.print()
    console.print(_licence_table(records))
    console.print()
    licence_id = Prompt.ask(f"[{WHITE}]{action} which licence ID[/]").strip()
    record = config.store().find(licence_id)
    if record is None:
        console.print(f"[{RED}]No licence with id {licence_id}.[/]")
    return record


def action_renew(console: Console, config: Config) -> None:
    record = _pick_licence(console, config, "Renew")
    if record is None:
        return
    console.print(
        f"\n[{DIM}]Currently expires {pretty_date(record.expiresAt)}. "
        f"The new period runs from today.[/]\n"
    )
    expires_at = ask_expiry(console)
    seats = IntPrompt.ask(f"[{WHITE}]Seats[/]", default=record.seats)
    if not Confirm.ask(
        f"[{WHITE}]Renew {record.licenceId} until {expires_at.date().isoformat()}?[/]",
        default=True,
    ):
        return
    try:
        updated = lr.renew(
            config.store(),
            secret=config.secret,
            licence_id=record.licenceId,
            expires_at=expires_at,
            seats=seats,
        )
    except lr.LicenceError as exc:
        console.print(f"[{RED}]{exc}[/]")
        return
    console.print(f"\n[{GREEN}]Licence {updated.licenceId} renewed.[/]")
    _sync_licence(updated)
    confirm_key(console, updated.key)


def action_revoke(console: Console, config: Config) -> None:
    record = _pick_licence(console, config, "Revoke")
    if record is None:
        return
    if record.state() == "revoked":
        console.print(f"[{AMBER}]That licence is already revoked.[/]")
        return
    if not Confirm.ask(
        f"[{RED}]Revoke {record.licenceId} for {record.schoolName}?[/]", default=False
    ):
        return
    reason = Prompt.ask(f"[{WHITE}]Reason[/] [{DIM}](optional)[/]", default="").strip()
    lr.LicenceRegistry(config.registry).revoke(record.licenceId, reason)
    _sync_licence(lr.LicenceRegistry(config.registry).find(record.licenceId))
    console.print(f"[{GREEN}]Licence {record.licenceId} revoked.[/]")


def action_verify(console: Console, config: Config) -> None:
    key = Prompt.ask(f"[{WHITE}]Paste a licence key[/]").strip()
    try:
        payload = lr.read_key(key, config.secret)
    except lr.LicenceError as exc:
        console.print(f"\n[{RED}]✗ {exc}[/]")
        return
    console.print(f"\n[{GREEN}]✓ Signature is valid.[/]")
    expires = lr.parse_iso(payload["expiresAt"])
    record = config.store().find(payload["licenceId"])
    state = record.state() if record else ("active" if expires and expires > datetime.now(timezone.utc) else "expired")
    table = Table(box=box.SIMPLE, show_header=False, padding=(0, 2))
    table.add_column(style=DIM, justify="right")
    table.add_column(style=WHITE)
    table.add_row("licence", payload["licenceId"])
    table.add_row("school", f"{payload['schoolName']} ({payload['schoolCode']})")
    table.add_row("plan", f"{lr.PLAN_LABELS.get(payload['plan'], payload['plan'])} · {payload['seats']} seats")
    table.add_row("issued", pretty_date(payload["issuedAt"]))
    table.add_row("expires", pretty_date(payload["expiresAt"]))
    table.add_row("machine", payload.get("machineId") or "any")
    table.add_row("state", state_text(state))
    console.print(table)
    if record is None:
        console.print(f"[{DIM}]Note: this key is not in the local registry.[/]")


def action_show_key(console: Console, config: Config) -> None:
    record = _pick_licence(console, config, "Show")
    if record is None:
        return
    confirm_key(console, record.key)
    key_file = config.registry.parent / "keys" / f"{record.licenceId}.key"
    key_file.parent.mkdir(parents=True, exist_ok=True)
    key_file.write_text(record.key + "\n", encoding="utf-8")
    console.print(f"[{DIM}]also saved to {key_file}[/]")


def action_export(console: Console, config: Config) -> None:
    target = Prompt.ask(
        f"[{WHITE}]Export to[/]",
        default=str(config.registry.with_name("licences-export.json")),
    ).strip()
    registry = config.store()
    payload = {
        "exportedAt": lr.iso(lr.utc_now()),
        "licences": [r.to_dict() for r in registry.all()],
    }
    Path(target).write_text(
        json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8"
    )
    console.print(f"[{GREEN}]Exported {len(registry.all())} licences to {target}[/]")


def action_settings(console: Console, config: Config) -> None:
    from app.settings import Settings  # type: ignore

    backend = Settings()  # type: ignore[call-arg]
    table = Table(box=box.SIMPLE, show_header=False, padding=(0, 2))
    table.add_column(style=DIM, justify="right")
    table.add_column(style=WHITE)
    table.add_row("backend root", str(BACKEND_ROOT))
    table.add_row("registry file", str(config.registry))
    table.add_row("registry exists", "yes" if config.registry.is_file() else "no")
    table.add_row("secret", config.masked_secret())
    table.add_row("backend secret", "matches" if backend.licence_secret == config.secret else f"[{AMBER}]differs[/]")
    table.add_row("backend registry", backend.licence_registry)
    console.print(table)
    console.print(
        f"\n[{DIM}]Secret resolution order: --secret flag, then $LICENCE_SECRET, "
        f"then backend/.env, then default.[/]"
    )


# --------------------------------------------------------------------------- #
# Main loop
# --------------------------------------------------------------------------- #

_ACTIONS = {
    "A": action_activate,
    "1": action_new,
    "2": action_list,
    "3": action_search,
    "4": action_renew,
    "5": action_revoke,
    "6": action_verify,
    "7": action_show_key,
    "8": action_export,
    "9": action_settings,
}


def run_tui(console: Console, config: Config) -> None:
    while True:
        console.clear()
        show_header(console, config)
        choice = menu(console)
        if choice == "0":
            console.print(f"[{GREEN}]Bye.[/]")
            return
        action = _ACTIONS.get(choice)
        if action is None:
            continue
        try:
            action(console, config)
        except (KeyboardInterrupt, EOFError):
            console.print(f"\n[{DIM}]cancelled[/]")
            continue
        except lr.LicenceError as exc:
            console.print(f"[{RED}]{exc}[/]")
        pause(console)


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="kontaa",
        description="kontaa licence manager — issue and manage school licences.",
    )
    parser.add_argument(
        "--registry",
        help="path to the JSON licence registry (default: data/licences.json)",
    )
    parser.add_argument(
        "--secret",
        help="signing secret (default: $LICENCE_SECRET or backend/.env)",
    )
    parser.add_argument(
        "--list",
        action="store_true",
        help="print the registry as a table and exit (no TUI)",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    _load_dotenv()
    args = parse_args(argv if argv is not None else sys.argv[1:])

    secret = args.secret or lr.secret_from_env()
    registry = lr.resolve_path(args.registry) if args.registry else lr.registry_path()
    config = Config(registry=registry, secret=secret)

    console = Console()
    if args.list:
        action_list(console, config)
        return 0

    try:
        run_tui(console, config)
    except (KeyboardInterrupt, EOFError):
        console.print(f"\n[{GREEN}]Bye.[/]")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
