//
// PocketBase-native sync adapter for the Kontaa/RSSMS Flutter client.
//
// The app is offline-first and keeps its own UUIDs. Every synced collection has
// a `client_id` field for exactly that UUID, so this module translates between
// the app's flat rows and PocketBase records without asking the client to know
// PocketBase record ids or relation semantics.
//
// Everything here is deliberately server-side: the API rules still protect the
// collections, and the sync routes only ever operate on the authenticated
// user's school.
//

const SYNC_ENTITIES = [
  "roles",
  "categories",
  "departments",
  "stores",
  "suppliers",
  "items",
  "users",
  "department_approvers",
  "requisitions",
  "requisition_lines",
  "requisition_approvals",
  "stock_takes",
  "stock_take_lines",
  "stock_movements",
];

// Clients that send `schema=5` or later on pull understand departments and the
// approval chain. Older builds would fail to store a row carrying fields they
// have no column for, so those fields are only sent to clients that ask.
const SCHEMA_APPROVALS = 5;

// Normal Staff only raise requests and follow their own. The server enforces
// that, because hiding screens alone would still sync every stock figure and
// cost onto their machine.
const STAFF_ROLE = "normal_staff";
const STAFF_PULL = {
  roles: true,
  categories: true,
  departments: true,
  stores: true,
  items: true,
  users: true,
  requisitions: true,
  requisition_lines: true,
  requisition_approvals: true,
};
const STAFF_PUSH = { requisitions: true, requisition_lines: true, stores: true };

function isStaff(auth) {
  return !!auth && auth.getString("role") === STAFF_ROLE;
}

function hasPermission(auth, code) {
  if (!auth) return true; // superuser
  const ap = require(`${__hooks}/approvals.js`);
  return ap.parseList(ap.jsonField(auth, "permissions")).indexOf(code) >= 0;
}

// The id the app knows this account by.
function localUserId(auth) {
  if (!auth) return "";
  return auth.getString("client_id") || auth.id;
}

function text(value, max) {
  const s = String(value == null ? "" : value).trim();
  return max ? s.slice(0, max) : s;
}

function asInt(value) {
  const n = Number(value);
  return Number.isFinite(n) ? Math.trunc(n) : 0;
}

function asFloat(value) {
  const n = Number(value);
  return Number.isFinite(n) ? n : 0;
}

function asBool(value) {
  if (value === true || value === 1) return true;
  if (value === false || value === 0 || value == null) return false;
  const s = String(value).toLowerCase();
  return s === "1" || s === "true" || s === "yes";
}

function dateText(value) {
  const s = text(value, 64);
  if (!s) return "";
  // PocketBase date fields use a space separator; the client sends ISO-8601
  // with a T. Both parse, but normalising keeps filters and sorting stable.
  return s.replace("T", " ");
}

function nowText() {
  return new Date().toISOString().replace("T", " ");
}

function isSuperuser(e) {
  if (e.requestInfo && typeof e.requestInfo.hasSuperuserAuth === "function") {
    return e.requestInfo.hasSuperuserAuth();
  }
  return typeof e.hasSuperuserAuth === "function" && e.hasSuperuserAuth();
}

function hasBearerCredential(e) {
  try {
    const value = String(e.request.header.get("Authorization") || "").trim();
    return /^Bearer\s+\S+/i.test(value);
  } catch (_) {
    return false;
  }
}

function requireActiveUser(e) {
  if (isSuperuser(e)) return null;
  const auth = e.auth;
  if (!auth) {
    // No credentials at all is the normal "not signed in yet" state — the app
    // starts its background sync before the user signs in. Returning null lets
    // the route answer 400 so the client does not treat it as a rejected
    // session and wipe a valid saved token. A Bearer header that PocketBase
    // did not accept really is invalid/expired, so that still earns a 401 and
    // the client can ask the user to sign in again.
    if (hasBearerCredential(e)) throw new UnauthorizedError("Sign in to sync.");
    return null;
  }
  if (auth.getString("status") !== "active") {
    throw new ForbiddenError("This account is not active.");
  }
  if (!auth.getString("school")) {
    throw new ForbiddenError("This account is not linked to a school.");
  }
  return auth;
}

function schoolOf(e, auth) {
  if (auth) return auth.getString("school");
  const body = e.requestInfo().body || {};
  return text(body.school, 64);
}

function findFirst(app, collection, filter, params) {
  try {
    const rows = app.findRecordsByFilter(collection, filter, "", 1, 0, params || {});
    return rows.length ? rows[0] : null;
  } catch (_) {
    return null;
  }
}

function findByClientId(app, collection, clientId, school) {
  const id = text(clientId, 64);
  if (!id) return null;

  if (collection === "roles") {
    return findFirst(
      app,
      collection,
      "client_id = {:client} && (school = '' || school = {:school})",
      { client: id, school: school || "" },
    );
  }

  if (school) {
    return findFirst(
      app,
      collection,
      "client_id = {:client} && school = {:school}",
      { client: id, school: school },
    );
  }
  return findFirst(app, collection, "client_id = {:client}", { client: id });
}

// Master data whose `code` is unique per school (globally for the shared system
// roles). Two installations working offline mint the same codes from the same
// seeds, so a push that only knows its own `client_id` would otherwise collide
// with the unique index on every retry and never drain. Transactional records
// (requisitions, stock takes) are deliberately excluded: the same code there is
// not evidence of the same document, and merging them would lose data.
const CODE_ENTITIES = {
  categories: true,
  departments: true,
  stores: true,
  suppliers: true,
  items: true,
  roles: true,
};

function findByCode(app, collection, code, school) {
  const value = text(code, 64);
  if (!value || !CODE_ENTITIES[collection]) return null;
  if (collection === "roles") {
    return findFirst(
      app,
      "roles",
      "code = {:code} && school = ''",
      { code: value },
    );
  }
  return findFirst(
    app,
    collection,
    "code = {:code} && school = {:school}",
    { code: value, school: school || "" },
  );
}

function findById(app, collection, id) {
  if (!text(id, 64)) return null;
  try {
    return app.findRecordById(collection, id);
  } catch (_) {
    return null;
  }
}

function localIdOf(app, collection, recordId) {
  if (!text(recordId, 64)) return "";
  const record = findById(app, collection, recordId);
  if (!record) return "";
  const clientId = record.getString("client_id");
  if (clientId) return clientId;
  if (collection === "roles") {
    const code = record.getString("code");
    return code ? "role_" + code : record.id;
  }
  return record.id;
}

function resolveRelation(app, collection, localId, school) {
  const id = text(localId, 64);
  if (!id) return "";
  const byClient = findByClientId(app, collection, id, school);
  if (byClient) return byClient.id;
  const byId = findById(app, collection, id);
  if (byId) return byId.id;
  return "";
}

function resolveUser(app, localId, school, fallbackId) {
  const id = text(localId, 64);
  if (id) {
    const byClient = findByClientId(app, "users", id, school);
    if (byClient) return byClient.id;
    const byId = findById(app, "users", id);
    if (byId) return byId.id;
    const byUsername = findFirst(
      app,
      "users",
      "username = {:username}",
      { username: id.toLowerCase() },
    );
    if (byUsername) return byUsername.id;
  }
  return fallbackId || "";
}

