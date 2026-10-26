/// <reference path="../pb_data/types.d.ts" />
//
// Account routes for people an administrator added (for example as a
// department signer):
//
//   POST /api/v1/auth/password   choose a password with an emailed code, for a
//                                first sign-in or a forgotten password
//   POST /api/v1/me/signature    store the signed-in user's signature image
//
// The six-digit codes are issued and checked by the Kontaa account service
// (the Python backend), which already emails them. This route asks it whether
// the code is right before changing anything, so knowing an email address is
// never enough to set its password.
//

routerAdd("POST", "/api/v1/auth/password", (e) => {
  const body = e.requestInfo().body || {};
  const email = String(body.email || "").trim().toLowerCase();
  const code = String(body.code || "").trim();
  const password = String(body.password || "");

  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
    return e.json(400, { message: "Enter a valid email address." });
  }
  if (!/^\d{4,10}$/.test(code)) {
    return e.json(400, { message: "Enter the code from the email." });
  }
  if (password.length < 8) {
    return e.json(400, { message: "Use at least 8 characters for the password." });
  }
  if (password.length > 72) {
    return e.json(400, { message: "Use at most 72 characters for the password." });
  }

  const service = ($os.getenv("KONTAA_AUTH_URL") || "https://kontaa.service.kaascan.com")
    .replace(/\/+$/, "");
  let verified = false;
  let reason = "That code is not correct.";
  try {
    const res = $http.send({
      url: service + "/api/v1/auth/verify-email",
      method: "POST",
      body: JSON.stringify({ email: email, code: code }),
      headers: { "content-type": "application/json" },
      timeout: 20,
    });
    if (res.statusCode === 200 && res.json) {
      verified = res.json.verified === true;
      if (!verified && res.json.message) reason = String(res.json.message);
    } else {
      reason = "Could not check the code right now. Try again.";
    }
  } catch (err) {
    console.log("password route: account service unreachable: " + err);
    return e.json(503, { message: "Could not check the code right now. Try again." });
  }
  if (!verified) return e.json(400, { message: reason });

  let user = null;
  try {
    user = $app.findAuthRecordByEmail("users", email);
  } catch (_) {
    user = null;
  }
  if (!user) {
    return e.json(404, {
      message: "No account uses this email. Ask your school administrator to add you.",
    });
  }
  if (user.getString("status") && user.getString("status") !== "active") {
    return e.json(403, { message: "This account has been disabled. Ask an administrator." });
  }

  user.setPassword(password);
  user.set("must_change_password", false);
  // Reading the emailed code proves the address belongs to them.
  user.set("verified", true);
  $app.save(user);

  return e.json(200, {
    ok: true,
    name: user.getString("full_name") || user.getString("name"),
    role: user.getString("role") || "viewer",
  });
});

routerAdd("POST", "/api/v1/me/signature", (e) => {
  const sync = require(`${__hooks}/sync.js`);
  const auth = sync.requireActiveUser(e);
  if (!auth) return e.json(401, { message: "Sign in first." });

  const body = e.requestInfo().body || {};
  const signature = String(body.signature || "");
  if (signature) {
    // A PNG, base64 encoded: the header decodes to "\x89PNG\r\n\x1a\n".
    if (signature.length > 400000 || !/^[A-Za-z0-9+/]+={0,2}$/.test(signature)) {
      return e.json(400, { message: "The signature must be a PNG image under 300 KB." });
    }
    if (signature.indexOf("iVBORw0KGgo") !== 0) {
      return e.json(400, { message: "The signature must be a PNG image." });
    }
  }

  const user = $app.findRecordById("users", auth.id);
  user.set("signature", signature);
  $app.save(user);
  return e.json(200, { ok: true });
});

// The letterhead printed on the school's documents: logo (base64 PNG), and the
// address lines. Only people who may edit settings change it; every computer
// of the school downloads it when it signs in.
routerAdd("POST", "/api/v1/school/letterhead", (e) => {
  const sync = require(`${__hooks}/sync.js`);
  const auth = sync.requireActiveUser(e);
  if (!auth) return e.json(401, { message: "Sign in first." });
  if (!sync.hasPermission(auth, "settings.edit")) {
    throw new ForbiddenError("You cannot change the school letterhead.");
  }

  const body = e.requestInfo().body || {};
  const school = $app.findRecordById("schools", auth.getString("school"));

  if (body.logo !== undefined) {
    const logo = String(body.logo || "");
    if (logo && (logo.length > 1500000 || !/^[A-Za-z0-9+/]+={0,2}$/.test(logo))) {
      return e.json(400, { message: "The logo must be an image under 1 MB." });
    }
    if (logo && logo.indexOf("iVBORw0KGgo") !== 0 && logo.indexOf("/9j/") !== 0) {
      return e.json(400, { message: "The logo must be a PNG or JPEG image." });
    }
    school.set("logo", logo);
  }
  const fields = { name: 191, district: 96, sector: 96, cell: 96, village: 96, phone: 32, email: 191 };
  for (const key in fields) {
    if (body[key] !== undefined) {
      school.set(key, String(body[key] || "").trim().slice(0, fields[key]));
    }
  }
  $app.save(school);
  return e.json(200, { ok: true });
});
