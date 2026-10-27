/// <reference path="../pb_data/types.d.ts" />
//
// Auto-update endpoints, answered by the service that publishes builds:
//
//   GET /api/v1/app/update    whether a newer build exists for a platform
//   GET /api/v1/app/download  the published file, as a redirect
//
// Builds are uploaded to the Kontaa service (KONTAA_UPDATE_URL), which owns
// both routes. Since 1.6.5 the app asks that service directly, but every
// release before it asked PocketBase — its sync host — and got a 404, so no
// installed app could ever see an update. Forwarding the check and redirecting
// the download keeps those installations updatable without proxying builds.
//

routerAdd("GET", "/api/v1/app/update", (e) => {
  const h = require(`${__hooks}/update.js`);
  const query = e.requestInfo().query || {};
  const platform = String(query.platform || "").trim().toLowerCase();
  if (!/^[a-z0-9]{1,20}$/.test(platform)) {
    return e.json(400, { message: "Say which platform you are updating." });
  }
  const currentVersion = String(query.currentVersion || "0.0.0").trim();

  let res;
  try {
    res = $http.send({
      url: h.updateBase() + "/api/v1/app/update?platform=" + h.encodeParam(platform) +
        "&currentVersion=" + h.encodeParam(currentVersion),
      method: "GET",
      timeout: 20,
    });
  } catch (err) {
    console.log("update route: update service unreachable: " + err);
    return e.json(503, { message: "The update server could not be reached." });
  }
  if (res.statusCode !== 200 || !res.json) {
    return e.json(502, { message: "The update server did not answer." });
  }

  const info = res.json;
  // Absolute, because this response is read by clients addressed to PocketBase.
  if (!info.upToDate && info.filename) {
    info.downloadUrl = h.updateBase() + "/api/v1/app/download?file=" +
      h.encodeParam(info.filename);
  }
  return e.json(200, info);
});

routerAdd("GET", "/api/v1/app/download", (e) => {
  const h = require(`${__hooks}/update.js`);
  const query = e.requestInfo().query || {};
  const file = String(query.file || "");
  // The exact shape the release folder uses, so this can never be aimed at
  // another host or path.
  if (!/^rssms-[0-9A-Za-z.+-]+\.(apk|zip|exe|msix|tar\.gz|appimage|dmg)$/i.test(file)) {
    return e.json(404, { message: "That update was not found." });
  }
  return e.redirect(302, h.updateBase() + "/api/v1/app/download?file=" + h.encodeParam(file));
});