// The one id a device uses for a person: the account's client id, falling
// back to its server id. Two devices can disagree about a local id after one
// of them links an existing account, so every stored reference is passed
// through here before it is written or pulled.
function canonicalUserLocalId(app, localId, school) {
  const resolved = resolveUser(app, localId, school, "");
  return localIdOf(app, "users", resolved) || text(localId, 64);
}

function roleCodeFor(app, roleLocalId, school) {
  const id = text(roleLocalId, 64);
  if (!id) return "viewer";

  const role = findByClientId(app, "roles", id, school) || findById(app, "roles", id);
  if (role) return role.getString("code") || "viewer";

  // The client seeds built-in roles as `role_<code>`.
  if (id.indexOf("role_") === 0) return id.slice(5);
  return "viewer";
}

function roleRecordFor(app, code, school) {
  if (!text(code, 64)) return null;
  return (
    findFirst(
      app,
      "roles",
      "code = {:code} && school = {:school}",
      { code: code, school: school || "" },
    ) ||
    findFirst(app, "roles", "code = {:code}", { code: code })
  );
}

function applySchool(record, school) {
  if (school) record.set("school", school);
}

function applyCommon(record, payload) {
  record.set("client_id", text(payload.id, 64));
  const createdAt = dateText(payload.created_at);
  const updatedAt = dateText(payload.updated_at);
  if (createdAt) record.set("created_at", createdAt);
  if (updatedAt) record.set("updated_at", updatedAt);
  record.set("deleted_at", dateText(payload.deleted_at));
}

function ensureMembership(app, auth, userId, roleCode, school, status) {
  const role = roleRecordFor(app, roleCode, school);
  let membership = findFirst(
    app,
    "school_users",
    "user = {:user} && school = {:school} && deleted_at = ''",
    { user: userId, school: school },
  );
  const now = nowText();

  if (!membership) {
    membership = new Record(app.findCollectionByNameOrId("school_users"));
    membership.set("school", school);
    membership.set("user", userId);
    membership.set("requested_at", now);
    membership.set("approved_by", auth ? auth.id : "");
    membership.set("approved_at", now);
  }
  membership.set("status", status || "active");
  membership.set("role", role ? role.id : "");
  app.save(membership);
}

function saveRecord(app, record) {
  app.save(record);
  return record;
}

// ---------------------------------------------------------------------------
// Entity writers
// ---------------------------------------------------------------------------

function pushCategory(app, auth, payload, existing) {
  const school = auth ? auth.getString("school") : text(payload.school, 64);
  const record = existing || new Record(app.findCollectionByNameOrId("categories"));
  applySchool(record, school);
  applyCommon(record, payload);
  record.set("code", text(payload.code, 64));
  record.set("name", text(payload.name, 191));
  record.set("description", text(payload.description, 500));
  record.set("icon_name", text(payload.icon_name, 64));
  record.set("is_active", asBool(payload.is_active));
  return saveRecord(app, record);
}

function pushStore(app, auth, payload, existing) {
  const school = auth ? auth.getString("school") : text(payload.school, 64);
  if (isStaff(auth)) {
    // A staff machine that has not pulled yet makes its own default store.
    // Accept it without creating anything once the school has a store.
    const current = existing || findFirst(app, "stores", "school = {:s}", { s: school });
    if (current) return current;
  }
  const record = existing || new Record(app.findCollectionByNameOrId("stores"));
  applySchool(record, school);
  applyCommon(record, payload);
  record.set("code", text(payload.code, 64));
  record.set("name", text(payload.name, 191));
  record.set("location", text(payload.location, 191));
  record.set("custodian", text(payload.custodian, 191));
  record.set("is_default", asBool(payload.is_default));
  return saveRecord(app, record);
}

function pushSupplier(app, auth, payload, existing) {
  const school = auth ? auth.getString("school") : text(payload.school, 64);
  const record = existing || new Record(app.findCollectionByNameOrId("suppliers"));
  applySchool(record, school);
  applyCommon(record, payload);
  record.set("code", text(payload.code, 64));
  record.set("name", text(payload.name, 191));
  record.set("tin", text(payload.tin, 64));
  record.set("contact_person", text(payload.contact_person, 191));
  record.set("phone", text(payload.phone, 32));
  record.set("email", text(payload.email, 191));
  record.set("address", text(payload.address, 255));
  record.set("category", text(payload.category, 96));
  record.set("is_active", asBool(payload.is_active));
  record.set("notes", text(payload.notes, 500));
  return saveRecord(app, record);
}

function pushItem(app, auth, payload, existing) {
  const school = auth.getString("school");
  const categoryId = resolveRelation(app, "categories", payload.category_id, school);
  if (!categoryId) {
    throw new BadRequestError("The item's category has not reached the server yet.");
  }
  const supplierId = resolveRelation(app, "suppliers", payload.supplier_id, school);

  const record = existing || new Record(app.findCollectionByNameOrId("items"));
  applySchool(record, school);
  applyCommon(record, payload);
  record.set("category", categoryId);
  record.set("supplier", supplierId);
  if (Object.prototype.hasOwnProperty.call(payload, "department_id")) {
    record.set(
      "department",
      resolveRelation(app, "departments", payload.department_id, school),
    );
  }
  const code = text(payload.code, 64);
  // These four catalogue items are sold by weight. Older app builds still
  // push "piece", which silently reverted the unit after the first sync.
  // Keep the server authoritative so Qty stays editable and the label stays
  // clean, but only for these known codes; every other item is unchanged.
  const kilogramCodes = ["ITM-0015", "ITM-0016", "ITM-0017", "ITM-0018"];
  const isKilogramItem =
    kilogramCodes.indexOf(code) >= 0 ||
    !!(existing && kilogramCodes.indexOf(existing.getString("code")) >= 0);

  record.set("code", code);
  record.set("name", text(payload.name, 191));
  record.set("description", text(payload.description, 500));
  record.set("barcode", text(payload.barcode, 64));
  record.set("unit", isKilogramItem ? "kilogram" : (text(payload.unit, 32) || "piece"));
  record.set("reorder_level", Math.max(0, asInt(payload.reorder_level)));
  record.set("reorder_quantity", Math.max(0, asInt(payload.reorder_quantity)));
  record.set("unit_cost", Math.max(0, asFloat(payload.unit_cost)));
  record.set("is_active", asBool(payload.is_active));
  return saveRecord(app, record);
}

function pushRole(app, auth, payload, existing) {
  const school = auth ? auth.getString("school") : "";
  if (auth && !hasPermission(auth, "users.roles")) {
    throw new ForbiddenError("Only an administrator can change roles.");
  }
  // Built-in roles are shared by every school: a school account may create
  // the shared row the first time, but never rewrite it for everyone else.
  if (auth && existing && existing.getString("school") === "" && existing.getBool("is_system")) {
    return existing;
  }
  // A custom role belongs to the school that made it.
  if (auth && existing && existing.getString("school") && existing.getString("school") !== school) {
    throw new ForbiddenError("That role belongs to another school.");
  }
  const record = existing || new Record(app.findCollectionByNameOrId("roles"));
  applyCommon(record, payload);
  record.set("code", text(payload.code, 64));
  record.set("name", text(payload.name, 96));
  record.set("description", text(payload.description, 255));
  record.set("is_system", asBool(payload.is_system));
  const permissions = Array.isArray(payload.permissions) ? payload.permissions : [];
  record.set("permissions", permissions);
  // Built-in roles are shared by every school. Custom roles stay tenant-local.
  record.set("school", asBool(payload.is_system) ? "" : school);
  return saveRecord(app, record);
}

