"""Drives the sync API through the approval flow. Run via run.sh."""
import json, os, sys, urllib.request, urllib.error

B = os.environ.get("PB_URL", "http://127.0.0.1:8098")
fails = []

# Stand-in for the Kontaa account service: only the code 123456 is right.
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer

class _AuthStub(BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("content-length", 0))) or b"{}")
        ok = self.path == "/api/v1/auth/verify-email" and body.get("code") == "123456"
        out = json.dumps({"verified": ok, "message": "" if ok else "That code is not correct."}).encode()
        self.send_response(200); self.send_header("content-type", "application/json"); self.end_headers()
        self.wfile.write(out)
    def log_message(self, *a): pass

_stub = HTTPServer(("127.0.0.1", int(os.environ.get("AUTH_PORT", "8099"))), _AuthStub)
threading.Thread(target=_stub.serve_forever, daemon=True).start()

# Stand-in for the service that publishes builds: a fixed offer and a file.
class _UpdateStub(BaseHTTPRequestHandler):
    seen = []
    def do_GET(self):
        _UpdateStub.seen.append(self.path)
        if self.path.startswith("/api/v1/app/update"):
            out = json.dumps({
                "upToDate": False, "platform": "android", "currentVersion": "1.0.0",
                "latestVersion": "1.6.5",
                "downloadUrl": "/api/v1/app/download?file=rssms-1.6.5-android.apk",
                "filename": "rssms-1.6.5-android.apk", "size": 4, "sha256": "00",
                "message": "Version 1.6.5 is available.",
            }).encode()
            self.send_response(200)
        elif self.path.startswith("/api/v1/app/download"):
            out = b"APK!"
            self.send_response(200)
        else:
            out = b"{}"
            self.send_response(404)
        self.send_header("content-type", "application/json")
        self.end_headers()
        self.wfile.write(out)
    def log_message(self, *a): pass

UPDATE_BASE = "http://127.0.0.1:%s" % os.environ.get("UPDATE_PORT", "8100")
_update = HTTPServer(("127.0.0.1", int(os.environ.get("UPDATE_PORT", "8100"))), _UpdateStub)
threading.Thread(target=_update.serve_forever, daemon=True).start()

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

ADMIN_P = ["departments.manage", "requisitions.override", "requisitions.approve", "requisitions.fulfil", "requisitions.bypass", "users.sessions", "settings.edit", "users.manage", "users.roles", "inventory.create", "inventory.edit", "inventory.delete", "stock.create", "stock.edit", "stock.approve", "suppliers.create", "suppliers.edit"]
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

# 18. Seat management: a second device signs in without ending the first.
#
# Signing in on a phone must never sign the computer out: both stay live and
# keep syncing, and only an administrator can end a device.
st, s1 = call("POST", "/api/v1/session/start", {"installId": "pc-A", "deviceLabel": "Office PC"}, tok["keeper"])
check("first session starts", st == 200 and s1.get("sessionId"), (st, s1))
st, s2 = call("POST", "/api/v1/session/start", {"installId": "pc-B", "deviceLabel": "Laptop"}, tok["keeper"])
check("a second device signs in as well", st == 200 and s2.get("sessionId"), (st, s2))
st, _ = call("POST", "/api/v1/sync/push", {"records": []}, tok["keeper"], {"X-Kontaa-Session": s1["sessionId"]})
check("the first device keeps syncing", st == 200, st)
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

# 19. The requisition form: where each signer sits on the paper.
push("admin", [rec("department_approvers", "dap_dep1_a", {**base, "department_id": "dep1", "user_id": "local-a",
     "position": 0, "sign_label": "Verified by", "title": "Head of Department/Sector"}, "update")])
_, page = call("GET", "/api/v1/sync/pull?schema=7&limit=500", None, tok["admin"])
rows = {r["id"]: r for r in page["records"].get("department_approvers", [])}
check("signer place on the form syncs", rows.get("dap_dep1_a", {}).get("title") == "Head of Department/Sector"
      and rows["dap_dep1_a"].get("sign_label") == "Verified by", rows.get("dap_dep1_a"))
push("admin", [rec("department_approvers", "dap_dep1_a", {**base, "department_id": "dep1", "user_id": "local-a", "position": 0}, "update")])
_, page = call("GET", "/api/v1/sync/pull?schema=7&limit=500", None, tok["admin"])
rows = {r["id"]: r for r in page["records"].get("department_approvers", [])}
check("an older client keeps the place", rows.get("dap_dep1_a", {}).get("title") == "Head of Department/Sector", rows.get("dap_dep1_a"))

