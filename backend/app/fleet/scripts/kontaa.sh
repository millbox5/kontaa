#!/usr/bin/env bash
# ---------------------------------------------------------------------------
#  Kontaa rollout CLI (Linux)
#
#  Pasted by a school's IT person from the Kontaa admin panel:
#
#      curl -fsSL __KONTAA_BASE__/k/<code> | bash          # this user
#      curl -fsSL __KONTAA_BASE__/k/<code> | sudo bash     # every user
#
#  What it does, in order, reporting each step live to the Kontaa panel:
#    1. finds the installed Kontaa app and every local Kontaa database;
#    2. closes the app so nothing is written mid-copy;
#    3. backs the data up on this computer;
#    4. sends each database to Kontaa, which syncs the changes that never
#       reached the cloud;
#    5. downloads the newest build, checks its SHA-256 and installs it;
#    6. starts Kontaa again.
#
#  Options (after `bash -s --`):  --dry-run  --no-sync  --no-update
#                                 --no-launch  --yes  --help
# ---------------------------------------------------------------------------

KONTAA_BASE="__KONTAA_BASE__"
KONTAA_CODE="__KONTAA_CODE__"
SCRIPT_VERSION="__KONTAA_SCRIPT_VERSION__"

# Everything lives in main(), called on the last line, so `curl | bash` has
# the whole script before any of it runs.
main() {
  set -u
  umask 022

  OPT_DRY=0; OPT_SYNC=1; OPT_UPDATE=1; OPT_LAUNCH=1; OPT_YES=0
  for arg in "$@"; do
    case "$arg" in
      --dry-run) OPT_DRY=1 ;;
      --no-sync) OPT_SYNC=0 ;;
      --no-update) OPT_UPDATE=0 ;;
      --no-launch) OPT_LAUNCH=0 ;;
      --yes|-y) OPT_YES=1 ;;
      --help|-h) usage; return 0 ;;
      *) printf 'Unknown option: %s\n' "$arg" >&2; usage; return 2 ;;
    esac
  done

  setup_ui
  logo
  WARNINGS=0
  RUN_ID=""; RUN_TOKEN=""
  trap 'on_interrupt' INT TERM

  # -------------------------------------------------------- 0. phase labels
  PHASE_INSPECT=1; PHASE_CONNECT=2; PHASE_CLOSE=3; PHASE_BACKUP=4
  PHASE_SYNC=5; PHASE_UPDATE=6; PHASE_FINISH=7; PHASE_AGENT=8

  # ------------------------------------------------------------ 1. inspect
  phase 1 "Looking at this computer"
  need curl || need wget || die "Install curl (or wget) and run the command again."
  OS_NAME="linux"
  ARCH="$(uname -m 2>/dev/null || echo unknown)"
  HOST="$(hostname 2>/dev/null || uname -n)"
  OS_VERSION="$(. /etc/os-release 2>/dev/null; printf '%s' "${PRETTY_NAME:-$(uname -sr)}")"
  ME="$(id -un 2>/dev/null || echo "${USER:-unknown}")"
  IS_ROOT=0; [ "$(id -u)" = "0" ] && IS_ROOT=1

  if [ "$(uname -s)" != "Linux" ]; then
    die "This command is for Linux. On Windows, copy the Windows command from the panel."
  fi

  list_homes
  find_install
  APP_VERSION=""
  [ -n "$INSTALL_DIR" ] && APP_VERSION="$(read_version "$INSTALL_DIR")"
  find_data

  kv_line "Computer" "$HOST ($OS_VERSION, $ARCH)"
  kv_line "Running as" "$ME$([ $IS_ROOT = 1 ] && echo ' (administrator: every user)')"
  if [ -n "$INSTALL_DIR" ]; then
    kv_line "Kontaa" "${APP_VERSION:-unknown version} in $INSTALL_DIR"
  else
    kv_line "Kontaa" "not installed yet"
  fi
  kv_line "Data" "$DATA_COUNT database(s) in ${#DATA_DIRS[@]} folder(s)"

  # ---------------------------------------------------------- 2. register
  phase 2 "Connecting to Kontaa"
  local reply
  reply="$(http_post "$KONTAA_BASE/api/v1/fleet/$KONTAA_CODE/runs" \
    "hostname=$HOST" "os=$OS_NAME" "os_version=$OS_VERSION" "arch=$ARCH" \
    "user=$ME" "admin=$IS_ROOT" "install_dir=$INSTALL_DIR" \
    "app_version=$APP_VERSION" "script_version=$SCRIPT_VERSION")" \
    || die "Kontaa could not be reached at $KONTAA_BASE. Check the internet connection."
  if [ "$(kv "$reply" ok)" != "1" ]; then
    die "$(reply_error "$reply")"
  fi
  RUN_ID="$(kv "$reply" run)"; RUN_TOKEN="$(kv "$reply" token)"
  LINK_SYNC="$(kv "$reply" sync)"; LINK_UPDATE="$(kv "$reply" update)"
  LINK_RELAUNCH="$(kv "$reply" relaunch)"
  UPD_AVAILABLE="$(kv "$reply" update_available)"; UPD_LATEST="$(kv "$reply" latest)"
  UPD_URL="$(kv "$reply" url)"; UPD_SHA="$(kv "$reply" sha256)"
  UPD_SIZE="$(kv "$reply" size)"; UPD_PACKAGE="$(kv "$reply" package)"
  [ "$LINK_SYNC" = "1" ] || OPT_SYNC=0
  [ "$LINK_UPDATE" = "1" ] || OPT_UPDATE=0
  [ "$LINK_RELAUNCH" = "1" ] || OPT_LAUNCH=0
  ok "Connected. Follow this computer live in the panel (run $RUN_ID)."
  report info inspect "Kontaa ${APP_VERSION:-not installed}${INSTALL_DIR:+ in $INSTALL_DIR}; $DATA_COUNT database(s) found" 10

  if [ "$UPD_AVAILABLE" = "1" ]; then
    kv_line "Update" "${APP_VERSION:-none} -> $UPD_LATEST ($(human "$UPD_SIZE"))"
  elif [ -n "$UPD_LATEST" ]; then
    kv_line "Update" "already on the latest version ($UPD_LATEST)"
  else
    kv_line "Update" "no build is published for Linux yet"
  fi
  if [ "$OPT_DRY" = "1" ]; then
    warn "Dry run: nothing will be closed, copied, sent or installed."
    report info done "Dry run finished: nothing was changed" 100 status=succeeded
    finish_box "Dry run complete"
    return 0
  fi

  # ---------------------------------------------------------- 3. close app
  phase 3 "Closing Kontaa"
  stop_app

  # -------------------------------------------------------------- 4. backup
  phase 4 "Backing up the data on this computer"
  if [ "$DATA_COUNT" -eq 0 ]; then
    info "No Kontaa data on this computer yet; nothing to back up."
    report info backup "No local data to back up" 30
  else
    backup_data || fail_run backup "The backup failed, so nothing else was changed. $BACKUP_ERROR"
  fi

  # ---------------------------------------------------------------- 5. sync
  phase 5 "Syncing existing data to Kontaa"
  if [ "$OPT_SYNC" != "1" ]; then
    info "Skipped (turned off for this command)."
    report info sync "Sync skipped" 50
  elif [ "$DATA_COUNT" -eq 0 ]; then
    info "Nothing to sync."
    report info sync "Nothing to sync" 50
  else
    sync_data
  fi

  # -------------------------------------------------------------- 6. update
  phase 6 "Updating Kontaa"
  NEW_VERSION="$APP_VERSION"
  if [ "$OPT_UPDATE" != "1" ]; then
    info "Skipped (turned off for this command)."
    report info update "Update skipped" 90
  elif [ "$UPD_AVAILABLE" != "1" ]; then
    ok "Kontaa is up to date${APP_VERSION:+ ($APP_VERSION)}."
    report ok update "Already up to date${APP_VERSION:+ ($APP_VERSION)}" 90
  elif [ "$ARCH" != "x86_64" ] && [ "$ARCH" != "amd64" ]; then
    warn "Kontaa builds are for 64-bit Intel/AMD computers; this one is $ARCH."
    report warn update "Not updated: unsupported architecture $ARCH" 90
    WARNINGS=$((WARNINGS + 1))
  else
    install_update
  fi

  # -------------------------------------------------------------- 7. launch
  phase 7 "Finishing"
  if [ -n "${INSTALL_DIR:-}" ] && is_bundle "$INSTALL_DIR"; then
    add_launcher "$INSTALL_DIR"
  fi
  relaunch_app
  # ------------------------------------------------------- 8. update agent
  phase 8 "Installing the auto-update service"
  install_updater_service

  local status="succeeded"
  [ "$WARNINGS" -gt 0 ] && status="warning"
  report ok done "Finished on $HOST: Kontaa ${NEW_VERSION:-not installed}, $WARNINGS warning(s)" 100 \
    "status=$status" "app_version_after=$NEW_VERSION" "install_dir=$INSTALL_DIR"
  if [ "$WARNINGS" -gt 0 ]; then
    finish_box "Done, with $WARNINGS warning(s) - see above"
  else
    finish_box "All done"
  fi
}

