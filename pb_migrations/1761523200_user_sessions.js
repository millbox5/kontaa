/// <reference path="../pb_data/types.d.ts" />
//
// One row per signed-in device, so an account can hold one live session at a
// time (unless an administrator allows more) and a session can be ended from
// another machine. Written only by the routes in pb_hooks/sessions.pb.js.
//

migrate(
  (app) => {
    const schools = app.findCollectionByNameOrId("schools");
    const users = app.findCollectionByNameOrId("users");
    const sessions = new Collection({
      type: "base",
      name: "user_sessions",
      listRule: null,
      viewRule: null,
      createRule: null,
      updateRule: null,
      deleteRule: null,
      fields: [
        {
          name: "user",
          type: "relation",
          collectionId: users.id,
          maxSelect: 1,
          required: true,
          cascadeDelete: true,
        },
        {
          name: "school",
          type: "relation",
          collectionId: schools.id,
          maxSelect: 1,
          cascadeDelete: false,
        },
        { name: "install_id", type: "text", required: true, max: 64 },
        { name: "device_label", type: "text", max: 96 },
        { name: "app_version", type: "text", max: 32 },
        { name: "started_at", type: "text", max: 64 },
        { name: "last_seen_at", type: "text", max: 64 },
        { name: "revoked_at", type: "text", max: 64 },
        { name: "revoked_reason", type: "text", max: 255 },
        { name: "created", type: "autodate", onCreate: true, onUpdate: false },
        { name: "updated", type: "autodate", onCreate: true, onUpdate: true },
      ],
      indexes: [
        "CREATE INDEX idx_user_sessions_user ON user_sessions (user, revoked_at)",
        "CREATE INDEX idx_user_sessions_school ON user_sessions (school, revoked_at)",
      ],
    });
    app.save(sessions);
  },
  (app) => {
    try {
      app.delete(app.findCollectionByNameOrId("user_sessions"));
    } catch (_) {}
  },
);
