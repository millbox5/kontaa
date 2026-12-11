/// <reference path="../pb_data/types.d.ts" />
//
// Seat management routes. The logic lives in sessions.js.
//

routerAdd("POST", "/api/v1/session/start", (e) => {
  const sync = require(`${__hooks}/sync.js`);
  const s = require(`${__hooks}/sessions.js`);
  const auth = sync.requireActiveUser(e);
  if (!auth) return e.json(400, { message: "Sign in with a school account first." });
  const result = s.start($app, auth, e.requestInfo().body || {});
  return e.json(result.status, result.body);
});

routerAdd("POST", "/api/v1/session/end", (e) => {
  const sync = require(`${__hooks}/sync.js`);
  const s = require(`${__hooks}/sessions.js`);
  const auth = sync.requireActiveUser(e);
  if (auth) s.end($app, auth, e);
  return e.json(200, { ok: true });
});

routerAdd("POST", "/api/v1/session/presence", (e) => {
  const sync = require(`${__hooks}/sync.js`);
  const s = require(`${__hooks}/sessions.js`);
  const auth = sync.requireActiveUser(e);
  if (!auth) return e.json(401, { message: "Sign in with a school account first." });
  return e.json(200, s.touchPresence($app, auth, e));
});

routerAdd("GET", "/api/v1/sessions", (e) => {
  const sync = require(`${__hooks}/sync.js`);
  const s = require(`${__hooks}/sessions.js`);
  const auth = sync.requireActiveUser(e);
  if (!auth || !sync.hasPermission(auth, "users.sessions")) {
    throw new ForbiddenError("You cannot see where people are signed in.");
  }
  return e.json(200, { sessions: s.list($app, auth) });
});

routerAdd("POST", "/api/v1/sessions/{id}/revoke", (e) => {
  const sync = require(`${__hooks}/sync.js`);
  const s = require(`${__hooks}/sessions.js`);
  const auth = sync.requireActiveUser(e);
  if (!auth || !sync.hasPermission(auth, "users.sessions")) {
    throw new ForbiddenError("You cannot sign other people out.");
  }
  if (!s.revokeById($app, auth, e.request.pathValue("id"))) {
    throw new NotFoundError("That session was not found.");
  }
  return e.json(200, { ok: true });
});