usage() {
  cat <<EOF
Kontaa rollout CLI

  curl -fsSL $KONTAA_BASE/k/$KONTAA_CODE | bash -s -- [options]

  --dry-run    look and report only; change nothing
  --no-sync    do not send local data to Kontaa
  --no-update  do not install the newest build
  --no-launch  do not start Kontaa at the end
  --yes        do not wait before closing Kontaa
EOF
}

# --------------------------------------------------------------------------- #
# Terminal UI
# --------------------------------------------------------------------------- #

setup_ui() {
  UTF8=0
  case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in *[Uu][Tt][Ff]-8*|*[Uu][Tt][Ff]8*) UTF8=1 ;; esac
  if [ -t 1 ] && [ "${NO_COLOR:-}" = "" ] && [ "${TERM:-dumb}" != "dumb" ]; then
    if [ "${COLORTERM:-}" = "truecolor" ] || [ "${COLORTERM:-}" = "24bit" ]; then
      G=$'\033[1;38;2;114;186;29m'; GD=$'\033[38;2;80;140;20m'
    else
      G=$'\033[1;32m'; GD=$'\033[32m'
    fi
    W=$'\033[1;97m'; D=$'\033[2m'; R=$'\033[1;31m'; Y=$'\033[1;33m'; B=$'\033[1m'; N=$'\033[0m'
  else
    G=""; GD=""; W=""; D=""; R=""; Y=""; B=""; N=""
  fi
  if [ "$UTF8" = 1 ]; then
    S_OK="✔"; S_WARN="▲"; S_ERR="✖"; S_DOT="•"; S_BAR="█"; S_EMPTY="░"
    S_RULE="────────────────────────────────────────────────────"
  else
    S_OK="+"; S_WARN="!"; S_ERR="x"; S_DOT="-"; S_BAR="#"; S_EMPTY="."
    S_RULE="----------------------------------------------------"
  fi
  TOTAL_PHASES=8
}

