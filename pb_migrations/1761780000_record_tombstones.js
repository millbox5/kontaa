/// <reference path="../pb_data/types.d.ts" />
//
// Tombstones for every synced collection, so the admin panel can Remove a row
// without a hard delete.
//
// PocketBase has no soft delete: a delete either fails with "required relation
// reference" or, with cascade switched on to make it pass, takes the pointing
// rows with it. The app already answers that with `deleted_at` (a text column
// the sync pull hands to devices as a tombstone, `pb_hooks/sync.js`
// `pushOne`/`pullCommon`), but the field was only ever created for the
// collections the client pushes — the hosts that grew `schools`,
// `school_users` and `sync_devices` by hand may not have it, and the panel's
// Remove action needs one everywhere.
//
// Importable as-is: drop this file in `pb_migrations/` on the host and restart
// PocketBase; migrations apply themselves on boot. Re-running costs nothing —
// every add is guarded by a name check. `user_sessions` is deliberately not
// touched: its equivalent of a tombstone is `revoked_at`, written by the
// session hooks, and a row there is ended rather than removed.
//

const TOMBSTONED = [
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
  "schools",
  "school_users",
  "sync_devices",
];

migrate(
  (app) => {
    for (const name of TOMBSTONED) {
      let collection;
      try {
        collection = app.findCollectionByNameOrId(name);
      } catch (_) {
        // A collection this server has never carried is not this migration's
        // business — its own creation file adds the field.
        continue;
      }
      if (collection.fields.getByName("deleted_at")) continue;
      collection.fields.add(new TextField({ name: "deleted_at", max: 64 }));
      app.save(collection);
    }
  },
  (app) => {
    for (const name of TOMBSTONED) {
      let collection;
      try {
        collection = app.findCollectionByNameOrId(name);
      } catch (_) {
        continue;
      }
      if (!collection.fields.getByName("deleted_at")) continue;
      collection.fields.removeByName("deleted_at");
      app.save(collection);
    }
  },
);
