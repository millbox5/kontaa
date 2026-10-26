/// <reference path="../pb_data/types.d.ts" />
//
// The printed requisition form: where each department signer appears on the
// paper ("Verified by" / "Head of Department/Sector"), each person's job title,
// their signature image (a base64 PNG, set only by its owner through
// /api/v1/me/signature), and the school logo printed on the letterhead (set
// through /api/v1/school/letterhead), so every computer prints the same page.
//

migrate(
  (app) => {
    const approvers = app.findCollectionByNameOrId("department_approvers");
    if (!approvers.fields.getByName("sign_label")) {
      approvers.fields.add(new TextField({ name: "sign_label", max: 64 }));
    }
    if (!approvers.fields.getByName("title")) {
      approvers.fields.add(new TextField({ name: "title", max: 96 }));
    }
    app.save(approvers);

    const users = app.findCollectionByNameOrId("users");
    if (!users.fields.getByName("job_title")) {
      users.fields.add(new TextField({ name: "job_title", max: 96 }));
    }
    if (!users.fields.getByName("signature")) {
      users.fields.add(new TextField({ name: "signature", max: 400000 }));
    }
    app.save(users);

    const schools = app.findCollectionByNameOrId("schools");
    if (!schools.fields.getByName("logo")) {
      schools.fields.add(new TextField({ name: "logo", max: 1500000 }));
    }
    app.save(schools);
  },
  (app) => {
    const approvers = app.findCollectionByNameOrId("department_approvers");
    approvers.fields.removeByName("sign_label");
    approvers.fields.removeByName("title");
    app.save(approvers);

    const users = app.findCollectionByNameOrId("users");
    users.fields.removeByName("job_title");
    users.fields.removeByName("signature");
    app.save(users);

    const schools = app.findCollectionByNameOrId("schools");
    schools.fields.removeByName("logo");
    app.save(schools);
  },
);