logo() {
  printf '\n'
  if [ "$UTF8" = 1 ]; then
    printf '%s\n' \
      "  ${G}██╗  ██╗ ██████╗ ███╗   ██╗████████╗ █████╗  █████╗ ${N}" \
      "  ${G}██║ ██╔╝██╔═══██╗████╗  ██║╚══██╔══╝██╔══██╗██╔══██╗${N}" \
      "  ${G}█████╔╝ ██║   ██║██╔██╗ ██║   ██║   ███████║███████║${N}" \
      "  ${G}██╔═██╗ ██║   ██║██║╚██╗██║   ██║   ██╔══██║██╔══██║${N}" \
      "  ${G}██║  ██╗╚██████╔╝██║ ╚████║   ██║   ██║  ██║██║  ██║${N}" \
      "  ${GD}╚═╝  ╚═╝ ╚═════╝ ╚═╝  ╚═══╝   ╚═╝   ╚═╝  ╚═╝╚═╝  ╚═╝${N}"
  else
    printf '%s\n' \
      "  ${G} _  __  ___   _  _  _____    _      _   ${N}" \
      "  ${G}| |/ / / _ \\ | \\| ||_   _|  /_\\    /_\\  ${N}" \
      "  ${G}| ' < | (_) || .\` |  | |   / _ \\  / _ \\ ${N}" \
      "  ${G}|_|\\_\\ \\___/ |_|\\_|  |_|  /_/ \\_\\/_/ \\_\\${N}"
  fi
  printf '  %sSchool stock, kept safe.%s  %sRollout CLI v%s%s\n\n' "$W" "$N" "$D" "$SCRIPT_VERSION" "$N"
}

phase() { printf '\n%s[%s/%s]%s %s%s%s\n' "$G" "$1" "$TOTAL_PHASES" "$N" "$B" "$2" "$N"; }
ok() { printf '  %s%s%s %s\n' "$G" "$S_OK" "$N" "$*"; }
info() { printf '  %s%s%s %s\n' "$D" "$S_DOT" "$N" "$*"; }
warn() { printf '  %s%s%s %s\n' "$Y" "$S_WARN" "$N" "$*"; }
err() { printf '  %s%s%s %s\n' "$R" "$S_ERR" "$N" "$*" >&2; }
kv_line() { printf '  %s%-11s%s %s\n' "$D" "$1" "$N" "$2"; }

progress_bar() { # percent label
  local pct=$1 width=30 filled
  filled=$((pct * width / 100))
  local bar="" i
  for ((i = 0; i < filled; i++)); do bar="$bar$S_BAR"; done
  for ((i = filled; i < width; i++)); do bar="$bar$S_EMPTY"; done
  printf '\r  %s%s%s %3s%%  %s' "$G" "$bar" "$N" "$pct" "$2"
}

finish_box() {
  printf '\n  %s%s%s\n' "$G" "$S_RULE" "$N"
  printf '  %s%s %s%s\n' "$G" "$S_OK" "$1" "$N"
  [ -n "${RUN_ID:-}" ] && printf '  %sSee the full log in the Kontaa panel, IT rollout, run %s.%s\n' "$D" "$RUN_ID" "$N"
  printf '\n'
}

human() {
  local b=${1:-0}
  if [ "$b" -ge 1073741824 ] 2>/dev/null; then awk "BEGIN{printf \"%.1f GB\", $b/1073741824}"
  elif [ "$b" -ge 1048576 ] 2>/dev/null; then awk "BEGIN{printf \"%.1f MB\", $b/1048576}"
  elif [ "$b" -ge 1024 ] 2>/dev/null; then awk "BEGIN{printf \"%.0f KB\", $b/1024}"
  else printf '%s B' "$b"; fi
}