# 20. Signatures: only the owner sets theirs, and others see it.
PNG = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
st, _ = call("POST", "/api/v1/me/signature", {"signature": PNG}, tok["a"])
check("an approver saves their signature", st == 200, st)
st, _ = call("POST", "/api/v1/me/signature", {"signature": "not a png"}, tok["a"])
check("a signature must be a PNG", st == 400, st)
st, _ = call("POST", "/api/v1/me/signature", {"signature": PNG}, None)
check("signing out means no signature upload", st in (400, 401), st)
_, page = call("GET", "/api/v1/sync/pull?schema=7&limit=500", None, tok["keeper"])
users = {r["id"]: r for r in page["records"].get("users", [])}
check("the storekeeper receives the signature", users.get("local-a", {}).get("signature") == PNG, users.get("local-a", {}).keys())
push("admin", [rec("users", "local-a", {**base, "username": "a", "email": "a@test.local", "full_name": "A",
     "role_id": "role_department_head", "is_active": 1, "signature": "", "job_title": "HOD"}, "update")])
_, a_rec = call("GET", f"/api/collections/users/records/{uid['a']}", None, SU)
check("an admin push never wipes a signature", a_rec.get("signature") == PNG, a_rec.get("signature", "")[:20])
check("job title syncs", a_rec.get("job_title") == "HOD", a_rec.get("job_title"))

# 21. Someone added by an administrator chooses a password with an emailed code.
push("admin", [rec("users", "local-new", {**base, "username": "new@test.local", "email": "new@test.local",
     "full_name": "New Signer", "role_id": "role_department_head", "is_active": 1, "must_change_password": 1})])
st, probe = call("POST", "/api/rssms/account-exists", {"email": "new@test.local"})
check("a new signer is told to choose a password", st == 200 and probe.get("exists") and probe.get("needsPassword"), probe)
st, probe = call("POST", "/api/rssms/account-exists", {"email": "keeper@test.local"})
check("a normal account needs no password setup", probe.get("exists") and not probe.get("needsPassword"), probe)
st, res = call("POST", "/api/v1/auth/password", {"email": "new@test.local", "code": "000000", "password": "Brand-new-pass1"})
check("a wrong code changes nothing", st == 400, (st, res))
st, res = call("POST", "/api/v1/auth/password", {"email": "new@test.local", "code": "123456", "password": "short"})
check("a short password is refused", st == 400, (st, res))
st, res = call("POST", "/api/v1/auth/password", {"email": "new@test.local", "code": "123456", "password": "Brand-new-pass1"})
check("the right code sets the password", st == 200 and res.get("role") == "department_head", (st, res))
st, auth = call("POST", "/api/collections/users/auth-with-password", {"identity": "new@test.local", "password": "Brand-new-pass1"})
check("the new signer can sign in", st == 200 and auth.get("token"), (st, auth))
_, probe = call("POST", "/api/rssms/account-exists", {"email": "new@test.local"})
check("after that, a normal sign-in", not probe.get("needsPassword"), probe)
st, res = call("POST", "/api/v1/auth/password", {"email": "nobody@test.local", "code": "123456", "password": "Brand-new-pass1"})
check("an unknown email is reported", st == 404, (st, res))

# 22. The letterhead is shared by the school.
LOGO = PNG
st, _ = call("POST", "/api/v1/school/letterhead", {"district": "Nyanza", "sector": "Busasamana", "phone": "0788970917", "logo": LOGO}, tok["admin"])
check("staff without settings rights cannot change the letterhead", call("POST", "/api/v1/school/letterhead", {"district": "X"}, tok["staff"])[0] == 403)
_, sch = call("GET", f"/api/collections/schools/records/{school['id']}", None, SU)
check("the admin shares the letterhead", st == 200 and sch.get("district") == "Nyanza" and sch.get("logo") == LOGO, (st, sch.get("district")))

# 23. Nobody raises their own role, and pushes need the right permission.
r = push("keeper", [rec("users", "local-keeper", {**base, "username": "keeper", "email": "keeper@test.local",
     "full_name": "Keeper", "role_id": "role_school_admin", "is_active": 1, "job_title": "Storekeeper"}, "update")])
_, k = call("GET", f"/api/collections/users/records/{uid['keeper']}", None, SU)
check("a storekeeper cannot make themself admin", k.get("role") == "storekeeper", k.get("role"))
check("but can set their own job title", k.get("job_title") == "Storekeeper", (r, k.get("job_title")))
r = push("keeper", [rec("users", "local-b", {**base, "username": "b", "email": "b@test.local", "full_name": "B",
     "role_id": "role_school_admin", "is_active": 1}, "update")])
