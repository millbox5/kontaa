/// <reference path="../pb_data/types.d.ts" />
//
// Departments, department approvers and multi-approver requisitions.
//
// All writes go through the custom /api/v1/sync routes (pb_hooks/sync.js),
// so the create/update/delete rules stay locked. The list/view rules exist
// for realtime: a device only hears about its own school, and Normal Staff
// only about their own requests.
//

const SAME_SCHOOL = "@request.auth.id != '' && school = @request.auth.school";
const NOT_STAFF = "@request.auth.role != 'normal_staff'";

function common(schoolsId) {
  return [
    { name: "client_id", type: "text", required: true, max: 64 },
    {
      name: "school",
      type: "relation",
      collectionId: schoolsId,
      maxSelect: 1,
      required: true,
      cascadeDelete: false,
    },
    { name: "created_at", type: "text", max: 64 },
    { name: "updated_at", type: "text", max: 64 },
    { name: "deleted_at", type: "text", max: 64 },
  ];
}

function autodates() {
  return [
    { name: "created", type: "autodate", onCreate: true, onUpdate: false },
    { name: "updated", type: "autodate", onCreate: true, onUpdate: true },
  ];
}

migrate(
  (app) => {
    const schools = app.findCollectionByNameOrId("schools");
    const users = app.findCollectionByNameOrId("users");
    const requisitions = app.findCollectionByNameOrId("requisitions");
    const items = app.findCollectionByNameOrId("items");

    // ------------------------------------------------------------ departments
    const departments = new Collection({
      type: "base",
      name: "departments",
      listRule: SAME_SCHOOL,
      viewRule: SAME_SCHOOL,
      createRule: null,
      updateRule: null,
      deleteRule: null,
      fields: [
        ...common(schools.id),
        { name: "code", type: "text", required: true, max: 64 },
        { name: "name", type: "text", required: true, max: 191 },
        { name: "description", type: "text", max: 500 },
        { name: "approvals_required", type: "number", min: 0, onlyInt: true },
        { name: "max_approvers", type: "number", min: 1, onlyInt: true },
        { name: "is_active", type: "bool" },
        ...autodates(),
      ],
      indexes: [
        "CREATE UNIQUE INDEX idx_departments_client ON departments (school, client_id)",
        "CREATE UNIQUE INDEX idx_departments_code ON departments (school, code)",
        "CREATE INDEX idx_departments_updated ON departments (school, updated)",
      ],
    });
    app.save(departments);

    // --------------------------------------------------- department_approvers
    const approvers = new Collection({
      type: "base",
      name: "department_approvers",
      listRule: SAME_SCHOOL,
      viewRule: SAME_SCHOOL,
      createRule: null,
      updateRule: null,
      deleteRule: null,
      fields: [
        ...common(schools.id),
        {
          name: "department",
          type: "relation",
          collectionId: departments.id,
          maxSelect: 1,
          required: true,
          cascadeDelete: false,
        },
        {
          name: "user",
          type: "relation",
          collectionId: users.id,
          maxSelect: 1,
          required: true,
          cascadeDelete: false,
        },
        // The app's own id for the user, compared against approver_ids.
        { name: "user_local", type: "text", max: 64 },
        { name: "position", type: "number", min: 0, onlyInt: true },
        {
          name: "assigned_by",
          type: "relation",
          collectionId: users.id,
          maxSelect: 1,
          cascadeDelete: false,
        },
        ...autodates(),
      ],
      indexes: [
        "CREATE UNIQUE INDEX idx_dept_approvers_client ON department_approvers (school, client_id)",
        "CREATE UNIQUE INDEX idx_dept_approvers_pair ON department_approvers (department, user)",
        "CREATE INDEX idx_dept_approvers_updated ON department_approvers (school, updated)",
      ],
    });
    app.save(approvers);

    // ------------------------------------------------- requisition_approvals
    const approvals = new Collection({
      type: "base",
      name: "requisition_approvals",
      listRule: `${SAME_SCHOOL} && (${NOT_STAFF} || requisition.requested_by = @request.auth.id)`,
      viewRule: `${SAME_SCHOOL} && (${NOT_STAFF} || requisition.requested_by = @request.auth.id)`,
      createRule: null,
      updateRule: null,
      deleteRule: null,
      fields: [
        ...common(schools.id),
        {
          name: "requisition",
          type: "relation",
          collectionId: requisitions.id,
          maxSelect: 1,
          required: true,
          cascadeDelete: false,
        },
        {
          name: "approver",
          type: "relation",
          collectionId: users.id,
          maxSelect: 1,
          required: true,
          cascadeDelete: false,
        },
        { name: "approver_local", type: "text", max: 64 },
        {
          name: "decision",
          type: "select",
          maxSelect: 1,
          required: true,
          values: ["approved", "rejected", "override"],
        },
        { name: "comment", type: "text", max: 500 },
        { name: "line_quantities", type: "json", maxSize: 20000 },
        { name: "decided_at", type: "text", max: 64 },
        // Server time, for ordering decisions made on different machines.
        { name: "received_at", type: "text", max: 64 },
        { name: "superseded", type: "bool" },
        ...autodates(),
      ],
      indexes: [
        "CREATE UNIQUE INDEX idx_req_approvals_client ON requisition_approvals (school, client_id)",
        "CREATE UNIQUE INDEX idx_req_approvals_pair ON requisition_approvals (requisition, approver)",
        "CREATE INDEX idx_req_approvals_updated ON requisition_approvals (school, updated)",
      ],
    });
    app.save(approvals);

    // -------------------------------------------------- existing collections
    items.fields.add(
      new RelationField({
        name: "department",
        collectionId: departments.id,
        maxSelect: 1,
        cascadeDelete: false,
      }),
    );
    app.save(items);

    requisitions.fields.add(
      new RelationField({
        name: "department_ref",
        collectionId: departments.id,
        maxSelect: 1,
        cascadeDelete: false,
      }),
    );
    requisitions.fields.add(new JSONField({ name: "approver_ids", maxSize: 4000 }));
    requisitions.fields.add(
      new NumberField({ name: "approvals_required", min: 0, onlyInt: true }),
    );
    requisitions.fields.add(new TextField({ name: "ready_at", max: 64 }));
    requisitions.fields.add(
      new RelationField({
        name: "override_by",
        collectionId: users.id,
        maxSelect: 1,
        cascadeDelete: false,
      }),
    );
    requisitions.fields.add(new TextField({ name: "override_reason", max: 500 }));
    requisitions.fields.add(new BoolField({ name: "issued_without_approval" }));
    requisitions.fields.add(
      new SelectField({
        name: "stock_flag",
        maxSelect: 1,
        values: ["insufficient_stock", "negative_balance"],
      }),
    );
    app.save(requisitions);

    // ----------------------------------------------- users: seats and bypass
    users.fields.add(new BoolField({ name: "allow_multiple_sessions" }));
    app.save(users);

    // ------------------------------------------------- Normal Staff role row
    try {
      const roles = app.findCollectionByNameOrId("roles");
      let role = null;
      try {
        role = app.findFirstRecordByFilter("roles", "code = 'normal_staff' && school = ''");
      } catch (_) {
        role = null;
      }
      if (!role) {
        role = new Record(roles);
        role.set("client_id", "role_normal_staff");
        role.set("code", "normal_staff");
        role.set("name", "Normal Staff");
        role.set("description", "Raises requisitions and follows their own requests.");
        role.set("is_system", true);
        role.set("school", "");
        role.set("permissions", ["requisitions.create", "requisitions.edit"]);
        app.save(role);
      }

      // Grant the new codes to the built-in admin roles.
      const added = [
        "requisitions.override",
        "requisitions.bypass",
        "departments.manage",
        "users.sessions",
      ];
      for (const code of ["super_admin", "school_admin"]) {
        let admin = null;
        try {
          admin = app.findFirstRecordByFilter("roles", "code = {:c} && school = ''", { c: code });
        } catch (_) {
          admin = null;
        }
        if (!admin) continue;
        // JSON fields read as raw text here; `get()` would return bytes.
        let list = [];
        try {
          const parsed = JSON.parse(admin.getString("permissions") || "[]");
          list = Array.isArray(parsed) ? parsed.map(String) : [];
        } catch (_) {
          list = [];
        }
        // Older code stored some lists as character codes: decode those.
        if (list.length > 1 && list.every((v) => /^\d+$/.test(v)) && list[0] === "91") {
          try {
            list = JSON.parse(String.fromCharCode.apply(null, list.map(Number))).map(String);
          } catch (_) {
            list = [];
          }
        }
        for (const p of added) if (list.indexOf(p) < 0) list.push(p);
        admin.set("permissions", list);
        app.save(admin);
      }
    } catch (_) {
      // The roles collection is optional on very old servers.
    }
  },
  (app) => {
    for (const name of ["requisition_approvals", "department_approvers"]) {
      try {
        app.delete(app.findCollectionByNameOrId(name));
      } catch (_) {}
    }
    const requisitions = app.findCollectionByNameOrId("requisitions");
    for (const field of [
      "department_ref",
      "approver_ids",
      "approvals_required",
      "ready_at",
      "override_by",
      "override_reason",
      "issued_without_approval",
      "stock_flag",
    ]) {
      requisitions.fields.removeByName(field);
    }
    app.save(requisitions);
    const items = app.findCollectionByNameOrId("items");
    items.fields.removeByName("department");
    app.save(items);
    const users = app.findCollectionByNameOrId("users");
    users.fields.removeByName("allow_multiple_sessions");
    app.save(users);
    try {
      app.delete(app.findCollectionByNameOrId("departments"));
    } catch (_) {}
  },
);
