/// <reference path="../pb_data/types.d.ts" />
//
// The no-code activation switch, shared with the admin panel and the licensing
// service. A school is active when licence_active is true; each computer holds
// one of licence_seats in licence_devices. The licensing service reads these
// fields on POST /api/v1/licence/checkin.
//
// Keeping the schema here means a normal PocketBase restart prepares it, even
// when the panel has no permission to change collections at runtime.
//

migrate(
  (app) => {
    const schools = app.findCollectionByNameOrId("schools");
    if (!schools.fields.getByName("licence_active")) {
      schools.fields.add(new BoolField({ name: "licence_active" }));
    }
    if (!schools.fields.getByName("licence_seats")) {
      schools.fields.add(
        new NumberField({
          name: "licence_seats",
          onlyInt: true,
          min: 0,
          max: 500,
        }),
      );
    }
    if (!schools.fields.getByName("licence_plan")) {
      schools.fields.add(new TextField({ name: "licence_plan", max: 64 }));
    }
    app.save(schools);

    let devices;
    try {
      devices = app.findCollectionByNameOrId("licence_devices");
    } catch (_) {
      devices = new Collection({
        type: "base",
        name: "licence_devices",
        listRule: null,
        viewRule: null,
        createRule: null,
        updateRule: null,
        deleteRule: null,
        fields: [
          {
            name: "school",
            type: "relation",
            collectionId: schools.id,
            maxSelect: 1,
            cascadeDelete: false,
          },
          { name: "install_id", type: "text", max: 128, required: true },
          { name: "machine_id", type: "text", max: 128 },
          { name: "device_label", type: "text", max: 191 },
          { name: "app_version", type: "text", max: 64 },
          { name: "kind", type: "text", max: 16 },
          { name: "status", type: "text", max: 16 },
          { name: "last_seen_at", type: "date" },
        ],
        indexes: [
          "CREATE UNIQUE INDEX idx_licence_devices_school_install ON licence_devices (school, install_id)",
        ],
      });
      app.save(devices);
    }
  },
  (app) => {
    try {
      app.delete(app.findCollectionByNameOrId("licence_devices"));
    } catch (_) {}
    const schools = app.findCollectionByNameOrId("schools");
    for (const name of ["licence_active", "licence_seats", "licence_plan"]) {
      try {
        schools.fields.removeByName(name);
      } catch (_) {}
    }
    app.save(schools);
  },
);