// Fields a person may change on their own account without users.manage.
function pushOwnProfile(app, auth, payload) {
  const record = app.findRecordById("users", auth.id);
  if (payload.full_name !== undefined && text(payload.full_name, 191)) {
    record.set("full_name", text(payload.full_name, 191));
    record.set("name", text(payload.full_name, 191));
  }
  if (payload.phone !== undefined) record.set("phone", text(payload.phone, 32));
  if (payload.job_title !== undefined) record.set("job_title", text(payload.job_title, 96));
  return saveRecord(app, record);
}

function pushUser(app, auth, payload, existing) {
  const school = auth.getString("school");
  const email = text(payload.email, 191).toLowerCase();
  const username = text(payload.username, 96).toLowerCase();
  const roleCode = roleCodeFor(app, payload.role_id, school);
  const active = asBool(payload.is_active);
  const status = active ? "active" : "suspended";

  // Without users.manage a person can only update their own profile: never
  // their role, status or anyone else.
  if (!hasPermission(auth, "users.manage")) {
    const ownId = text(payload.id, 64);
    const own =
      (existing && existing.id === auth.id) ||
      ownId === auth.id ||
      ownId === auth.getString("client_id");
    if (!own) throw new ForbiddenError("Only an administrator can change staff accounts.");
    return pushOwnProfile(app, auth, payload);
  }
  if (roleCode === "super_admin" && auth.getString("role") !== "super_admin") {
    throw new ForbiddenError("Only a system administrator can grant that role.");
  }

  let record = existing;
  if (!record && email) {
    record = findFirst(app, "users", "email = {:email}", { email: email });
  }
  if (!record && username) {
    record = findFirst(app, "users", "username = {:username}", { username: username });
  }
  // An account of another school is never taken over by matching its email.
  if (record && record.getString("school") && record.getString("school") !== school) {
    throw new BadRequestError(
      "This email already has an account at another school. Use a different email.",
    );
  }
  const created = !record;

  if (!record) {
    if (!email) {
      throw new BadRequestError(
        "Add an email address to this staff account before it can sign in online.",
      );
    }
    record = new Record(app.findCollectionByNameOrId("users"));
    record.set("email", email);
    record.set("emailVisibility", true);
    record.set("verified", true);
    record.set("username", username || email);
    // The app never uploads password material. A fresh remote account gets a
    // random password and is forced to choose a new one on first cloud login;
    // staff created through the app's online form are created with their real
    // password by the client and only updated here.
    record.setPassword($security.randomString(24));
    record.set("must_change_password", true);
  }

  applyCommon(record, payload);
  // The client id is the account's identity on every device. Once linked it
  // must never be renamed by whichever installation pushes last, or the
  // approver lists and "created by" references on other devices stop
  // pointing at this person.
  const incomingClientId = text(payload.id, 64);
  if (incomingClientId && !record.getString("client_id")) {
    record.set("client_id", incomingClientId);
  }
  record.set("email", email || record.getString("email"));
  record.set("username", username || record.getString("username"));
  record.set("name", text(payload.full_name, 191));
  record.set("full_name", text(payload.full_name, 191));
  record.set("phone", text(payload.phone, 32));
  record.set("department", text(payload.department, 96));
  record.set("role", roleCode);
  record.set("school", school);
  record.set("status", status);
  record.set("is_active", active);
  // Whether the owner still has to choose a password is decided by the server
  // (set for a new account above, cleared by /api/v1/auth/password). A push
  // carries an older copy and must not send someone back to "choose a
  // password" after they did.
  if (created) record.set("must_change_password", true);
  const lastLogin = dateText(payload.last_login_at);
  if (lastLogin) record.set("last_login_at", lastLogin);
  if (payload.job_title !== undefined) record.set("job_title", text(payload.job_title, 96));
  // The signature is never taken from a user push: an administrator's copy may
  // be older than the owner's. Only /api/v1/me/signature writes it.

  const role = roleRecordFor(app, roleCode, school);
  if (role) {
    // Read through jsonField: `role.get()` returns raw bytes for a JSON field,
    // and copying those stored a list of character codes.
    const ap = require(`${__hooks}/approvals.js`);
    const permissions = ap.jsonField(role, "permissions");
    if (Array.isArray(permissions)) record.set("permissions", permissions.map(String));
  }

  saveRecord(app, record);
  ensureMembership(app, auth, record.id, roleCode, school, status);
  return record;
}

function pushRequisition(app, auth, payload, existing) {
  const ap = require(`${__hooks}/approvals.js`);
  const school = auth.getString("school");
  const record = existing || new Record(app.findCollectionByNameOrId("requisitions"));
  const previous = existing ? existing.getString("status") : "";
  const wanted = text(payload.status, 32) || "draft";

  if (isStaff(auth)) {
    const requester = resolveUser(app, payload.requested_by, school, auth.id);
    if (requester !== auth.id) {
      throw new ForbiddenError("You can only send your own requests.");
    }
  }

  applySchool(record, school);
  applyCommon(record, payload);
  record.set("code", text(payload.code, 64));
  record.set("department", text(payload.department, 96));
  record.set("requested_by", resolveUser(app, payload.requested_by, school, auth.id));
  record.set("requested_at", dateText(payload.requested_at));
  record.set("purpose", text(payload.purpose, 500));
  record.set("store", resolveRelation(app, "stores", payload.store_id, school));
  record.set("fulfilled_at", dateText(payload.fulfilled_at));
  record.set("fulfilled_by", resolveUser(app, payload.fulfilled_by, school, ""));

  // The approver list is a snapshot taken when the request is submitted.
  // Only someone who manages departments may change it afterwards.
  const storedApprovers = existing ? ap.parseList(ap.jsonField(existing, "approver_ids")) : [];
  const sentApprovers = ap.parseList(payload.approver_ids);
  const chosen =
    storedApprovers.length && !hasPermission(auth, "departments.manage")
      ? storedApprovers
      : sentApprovers;
  // Store the account's canonical id, once per person. A stale local id would
  // never match the id their own device signs in with.
  const approvers = [
    ...new Set(chosen.map((id) => canonicalUserLocalId(app, id, school)).filter(Boolean)),
  ];
  if (payload.department_id !== undefined) {
    record.set(
      "department_ref",
      resolveRelation(app, "departments", payload.department_id, school),
    );
  }
  record.set("approver_ids", approvers);
  if (!storedApprovers.length || hasPermission(auth, "departments.manage")) {
    record.set("approvals_required", Math.max(0, asInt(payload.approvals_required)));
  }

  if (approvers.length) {
    // The chain decides approved/rejected. A device may only make the
    // changes a person makes by hand: submit, cancel, issue.
    let next = previous || wanted;
    if (ap.allowedClientTransition(previous, wanted)) {
      if (wanted === "fulfilled" && previous === "submitted" &&
          !hasPermission(auth, "requisitions.bypass")) {
        next = previous;
      } else if (wanted === "approved" || wanted === "rejected") {
        next = previous || "submitted";
      } else {
        next = wanted;
      }
    }
    record.set("status", next);
    if (wanted === "fulfilled" && previous === "submitted" && next === "fulfilled") {
      record.set("issued_without_approval", true);
    }
  } else {
    // Old single-approver flow, unchanged for older clients.
    record.set("status", wanted);
    record.set("approved_by", resolveUser(app, payload.approved_by, school, ""));
    record.set("approved_at", dateText(payload.approved_at));
    record.set("rejection_reason", text(payload.rejection_reason, 500));
  }
  if (payload.issued_without_approval !== undefined && asBool(payload.issued_without_approval)) {
    record.set("issued_without_approval", true);
  }

  saveRecord(app, record);
  if (approvers.length) recomputeRequisition(app, record);
  return record;
}

