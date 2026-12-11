//
// Seat management: one row per signed-in device.
//
// A device calls /api/v1/session/start right after signing in and gets its own
// session. Signing in on one device never ends another's: a school runs the
// same account on a computer and on a phone, and both have to keep syncing.
// Sync requests carry the session id in X-Kontaa-Session and are refused once
// that session has ended, either because the device signed out or because an
// administrator ended it from the sessions list.
//
// Builds that never send the header keep working: the check only applies to
// clients that take part.
//

const LIVE_MINUTES = 30;
const TOUCH_SECONDS = 60;
const PRESENCE_SECONDS = 45;
const ENDED_PREFIX = "SESSION_ENDED: ";

function text(value, max) {
  const s = String(value == null ? "" : value).trim();
  return max ? s.slice(0, max) : s;
}

function nowText() {
  return new Date().toISOString().replace("T", " ");
}

function parseTime(value) {
  const s = text(value, 64);
  if (!s) return 0;
  const t = Date.parse(s.replace(" ", "T"));
  return Number.isFinite(t) ? t : 0;
}

function sessionHeader(e) {
  try {
    const value = e.request.header.get("X-Kontaa-Session");
    if (value) return text(value, 64);
  } catch (_) {}
  try {
    const headers = e.requestInfo().headers || {};
    return text(headers["x_kontaa_session"] || headers["x-kontaa-session"], 64);
  } catch (_) {
    return "";
  }
}

function findSessions(app, filter, params, limit) {
  try {
    return app.findRecordsByFilter("user_sessions", filter, "-last_seen_at", limit || 100, 0, params);
  } catch (_) {
    return [];
  }
}

function revoke(app, session, reason) {
  session.set("revoked_at", nowText());
  session.set("revoked_reason", text(reason, 255));
  app.save(session);
}

function isLive(session, nowMs) {
  return !session.getString("revoked_at") &&
    nowMs - parseTime(session.getString("last_seen_at")) < LIVE_MINUTES * 60 * 1000;
}

// Starts this device's session. Returns {status, body}.
function start(app, auth, body) {
  const install = text(body.installId, 64);
  if (!install) return { status: 400, body: { message: "The device did not say who it is." } };
  const label = text(body.deviceLabel, 96) || "another computer";
  const now = nowText();

  // A second device signs in without ending the first. Only a repeat sign-in
  // on the *same* computer replaces that computer's earlier session, so a
  // device never accumulates stale sessions of its own. Ending another
  // device is an administrator action (revokeById), never a side effect of
  // signing in here.
  const open = findSessions(app, "user = {:u} && revoked_at = ''", { u: auth.id }, 200);
  for (const s of open) {
    if (s.getString("install_id") === install) {
      revoke(app, s, "Signed in again on this computer");
    }
  }

  const record = new Record(app.findCollectionByNameOrId("user_sessions"));
  record.set("user", auth.id);
  record.set("school", auth.getString("school"));
  record.set("install_id", install);
  record.set("device_label", label);
  record.set("app_version", text(body.appVersion, 32));
  record.set("started_at", now);
  record.set("last_seen_at", now);
  record.set("presence_at", "");
  app.save(record);
  return { status: 200, body: { sessionId: record.id, liveMinutes: LIVE_MINUTES } };
}

function touchPresence(app, auth, e) {
  const id = sessionHeader(e);
  if (!id) throw new BadRequestError("This device session is missing.");
  check(app, auth, e);
  const session = app.findRecordById("user_sessions", id);
  session.set("presence_at", nowText());
  app.save(session);
  return { ok: true };
}

// Throws 401 when the request names a session that has ended.
function check(app, auth, e) {
  if (!auth) return;
  const id = sessionHeader(e);
  if (!id) return;
  let session = null;
  try {
    session = app.findRecordById("user_sessions", id);
  } catch (_) {
    session = null;
  }
  if (!session || session.getString("user") !== auth.id) {
    throw new UnauthorizedError(ENDED_PREFIX + "This session is not recognised. Sign in again.");
  }
  if (session.getString("revoked_at")) {
    throw new UnauthorizedError(
      ENDED_PREFIX + (session.getString("revoked_reason") || "This session was ended.") +
        " Sign in again to continue syncing.",
    );
  }
  if (Date.now() - parseTime(session.getString("last_seen_at")) > TOUCH_SECONDS * 1000) {
    session.set("last_seen_at", nowText());
    try {
      app.save(session);
    } catch (_) {}
  }
}

function end(app, auth, e) {
  const id = sessionHeader(e);
  if (!id) return;
  try {
    const session = app.findRecordById("user_sessions", id);
    if (session.getString("user") === auth.id && !session.getString("revoked_at")) {
      revoke(app, session, "Signed out");
    }
  } catch (_) {}
}

// Live sessions in the caller's school, for administrators.
function list(app, auth) {
  const nowMs = Date.now();
  const rows = findSessions(
    app,
    "school = {:s} && revoked_at = ''",
    { s: auth.getString("school") },
    500,
  );
  return rows.map((s) => {
    let name = "";
    let email = "";
    try {
      const user = app.findRecordById("users", s.getString("user"));
      name = user.getString("full_name") || user.getString("name");
      email = user.getString("email");
    } catch (_) {}
    return {
      id: s.id,
      userName: name,
      email: email,
      device: s.getString("device_label"),
      appVersion: s.getString("app_version"),
      startedAt: s.getString("started_at"),
      lastSeenAt: s.getString("last_seen_at"),
      live: isLive(s, nowMs),
      active: !s.getString("revoked_at") &&
        nowMs - parseTime(s.getString("presence_at")) < PRESENCE_SECONDS * 1000,
    };
  });
}

function revokeById(app, auth, id) {
  let session = null;
  try {
    session = app.findRecordById("user_sessions", text(id, 64));
  } catch (_) {
    session = null;
  }
  if (!session || session.getString("school") !== auth.getString("school")) return false;
  revoke(app, session, "Signed out by an administrator");
  return true;
}

module.exports = {
  ENDED_PREFIX,
  LIVE_MINUTES,
  PRESENCE_SECONDS,
  start,
  check,
  touchPresence,
  end,
  list,
  revokeById,
};
