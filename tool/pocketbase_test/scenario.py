"""Drives the sync API through the approval flow. Run via run.sh."""
import json, os, sys, urllib.request, urllib.error

B = os.environ.get("PB_URL", "http://127.0.0.1:8098")
fails = []

def call(method, path, body=None, token=None, headers=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(B + path, data=data, method=method)
    req.add_header("content-type", "application/json")
    if token: req.add_header("Authorization", token)
    for k, v in (headers or {}).items(): req.add_header(k, v)
    try:
        with urllib.request.urlopen(req) as r: return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}")

def check(name, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + name + ("" if cond else f"  -> {detail}"))
    if not cond: fails.append(name)

_, su = call("POST", "/api/collections/_superusers/auth-with-password",
             {"identity": "admin@test.local", "password": "Test-pass-123456"})
SU = su["token"]
_, school = call("POST", "/api/collections/schools/records", {"name": "Test School", "code": "TS"}, SU)

ADMIN_P = ["departments.manage", "requisitions.override", "requisitions.approve", "requisitions.fulfil", "requisitions.bypass", "users.sessions"]
people = {
  "admin": ("school_admin", ADMIN_P),
  "a": ("department_head", ["requisitions.approve"]),
  "b": ("department_head", ["requisitions.approve"]),
  "staff": ("normal_staff", ["requisitions.create", "requisitions.edit"]),
  "keeper": ("storekeeper", ["requisitions.fulfil", "stock.create"]),
}
tok, uid = {}, {}
for name, (role, perms) in people.items():
    st, rec = call("POST", "/api/collections/users/records", {
        "email": f"{name}@test.local", "password": "Pass-123456789", "passwordConfirm": "Pass-123456789",
        "username": name, "client_id": f"local-{name}", "role": role, "status": "active",
        "permissions": perms, "school": school["id"], "verified": True}, SU)
    assert st == 200, rec
    _, auth = call("POST", "/api/collections/users/auth-with-password",
                   {"identity": f"{name}@test.local", "password": "Pass-123456789"})
    tok[name], uid[name] = auth["token"], rec["id"]

def push(who, records):
    st, res = call("POST", "/api/v1/sync/push", {"records": records}, tok[who])
    return {f'{r["entity"]}:{r["id"]}': r for r in res.get("results", [])}

def rec(entity, id, payload, op="create"):
    return {"entity": entity, "id": id, "operation": op, "payload": {"id": id, **payload}}

T0 = "2026-10-26T08:00:00.000Z"
base = {"created_at": T0, "updated_at": T0}

# 1. Admin sets up department, approvers, category, store, item.
r = push("admin", [
  rec("departments", "dep1", {**base, "code": "DEP-001", "name": "Science", "approvals_required": 0, "max_approvers": 5, "is_active": 1}),
  rec("categories", "cat1", {**base, "code": "CAT-001", "name": "Lab", "is_active": 1}),
  rec("stores", "st1", {**base, "code": "ST-001", "name": "Main", "is_default": 1}),
  rec("items", "it1", {**base, "code": "ITM-0001", "name": "Beaker", "category_id": "cat1", "department_id": "dep1", "unit": "piece", "unit_cost": 1500, "is_active": 1}),
  rec("department_approvers", "dap_dep1_a", {**base, "department_id": "dep1", "user_id": "local-a", "position": 0}),
  rec("department_approvers", "dap_dep1_b", {**base, "department_id": "dep1", "user_id": "local-b", "position": 1}),
])
check("admin setup accepted", all(v["status"] == "accepted" for v in r.values()), r)

# 2. Staff cannot create departments or movements.
r = push("staff", [rec("departments", "dep2", {**base, "code": "DEP-002", "name": "X"}),
                   rec("stock_movements", "mv1", {**base, "type": "issue", "item_id": "it1", "store_id": "st1", "quantity": 1})])
check("staff cannot push departments", r["departments:dep2"]["status"] == "rejected", r)
check("staff cannot push movements", r["stock_movements:mv1"]["status"] == "rejected", r)

# 3. Staff raises a requisition with the approver snapshot.
r = push("staff", [
  rec("requisitions", "req1", {**base, "code": "REQ-2026-AAAA-0001", "department": "Science", "department_id": "dep1",
      "requested_by": "local-staff", "requested_at": T0, "status": "submitted", "store_id": "st1",
      "approver_ids": json.dumps(["local-a", "local-b"]), "approvals_required": 0}),
  rec("requisition_lines", "line1", {**base, "requisition_id": "req1", "item_id": "it1", "quantity_requested": 10}),
])
check("staff requisition accepted", all(v["status"] == "accepted" for v in r.values()), r)

# 4. Staff cannot raise one in someone else's name.
r = push("staff", [rec("requisitions", "req2", {**base, "code": "REQ-X", "requested_by": "local-a", "requested_at": T0, "status": "submitted"})])
check("staff cannot impersonate a requester", r["requisitions:req2"]["status"] == "rejected", r)