// Works out a requisition's status and approved quantities from its approval
// rows, and saves them when they change so every device pulls the answer.
function recomputeRequisition(app, requisition) {
  const ap = require(`${__hooks}/approvals.js`);
  const approverIds = ap.parseList(ap.jsonField(requisition, "approver_ids"));
  if (!approverIds.length) return;

  let rows = [];
  try {
    rows = app.findRecordsByFilter(
      "requisition_approvals",
      "requisition = {:r} && deleted_at = ''",
      "received_at",
      0,
      0,
      { r: requisition.id },
    );
  } catch (_) {
    rows = [];
  }
  const approvals = rows.map((row) => ({
    approver: row.getString("approver_local"),
    decision: row.getString("decision"),
    superseded: asBool(row.get("superseded")),
    quantities: ap.parseQuantities(ap.jsonField(row, "line_quantities")),
  }));

  const current = requisition.getString("status");
  const next = ap.deriveStatus(
    current,
    approverIds,
    requisition.get("approvals_required"),
    approvals,
  );
  const now = nowText();
  if (next !== current) {
    requisition.set("status", next);
    if (next === "approved" && !requisition.getString("ready_at")) {
      requisition.set("ready_at", now);
    }
    const override = rows.find((row) => row.getString("decision") === "override");
    if (override) {
      requisition.set("override_by", override.getString("approver"));
      requisition.set("override_reason", override.getString("comment"));
    }
    const rejection = rows.find(
      (row) =>
        row.getString("decision") === "rejected" &&
        approverIds.indexOf(row.getString("approver_local")) >= 0,
    );
    if (next === "rejected" && rejection) {
      requisition.set("rejection_reason", rejection.getString("comment"));
    }
    requisition.set("updated_at", now);
    app.save(requisition);
  }

  // Approved quantity per line: the smallest amount any signer agreed to.
  const overrides = approvals.filter((a) => a.decision === "override" && !a.superseded);
  const signers = overrides.length
    ? overrides
    : approvals.filter(
        (a) =>
          a.decision === "approved" && !a.superseded &&
          approverIds.indexOf(a.approver) >= 0,
      );
  let lines = [];
  try {
    lines = app.findRecordsByFilter(
      "requisition_lines",
      "requisition = {:r} && deleted_at = ''",
      "",
      0,
      0,
      { r: requisition.id },
    );
  } catch (_) {
    lines = [];
  }
  const ready = requisition.getString("status") === "approved" ||
    requisition.getString("status") === "fulfilled";
  for (const line of lines) {
    const requested = asInt(line.get("quantity_requested"));
    const key = line.getString("client_id") || line.id;
    let approved = requested;
    for (const signer of signers) {
      const agreed = signer.quantities[key];
      if (agreed !== undefined && asInt(agreed) < approved) approved = asInt(agreed);
    }
    approved = ready ? Math.max(0, Math.min(approved, requested)) : 0;
    if (asInt(line.get("quantity_approved")) !== approved) {
      line.set("quantity_approved", approved);
      line.set("updated_at", now);
      app.save(line);
    }
  }
}

function requisitionItemTotals(app, requisitionId, itemId) {
  const lines = app.findRecordsByFilter(
    "requisition_lines",
    "requisition = {:r} && item = {:i} && deleted_at = ''",
    "",
    0,
    0,
    { r: requisitionId, i: itemId },
  );
  const movements = app.findRecordsByFilter(
    "stock_movements",
    "requisition = {:r} && item = {:i} && (type = 'issue' || type = 'transfer') && deleted_at = ''",
    "",
    0,
    0,
    { r: requisitionId, i: itemId },
  );
  return {
    requested: lines.reduce((total, line) => total + asInt(line.get("quantity_requested")), 0),
    approved: lines.reduce((total, line) => total + asInt(line.get("quantity_approved")), 0),
    issued: lines.reduce((total, line) => total + asInt(line.get("quantity_issued")), 0),
    movementIssued: movements.reduce((total, movement) => total + asInt(movement.get("quantity")), 0),
  };
}

function fulfillRequisitionWhenIssued(app, requisition, auth) {
  if (!requisition || requisition.getString("status") !== "approved") return;
  const lines = app.findRecordsByFilter(
    "requisition_lines",
    "requisition = {:r} && deleted_at = ''",
    "",
    0,
    0,
    { r: requisition.id },
  );
  if (
    lines.length &&
    lines.every(
      (line) => asInt(line.get("quantity_issued")) >= asInt(line.get("quantity_approved")),
    )
  ) {
    requisition.set("status", "fulfilled");
    requisition.set("fulfilled_at", requisition.getString("fulfilled_at") || nowText());
    requisition.set("fulfilled_by", auth.id);
    requisition.set("updated_at", nowText());
    app.save(requisition);
  }
}

function pushRequisitionLine(app, auth, payload, existing) {
  const school = auth.getString("school");
  const requisitionId = resolveRelation(app, "requisitions", payload.requisition_id, school);
  const itemId = resolveRelation(app, "items", payload.item_id, school);
  if (!requisitionId) throw new BadRequestError("The requisition has not reached the server yet.");
  if (!itemId) throw new BadRequestError("The item has not reached the server yet.");

  const record = existing || new Record(app.findCollectionByNameOrId("requisition_lines"));
  applySchool(record, school);
  applyCommon(record, payload);
  record.set("requisition", requisitionId);
  record.set("item", itemId);
  record.set("quantity_requested", asInt(payload.quantity_requested));
  // On a chain requisition the approved amount follows from the approvals,
  // so a device's copy is ignored and recomputed below.
  const parent = findById(app, "requisitions", requisitionId);
  const ap = require(`${__hooks}/approvals.js`);
  const chained = parent && ap.parseList(ap.jsonField(parent, "approver_ids")).length > 0;
  if (!chained) {
    record.set("quantity_approved", asInt(payload.quantity_approved));
  } else if (!existing) {
    record.set("quantity_approved", 0);
  }
  if (isStaff(auth)) {
    if (!parent || parent.getString("requested_by") !== auth.id) {
      throw new ForbiddenError("You can only send your own requests.");
    }
  } else {
    const issued = asInt(payload.quantity_issued);
    const previousIssued = existing ? asInt(existing.get("quantity_issued")) : 0;
    if (issued < previousIssued) {
      throw new BadRequestError(
        "Issued quantities cannot be reduced; record a stock reversal instead.",
      );
    }
    if (issued > previousIssued) {
      const bypass = hasPermission(auth, "requisitions.bypass");
      if (
        !bypass &&
        (!parent || !["approved", "fulfilled"].includes(parent.getString("status")))
      ) {
        throw new ForbiddenError("Requisition items can only be issued after approval.");
      }
      const limit = bypass
        ? asInt(payload.quantity_requested)
        : existing
          ? asInt(existing.get("quantity_approved"))
          : 0;
      if (issued > limit) {
        throw new BadRequestError("The issued quantity exceeds the requisition limit.");
      }
      const totals = requisitionItemTotals(app, requisitionId, itemId);
      if (totals.issued - previousIssued + issued > totals.movementIssued) {
        throw new BadRequestError(
          "The issued quantity does not match recorded stock movements.",
        );
      }
    }
    record.set("quantity_issued", issued);
  }
  record.set("note", text(payload.note, 500));
  saveRecord(app, record);
  if (chained) recomputeRequisition(app, parent);
  fulfillRequisitionWhenIssued(app, parent, auth);
  return record;
}

