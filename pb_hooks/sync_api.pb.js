/// <reference path="../pb_data/types.d.ts" />
//
// PocketBase-native endpoints consumed by the Flutter app.
//
// Keeping these routes in PocketBase (rather than a separate Python service)
// means there is one backend, one database, one admin panel, and one place to
// change a rule. The actual translation lives in sync.js.
//

routerAdd("GET", "/api/v1/health", (e) => {
  let version = "0.40.1";
  try {
    version = $app.version();
  } catch (_) {
    // Keep the known version when the runtime does not expose it.
  }
  return e.json(200, {
    status: "ok",
    backend: "pocketbase",
    version: version,
    time: new Date().toISOString(),
  });
});

routerAdd("POST", "/api/v1/sync/push", (e) => {
  const h = require(`${__hooks}/sync.js`);
  const auth = h.requireActiveUser(e);
  if (!auth) {
    return e.json(400, { message: "Sign in with a school account to sync." });
  }
  // A session ended elsewhere (another sign-in, an administrator) stops here.
  require(`${__hooks}/sessions.js`).check($app, auth, e);

  const body = e.requestInfo().body || {};
  const records = Array.isArray(body.records) ? body.records : [];
  const results = [];

  for (const item of records) {
    const entity = String(item.entity || "");
    const id = String(item.id || "");
    try {
      h.pushOne(
        $app,
        auth,
        entity,
        item.payload || {},
        String(item.operation || "update"),
      );
      results.push({ entity: entity, id: id, status: "accepted" });
    } catch (error) {
      results.push({
        entity: entity,
        id: id,
        status: "rejected",
        reason: String(error && error.message ? error.message : error),
      });
    }
  }

  try {
    h.touchDevice(
      $app,
      auth,
      String(body.installId || ""),
      String(body.machineId || ""),
      String(body.deviceLabel || ""),
      String(body.appVersion || ""),
      false,
    );
  } catch (_) {
    // Device presence must never fail the sync itself.
  }

  return e.json(200, { results: results });
});

routerAdd("GET", "/api/v1/sync/pull", (e) => {
  const h = require(`${__hooks}/sync.js`);
  const auth = h.requireActiveUser(e);
  if (!auth) {
    return e.json(400, { message: "Sign in with a school account to sync." });
  }
  require(`${__hooks}/sessions.js`).check($app, auth, e);

  const query = e.requestInfo().query || {};
  const limit = Math.min(1000, Math.max(1, h.asInt(query.limit) || 500));
  const entities = query.entities
    ? String(query.entities)
        .split(",")
        .map((value) => value.trim())
        .filter((value) => value.length > 0)
    : [];

  const page = h.pullAll(
    $app,
    auth,
    entities,
    String(query.since || ""),
    limit,
    h.asInt(query.schema),
  );

  try {
    h.touchDevice(
      $app,
      auth,
      String(query.installId || ""),
      String(query.machineId || ""),
      String(query.deviceLabel || ""),
      String(query.appVersion || ""),
      true,
    );
  } catch (_) {
    // Presence is best-effort.
  }

  let version = "0.40.1";
  try {
    version = $app.version();
  } catch (_) {
    // Keep the known version.
  }

  return e.json(200, {
    records: page.records,
    cursor: page.cursor,
    hasMore: page.hasMore,
    serverVersion: version,
  });
});

// Tells a returning user whether this installation already has their account.
//
// The answer is two bits: whether an account exists, and whether its owner
// still has to choose a password. No name, school, or record id is ever
// returned, so the route cannot be used to look people up. The client treats any non-200 as "unknown" and hides the hint.
routerAdd("POST", "/api/rssms/account-exists", (e) => {
  const body = e.requestInfo().body || {};
  const email = String(body.email || "").trim().toLowerCase();

  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
    return e.json(400, { message: "Enter a valid email address." });
  }

  let exists = false;
  let needsPassword = false;
  try {
    const record = $app.findAuthRecordByEmail("users", email);
    exists = !!record;
    // An account an administrator added (a department signer, for example)
    // has a random password until its owner chooses one with an emailed code.
    needsPassword = exists && record.getBool("must_change_password");
  } catch (_) {
    // PocketBase raises a 404 for an unknown email: that is the absent case.
    exists = false;
  }

  return e.json(200, { exists: exists, needsPassword: needsPassword });
});