def server_req():
    _, res = call("GET", "/api/collections/requisitions/records?filter=client_id='req1'", None, SU)
    return res["items"][0]

def server_line():
    _, res = call("GET", "/api/collections/requisition_lines/records?filter=client_id='line1'", None, SU)
    return res["items"][0]

# 5. Staff tries to approve their own request by pushing status=approved.
push("staff", [rec("requisitions", "req1", {**base, "code": "REQ-2026-AAAA-0001", "requested_by": "local-staff",
     "requested_at": T0, "status": "approved", "approver_ids": json.dumps(["local-a", "local-b"])}, "update")])
check("a device cannot set approved by hand", server_req()["status"] == "submitted", server_req()["status"])

# 6. Approver A signs for B: refused.
r = push("a", [rec("requisition_approvals", "apr_req1_local-b", {**base, "requisition_id": "req1", "approver_id": "local-b", "decision": "approved", "decided_at": T0})])
check("nobody signs for someone else", r["requisition_approvals:apr_req1_local-b"]["status"] == "rejected", r)

# 7. The keeper is not an approver.
r = push("keeper", [rec("requisition_approvals", "apr_req1_local-keeper", {**base, "requisition_id": "req1", "approver_id": "local-keeper", "decision": "approved", "decided_at": T0})])
check("non-approvers cannot approve", r["requisition_approvals:apr_req1_local-keeper"]["status"] == "rejected", r)

# 8. A approves (8 of 10), status stays pending.
r = push("a", [rec("requisition_approvals", "apr_req1_local-a", {**base, "requisition_id": "req1", "approver_id": "local-a", "decision": "approved", "decided_at": T0, "line_quantities": json.dumps({"line1": 8})})])
check("approver A accepted", r["requisition_approvals:apr_req1_local-a"]["status"] == "accepted", r)
check("one of two signatures keeps it pending", server_req()["status"] == "submitted", server_req()["status"])

# 9. B approves (all 10): ready to issue, approved qty = min = 8.
r = push("b", [rec("requisition_approvals", "apr_req1_local-b", {**base, "requisition_id": "req1", "approver_id": "local-b", "decision": "approved", "decided_at": T0})])
req = server_req()
check("all signatures make it ready", req["status"] == "approved", req["status"])
check("ready_at is stamped", bool(req.get("ready_at")), req)
check("approved quantity is the lowest agreed", server_line()["quantity_approved"] == 8, server_line()["quantity_approved"])

# 10. A late rejection after ready changes nothing.
push("a", [rec("requisition_approvals", "apr_req1_local-a", {**base, "requisition_id": "req1", "approver_id": "local-a", "decision": "rejected", "comment": "late", "decided_at": T0}, "update")])
check("late decision does not reopen it", server_req()["status"] == "approved", server_req()["status"])

# 11. Pull as keeper (schema 5) sees the new fields; old clients do not.
_, page = call("GET", "/api/v1/sync/pull?schema=5&limit=500", None, tok["keeper"])
reqs = page["records"].get("requisitions", [])
item = page["records"].get("items", [])[0]
check("new client gets approver_ids", reqs and json.loads(reqs[0]["approver_ids"]) == ["local-a", "local-b"], reqs)
check("new client gets item department", item.get("department_id") == "dep1", item)
check("approvals are pulled", len(page["records"].get("requisition_approvals", [])) >= 2, page["records"].keys())
_, old = call("GET", "/api/v1/sync/pull?limit=500", None, tok["keeper"])
check("old client gets no new fields", "department_id" not in old["records"]["items"][0] and "approver_ids" not in old["records"]["requisitions"][0], old["records"]["items"][0])

# 12. Staff pull: own requisitions only, no stock, no costs, only self in users.
_, sp = call("GET", "/api/v1/sync/pull?schema=5&limit=500", None, tok["staff"])
recs = sp["records"]
check("staff gets no movements", "stock_movements" not in recs, recs.keys())
check("staff sees cost as 0", recs["items"][0]["unit_cost"] == 0, recs["items"][0])
check("staff only sees own requisitions", [x["id"] for x in recs.get("requisitions", [])] == ["req1"], recs.get("requisitions"))
check("staff only sees themselves", [x["id"] for x in recs.get("users", [])] == ["local-staff"], recs.get("users"))

# 13. Keeper issues.
r = push("keeper", [rec("requisitions", "req1", {**base, "code": "REQ-2026-AAAA-0001", "requested_by": "local-staff",
     "requested_at": T0, "status": "fulfilled", "fulfilled_by": "local-keeper", "fulfilled_at": T0,
     "approver_ids": json.dumps(["local-a", "local-b"])}, "update")])
check("keeper can mark it issued", server_req()["status"] == "fulfilled", (r, server_req()["status"]))