function pushDepartment(app, auth, payload, existing) {
  if (!hasPermission(auth, "departments.manage")) {
    throw new ForbiddenError("Only an administrator can change departments.");
  }
  const school = auth.getString("school");
  const record = existing || new Record(app.findCollectionByNameOrId("departments"));
  applySchool(record, school);
  applyCommon(record, payload);
  record.set("code", text(payload.code, 64));
  record.set("name", text(payload.name, 191));
  record.set("description", text(payload.description, 500));
  record.set("approvals_required", Math.max(0, asInt(payload.approvals_required)));
  record.set("max_approvers", Math.max(1, asInt(payload.max_approvers) || 5));
  record.set("is_active", asBool(payload.is_active));
  return saveRecord(app, record);
}

function pushDepartmentApprover(app, auth, payload, existing) {
  if (!hasPermission(auth, "departments.manage")) {
    throw new ForbiddenError("Only an administrator can assign approvers.");
  }
  const school = auth.getString("school");
  const departmentId = resolveRelation(app, "departments", payload.department_id, school);
  if (!departmentId) throw new BadRequestError("The department has not reached the server yet.");
  const userId = resolveUser(app, payload.user_id, school, "");
  if (!userId) throw new BadRequestError("The approver has not reached the server yet.");

  const department = findById(app, "departments", departmentId);
  const limit = Math.max(1, asInt(department && department.get("max_approvers")) || 5);
  if (!existing) {
    const current = app.findRecordsByFilter(
      "department_approvers",
      "department = {:d} && deleted_at = ''",
      "",
      0,
      0,
      { d: departmentId },
    );
    if (current.length >= limit) {
      throw new BadRequestError("This department already has " + limit + " approvers.");
    }
  }

  const record = existing || new Record(app.findCollectionByNameOrId("department_approvers"));
  applySchool(record, school);
  applyCommon(record, payload);
  record.set("department", departmentId);
  record.set("user", userId);
  record.set("user_local", localIdOf(app, "users", userId) || text(payload.user_id, 64));
  record.set("position", Math.max(0, asInt(payload.position)));
  // Older clients do not send the place on the form: keep what is stored.
  if (payload.sign_label !== undefined) record.set("sign_label", text(payload.sign_label, 64));
  if (payload.title !== undefined) record.set("title", text(payload.title, 96));
  record.set("assigned_by", auth.id);
  return saveRecord(app, record);
}

function pushRequisitionApproval(app, auth, payload, existing) {
  const ap = require(`${__hooks}/approvals.js`);
  const school = auth.getString("school");
  const requisitionId = resolveRelation(app, "requisitions", payload.requisition_id, school);
  if (!requisitionId) throw new BadRequestError("The requisition has not reached the server yet.");
  const requisition = findById(app, "requisitions", requisitionId);

  // Nobody signs for someone else: the approver is the signed-in account.
  // The payload may still carry an older local id from before this device
  // pulled the account's canonical one, so resolve it before deciding.
  const me = localUserId(auth);
  const approverLocal = text(payload.approver_id, 64);
  const canonicalMe = localIdOf(app, "users", auth.id) || me;
  const owns =
    approverLocal === me ||
    approverLocal === auth.id ||
    canonicalUserLocalId(app, approverLocal, school) === canonicalMe;
  if (!owns) {
    throw new ForbiddenError("You can only record your own approval.");
  }
  const decision = text(payload.decision, 16);
  if (["approved", "rejected", "override"].indexOf(decision) < 0) {
    throw new BadRequestError("Unknown decision: " + decision);
  }
  const approverIds = ap
    .parseList(ap.jsonField(requisition, "approver_ids"))
    .map((id) => canonicalUserLocalId(app, id, school));
  if (decision === "override") {
    if (!hasPermission(auth, "requisitions.override")) {
      throw new ForbiddenError("Only an administrator can override approvals.");
    }
  } else if (approverIds.length && approverIds.indexOf(canonicalMe) < 0 &&
             approverIds.indexOf(approverLocal) < 0 &&
             !hasPermission(auth, "requisitions.override")) {
    throw new ForbiddenError("You are not an approver for this request.");
  }

  const record = existing || new Record(app.findCollectionByNameOrId("requisition_approvals"));
  applySchool(record, school);
  applyCommon(record, payload);
  record.set("requisition", requisitionId);
  record.set("approver", auth.id);
  record.set("approver_local", canonicalMe);
  record.set("decision", decision);
  record.set("comment", text(payload.comment, 500));
  record.set("line_quantities", ap.parseQuantities(payload.line_quantities));
  record.set("decided_at", dateText(payload.decided_at) || nowText());
  record.set("received_at", nowText());
  // A decision on a request that is already closed changes nothing, but is
  // kept so the audit trail shows it was made.
  const open = requisition.getString("status") === "submitted";
  record.set("superseded", !open || asBool(payload.superseded));
  saveRecord(app, record);
  if (open) recomputeRequisition(app, requisition);
  return record;
}

function pushStockTake(app, auth, payload, existing) {
  const school = auth.getString("school");
  const record = existing || new Record(app.findCollectionByNameOrId("stock_takes"));
  applySchool(record, school);
  applyCommon(record, payload);
  record.set("code", text(payload.code, 64));
  record.set("store", resolveRelation(app, "stores", payload.store_id, school));
  record.set("taken_at", dateText(payload.taken_at));
  record.set("created_by", resolveUser(app, payload.created_by, school, auth.id));
  record.set("status", text(payload.status, 32) || "draft");
  record.set("note", text(payload.note, 500));
  record.set("completed_at", dateText(payload.completed_at));
  record.set("completed_by", resolveUser(app, payload.completed_by, school, ""));
  return saveRecord(app, record);
}

