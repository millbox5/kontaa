/// <reference path="../pb_data/types.d.ts" />

// PocketBase evaluates the API create rule before the OnRecordCreateRequest
// hook runs, so the hook cannot fill `school` in time for a rule that compares
// the record's school to the auth record's school. Keep the status/permission
// checks, but rely on the auth school (and the hook's forced tenant) for create.
migrate(
  (app) => {
    const tenantCollections = [
      "categories",
      "stores",
      "suppliers",
      "items",
      "stock_movements",
      "requisitions",
      "requisition_lines",
      "stock_takes",
      "stock_take_lines",
      "sync_devices",
      "audit_logs",
    ];

    for (const name of tenantCollections) {
      const collection = app.findCollectionByNameOrId(name);
      let rule = collection.createRule || "";
      rule = rule.replace(
        "(school = @request.auth.school || @request.auth.role = 'super_admin')",
        "(@request.auth.school != '' || @request.auth.role = 'super_admin')",
      );
      rule = rule.replace(
        "(@request.auth.school != '' && @request.body.school = @request.auth.school)",
        "(@request.auth.school != '' || @request.auth.role = 'super_admin')",
      );
      collection.createRule = rule;
      app.save(collection);
    }

    const roles = app.findCollectionByNameOrId("roles");
    roles.createRule = (roles.createRule || "").replace(
      "school = @request.auth.school",
      "@request.auth.school != ''",
    );
    app.save(roles);
  },
  (app) => {
    // No-op: restoring the strict rules would break hook-filled create requests.
  },
);