# --------------------------------------------------------------------------- #
# HTTP
# --------------------------------------------------------------------------- #

need() { command -v "$1" >/dev/null 2>&1; }

# kv "<reply>" key  ->  value of key=value in a server reply
kv() { printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -n 1; }

# The server's error line, or what it actually sent when it is not ours (a
# proxy page, an empty redirect), so a failure is never a bare cross.
reply_error() {
  local e; e="$(kv "$1" error)"
  if [ -n "$e" ]; then printf '%s' "$e"; return; fi
  local first; first="$(printf '%s' "$1" | tr -d '\r' | grep -m1 -v '^[[:space:]]*$' | cut -c1-160)"
  printf 'The Kontaa server gave an unexpected answer (%s). Try again in a minute; if it keeps happening, send this to Kontaa support.' \
    "${first:-empty reply}"
}

http_post() { # url field=value...
  local url=$1; shift
  if need curl; then
    local args=() f
    for f in "$@"; do args+=(--data-urlencode "$f"); done
    local auth=()
    [ -n "${RUN_TOKEN:-}" ] && auth=(-H "Authorization: Bearer $RUN_TOKEN")
    curl -sS -L --post301 --post302 --post303 --max-time 30 --retry 2 \
      "${auth[@]}" "${args[@]}" "$url" </dev/null
  else
    local body="" f k v
    for f in "$@"; do
      k=${f%%=*}; v=${f#*=}
      body="$body${body:+&}$k=$(urlencode "$v")"
    done
    local auth=()
    [ -n "${RUN_TOKEN:-}" ] && auth=(--header="Authorization: Bearer $RUN_TOKEN")
    wget -qO- --timeout=30 "${auth[@]}" --post-data="$body" "$url" </dev/null
  fi
}

urlencode() {
  local s=$1 out="" c i
  for ((i = 0; i < ${#s}; i++)); do
    c=${s:i:1}
    case "$c" in [a-zA-Z0-9.~_-]) out="$out$c" ;; *) out="$out$(printf '%%%02X' "'$c")" ;; esac
  done
  printf '%s' "$out"
}

# report level step message [progress] [extra=value...]  (never fails the run)
report() {
  [ -n "${RUN_ID:-}" ] || return 0
  local level=$1 step=$2 message=$3 progress=${4:-}
  shift 3; [ $# -gt 0 ] && shift
  http_post "$KONTAA_BASE/api/v1/fleet/runs/$RUN_ID/events" \
    "level=$level" "step=$step" "message=$message" "progress=$progress" "$@" >/dev/null 2>&1 || true
}

die() {
  err "$1"
  report error failed "$1" "" status=failed
  printf '\n'
  exit 1
}

fail_run() { # step message
  err "$2"
  report error "$1" "$2" "" status=failed
  relaunch_app
  printf '\n'
  exit 1
}

on_interrupt() {
  printf '\n'
  err "Stopped by the user."
  report error cancelled "Stopped on the computer (Ctrl+C)" "" status=failed
  exit 130
}

# --------------------------------------------------------------------------- #
# Discovery
# --------------------------------------------------------------------------- #

list_homes() {
  HOMES=()
  if [ "$IS_ROOT" = 1 ]; then
    local h
    for h in /home/* /root; do [ -d "$h" ] && HOMES+=("$h"); done
  else
    HOMES=("$HOME")
  fi
}

is_bundle() { [ -x "$1/rssms" ] && [ -d "$1/data/flutter_assets" ]; }

find_install() {
  INSTALL_DIR=""
  local pid exe candidate h f
  # A running copy is the surest answer.
  for pid in $(pgrep -x rssms 2>/dev/null); do
    exe="$(readlink -f "/proc/$pid/exe" 2>/dev/null)"
    case "$exe" in */updates/staged/*) continue ;; esac
    [ -n "$exe" ] && is_bundle "$(dirname "$exe")" && { INSTALL_DIR="$(dirname "$exe")"; return; }
  done
  # The launcher entries scripts/install_linux_desktop.sh writes.
  local entries=()
  for h in "${HOMES[@]}"; do entries+=("$h"/.local/share/applications/*.desktop); done
  entries+=(/usr/share/applications/*.desktop /usr/local/share/applications/*.desktop)
  for f in "${entries[@]}"; do
    [ -f "$f" ] || continue
    grep -qi 'kontaa\|rssms' "$f" 2>/dev/null || continue
    exe="$(sed -n 's/^Exec=//p' "$f" | head -n 1 | sed 's/^"\([^"]*\)".*/\1/; s/ .*//')"
    [ -n "$exe" ] && is_bundle "$(dirname "$exe")" && { INSTALL_DIR="$(dirname "$exe")"; return; }
  done
  for candidate in /opt/kontaa /opt/Kontaa /opt/rssms /usr/local/kontaa; do
    is_bundle "$candidate" && { INSTALL_DIR="$candidate"; return; }
  done
  for h in "${HOMES[@]}"; do
    for candidate in "$h/.local/opt/kontaa" "$h/kontaa" "$h/Kontaa" "$h/Applications/kontaa" "$h/bundle"; do
      is_bundle "$candidate" && { INSTALL_DIR="$candidate"; return; }
    done
  done
  # Last resort: a bounded search of the home folders.
  for h in "${HOMES[@]}"; do
    while IFS= read -r exe; do
      case "$exe" in */updates/staged/*|*/.local/share/Trash/*) continue ;; esac
      is_bundle "$(dirname "$exe")" && { INSTALL_DIR="$(dirname "$exe")"; return; }
    done < <(find "$h" -maxdepth 6 -type f -name rssms 2>/dev/null </dev/null)
  done
}

read_version() {
  sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$1/data/flutter_assets/version.json" 2>/dev/null | head -n 1
}

find_data() {
  DATA_DIRS=(); DATA_OWNERS=(); DATA_COUNT=0
  local h d n
  for h in "${HOMES[@]}"; do
    for d in "$h/.local/share/com.kontaa.app" "$h/.local/share/com.example.rssms" "$h/.local/share/rssms"; do
      [ -d "$d" ] || continue
      n=$(find "$d" -maxdepth 1 -type f -name '*.db' 2>/dev/null | wc -l)
      [ "$n" -gt 0 ] || continue
      DATA_DIRS+=("$d")
      DATA_OWNERS+=("$(stat -c %U "$d" 2>/dev/null || basename "$h")")
      DATA_COUNT=$((DATA_COUNT + n))
    done
  done
}

# --------------------------------------------------------------------------- #
# Steps
# --------------------------------------------------------------------------- #

stop_app() {
  WAS_RUNNING=0; RUN_AS=""; RUN_ENV=""
  local pids pid
  pids="$(pgrep -x rssms 2>/dev/null | tr '\n' ' ')"
  if [ -z "${pids// /}" ]; then
    ok "Kontaa is not open."
    report info close "Kontaa was not open" 20
    return
  fi
  WAS_RUNNING=1
  pid="${pids%% *}"
  RUN_AS="$(ps -o user= -p "$pid" 2>/dev/null | tr -d ' ')"
  # Remember the desktop session so Kontaa can be reopened in it.
  RUN_ENV="$(tr '\0' '\n' <"/proc/$pid/environ" 2>/dev/null | grep -E '^(DISPLAY|WAYLAND_DISPLAY|XAUTHORITY|DBUS_SESSION_BUS_ADDRESS|XDG_RUNTIME_DIR)=' | tr '\n' ' ')"
  if [ "$OPT_YES" != "1" ]; then
    warn "Kontaa is open${RUN_AS:+ for $RUN_AS}. It will close in 10 seconds so its data can be copied safely."
    info "Press Ctrl+C now to stop."
    local i
    for ((i = 10; i > 0; i--)); do printf '\r  %sClosing in %2ss%s' "$D" "$i" "$N"; sleep 1; done
    printf '\r%40s\r' ''
  fi
  report info close "Closing Kontaa${RUN_AS:+ (open for $RUN_AS)}" 20
  pkill -TERM -x rssms 2>/dev/null
  for ((i = 0; i < 15; i++)); do pgrep -x rssms >/dev/null 2>&1 || break; sleep 1; done
  if pgrep -x rssms >/dev/null 2>&1; then
    pkill -KILL -x rssms 2>/dev/null; sleep 1
  fi
  if pgrep -x rssms >/dev/null 2>&1; then
    fail_run close "Kontaa could not be closed. Close it by hand and run the command again."
  fi
  ok "Kontaa closed."
}

backup_data() {
  BACKUP_ERROR=""
  local stamp root i d owner archive
  stamp="$(date +%Y%m%d-%H%M%S)"
  if [ "$IS_ROOT" = 1 ]; then root=/var/backups/kontaa; else root="$HOME/.local/share/kontaa-backups"; fi
  BACKUP_DIR="$root/$stamp"
  mkdir -p "$BACKUP_DIR" 2>/dev/null || { BACKUP_ERROR="Could not create $BACKUP_DIR."; return 1; }
  chmod 700 "$root" "$BACKUP_DIR" 2>/dev/null
  for i in "${!DATA_DIRS[@]}"; do
    d="${DATA_DIRS[$i]}"; owner="${DATA_OWNERS[$i]}"
    archive="$BACKUP_DIR/${owner}-$(basename "$d").tar.gz"
    if ! tar -czf "$archive" --exclude='./updates' -C "$d" . 2>/dev/null; then
      BACKUP_ERROR="Could not copy $d."
      return 1
    fi
    ok "Backed up $d ($(human "$(stat -c %s "$archive")"))"
  done
  # Keep the five most recent backups.
  ls -1d "$root"/*/ 2>/dev/null | sort | head -n -5 | while IFS= read -r old; do rm -rf "$old"; done
  info "Saved in $BACKUP_DIR"
  report ok backup "Local backup saved in $BACKUP_DIR" 35
}

sync_data() {
  local i d owner f name size reply wal sent=0 failed=0
  for i in "${!DATA_DIRS[@]}"; do
    d="${DATA_DIRS[$i]}"; owner="${DATA_OWNERS[$i]}"
    for f in "$d"/*.db; do
      [ -f "$f" ] || continue
      name="$(basename "$f")"; size="$(stat -c %s "$f")"
      info "Sending $name for $owner ($(human "$size"))..."
      wal="$f-wal"
      if [ -s "$wal" ]; then
        upload_part "$wal" "$name" wal "$owner" >/dev/null || true
      fi
      if ! reply="$(upload_part "$f" "$name" db "$owner")"; then
        warn "$name could not be sent: the connection failed."
        failed=$((failed + 1)); continue
      fi
      if [ "$(kv "$reply" ok)" != "1" ]; then
        warn "$name: $(kv "$reply" error)"
        failed=$((failed + 1)); continue
      fi
      sent=$((sent + 1))
      local school unsynced synced refused
      school="$(kv "$reply" school)"; unsynced="$(kv "$reply" unsynced)"
      synced="$(kv "$reply" synced)"; refused="$(kv "$reply" refused)"
      if [ "${refused:-0}" != "0" ] || [ "$(kv "$reply" sync_state)" != "done" ]; then
        warn "${school:-$name}: $unsynced waiting. $(kv "$reply" message)"
        WARNINGS=$((WARNINGS + 1))
      else
        ok "${school:-$name}: $(kv "$reply" items) items, $unsynced unsynced, $synced now in the cloud."
      fi
      [ "$(kv "$reply" healthy)" = "1" ] || { warn "$name did not pass the database health check."; WARNINGS=$((WARNINGS + 1)); }
    done
  done
  if [ "$failed" -gt 0 ]; then
    WARNINGS=$((WARNINGS + 1))
    warn "$failed database(s) could not be sent. They are safe in the local backup and the app will sync them itself."
  fi
  report info sync "Sent $sent database(s), $failed failed" 55
}

upload_part() { # file name part user
  local url="$KONTAA_BASE/api/v1/fleet/runs/$RUN_ID/snapshot?name=$(urlencode "$2")&part=$3&user=$(urlencode "$4")"
  if need curl; then
    gzip -c "$1" | curl -sS --max-time 900 -X PUT -H "Authorization: Bearer $RUN_TOKEN" \
      -H "Content-Type: application/gzip" --data-binary @- "$url"
  else
    local tmp; tmp="$(mktemp)"; gzip -c "$1" >"$tmp"
    wget -qO- --timeout=900 --method=PUT --body-file="$tmp" \
      --header="Authorization: Bearer $RUN_TOKEN" --header="Content-Type: application/gzip" "$url"
    local rc=$?; rm -f "$tmp"; return $rc
  fi
}

install_update() {
  if [ "$UPD_PACKAGE" != "tar.gz" ]; then
    warn "The published Linux build is a .$UPD_PACKAGE, which this command cannot install."
    report warn update "Not updated: package type $UPD_PACKAGE" 90
    WARNINGS=$((WARNINGS + 1)); return
  fi
  local work pkg
  work="$(mktemp -d /tmp/kontaa-update.XXXXXX)" || fail_run update "No room for a temporary folder."
  pkg="$work/kontaa.tar.gz"
  report info update "Downloading $UPD_LATEST ($(human "$UPD_SIZE"))" 60

  # Download in the background and draw our own bar (and tell the panel).
  if need curl; then
    curl -fsSL --retry 3 --max-time 3600 -o "$pkg" "$UPD_URL" </dev/null &
  else
    wget -q --timeout=60 -O "$pkg" "$UPD_URL" </dev/null &
  fi
  local dl=$! got pct last=-1 tick=0
  while kill -0 "$dl" 2>/dev/null; do
    got=$(stat -c %s "$pkg" 2>/dev/null || echo 0)
    pct=0; [ "${UPD_SIZE:-0}" -gt 0 ] && pct=$((got * 100 / UPD_SIZE))
    [ "$pct" -gt 100 ] && pct=100
    progress_bar "$pct" "$(human "$got") of $(human "$UPD_SIZE")"
    tick=$((tick + 1))
    if [ $((tick % 10)) -eq 0 ] && [ "$pct" != "$last" ]; then
      report info update "Downloading: $pct%" $((60 + pct * 20 / 100)); last=$pct
    fi
    sleep 0.5
  done
  if ! wait "$dl"; then
    printf '\n'; rm -rf "$work"
    warn "The download failed. Kontaa was left as it was."
    report error update "Download failed; the installed app was not touched" 80
    WARNINGS=$((WARNINGS + 1)); return
  fi
  progress_bar 100 "$(human "$UPD_SIZE") downloaded          "; printf '\n'

  local sum
  if need sha256sum; then sum="$(sha256sum "$pkg" | cut -d' ' -f1)"; else sum="$(shasum -a 256 "$pkg" | cut -d' ' -f1)"; fi
  if [ "$sum" != "$UPD_SHA" ]; then
    rm -rf "$work"
    warn "The download was damaged (checksum mismatch). Kontaa was left as it was."
    report error update "Checksum mismatch; not installed" 80
    WARNINGS=$((WARNINGS + 1)); return
  fi
  ok "Checksum verified."

  mkdir -p "$work/x"
  if ! tar -xzf "$pkg" -C "$work/x" 2>/dev/null; then
    rm -rf "$work"; warn "The package could not be unpacked."
    report error update "Package could not be unpacked" 80
    WARNINGS=$((WARNINGS + 1)); return
  fi
  local exe newdir
  exe="$(find "$work/x" -maxdepth 4 -type f -name rssms | head -n 1)"
  newdir="$(dirname "$exe")"
  if [ -z "$exe" ] || ! is_bundle "$newdir"; then
    rm -rf "$work"; warn "The package does not contain the Kontaa app."
    report error update "Package has no rssms executable" 80
    WARNINGS=$((WARNINGS + 1)); return
  fi

  local target fresh=0 owner=""
  target="$INSTALL_DIR"
  if [ -z "$target" ]; then
    fresh=1
    if [ "$IS_ROOT" = 1 ]; then target=/opt/kontaa; else target="$HOME/.local/opt/kontaa"; fi
  else
    owner="$(stat -c %U:%G "$target" 2>/dev/null)"
  fi
  mkdir -p "$(dirname "$target")" 2>/dev/null
  if [ ! -w "$(dirname "$target")" ]; then
    rm -rf "$work"
    warn "$(dirname "$target") cannot be changed by $ME. Run the command with sudo."
    report error update "No permission to write $(dirname "$target")" 80
    WARNINGS=$((WARNINGS + 1)); return
  fi

  # Swap folders so a failure can always be rolled back.
  local previous="$target.previous"
  rm -rf "$previous"
  if [ -d "$target" ] && ! mv "$target" "$previous"; then
    rm -rf "$work"; warn "The old version could not be moved aside."
    report error update "Could not move the old version aside" 80
    WARNINGS=$((WARNINGS + 1)); return
  fi
  if ! { mv "$newdir" "$target" 2>/dev/null || cp -a "$newdir" "$target"; }; then
    rm -rf "$target"; [ -d "$previous" ] && mv "$previous" "$target"
    rm -rf "$work"; warn "Installing failed; the previous version was put back."
    report error update "Install failed; rolled back" 80
    WARNINGS=$((WARNINGS + 1)); return
  fi
  chmod +x "$target/rssms"
  [ -n "$owner" ] && [ "$IS_ROOT" = 1 ] && chown -R "$owner" "$target" 2>/dev/null
  rm -rf "$work"
  INSTALL_DIR="$target"
  NEW_VERSION="$(read_version "$target")"
  ok "Kontaa ${NEW_VERSION:-$UPD_LATEST} installed in $target."
  info "The previous version is kept in $previous."
  report ok update "Installed ${NEW_VERSION:-$UPD_LATEST} in $target" 90 \
    "install_dir=$target" "app_version_after=${NEW_VERSION:-$UPD_LATEST}"
}

add_launcher() {
  local dir apps icon failed=0 h desktop shortcut
  dir="$1"
  if [ "$IS_ROOT" = 1 ]; then apps=/usr/share/applications; else apps="$HOME/.local/share/applications"; fi
  icon="$dir/data/flutter_assets/assets/images/app_icon.png"
  if ! mkdir -p "$apps" 2>/dev/null || ! write_launcher "$apps/kontaa.desktop" "$dir" "$icon"; then
    failed=1
  else
    update-desktop-database "$apps" >/dev/null 2>&1 || true
  fi

  if [ "$IS_ROOT" = 1 ]; then
    for h in "${HOMES[@]}"; do
      [ -d "$h" ] || continue
      desktop="$h/Desktop"
      if [ ! -d "$desktop" ]; then
        if ! mkdir -p "$desktop" 2>/dev/null; then
          failed=1
          continue
        fi
        chown --reference="$h" "$desktop" 2>/dev/null || failed=1
      fi
      shortcut="$desktop/Kontaa.desktop"
      if ! write_launcher "$shortcut" "$dir" "$icon"; then
        failed=1
      else
        chown --reference="$h" "$shortcut" 2>/dev/null || failed=1
      fi
    done
  else
    desktop="$(xdg-user-dir DESKTOP 2>/dev/null || true)"
    [ -n "$desktop" ] || desktop="$HOME/Desktop"
    if ! mkdir -p "$desktop" 2>/dev/null || ! write_launcher "$desktop/Kontaa.desktop" "$dir" "$icon"; then
      failed=1
    fi
  fi

  if [ "$failed" = 1 ]; then
    warn "Kontaa shortcuts could not be created everywhere; check desktop folder permissions."
    WARNINGS=$((WARNINGS + 1))
    report warn launcher "Some Kontaa shortcuts could not be created" 95
  else
    ok "Added Kontaa shortcuts to the desktop and applications menu."
    report ok launcher "Kontaa desktop and applications-menu shortcuts are ready" 95
  fi
}

write_launcher() {
  local file="$1" dir="$2" icon="$3"
  cat >"$file" <<EOF
[Desktop Entry]
Type=Application
Name=Kontaa
GenericName=School Stock Manager
Comment=Rwandan Schools Stock Management System
Exec="$dir/rssms"
Icon=$icon
Terminal=false
Categories=Office;Finance;
StartupWMClass=com.kontaa.app
EOF
  chmod 0755 "$file" 2>/dev/null || return 1
  [ -s "$file" ]
}

relaunch_app() {
  [ "${WAS_RUNNING:-0}" = 1 ] || return 0
  [ "${OPT_LAUNCH:-1}" = 1 ] || { info "Not reopening Kontaa (turned off)."; return 0; }
  [ -n "${INSTALL_DIR:-}" ] && [ -x "$INSTALL_DIR/rssms" ] || return 0
  if [ "$IS_ROOT" = 1 ] && [ -n "$RUN_AS" ] && [ "$RUN_AS" != "root" ]; then
    # shellcheck disable=SC2086
    sudo -u "$RUN_AS" env $RUN_ENV setsid "$INSTALL_DIR/rssms" >/dev/null 2>&1 </dev/null &
  else
    setsid "$INSTALL_DIR/rssms" >/dev/null 2>&1 </dev/null &
  fi
  ok "Kontaa reopened${RUN_AS:+ for $RUN_AS}."
  report info launch "Kontaa reopened" 98
}

install_updater_service() {
  local agent_sh
  if command -v curl >/dev/null 2>&1; then
    agent_sh="$(curl -fsSL --max-time 20 "$KONTAA_BASE/k/$KONTAA_CODE/updater" 2>/dev/null)"
  else
    agent_sh="$(wget -qO- --timeout=20 "$KONTAA_BASE/k/$KONTAA_CODE/updater" 2>/dev/null)"
  fi
  if [ -z "$agent_sh" ]; then
    warn "Could not fetch the update-agent script; auto-updates will not be enabled on this computer."
    report warn agent "Could not download the update-agent script" 97
    WARNINGS=$((WARNINGS + 1)); return
  fi

  local agent_dir
  if [ "$IS_ROOT" = 1 ]; then agent_dir=/opt/kontaa; else agent_dir="${HOME}/.local/opt/kontaa"; fi
  mkdir -p "$agent_dir" 2>/dev/null || { warn "Could not create $agent_dir."; WARNINGS=$((WARNINGS + 1)); return; }
  printf '%s\n' "$agent_sh" >"$agent_dir/kontaa-updater.sh"
  chmod +x "$agent_dir/kontaa-updater.sh"

  if ! command -v systemctl >/dev/null 2>&1; then
    warn "systemd not found; the auto-update service was saved to $agent_dir/kontaa-updater.sh but was not registered."
    report warn agent "systemd not available; script saved but service not registered" 97
    WARNINGS=$((WARNINGS + 1)); return
  fi

  local unit_dir svc_flag
  if [ "$IS_ROOT" = 1 ]; then
    unit_dir=/etc/systemd/system
    svc_flag=""
  else
    unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
    mkdir -p "$unit_dir"
    svc_flag="--user"
  fi

  cat >"$unit_dir/kontaa-updater.service" <<EOF
[Unit]
Description=Kontaa Auto-Updater
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=$agent_dir/kontaa-updater.sh
StandardOutput=journal
StandardError=journal
EOF

  cat >"$unit_dir/kontaa-updater.timer" <<EOF
[Unit]
Description=Kontaa Auto-Updater (hourly)

[Timer]
OnBootSec=10min
OnUnitActiveSec=1h
Persistent=true

[Install]
WantedBy=$([ "$IS_ROOT" = 1 ] && echo "timers.target" || echo "default.target")
EOF

  if systemctl $svc_flag daemon-reload 2>/dev/null \
     && systemctl $svc_flag enable --now kontaa-updater.timer 2>/dev/null; then
    ok "Auto-update service installed; Kontaa will check for updates every hour."
    report ok agent "Update-agent service registered and started" 98
  else
    warn "The service was written but could not be started; check systemd permissions."
    report warn agent "Service files written but systemctl failed" 97
    WARNINGS=$((WARNINGS + 1))
  fi
}

main "$@"