function pushStockTakeLine(app, auth, payload, existing) {
  const school = auth.getString("school");
  const stockTakeId = resolveRelation(app, "stock_takes", payload.stock_take_id, school);
  const itemId = resolveRelation(app, "items", payload.item_id, school);
  if (!stockTakeId) throw new BadRequestError("The stock take has not reached the server yet.");
  if (!itemId) throw new BadRequestError("The item has not reached the server yet.");

  const record = existing || new Record(app.findCollectionByNameOrId("stock_take_lines"));
  applySchool(record, school);
  applyCommon(record, payload);
  record.set("stock_take", stockTakeId);
  record.set("item", itemId);
  record.set("system_quantity", asInt(payload.system_quantity));
  record.set("counted_quantity", asInt(payload.counted_quantity));
  record.set("note", text(payload.note, 500));
  return saveRecord(app, record);
}

function pushMovement(app, auth, payload, existing) {
  const school = auth.getString("school");
  const itemId = resolveRelation(app, "items", payload.item_id, school);
  const storeId = resolveRelation(app, "stores", payload.store_id, school);
  if (!itemId) throw new BadRequestError("The item has not reached the server yet.");
  if (!storeId) throw new BadRequestError("The store has not reached the server yet.");
  const movementType = text(payload.type, 32) || "adjustment";
  const requestedRequisition = text(payload.requisition_id, 64);
  const requisitionId = resolveRelation(app, "requisitions", requestedRequisition, school);
  const quantity = asInt(payload.quantity);
  if (
    ["issue", "transfer"].includes(movementType) &&
    requestedRequisition &&
    !requisitionId
  ) {
    throw new BadRequestError("The requisition has not reached the server yet.");
  }
  if (["issue", "transfer"].includes(movementType) && requisitionId) {
    const parent = findById(app, "requisitions", requisitionId);
    const bypass = hasPermission(auth, "requisitions.bypass");
    if (!parent) throw new BadRequestError("The requisition has not reached the server yet.");
    if (
      !bypass &&
      !["approved", "fulfilled"].includes(parent.getString("status"))
    ) {
      throw new ForbiddenError("Requisition items can only be issued after approval.");
    }
    const totals = requisitionItemTotals(app, requisitionId, itemId);
    let previouslyMoved = totals.movementIssued;
    if (
      existing &&
      existing.getString("requisition") === requisitionId &&
      existing.getString("item") === itemId &&
      ["issue", "transfer"].includes(existing.getString("type"))
    ) {
      previouslyMoved -= asInt(existing.get("quantity"));
    }
    const limit = bypass ? totals.requested : totals.approved;
    if (quantity <= 0 || previouslyMoved + quantity > limit) {
      throw new BadRequestError("The movement exceeds the requisition quantity limit.");
    }
  }

  const record = existing || new Record(app.findCollectionByNameOrId("stock_movements"));
  applySchool(record, school);
  applyCommon(record, payload);
  record.set("item", itemId);
  record.set("store", storeId);
  record.set("type", movementType);
  record.set("quantity", quantity);
  record.set("unit_cost", asFloat(payload.unit_cost));
  record.set("occurred_at", dateText(payload.occurred_at) || nowText());
  record.set("reference", text(payload.reference, 96));
  record.set("lot_number", text(payload.lot_number, 96));
  record.set("supplier", resolveRelation(app, "suppliers", payload.supplier_id, school));
  record.set("requisition", requisitionId);
  record.set(
    "destination_store",
    resolveRelation(app, "stores", payload.destination_store_id, school),
  );
  record.set("note", text(payload.note, 500));
  record.set("created_by", resolveUser(app, payload.created_by, school, auth.id));
  record.set("approved_by", resolveUser(app, payload.approved_by, school, ""));
  record.set("approved_at", dateText(payload.approved_at));
  saveRecord(app, record);
  try {
    require(`${__hooks}/rssms.js`).recomputeForMovement(app, record);
  } catch (_) {
    // The projection is a convenience; never fail a stock movement over it.
  }
  return record;
}

const PUSHERS = {
  categories: pushCategory,
  stores: pushStore,
  suppliers: pushSupplier,
  items: pushItem,
  roles: pushRole,
  users: pushUser,
  requisitions: pushRequisition,
  requisition_lines: pushRequisitionLine,
  stock_takes: pushStockTake,
  stock_take_lines: pushStockTakeLine,
  stock_movements: pushMovement,
  departments: pushDepartment,
  department_approvers: pushDepartmentApprover,
  requisition_approvals: pushRequisitionApproval,
};

// What a push needs, beyond the staff rule above. Requisitions, their lines,
// approvals and stores are checked by their own pushers; users by pushUser.
const WRITE_PERMISSIONS = {
  categories: ["inventory.create", "inventory.edit"],
  items: ["inventory.create", "inventory.edit"],
  suppliers: ["suppliers.create", "suppliers.edit"],
  stock_movements: ["stock.create", "stock.edit", "stock.approve", "requisitions.fulfil"],
  stock_takes: ["stock.create", "stock.edit", "stock.approve"],
  stock_take_lines: ["stock.create", "stock.edit", "stock.approve"],
  roles: ["users.roles"],
};
const DELETE_PERMISSIONS = {
  categories: ["inventory.delete"],
  items: ["inventory.delete"],
  suppliers: ["suppliers.delete"],
  stock_movements: ["stock.edit", "stock.approve"],
  stock_takes: ["stock.edit", "stock.approve"],
  stock_take_lines: ["stock.create", "stock.edit", "stock.approve"],
  roles: ["users.roles"],
  users: ["users.manage"],
};

function pushOne(app, auth, entity, payload, operation) {
  const collection = app.findCollectionByNameOrId(entity);
  if (!collection) throw new BadRequestError("Unknown entity: " + entity);
  // Staff may also update their own profile (job title); pushUser checks it
  // is their own.
  if (isStaff(auth) && !STAFF_PUSH[entity] && !(entity === "users" && operation !== "delete")) {
    throw new ForbiddenError("Your account can only send requests.");
  }
  if (operation === "delete" && (entity === "departments" || entity === "department_approvers") &&
      !hasPermission(auth, "departments.manage")) {
    throw new ForbiddenError("Only an administrator can change departments.");
  }
  const needs = operation === "delete" ? DELETE_PERMISSIONS[entity] : WRITE_PERMISSIONS[entity];
  if (needs && !needs.some((code) => hasPermission(auth, code))) {
    throw new ForbiddenError("Your role does not allow changing " + entity.replace(/_/g, " ") + ".");
  }

  const clientId = text(payload.id, 64);
  if (!clientId) throw new BadRequestError("The record has no id.");

  const school = auth.getString("school");
  // The natural key is the fallback identity: a record another installation
  // already pushed under the same school and code is the same record, so adopt
  // it (the pusher then updates it) instead of failing the unique index.
  const existing =
    findByClientId(app, entity, clientId, school) ||
    findByCode(app, entity, payload.code, school);
  const now = nowText();

  if (operation === "delete") {
    if (!existing) return null;
    existing.set("deleted_at", dateText(payload.deleted_at) || now);
    existing.set("updated_at", now);
    if (entity === "users") {
      existing.set("status", "revoked");
      existing.set("is_active", false);
      try {
        ensureMembership(app, auth, existing.id, existing.getString("role"), auth.getString("school"), "revoked");
      } catch (_) {
        // The auth record is still disabled above.
      }
    }
    saveRecord(app, existing);
    if (entity === "stock_movements") {
      try {
        require(`${__hooks}/rssms.js`).recomputeForMovement(app, existing);
      } catch (_) {}
    }
    return existing;
  }

  const pusher = PUSHERS[entity];
  if (!pusher) throw new BadRequestError("Unknown entity: " + entity);
  return pusher(app, auth, payload, existing);
}