check("a storekeeper cannot change someone else", r["users:local-b"]["status"] == "rejected", r)
r = push("keeper", [rec("users", "local-b", {**base}, "delete")])
check("a storekeeper cannot remove staff", r["users:local-b"]["status"] == "rejected", r)
r = push("staff", [rec("users", "local-staff", {**base, "username": "staff", "email": "staff@test.local",
     "full_name": "Staff", "role_id": "role_school_admin", "is_active": 1, "job_title": "Workshop Assistant"}, "update")])
_, st_rec = call("GET", f"/api/collections/users/records/{uid['staff']}", None, SU)
check("staff set their job title but keep their role", st_rec.get("job_title") == "Workshop Assistant"
      and st_rec.get("role") == "normal_staff", (r, st_rec.get("role"), st_rec.get("job_title")))
r = push("a", [rec("items", "it9", {**base, "code": "ITM-0009", "name": "Hack", "category_id": "cat1", "unit": "piece", "is_active": 1})])
check("a department head cannot add items", r["items:it9"]["status"] == "rejected", r)
r = push("a", [rec("roles", "role_storekeeper", {**base, "code": "storekeeper", "name": "Storekeeper", "is_system": 1,
     "permissions": ["users.manage"]})])
check("a department head cannot change roles", r["roles:role_storekeeper"]["status"] == "rejected", r)
r = push("keeper", [rec("stock_movements", "mv9", {**base, "type": "receive", "item_id": "it1", "store_id": "st1", "quantity": 3})])
check("the storekeeper still records stock", r["stock_movements:mv9"]["status"] == "accepted", r)
r = push("super-admin-attempt" if False else "admin", [rec("users", "local-x", {**base, "username": "x", "email": "x@test.local",
     "full_name": "X", "role_id": "role_super_admin", "is_active": 1})])
check("a school admin cannot grant system administrator", r["users:local-x"]["status"] == "rejected", r)

# 24. An account of another school is never taken over by its email.
_, school2 = call("POST", "/api/collections/schools/records", {"name": "Other School", "code": "OS"}, SU)
st, other = call("POST", "/api/collections/users/records", {
    "email": "other@test.local", "password": "Pass-123456789", "passwordConfirm": "Pass-123456789",
    "username": "other", "role": "school_admin", "status": "active", "school": school2["id"], "verified": True}, SU)
r = push("admin", [rec("users", "local-steal", {**base, "username": "other", "email": "other@test.local",
     "full_name": "Stolen", "role_id": "role_normal_staff", "is_active": 1})])
_, o = call("GET", f"/api/collections/users/records/{other['id']}", None, SU)
check("another school's account cannot be taken", r["users:local-steal"]["status"] == "rejected" and o.get("school") == school2["id"], (r, o.get("school")))

# 25. A later admin push does not send someone back to "choose a password".
push("admin", [rec("users", "local-new", {**base, "username": "new@test.local", "email": "new@test.local",
     "full_name": "New Signer", "role_id": "role_department_head", "is_active": 1, "must_change_password": 1}, "update")])
_, probe = call("POST", "/api/rssms/account-exists", {"email": "new@test.local"})
check("a stale copy does not reset the password state", not probe.get("needsPassword"), probe)

# 26. Installs that still ask PocketBase reach the service that publishes
#     builds, instead of getting a 404 from the sync server.
st, offer = call("GET", "/api/v1/app/update?platform=android&currentVersion=1.0.0")
check("an update check is answered for older installs",
      st == 200 and offer.get("latestVersion") == "1.6.5", (st, offer))
check("the check forwards the caller's platform and version",
      "/api/v1/app/update?platform=android&currentVersion=1.0.0" in _UpdateStub.seen, _UpdateStub.seen)
check("the offer points at the publisher",
      offer.get("downloadUrl") == UPDATE_BASE + "/api/v1/app/download?file=rssms-1.6.5-android.apk",
      offer.get("downloadUrl"))

class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k): return None
try:
    urllib.request.build_opener(_NoRedirect).open(
        B + "/api/v1/app/download?file=rssms-1.6.5-android.apk")
    code, location = 200, ""
except urllib.error.HTTPError as e:
    code, location = e.code, e.headers.get("Location", "")
check("a download is redirected to the publisher",
      code in (301, 302, 307) and location ==
      UPDATE_BASE + "/api/v1/app/download?file=rssms-1.6.5-android.apk", (code, location))

st, _ = call("GET", "/api/v1/app/download?file=..%2F..%2Fetc%2Fpasswd")
check("the download route cannot be aimed at another path", st == 404, st)

print("\n%d failure(s)" % len(fails))
sys.exit(1 if fails else 0)
