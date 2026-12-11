/// <reference path="../pb_data/types.d.ts" />

migrate(
  (app) => {
    const sessions = app.findCollectionByNameOrId("user_sessions");
    if (sessions.fields.getByName("presence_at")) return;
    sessions.fields.add(new TextField({ name: "presence_at", max: 64 }));
    app.save(sessions);
  },
  (app) => {
    const sessions = app.findCollectionByNameOrId("user_sessions");
    if (!sessions.fields.getByName("presence_at")) return;
    sessions.fields.removeByName("presence_at");
    app.save(sessions);
  },
);
