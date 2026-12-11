from __future__ import annotations

import pytest

from app import pocketbase
from scripts import migrate_pocketbase


def test_collect_aborts_if_any_source_collection_cannot_be_read(monkeypatch):
    class FakeClient:
        pass

    def collect(_client, name):
        if name == "users":
            raise pocketbase.PocketBaseError("source read failed")
        return []

    monkeypatch.setattr(migrate_pocketbase, "ORDER", ["schools", "users"])
    monkeypatch.setattr(migrate_pocketbase, "_all_records", collect)

    with pytest.raises(RuntimeError, match="required PocketBase collection 'users'"):
        migrate_pocketbase._collect(FakeClient())


def test_missing_relations_fail_instead_of_being_dropped():
    with pytest.raises(ValueError, match="would lose a link"):
        migrate_pocketbase._rel({"users": {}}, "users", "missing-user")

    with pytest.raises(ValueError, match="would lose a link"):
        migrate_pocketbase._rel_list({"users": {}}, "users", ["missing-user"])


def test_unknown_school_relation_cannot_be_migrated_to_global_scope():
    with pytest.raises(ValueError, match="lose its tenant"):
        migrate_pocketbase._school_for({"school": "missing-school"}, {})
