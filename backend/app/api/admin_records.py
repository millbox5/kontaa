"""Read-only Admin records and per-school data exports."""

from __future__ import annotations

import json
from datetime import datetime
from typing import Any

from fastapi import APIRouter, Depends, HTTPException, Query
from fastapi.encoders import jsonable_encoder

from app import db
from app.api._admin import admin_actor
from app.sync import engine as sync_engine

router = APIRouter(tags=["admin-records"])

_RECORD_COLUMNS = (
    "record_id",
    "id",
    "school_code",
    "code",
    "name",
    "full_name",
    "username",
    "email",
    "role",
    "status",
    "category",
    "description",
    "quantity",
    "unit",
    "device_label",
    "install_id",
    "client_id",
    "is_active",
    "created_at",
    "updated_at",
    "updated",
    "deleted_at",
)
_SEARCH_COLUMNS = ("code", "name", "full_name", "username", "email", "device_label", "client_id")
_SCHOOL_PROFILE_FIELDS = (
    "code",
    "name",
    "type",
    "phone",
    "email",
    "address",
    "district",
    "sector",
    "cell",
    "village",
)
_EXPORT_PAGE_SIZE = 500


def _columns(conn: Any, entity: str) -> set[str]:
    with conn.cursor() as cur:
        cur.execute(
            "SELECT COLUMN_NAME AS name FROM information_schema.columns "
            "WHERE table_schema = DATABASE() AND table_name = %s",
            (entity,),
        )
        return {str(row["name"]) for row in cur.fetchall()}


@router.get("/api/v1/admin/records")
def list_admin_records(
    entity: str = Query(..., min_length=1, max_length=64),
    school: str = Query(default="", max_length=64),
    q: str = Query(default="", max_length=120),
    removed: bool = False,
    page: int = Query(default=1, ge=1, le=100_000),
    limit: int = Query(default=100, ge=1, le=200),
    _actor: str = Depends(admin_actor),
) -> dict[str, Any]:
    if entity not in sync_engine.SYNC_ENTITIES:
        raise HTTPException(status_code=400, detail="Choose a supported records collection.")
    if not db.enabled():
        raise HTTPException(status_code=503, detail="Cloud records are not available.")

    with db.connection() as conn:
        columns = _columns(conn, entity)
        primary_key = sync_engine._pk(entity)
        if primary_key not in columns:
            raise HTTPException(status_code=503, detail="The selected records collection is unavailable.")
        selected = [column for column in _RECORD_COLUMNS if column in columns]
        if primary_key not in selected:
            selected.insert(0, primary_key)

        clauses: list[str] = []
        params: list[Any] = []
        if school and "school_code" in columns:
            if entity == "roles":
                clauses.append("(school_code = '' OR school_code = %s)")
            else:
                clauses.append("school_code = %s")
            params.append(school)
        if "deleted_at" in columns:
            clauses.append(
                "deleted_at IS NOT NULL AND deleted_at <> ''"
                if removed
                else "(deleted_at IS NULL OR deleted_at = '')"
            )
        query = q.strip()
        search_columns = [column for column in _SEARCH_COLUMNS if column in columns]
        if query and search_columns:
            clauses.append(
                "(" + " OR ".join(f"LOWER(CAST(`{column}` AS CHAR)) LIKE %s" for column in search_columns) + ")"
            )
            params.extend([f"%{query.lower()}%"] * len(search_columns))
        where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        projection = ", ".join(f"`{column}`" for column in selected)
        order_column = "updated" if "updated" in columns else (
            "updated_at" if "updated_at" in columns else primary_key
        )

        with conn.cursor() as cur:
            cur.execute(f"SELECT COUNT(*) AS total FROM `{entity}` {where}", params)
            total = int(cur.fetchone()["total"])
            cur.execute(
                f"SELECT {projection} FROM `{entity}` {where} "
                f"ORDER BY `{order_column}` DESC, `{primary_key}` LIMIT %s OFFSET %s",
                (*params, limit, (page - 1) * limit),
            )
            rows = list(cur.fetchall())

    records = []
    for row in rows:
        fields = jsonable_encoder({key: row.get(key) for key in selected})
        record_id = str(row.get(primary_key) or "")
        label = next(
            (str(row.get(key)) for key in ("name", "full_name", "code", "username") if row.get(key)),
            record_id,
        )
        records.append(
            {
                "id": record_id,
                "label": label,
                "schoolCode": str(row.get("school_code") or ""),
                "status": str(row.get("status") or ""),
                "updatedAt": str(row.get("updated") or row.get("updated_at") or ""),
                "removed": bool(row.get("deleted_at")),
                "fields": fields,
            }
        )

    return {
        "entities": list(sync_engine.SYNC_ENTITIES),
        "records": records,
        "total": total,
        "page": page,
        "limit": limit,
    }


@router.get("/api/v1/admin/schools/{school_code}/export")
def export_school(
    school_code: str,
    _actor: str = Depends(admin_actor),
) -> dict[str, Any]:
    code = school_code.strip()
    if not code or len(code) > 64:
        raise HTTPException(status_code=400, detail="Choose a valid school code.")
    if not db.enabled():
        raise HTTPException(status_code=503, detail="Cloud records are not available.")

    auth = {"school": code}
    exported: dict[str, list[dict[str, Any]]] = {}
    with db.transaction() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT code, name, created_at FROM schools WHERE code = %s",
                (code,),
            )
            school = cur.fetchone()
            if school is None:
                raise HTTPException(status_code=404, detail="That school was not found.")
            cur.execute(
                "SELECT payload FROM sync_records WHERE entity='schools' "
                "AND (record_id=%s OR school_code=%s) AND payload IS NOT NULL "
                "ORDER BY queued_at DESC LIMIT 1",
                (code, code),
            )
            profile_row = cur.fetchone()

        profile: dict[str, Any] = {}
        if profile_row:
            payload = profile_row["payload"]
            parsed = json.loads(payload) if isinstance(payload, str) else payload
            if isinstance(parsed, dict):
                profile = {key: parsed[key] for key in _SCHOOL_PROFILE_FIELDS if key in parsed}

        for entity in sync_engine.SYNC_ENTITIES:
            primary_key = sync_engine._pk(entity)
            where = "(school_code = '' OR school_code = %s)" if entity == "roles" else "school_code = %s"
            entity_records: list[dict[str, Any]] = []
            offset = 0
            while True:
                with conn.cursor() as cur:
                    cur.execute(
                        f"SELECT * FROM `{entity}` WHERE {where} "
                        f"ORDER BY updated, `{primary_key}` LIMIT %s OFFSET %s",
                        (code, _EXPORT_PAGE_SIZE, offset),
                    )
                    rows = list(cur.fetchall())
                entity_records.extend(
                    sync_engine.PULLERS[entity](conn, row, sync_engine.SCHEMA_APPROVALS, auth)
                    for row in rows
                )
                if len(rows) < _EXPORT_PAGE_SIZE:
                    break
                offset += len(rows)
            if entity == "users":
                for record in entity_records:
                    record.pop("signature", None)
            exported[entity] = entity_records

    created_at = school.get("created_at")
    return jsonable_encoder(
        {
            "exportedAt": datetime.now().astimezone(),
            "school": {
                "code": school["code"],
                "name": school.get("name") or school["code"],
                "createdAt": created_at,
                "profile": profile,
            },
            "records": exported,
        }
    )