# 14. A second request: one rejection rejects; reason copied.
push("staff", [rec("requisitions", "req3", {**base, "code": "REQ-2026-AAAA-0003", "department_id": "dep1",
     "requested_by": "local-staff", "requested_at": T0, "status": "submitted", "approver_ids": json.dumps(["local-a", "local-b"])})])
push("a", [rec("requisition_approvals", "apr_req3_local-a", {**base, "requisition_id": "req3", "approver_id": "local-a", "decision": "rejected", "comment": "Not this term", "decided_at": T0})])
_, res = call("GET", "/api/collections/requisitions/records?filter=client_id='req3'", None, SU)
r3 = res["items"][0]
check("one rejection rejects", r3["status"] == "rejected", r3["status"])
check("rejection reason recorded", r3.get("rejection_reason") == "Not this term", r3.get("rejection_reason"))

# 15. Admin override on a fresh request.
push("staff", [rec("requisitions", "req4", {**base, "code": "REQ-2026-AAAA-0004", "requested_by": "local-staff",
     "requested_at": T0, "status": "submitted", "approver_ids": json.dumps(["local-a", "local-b"])})])
r = push("a", [rec("requisition_approvals", "apr_req4_local-a", {**base, "requisition_id": "req4", "approver_id": "local-a", "decision": "override", "decided_at": T0})])
check("only admins can override", r["requisition_approvals:apr_req4_local-a"]["status"] == "rejected", r)
push("admin", [rec("requisition_approvals", "apr_req4_local-admin", {**base, "requisition_id": "req4", "approver_id": "local-admin", "decision": "override", "comment": "urgent", "decided_at": T0})])
_, res = call("GET", "/api/collections/requisitions/records?filter=client_id='req4'", None, SU)
check("admin override approves at once", res["items"][0]["status"] == "approved", res["items"][0]["status"])

# 16. Max approvers limit.
push("admin", [rec("departments", "dep3", {**base, "code": "DEP-003", "name": "Tiny", "max_approvers": 1, "is_active": 1}),
               rec("department_approvers", "dap_dep3_a", {**base, "department_id": "dep3", "user_id": "local-a"})])
r = push("admin", [rec("department_approvers", "dap_dep3_b", {**base, "department_id": "dep3", "user_id": "local-b"})])
check("approver limit enforced", r["department_approvers:dap_dep3_b"]["status"] == "rejected", r)

# 17. Realtime/list rules: staff cannot list approvals of others' requests.
st, lst = call("GET", "/api/collections/requisition_approvals/records", None, tok["keeper"])
check("keeper can list approvals in school", st == 200 and lst["totalItems"] >= 2, (st, lst))

# 18. Seat management: one live session per account.
st, s1 = call("POST", "/api/v1/session/start", {"installId": "pc-A", "deviceLabel": "Office PC"}, tok["keeper"])
check("first session starts", st == 200 and s1.get("sessionId"), (st, s1))
st, conflict = call("POST", "/api/v1/session/start", {"installId": "pc-B", "deviceLabel": "Laptop"}, tok["keeper"])
check("a second live session is refused", st == 409 and conflict.get("device") == "Office PC", (st, conflict))
st, s2 = call("POST", "/api/v1/session/start", {"installId": "pc-B", "deviceLabel": "Laptop", "force": True}, tok["keeper"])
check("taking over is allowed", st == 200, (st, s2))
st, res = call("POST", "/api/v1/sync/push", {"records": []}, tok["keeper"], {"X-Kontaa-Session": s1["sessionId"]})
check("the displaced computer is refused", st == 401 and "SESSION_ENDED" in res.get("message", ""), (st, res))
check("the reason names the new computer", "Laptop" in res.get("message", ""), res)
st, _ = call("GET", "/api/v1/sync/pull?schema=5", None, tok["keeper"], {"X-Kontaa-Session": s2["sessionId"]})
check("the new session syncs", st == 200, st)
st, _ = call("POST", "/api/v1/sync/push", {"records": []}, tok["keeper"])
check("clients without sessions still sync", st == 200, st)
st, lst = call("GET", "/api/v1/sessions", None, tok["admin"])
check("admins see live sessions", st == 200 and any(x["device"] == "Laptop" for x in lst.get("sessions", [])), (st, lst))
st, _ = call("GET", "/api/v1/sessions", None, tok["staff"])
check("staff cannot see sessions", st == 403, st)
st, _ = call("POST", f"/api/v1/sessions/{s2['sessionId']}/revoke", {}, tok["admin"])
check("admin can sign a device out", st == 200, st)
st, res = call("POST", "/api/v1/sync/push", {"records": []}, tok["keeper"], {"X-Kontaa-Session": s2["sessionId"]})
check("a signed-out device is refused", st == 401 and "administrator" in res.get("message", ""), (st, res))
st, other = call("GET", "/api/v1/sessions", None, tok["admin"])
check("revoked sessions leave the list", all(x["id"] != s2["sessionId"] for x in other.get("sessions", [])), other)

print("\n%d failure(s)" % len(fails))
sys.exit(1 if fails else 0)
