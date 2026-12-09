"""Websocket realtime — the Python replacement for PocketBase's subscriptions.

The app treats realtime as a payload-free "something changed in this school"
hint that triggers a pull; the frames carry just enough for a client to decide
whether it cares. A client connects, authenticates with its bearer token, and
receives ``{collection, recordId, action}`` frames for its own school only.

Single process is enough for the current single-worker deployment. If the
backend is ever scaled to multiple workers, replace :class:`Hub` with a
Redis pub/sub fan-out — the broadcast call sites do not change.
"""

from __future__ import annotations

import asyncio
import json
import logging
from typing import Any

from fastapi import APIRouter, WebSocket, WebSocketDisconnect

from app import db
from app.sync import auth as sync_auth

log = logging.getLogger("rssms.realtime")
router = APIRouter(tags=["realtime"])


class Hub:
    """Keeps the live websocket connections, grouped by school code."""

    def __init__(self) -> None:
        self._by_school: dict[str, set[WebSocket]] = {}
        self._lock = asyncio.Lock()
        self._loop: asyncio.AbstractEventLoop | None = None

    def bind_loop(self, loop: asyncio.AbstractEventLoop) -> None:
        self._loop = loop

    async def add(self, school: str, ws: WebSocket) -> None:
        async with self._lock:
            self._by_school.setdefault(school, set()).add(ws)

    async def remove(self, school: str, ws: WebSocket) -> None:
        async with self._lock:
            peers = self._by_school.get(school)
            if peers:
                peers.discard(ws)
                if not peers:
                    self._by_school.pop(school, None)

    async def _send(self, school: str, frames: list[dict[str, Any]]) -> None:
        async with self._lock:
            peers = list(self._by_school.get(school, ()))
        if not peers:
            return
        dead: list[WebSocket] = []
        for ws in peers:
            try:
                for frame in frames:
                    await ws.send_text(json.dumps(frame))
            except Exception:
                dead.append(ws)
        for ws in dead:
            await self.remove(school, ws)

    def broadcast(self, school: str, frames: list[dict[str, Any]]) -> None:
        """Thread-safe: callable from a sync request handler after a push."""
        if not school or not frames or self._loop is None:
            return
        try:
            asyncio.run_coroutine_threadsafe(self._send(school, frames), self._loop)
        except Exception:  # pragma: no cover - loop shutting down
            log.debug("realtime broadcast skipped (loop unavailable)")


hub = Hub()


@router.websocket("/api/v1/realtime")
async def realtime(ws: WebSocket) -> None:
    # Token may ride the query string (?token=) or the Authorization header.
    token = ws.query_params.get("token") or ""
    if not token:
        header = ws.headers.get("authorization")
        token = sync_auth.token_from_header(header)

    school = await asyncio.to_thread(_school_for_token, token)
    if not school:
        await ws.close(code=4401)
        return

    await ws.accept()
    await hub.add(school, ws)
    try:
        # Keep the socket open; the client never needs to send anything, but
        # draining incoming frames lets us notice a disconnect promptly.
        while True:
            await ws.receive_text()
    except WebSocketDisconnect:
        pass
    except Exception:  # pragma: no cover - transport errors
        pass
    finally:
        await hub.remove(school, ws)


def _school_for_token(token: str) -> str | None:
    """Resolve a bearer token to an active account's school, or None."""
    if not token:
        return None
    session = db.find_auth_session(token)
    if session is None:
        return None
    try:
        with db.connection() as conn:
            user = sync_auth._load_user(conn, session["user_id"])
    except Exception:  # pragma: no cover - db errors
        return None
    if not user or (user.get("status") or "active") != "active":
        return None
    if sync_auth.deactivation_reason(user):
        return None
    return user.get("school_code") or None
