from __future__ import annotations

import asyncio
import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app import db
from app.api.admin_accounts import router as admin_accounts_router
from app.api.admin_records import router as admin_records_router
from app.api.admin_auth import router as admin_auth_router
from app.api.admin_settings import router as admin_settings_router
from app.api.pb_records import router as pb_records_router
from app.api.auth import router as auth_router
from app.api.cloud_auth import router as cloud_auth_router
from app.api.health import router as health_router
from app.api.licence import router as licence_router
from app.api.payments import router as payments_router
from app.api.play import router as play_router
from app.api.realtime import hub as realtime_hub
from app.api.realtime import router as realtime_router
from app.api.seats import router as seats_router
from app.api.sync import router as sync_router
from app.api.system import router as system_router
from app.api.fleet import router as fleet_router
from app.api.app_content import router as app_content_router
from app.api.update import router as update_router
from app.api.google_drive import router as google_drive_router
from app.settings import settings


@asynccontextmanager
async def lifespan(_: FastAPI):
    """Prepare durable storage as soon as the server starts.

    There is no degraded mode: if MySQL is not configured or cannot be
    reached, refuse to start rather than accept data that would only live in
    memory and vanish on restart.
    """
    if not db.enabled():
        raise RuntimeError(
            "MYSQL_HOST / MYSQL_USER are not configured. This server stores "
            "all synced data in MySQL; set them in backend/.env and restart."
        )
    if not db.ensure_schema():
        raise RuntimeError(
            "MySQL is unreachable (see the logged error above). Refusing to "
            "start without cloud storage."
        )
    from app.api.admin_auth import ensure_bootstrap_owner

    ensure_bootstrap_owner()
    from app.google_drive import mark_interrupted_job

    await asyncio.to_thread(mark_interrupted_job)
    _check_licence_signing_key()
    # Let the realtime hub push to websockets from the sync worker threads.
    realtime_hub.bind_loop(asyncio.get_running_loop())
    sweeper = asyncio.create_task(_settle_payments_forever())
    drive_scheduler = asyncio.create_task(_schedule_drive_backups_forever())
    try:
        yield
    finally:
        sweeper.cancel()
        drive_scheduler.cancel()


def _check_licence_signing_key() -> None:
    """Warn loudly when the licence signer cannot load.

    The server keeps serving payments, admin and sync without a key, but every
    activation and heartbeat would fail; without this line the cause is only a
    generic ``server_error`` in the app.
    """
    from app.licensing.tokens import check_signing_key

    if settings.licence_full_access:
        # Licensing is retired: every school has full access, activations and
        # heartbeats are answered without a signed token, and the only gate is
        # the panel's pause/deactivate switch. No key is needed.
        logging.getLogger("licensing").info(
            "LICENCE_FULL_ACCESS is on; no licence signing key is needed."
        )
        return
    try:
        check_signing_key()
    except Exception:
        logging.getLogger("licensing").exception(
            "The licence signing key could not be loaded, so activations and "
            "heartbeats will fail. Set LICENCE_SIGNING_KEY_PEM, or point "
            "LICENCE_SIGNING_KEY at an Ed25519 private key."
        )


async def _settle_payments_forever() -> None:
    """Confirms unsettled payments with InTouchPay: at start-up (catching
    any that succeeded while callbacks were lost) and then every minute."""
    from app.api.payments import _payments

    log = logging.getLogger("payments.sweep")
    await asyncio.sleep(5)
    while True:
        try:
            counts = await asyncio.to_thread(_payments().reconcile_all)
            if any(counts.values()):
                log.info("Payment sweep: %s", counts)
        except Exception:  # keep sweeping whatever one run hit
            log.exception("Payment sweep failed")
        await asyncio.sleep(60)


async def _schedule_drive_backups_forever() -> None:
    """Run enabled daily Drive backups at 02:00 UTC, with a durable day marker."""
    await asyncio.sleep(30)
    while True:
        try:
            await asyncio.to_thread(_start_scheduled_drive_backup)
        except Exception:
            logging.getLogger("google_drive.scheduler").exception(
                "Automatic Google Drive backup scheduler failed"
            )
        await asyncio.sleep(300)


def _start_scheduled_drive_backup() -> None:
    from app.google_drive import schedule_auto_backup_if_due

    schedule_auto_backup_if_due()


app = FastAPI(
    title="RSSMS API",
    version=settings.app_version,
    docs_url="/docs",
    redoc_url="/redoc",
    lifespan=lifespan,
)


app.add_middleware(
    CORSMiddleware,
    allow_origins=[
        "http://localhost:3000",
        "http://127.0.0.1:3000",
    ],
    # `flutter run -d chrome` serves from an ephemeral localhost port, so allow
    # any local development origin. Production origins stay explicit above.
    allow_origin_regex=r"http://(localhost|127\.0\.0\.1)(:\d+)?",
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


app.include_router(health_router)
app.include_router(auth_router)
app.include_router(cloud_auth_router)
app.include_router(pb_records_router)
app.include_router(seats_router)
app.include_router(realtime_router)
app.include_router(admin_accounts_router)
app.include_router(admin_records_router)
app.include_router(admin_auth_router)
app.include_router(admin_settings_router)
app.include_router(licence_router)
app.include_router(payments_router)
app.include_router(play_router)
app.include_router(sync_router)
app.include_router(update_router)
app.include_router(system_router)
app.include_router(fleet_router)
app.include_router(app_content_router)
app.include_router(google_drive_router)


@app.get("/health")
def legacy_health() -> dict[str, str]:
    """Keep a plain health check at the root for load balancers / probes."""
    return {"status": "ok", "version": settings.app_version}


def _version_from_settings(_: FastAPI) -> str:
    return settings.app_version


if __name__ == "__main__":
    import uvicorn

    uvicorn.run(
        "app.main:app",
        host=settings.uvicorn_host,
        port=settings.uvicorn_port,
        reload=settings.uvicorn_reload,
    )
