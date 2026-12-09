/// <reference path="../pb_data/types.d.ts" />
//
// The department/approval/session hooks gate on permissions that did not exist
// when the RBAC collections were created:
//
//   requisitions.override  – approve/reject on someone else's behalf
//   requisitions.bypass    – issue a submitted request without full approval
//   departments.manage     – maintain departments and their approvers
//   users.sessions         – see and revoke other people's live sessions
//
// `users.role` and `users.permissions` are select fields. A code must be an
// allowed value before it can be stored on a user, so add the values first and
// then extend the built-in administrator accounts that were created before
// this feature existed. Without the second step an existing head teacher can
// sign in but every new route answers 403.
//

const NEW_ROLE = "normal_staff";

const NEW_PERMISSIONS = [
  "requisitions.override",
  "requisitions.bypass",
  "departments.manage",
  "users.sessions",
];

function addValues(field, values) {
  if (!field || !Array.isArray(field.values)) return false;
  let changed = false;
  for (const value of values) {
    if (field.values.indexOf(value) < 0) {
      field.values.push(value);
      changed = true;
    }
  }
  return changed;
}

function permissionsOf(record) {
  let list = [];
  try {
    list = record.get("permissions") || [];
  } catch (_) {
    list = [];
  }
  if (!Array.isArray(list)) list = [];
  return list.map(String);
}

migrate(
  (app) => {
    const users = app.findCollectionByNameOrId("users");

    // On very old schemas role/permissions are text fields with no values; the
    // helper simply does nothing for those.
    const roleField = users.fields.getByName("role");
    addValues(roleField, [NEW_ROLE]);

    const permissionField = users.fields.getByName("permissions");
    if (addValues(permissionField, NEW_PERMISSIONS)) {
      // School administrators hold every code, so the ceiling has to grow with
      // the catalogue or `record.set("permissions", bundle)` is rejected.
      permissionField.maxSelect = permissionField.values.length;
    } else if (permissionField && Array.isArray(permissionField.values)) {
      permissionField.maxSelect = Math.max(permissionField.maxSelect || 0, permissionField.values.length);
    }
    app.save(users);

    // Existing administrators already have a non-empty permission list, so the
    // login-time self-heal in main.pb.js will not touch them. Merge the new
    // codes in here and bump the version so clients refresh their copy.
    let admins = [];
    try {
      admins = app.findRecordsByFilter(
        "users",
        "(role = 'school_admin' || role = 'super_admin') && status != 'revoked'",
        "",
        0,
        0,
      );
    } catch (_) {
      admins = [];
    }

    for (const user of admins) {
      const current = permissionsOf(user);
      const merged = current.slice();
      let changed = false;
      for (const code of NEW_PERMISSIONS) {
        if (merged.indexOf(code) < 0) {
          merged.push(code);
          changed = true;
        }
      }
      if (!changed) continue;
      user.set("permissions", merged);
      const version = Number(user.get("permission_version") || 0);
      user.set("permission_version", version + 1);
      app.save(user);
    }

    // A role row seeded by an older revision of the departments migration may
    // only list create/edit. Keep the shared role in step with the codes the
    // staff sync path understands.
    try {
      const role = app.findFirstRecordByFilter(
        "roles",
        "code = 'normal_staff' && school = ''",
      );
      if (role) {
        let list = [];
        try {
          const parsed = JSON.parse(role.getString("permissions") || "[]");
          list = Array.isArray(parsed) ? parsed.map(String) : [];
        } catch (_) {
          list = [];
        }
        let changed = false;
        for (const code of ["requisitions.create", "requisitions.edit"]) {
          if (list.indexOf(code) < 0) {
            list.push(code);
            changed = true;
          }
        }
        if (changed) {
          role.set("permissions", list);
          app.save(role);
        }
      }
    } catch (_) {
      // The roles collection is optional.
    }
  },
  (app) => {
    const users = app.findCollectionByNameOrId("users");
    // Take the codes off records before removing the allowed values.
    try {
      const rows = app.findRecordsByFilter(
        "users",
        "(role = 'school_admin' || role = 'super_admin') && status != 'revoked'",
        "",
        0,
        0,
      );
      for (const user of rows) {
        const current = permissionsOf(user);
        const kept = current.filter((code) => NEW_PERMISSIONS.indexOf(code) < 0);
        if (kept.length === current.length) continue;
        user.set("permissions", kept);
        app.save(user);
      }
    } catch (_) {}

    const permissionField = users.fields.getByName("permissions");
    if (permissionField && Array.isArray(permissionField.values)) {
      permissionField.values = permissionField.values.filter(
        (value) => NEW_PERMISSIONS.indexOf(value) < 0,
      );
      permissionField.maxSelect = permissionField.values.length;
    }
    const roleField = users.fields.getByName("role");
    if (roleField && Array.isArray(roleField.values)) {
      roleField.values = roleField.values.filter((value) => value !== NEW_ROLE);
    }
    app.save(users);
  },
);