// ---------------------------------------------------------------------------
// Pull shaping
// ---------------------------------------------------------------------------

function pullCommon(record) {
  return {
    id: record.getString("client_id") || record.id,
    created_at: record.getString("created_at") || record.getString("created"),
    updated_at: record.getString("updated_at") || record.getString("updated"),
    // null, not "": a blank string reads as "deleted" on the device.
    deleted_at: record.getString("deleted_at") || null,
  };
}

function pullCategory(app, record) {
  return Object.assign(pullCommon(record), {
    code: record.getString("code"),
    name: record.getString("name"),
    description: record.getString("description"),
    icon_name: record.getString("icon_name"),
    is_active: asBool(record.get("is_active")),
  });
}

function pullStore(app, record) {
  return Object.assign(pullCommon(record), {
    code: record.getString("code"),
    name: record.getString("name"),
    location: record.getString("location"),
    custodian: record.getString("custodian"),
    is_default: asBool(record.get("is_default")),
  });
}

function pullSupplier(app, record) {
  return Object.assign(pullCommon(record), {
    code: record.getString("code"),
    name: record.getString("name"),
    tin: record.getString("tin"),
    contact_person: record.getString("contact_person"),
    phone: record.getString("phone"),
    email: record.getString("email"),
    address: record.getString("address"),
    category: record.getString("category"),
    is_active: asBool(record.get("is_active")),
    notes: record.getString("notes"),
  });
}

function pullItem(app, record, schema, auth) {
  const extra = {};
  if (schema >= SCHEMA_APPROVALS) {
    extra.department_id = localIdOf(app, "departments", record.getString("department")) || null;
  }
  return Object.assign(pullCommon(record), extra, {
    code: record.getString("code"),
    name: record.getString("name"),
    category_id: localIdOf(app, "categories", record.getString("category")),
    description: record.getString("description"),
    barcode: record.getString("barcode"),
    // Normal staff never get a suppliers table on their device, so leaving a
    // supplier reference here makes the client's foreign key reject the whole
    // item. Emit NULL for staff (not "" — SQLite treats "" as a non-NULL FK
    // value) so every item always inserts and is visible to them.
    supplier_id: isStaff(auth) ? null : localIdOf(app, "suppliers", record.getString("supplier")),
    // Keep the real unit for everyone. The requisition quantity field is
    // controlled by the role/permission bundle, not by the item unit, so
    // normal staff get the single correct label (e.g. Kilogram) and can still
    // edit the quantity now that their role record is delivered to devices.
    unit: record.getString("unit"),
    reorder_level: asInt(record.get("reorder_level")),
    reorder_quantity: asInt(record.get("reorder_quantity")),
    // Staff never see what the school pays.
    unit_cost: isStaff(auth) ? 0 : asFloat(record.get("unit_cost")),
    is_active: asBool(record.get("is_active")),
  });
}

function pullRole(app, record) {
  return Object.assign(pullCommon(record), {
    code: record.getString("code"),
    name: record.getString("name"),
    description: record.getString("description"),
    permissions: require(`${__hooks}/approvals.js`).parseList(
      require(`${__hooks}/approvals.js`).jsonField(record, "permissions"),
    ),
    is_system: asBool(record.get("is_system")),
  });
}

function pullUser(app, record) {
  const roleCode = record.getString("role") || "viewer";
  const role = roleRecordFor(app, roleCode, record.getString("school"));
  return Object.assign(pullCommon(record), {
    username: record.getString("username") || record.getString("email"),
    full_name: record.getString("full_name") || record.getString("name"),
    role_id: role ? role.getString("client_id") || "role_" + roleCode : "role_" + roleCode,
    email: record.getString("email"),
    phone: record.getString("phone"),
    department: record.getString("department"),
    is_active: asBool(record.get("is_active")) && record.getString("status") === "active",
    must_change_password: asBool(record.get("must_change_password")),
    last_login_at: record.getString("last_login_at"),
    job_title: record.getString("job_title"),
    signature: record.getString("signature") || null,
  });
}

function pullRequisition(app, record, schema) {
  const extra = {};
  if (schema >= SCHEMA_APPROVALS) {
    const ap = require(`${__hooks}/approvals.js`);
    extra.department_id =
      localIdOf(app, "departments", record.getString("department_ref")) || null;
    extra.approver_ids = JSON.stringify([
      ...new Set(
        ap
          .parseList(ap.jsonField(record, "approver_ids"))
          .map((id) => canonicalUserLocalId(app, id, record.getString("school")))
          .filter(Boolean),
      ),
    ]);
    extra.approvals_required = asInt(record.get("approvals_required"));
    extra.ready_at = record.getString("ready_at") || null;
    extra.override_by = localIdOf(app, "users", record.getString("override_by")) || null;
    extra.override_reason = record.getString("override_reason");
    extra.issued_without_approval = asBool(record.get("issued_without_approval")) ? 1 : 0;
    extra.stock_flag = record.getString("stock_flag");
  }
  return Object.assign(pullCommon(record), extra, {
    code: record.getString("code"),
    department: record.getString("department"),
    requested_by: localIdOf(app, "users", record.getString("requested_by")),
    requested_at: record.getString("requested_at"),
    status: record.getString("status"),
    purpose: record.getString("purpose"),
    store_id: localIdOf(app, "stores", record.getString("store")),
    approved_by: localIdOf(app, "users", record.getString("approved_by")),
    approved_at: record.getString("approved_at"),
    rejection_reason: record.getString("rejection_reason"),
    fulfilled_at: record.getString("fulfilled_at"),
    fulfilled_by: localIdOf(app, "users", record.getString("fulfilled_by")),
  });
}

function pullRequisitionLine(app, record) {
  return Object.assign(pullCommon(record), {
    requisition_id: localIdOf(app, "requisitions", record.getString("requisition")),
    item_id: localIdOf(app, "items", record.getString("item")),
    quantity_requested: asInt(record.get("quantity_requested")),
    quantity_approved: asInt(record.get("quantity_approved")),
    quantity_issued: asInt(record.get("quantity_issued")),
    note: record.getString("note"),
  });
}

function pullStockTake(app, record) {
  return Object.assign(pullCommon(record), {
    code: record.getString("code"),
    store_id: localIdOf(app, "stores", record.getString("store")),
    taken_at: record.getString("taken_at"),
    created_by: localIdOf(app, "users", record.getString("created_by")),
    status: record.getString("status"),
    note: record.getString("note"),
    completed_at: record.getString("completed_at"),
    completed_by: localIdOf(app, "users", record.getString("completed_by")),
  });
}

function pullStockTakeLine(app, record) {
  return Object.assign(pullCommon(record), {
    stock_take_id: localIdOf(app, "stock_takes", record.getString("stock_take")),
    item_id: localIdOf(app, "items", record.getString("item")),
    system_quantity: asInt(record.get("system_quantity")),
    counted_quantity: asInt(record.get("counted_quantity")),
    note: record.getString("note"),
  });
}

