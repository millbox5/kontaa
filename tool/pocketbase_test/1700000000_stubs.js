/// Test-only stand-ins for the production collections the sync code uses.
/// Used by tool/pocketbase_test/run.sh; never deployed.
migrate((app) => {
  const schools = new Collection({ type: "base", name: "schools", fields: [
    { name: "name", type: "text" }, { name: "code", type: "text" },
    { name: "district", type: "text" }, { name: "sector", type: "text" },
    { name: "cell", type: "text" }, { name: "village", type: "text" },
    { name: "phone", type: "text" }, { name: "email", type: "text" } ] });
  app.save(schools);

  const users = app.findCollectionByNameOrId("users");
  for (const f of [
    { name: "username", type: "text" }, { name: "client_id", type: "text" },
    { name: "role", type: "text" }, { name: "status", type: "text" },
    { name: "permissions", type: "json" }, { name: "full_name", type: "text" },
    { name: "is_active", type: "bool" }, { name: "must_change_password", type: "bool" },
    { name: "phone", type: "text" }, { name: "department", type: "text" },
    { name: "last_login_at", type: "text" }, { name: "created_at", type: "text" },
    { name: "updated_at", type: "text" }, { name: "deleted_at", type: "text" },
  ]) users.fields.add(new Field(f));
  users.fields.add(new RelationField({ name: "school", collectionId: schools.id, maxSelect: 1 }));
  users.listRule = ""; users.viewRule = "";
  app.save(users);

  const common = () => [
    { name: "client_id", type: "text" },
    { name: "school", type: "relation", collectionId: schools.id, maxSelect: 1 },
    { name: "created_at", type: "text" }, { name: "updated_at", type: "text" },
    { name: "deleted_at", type: "text" },
    { name: "created", type: "autodate", onCreate: true },
    { name: "updated", type: "autodate", onCreate: true, onUpdate: true },
  ];
  const mk = (name, fields) => {
    const c = new Collection({ type: "base", name, fields: [...common(), ...fields] });
    app.save(c);
    return c;
  };
  mk("roles", [{ name: "code", type: "text" }, { name: "name", type: "text" },
    { name: "description", type: "text" }, { name: "is_system", type: "bool" },
    { name: "permissions", type: "json" }]);
  // roles.school must accept '' for system roles: make it plain text.
  const roles = app.findCollectionByNameOrId("roles");
  roles.fields.removeByName("school");
  roles.fields.add(new TextField({ name: "school" }));
  app.save(roles);
  const categories = mk("categories", [{ name: "code", type: "text" }, { name: "name", type: "text" },
    { name: "description", type: "text" }, { name: "icon_name", type: "text" }, { name: "is_active", type: "bool" }]);
  const stores = mk("stores", [{ name: "code", type: "text" }, { name: "name", type: "text" },
    { name: "location", type: "text" }, { name: "custodian", type: "text" }, { name: "is_default", type: "bool" }]);
  const suppliers = mk("suppliers", [{ name: "code", type: "text" }, { name: "name", type: "text" }]);
  mk("items", [{ name: "code", type: "text" }, { name: "name", type: "text" },
    { name: "category", type: "relation", collectionId: categories.id, maxSelect: 1 },
    { name: "supplier", type: "relation", collectionId: suppliers.id, maxSelect: 1 },
    { name: "description", type: "text" }, { name: "barcode", type: "text" }, { name: "unit", type: "text" },
    { name: "reorder_level", type: "number" }, { name: "reorder_quantity", type: "number" },
    { name: "unit_cost", type: "number" }, { name: "is_active", type: "bool" }]);
  const reqs = mk("requisitions", [{ name: "code", type: "text" }, { name: "department", type: "text" },
    { name: "requested_by", type: "relation", collectionId: users.id, maxSelect: 1 },
    { name: "requested_at", type: "text" }, { name: "status", type: "text" }, { name: "purpose", type: "text" },
    { name: "store", type: "relation", collectionId: stores.id, maxSelect: 1 },
    { name: "approved_by", type: "relation", collectionId: users.id, maxSelect: 1 },
    { name: "approved_at", type: "text" }, { name: "rejection_reason", type: "text" },
    { name: "fulfilled_at", type: "text" },
    { name: "fulfilled_by", type: "relation", collectionId: users.id, maxSelect: 1 }]);
  const items = app.findCollectionByNameOrId("items");
  mk("requisition_lines", [
    { name: "requisition", type: "relation", collectionId: reqs.id, maxSelect: 1 },
    { name: "item", type: "relation", collectionId: items.id, maxSelect: 1 },
    { name: "quantity_requested", type: "number" }, { name: "quantity_approved", type: "number" },
    { name: "quantity_issued", type: "number" }, { name: "note", type: "text" }]);
  const st = mk("stock_takes", [{ name: "code", type: "text" }, { name: "status", type: "text" }]);
  mk("stock_take_lines", [{ name: "stock_take", type: "relation", collectionId: st.id, maxSelect: 1 }]);
  mk("stock_movements", [{ name: "type", type: "text" }, { name: "quantity", type: "number" }]);
  mk("school_users", [{ name: "user", type: "relation", collectionId: users.id, maxSelect: 1 },
    { name: "role", type: "text" }, { name: "status", type: "text" },
    { name: "requested_at", type: "text" }, { name: "approved_by", type: "text" }, { name: "approved_at", type: "text" }]);
  mk("sync_devices", [{ name: "install_id", type: "text" }, { name: "machine_id", type: "text" },
    { name: "device_label", type: "text" }, { name: "app_version", type: "text" },
    { name: "last_seen_at", type: "text" }, { name: "last_pull_at", type: "text" }]);
}, (app) => {});
