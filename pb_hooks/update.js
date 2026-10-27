//
// Shared by the update routes. PocketBase runs each route callback in its own
// runtime, so helpers must be required from inside the handler; top-level
// functions in the route file are not visible there.
//

/// Root of the service that publishes builds, without a trailing slash.
function updateBase() {
  return ($os.getenv("KONTAA_UPDATE_URL") || "https://kontaa.service.kaascan.com")
    .replace(/\/+$/, "");
}

function encodeParam(value) {
  return encodeURIComponent(String(value || ""));
}

module.exports = { updateBase, encodeParam };
