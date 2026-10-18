#!/usr/bin/env bash
# Install a launcher entry (and its icon) for the kontaa desktop build.
#
# Usage:
#   scripts/install_linux_desktop.sh [path/to/bundle]
#
# The bundle defaults to build/linux/x64/release/bundle. Run it after
# `flutter build linux --release`.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUNDLE="${1:-$ROOT/build/linux/x64/release/bundle}"

APP_BIN="$BUNDLE/rssms"
ICON_SRC="$ROOT/assets/images/app_icon.png"
APP_ID="com.example.rssms"

if [[ ! -x "$APP_BIN" ]]; then
  echo "error: no executable at $APP_BIN" >&2
  echo "build it first:  flutter build linux --release" >&2
  exit 1
fi
if [[ ! -f "$ICON_SRC" ]]; then
  echo "error: missing icon $ICON_SRC" >&2
  exit 1
fi

ICON_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/512x512/apps"
DESKTOP_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
mkdir -p "$ICON_DIR" "$DESKTOP_DIR"

install -m 0644 "$ICON_SRC" "$ICON_DIR/kontaa.png"

DESKTOP_FILE="$DESKTOP_DIR/kontaa.desktop"
cat > "$DESKTOP_FILE" <<EOF
[Desktop Entry]
Type=Application
Name=kontaa
GenericName=School Stock Manager
Comment=Rwandan Schools Stock Management System
Exec="$APP_BIN"
Icon=kontaa
Terminal=false
Categories=Office;Finance;
StartupWMClass=$APP_ID
EOF

update-desktop-database "$DESKTOP_DIR" 2>/dev/null || true
gtk-update-icon-cache -f -t "${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor" 2>/dev/null || true

echo "installed launcher: $DESKTOP_FILE"
echo "installed icon:     $ICON_DIR/kontaa.png"
