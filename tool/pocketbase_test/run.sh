#!/usr/bin/env bash
# Runs the approval and sync rules in pb_hooks/ against a throwaway PocketBase.
#
#   tool/pocketbase_test/run.sh
#
# Downloads PocketBase (the version production runs), checks it against the
# release checksums, applies test stand-ins for the production collections plus
# every migration in pb_migrations/, then drives the sync API as an admin, two
# approvers, a Normal Staff member and a storekeeper. Nothing touches a real
# server. Needs: curl, unzip, python3, sha256sum.
set -euo pipefail

PB_VERSION="${PB_VERSION:-0.40.1}"
PORT="${PORT:-8098}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HERE="$ROOT/tool/pocketbase_test"
WORK="$(mktemp -d)"
trap 'kill "${PB_PID:-0}" 2>/dev/null || true; rm -rf "$WORK"' EXIT

ZIP="pocketbase_${PB_VERSION}_linux_amd64.zip"
URL="https://github.com/pocketbase/pocketbase/releases/download/v${PB_VERSION}"
mkdir -p "$WORK/bin" "$WORK/migrations"
curl -fsSL -o "$WORK/bin/$ZIP" "$URL/$ZIP"
curl -fsSL -o "$WORK/bin/checksums.txt" "$URL/checksums.txt"
(cd "$WORK/bin" && grep " $ZIP\$" checksums.txt | sha256sum -c - && unzip -oq "$ZIP" pocketbase)

cp "$HERE/1700000000_stubs.js" "$WORK/migrations/"
cp "$ROOT"/pb_migrations/*.js "$WORK/migrations/"
PB="$WORK/bin/pocketbase"
"$PB" migrate up --dir "$WORK/data" --migrationsDir "$WORK/migrations"
"$PB" superuser upsert admin@test.local 'Test-pass-123456' --dir "$WORK/data" >/dev/null
# The password route checks emailed codes with the account service; the
# scenario runs a stand-in for it on AUTH_PORT.
AUTH_PORT="${AUTH_PORT:-8099}"
export KONTAA_AUTH_URL="http://127.0.0.1:$AUTH_PORT"
# The update routes forward to the service that publishes builds; the scenario
# runs a stand-in for it on UPDATE_PORT.
UPDATE_PORT="${UPDATE_PORT:-8100}"
export KONTAA_UPDATE_URL="http://127.0.0.1:$UPDATE_PORT"
"$PB" serve --http "127.0.0.1:$PORT" --dir "$WORK/data" \
  --migrationsDir "$WORK/migrations" --hooksDir "$ROOT/pb_hooks" >"$WORK/serve.log" 2>&1 &
PB_PID=$!
for _ in $(seq 1 40); do curl -fs "127.0.0.1:$PORT/api/health" >/dev/null && break; sleep 0.25; done

AUTH_PORT="$AUTH_PORT" UPDATE_PORT="$UPDATE_PORT" PB_URL="http://127.0.0.1:$PORT" python3 "$HERE/scenario.py"