function pullMovement(app, record) {
  return Object.assign(pullCommon(record), {
    type: record.getString("type"),
    item_id: localIdOf(app, "items", record.getString("item")),
    store_id: localIdOf(app, "stores", record.getString("store")),
    quantity: asInt(record.get("quantity")),
    unit_cost: asFloat(record.get("unit_cost")),
    occurred_at: record.getString("occurred_at"),
    reference: record.getString("reference"),
    lot_number: record.getString("lot_number"),
    supplier_id: localIdOf(app, "suppliers", record.getString("supplier")),
    requisition_id: localIdOf(app, "requisitions", record.getString("requisition")),
    destination_store_id: localIdOf(app, "stores", record.getString("destination_store")),
    note: record.getString("note"),
    created_by: localIdOf(app, "users", record.getString("created_by")),
    approved_by: localIdOf(app, "users", record.getString("approved_by")),
    approved_at: record.getString("approved_at"),
    document_path: "",
  });
}

function pullDepartment(app, record) {
  return Object.assign(pullCommon(record), {
    code: record.getString("code"),
    name: record.getString("name"),
    description: record.getString("description"),
    approvals_required: asInt(record.get("approvals_required")),
    max_approvers: asInt(record.get("max_approvers")) || 5,
    is_active: asBool(record.get("is_active")) ? 1 : 0,
  });
}

function pullDepartmentApprover(app, record) {
  return Object.assign(pullCommon(record), {
    department_id: localIdOf(app, "departments", record.getString("department")),
    user_id: localIdOf(app, "users", record.getString("user")) || record.getString("user_local"),
    position: asInt(record.get("position")),
    assigned_by: localIdOf(app, "users", record.getString("assigned_by")),
    sign_label: record.getString("sign_label"),
    title: record.getString("title"),
  });
}

function pullRequisitionApproval(app, record) {
  const ap = require(`${__hooks}/approvals.js`);
  return Object.assign(pullCommon(record), {
    requisition_id: localIdOf(app, "requisitions", record.getString("requisition")),
    approver_id: localIdOf(app, "users", record.getString("approver")) || record.getString("approver_local"),
    decision: record.getString("decision"),
    comment: record.getString("comment"),
    line_quantities: JSON.stringify(ap.parseQuantities(ap.jsonField(record, "line_quantities"))),
    decided_at: record.getString("decided_at") || record.getString("received_at"),
    superseded: asBool(record.get("superseded")) ? 1 : 0,
  });
}

const PULLERS = {
  categories: pullCategory,
  stores: pullStore,
  suppliers: pullSupplier,
  items: pullItem,
  roles: pullRole,
  users: pullUser,
  requisitions: pullRequisition,
  requisition_lines: pullRequisitionLine,
  stock_takes: pullStockTake,
  stock_take_lines: pullStockTakeLine,
  stock_movements: pullMovement,
  departments: pullDepartment,
  department_approvers: pullDepartmentApprover,
  requisition_approvals: pullRequisitionApproval,
};

function cursorOf(record) {
  return (record.getString("updated") || "") + "|" + record.id;
}

function parseCursor(cursor) {
  const raw = text(cursor, 128);
  if (!raw) return { updated: "", id: "" };
  const at = raw.lastIndexOf("|");
  if (at < 0) return { updated: raw, id: "" };
  return { updated: raw.slice(0, at), id: raw.slice(at + 1) };
}

function pullEntity(app, auth, entity, since, limit, schema) {
  const school = auth.getString("school");
  const puller = PULLERS[entity];
  if (!puller) return { rows: [], records: [] };
  if (isStaff(auth) && !STAFF_PULL[entity]) return { rows: [], records: [] };

  let filter =
    entity === "roles"
      ? "(school = '' || school = {:school}) && updated >= {:since}"
      : "school = {:school} && updated >= {:since}";
  if (isStaff(auth)) {
    if (entity === "requisitions") filter += " && requested_by = {:me}";
    if (entity === "requisition_lines" || entity === "requisition_approvals") {
      filter += " && requisition.requested_by = {:me}";
    }
    if (entity === "users") filter += " && id = {:me}";
  }
  const records = app.findRecordsByFilter(
    entity,
    filter,
    "updated,id",
    limit + 1,
    0,
    { school: school, since: since.updated || "", me: auth.id },
  );

  const filtered = [];
  for (const record of records) {
    if (since.updated && record.getString("updated") === since.updated) {
      if (since.id && record.id <= since.id) continue;
    }
    filtered.push(record);
  }

  return {
    records: filtered.slice(0, limit),
    rows: filtered.slice(0, limit).map((record) => puller(app, record, schema, auth)),
  };
}

function pullAll(app, auth, entities, cursor, limit, schema) {
  const since = parseCursor(cursor);
  const wanted = entities && entities.length ? entities : SYNC_ENTITIES;
  const collected = [];

  for (const entity of wanted) {
    if (SYNC_ENTITIES.indexOf(entity) < 0) continue;
    const page = pullEntity(app, auth, entity, since, limit, asInt(schema));
    for (let i = 0; i < page.records.length; i++) {
      collected.push({
        entity: entity,
        record: page.records[i],
        row: page.rows[i],
      });
    }
  }

  collected.sort((a, b) => {
    const au = a.record.getString("updated");
    const bu = b.record.getString("updated");
    if (au < bu) return -1;
    if (au > bu) return 1;
    if (a.record.id < b.record.id) return -1;
    if (a.record.id > b.record.id) return 1;
    return 0;
  });

  const pageItems = collected.slice(0, limit);
  const hasMore = collected.length > limit;
  const rowsByEntity = {};
  let last = null;
  for (const item of pageItems) {
    if (!rowsByEntity[item.entity]) rowsByEntity[item.entity] = [];
    rowsByEntity[item.entity].push(item.row);
    last = item.record;
  }

  return {
    records: rowsByEntity,
    cursor: last ? cursorOf(last) : cursor || "",
    hasMore: hasMore,
  };
}

function touchDevice(app, auth, installId, machineId, label, appVersion, pulling) {
  if (!installId) return;
  const school = auth.getString("school");
  let device = findFirst(
    app,
    "sync_devices",
    "install_id = {:install} && school = {:school}",
    { install: installId, school: school },
  );
  const now = nowText();
  if (!device) {
    device = new Record(app.findCollectionByNameOrId("sync_devices"));
    device.set("school", school);
    device.set("install_id", installId);
    device.set("created_at", now);
  }
  device.set("machine_id", text(machineId, 96) || device.getString("machine_id"));
  device.set("device_label", text(label, 96) || device.getString("device_label"));
  device.set("app_version", text(appVersion, 32) || device.getString("app_version"));
  device.set("last_seen_at", now);
  if (pulling) device.set("last_pull_at", now);
  app.save(device);
}

module.exports = {
  SYNC_ENTITIES,
  recomputeRequisition,
  hasPermission,
  requireActiveUser,
  pushOne,
  pullAll,
  touchDevice,
  nowText,
  asInt,
  asFloat,
  asBool,
};
