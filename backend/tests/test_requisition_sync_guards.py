import pytest

from app.sync.engine import (
    BadRequest,
    Forbidden,
    require_issue_quantity_within_limit,
    require_requisition_issue_permission,
)


def test_pending_requisition_cannot_be_issued_without_bypass():
    auth = {"permissions": ["stock.create"]}

    with pytest.raises(Forbidden, match="only be issued after approval"):
        require_requisition_issue_permission({"status": "submitted"}, auth)


def test_approved_requisition_can_be_issued():
    require_requisition_issue_permission(
        {"status": "approved"},
        {"permissions": ["stock.create"]},
    )


def test_requisition_bypass_preserves_admin_issue_override():
    require_requisition_issue_permission(
        {"status": "submitted"},
        {"permissions": ["requisitions.bypass"]},
    )


def test_issued_quantity_cannot_exceed_approved_limit():
    with pytest.raises(BadRequest, match="exceeds the requisition limit"):
        require_issue_quantity_within_limit(4, 3)
