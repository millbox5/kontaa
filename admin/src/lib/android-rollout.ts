export interface AndroidRolloutState {
  enabled: boolean;
  shareToken: string | null;
}

export function rolloutApiOrigin(raw: string): string {
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    throw new Error("The rollout API URL is invalid.");
  }
  if (url.protocol !== "https:" || url.username || url.password || url.search || url.hash) {
    throw new Error("The public Android rollout requires a trusted HTTPS API origin.");
  }
  return url.origin;
}

export function buildAndroidRolloutScript(apiOrigin: string): string {
  const origin = rolloutApiOrigin(apiOrigin);
  return `$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [Security.Principal.WindowsPrincipal]::new($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  throw 'Close this window and reopen PowerShell using Run as administrator.'
}

$api = '${origin}'
$root = Join-Path $env:LOCALAPPDATA 'Kontaa\\AndroidRollout'
$tools = Join-Path $root 'platform-tools'
$adb = Join-Path $tools 'adb.exe'
New-Item -ItemType Directory -Force -Path $root | Out-Null

Write-Host 'Kontaa Android rollout' -ForegroundColor Cyan
Write-Host 'Checking the latest signed release and its SHA-256...'
$release = Invoke-RestMethod -Uri "$api/api/v1/app/update?platform=android&currentVersion=0.0.0"
if (-not $release.latestVersion -or -not $release.filename -or -not $release.sha256) {
  throw 'No complete Android release is available from the Kontaa update server.'
}
if ($release.filename -notmatch '^[A-Za-z0-9._-]+\\.apk$' -or $release.sha256 -notmatch '^[A-Fa-f0-9]{64}$') {
  throw 'The release filename or checksum is invalid. No install was started.'
}

if (-not (Test-Path $adb) -or
    -not (Test-Path (Join-Path $tools 'AdbWinApi.dll')) -or
    -not (Test-Path (Join-Path $tools 'AdbWinUsbApi.dll'))) {
  Write-Host 'Google Android SDK license: https://developer.android.com/studio/terms'
  $license = Read-Host 'Review the SDK license, then type ACCEPT to download Platform-Tools'
  if ($license -cne 'ACCEPT') { throw 'Platform-Tools download cancelled.' }
  Write-Host 'Getting official Android Platform-Tools from Google...'
  $zip = Join-Path $root 'platform-tools.zip'
  $extract = Join-Path $root 'platform-tools-extract'
  Invoke-WebRequest -Uri 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip' -OutFile $zip
  if (Test-Path $extract) { Remove-Item $extract -Recurse -Force }
  Expand-Archive -Path $zip -DestinationPath $extract -Force
  $source = Join-Path $extract 'platform-tools'
  if (-not (Test-Path (Join-Path $source 'adb.exe'))) {
    throw 'The Google Platform-Tools archive did not contain adb.exe.'
  }
  if (Test-Path $tools) { Remove-Item $tools -Recurse -Force }
  New-Item -ItemType Directory -Force -Path $tools | Out-Null
  Copy-Item -Path (Join-Path $source '*') -Destination $tools -Recurse -Force
  Remove-Item $extract -Recurse -Force
  Remove-Item $zip -Force
}

$cacheRoot = Join-Path $root 'apk-cache'
$cache = Join-Path $cacheRoot $release.sha256.ToLowerInvariant()
$apk = Join-Path $cache $release.filename
New-Item -ItemType Directory -Force -Path $cache | Out-Null
$cachedOk = $false
if (Test-Path $apk) {
  $cachedOk = (Get-FileHash -Path $apk -Algorithm SHA256).Hash -eq $release.sha256
}
if (-not $cachedOk) {
  if (Test-Path $apk) { Remove-Item $apk -Force }
  Write-Host "Downloading Kontaa v$($release.latestVersion)..."
  $encodedFile = [uri]::EscapeDataString([string]$release.filename)
  Invoke-WebRequest -Uri "$api/api/v1/app/download?file=$encodedFile" -OutFile $apk
}
$actualHash = (Get-FileHash -Path $apk -Algorithm SHA256).Hash
if ($actualHash -ne $release.sha256) {
  Remove-Item $apk -Force -ErrorAction SilentlyContinue
  throw 'The APK checksum did not match. The phone was not changed.'
}
Get-ChildItem -Path $cacheRoot -Directory |
  Where-Object { $_.Name -ne $release.sha256.ToLowerInvariant() } |
  Remove-Item -Recurse -Force

Write-Host 'Verified APK is cached on this computer.' -ForegroundColor Green
Write-Host 'Looking for authorized USB phones...'
$deviceLines = @(& $adb devices -l)
if ($LASTEXITCODE -ne 0) { throw 'ADB could not list devices. Check the USB driver and cable.' }
$usbDevices = @(
  foreach ($line in $deviceLines) {
    $parts = "$line".Trim() -split '\\s+'
    if ($parts.Length -ge 3 -and $parts[1] -eq 'device' -and
        ($parts | Where-Object { $_ -like 'usb:*' })) {
      $parts[0]
    }
  }
)
if ($usbDevices.Count -eq 0) {
  Write-Host 'No authorized USB phone found. Unlock the phone, approve its USB debugging prompt, then run this script again.' -ForegroundColor Yellow
  throw 'No authorized USB device is ready.'
}
if ($usbDevices.Count -eq 1) {
  $serial = $usbDevices[0]
} else {
  Write-Host 'Authorized USB phones:'
  $usbDevices | ForEach-Object { Write-Host "  $_" }
  do { $serial = Read-Host 'Type the serial of the phone to update' } until ($usbDevices -contains $serial)
}

Write-Host "Kontaa v$($release.latestVersion) will be installed on $serial."
$package = 'com.kontaa.app'
$installedPathLines = @(& $adb -s $serial shell pm path $package)
if ($LASTEXITCODE -ne 0) { throw 'ADB could not check whether Kontaa is installed.' }
$deviceApks = @(
  foreach ($line in $installedPathLines) {
    $entry = "$line".Trim()
    if ($entry -match '^package:(/.+\\.apk)$') { $Matches[1] }
  }
)
if ($installedPathLines.Count -gt 0 -and $deviceApks.Count -eq 0) {
  throw 'ADB returned an invalid installed APK path. No app was removed.'
}
$hasExistingInstall = $deviceApks.Count -gt 0
if ($hasExistingInstall) {
  Write-Host 'The current Kontaa installation will be backed up, then removed before installing the release.'
  Write-Host 'First create the latest encrypted backup in Kontaa > Settings > School data backup.'
  Write-Host 'Save it in the phone Downloads folder as kontaa-school-backup.kontaa and keep its passphrase.' -ForegroundColor Yellow
  Write-Host 'This backup contains school records only; sign-in, licence, and device identity must be set up again.'
} else {
  Write-Host 'Kontaa is not installed; no existing app will be removed.'
}
$confirm = Read-Host 'Type INSTALL to continue'
if ($confirm -cne 'INSTALL') { throw 'Install cancelled. The phone was not changed.' }
$installedLocalApks = @()
$schoolBackup = $null
$deviceBackupPath = '/sdcard/Download/kontaa-school-backup.kontaa'
if ($hasExistingInstall) {
  $backupConfirm = Read-Host 'After saving the current school-data backup, type BACKED UP'
  if ($backupConfirm -cne 'BACKED UP') { throw 'Backup not confirmed. The phone was not changed.' }

  $backupRoot = Join-Path $root 'device-backups'
  $backupDir = Join-Path $backupRoot (Get-Date -Format 'yyyyMMdd-HHmmss-fff')
  New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
  $schoolBackup = Join-Path $backupDir 'kontaa-school-backup.kontaa'
  & $adb -s $serial pull $deviceBackupPath $schoolBackup
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $schoolBackup -PathType Leaf)) {
    throw 'Could not copy the encrypted school-data backup from Downloads. Kontaa was not removed.'
  }
  $backupFile = Get-Item -LiteralPath $schoolBackup
  if ($backupFile.Length -lt 32 -or $backupFile.Length -gt 209715200) {
    throw 'The school-data backup is empty or exceeds 200 MB. Kontaa was not removed.'
  }
  $backupEnvelope = Get-Content -LiteralPath $schoolBackup -Raw | ConvertFrom-Json
  if ($backupEnvelope.format -ne 'kontaa-business-backup' -or
      $backupEnvelope.version -ne 1 -or
      [string]::IsNullOrWhiteSpace([string]$backupEnvelope.ciphertext)) {
    throw 'The downloaded file is not a valid Kontaa school-data backup. Kontaa was not removed.'
  }

  for ($i = 0; $i -lt $deviceApks.Count; $i++) {
    $localApk = Join-Path $backupDir "installed-$i.apk"
    & $adb -s $serial pull $deviceApks[$i] $localApk
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $localApk -PathType Leaf)) {
      throw "Could not back up an installed APK. Kontaa was not removed; backup folder: $backupDir"
    }
    $installedLocalApks += $localApk
  }
  Write-Host "Encrypted school data and existing APK(s) backed up to $backupDir." -ForegroundColor Green
  & $adb -s $serial uninstall $package
  if ($LASTEXITCODE -ne 0) { throw "Could not remove the existing app. Backups are in $backupDir." }
}

& $adb -s $serial install $apk
if ($LASTEXITCODE -ne 0) {
  if ($hasExistingInstall) {
    Write-Warning 'New install failed. Trying to restore the backed-up app package...'
    if ($installedLocalApks.Count -eq 1) {
      $restoreArgs = @('-s', $serial, 'install', '-r', $installedLocalApks[0])
    } else {
      $restoreArgs = @('-s', $serial, 'install-multiple', '-r') + $installedLocalApks
    }
    & $adb @restoreArgs
    if ($LASTEXITCODE -ne 0) {
      Write-Warning "Automatic APK rollback failed. The previous APKs are in $backupDir."
    }
  }
  throw 'Android refused the new install. The encrypted school-data backup remains available locally.'
}

if ($hasExistingInstall) {
  & $adb -s $serial push $schoolBackup $deviceBackupPath
  if ($LASTEXITCODE -ne 0) {
    Write-Warning "Could not copy the school-data backup back to the phone. It remains at $schoolBackup."
  } else {
    Write-Host 'The encrypted school-data backup is back in Downloads. Restore it from Kontaa > Settings > School data backup.'
  }
}

Write-Host 'Kontaa install completed successfully.' -ForegroundColor Green
Write-Host 'Turn off USB debugging on the phone now. If Developer options were enabled only for this install, turn those off too.'
try {
  & $adb -s $serial shell am start -a android.settings.APPLICATION_DEVELOPMENT_SETTINGS | Out-Null
  if ($LASTEXITCODE -ne 0) { Write-Warning 'Open Developer options manually to turn off USB debugging.' }
} catch {
  Write-Warning "Could not open phone settings automatically: $_"
}`;
}

export function buildAndroidRolloutBashScript(apiOrigin: string): string {
  const origin = rolloutApiOrigin(apiOrigin);
  return `#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

api='${origin}'
for command_name in curl python3 unzip sha256sum awk grep basename; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    printf 'Missing required command: %s\\n' "$command_name" >&2
    exit 1
  fi
done
if [[ "$(uname -s)" != Linux || "$(uname -m)" != x86_64 ]]; then
  printf 'This installer supports Linux x86_64 only.\\n' >&2
  exit 1
fi

root="\${XDG_CACHE_HOME:-$HOME/.cache}/kontaa/android-rollout"
data_root="\${XDG_DATA_HOME:-$HOME/.local/share}/kontaa/android-rollout"
tools="$root/platform-tools"
adb="$tools/adb"
mkdir -p "$root"

printf '\\033[1;36mKontaa Android rollout\\033[0m\\n'
printf 'Checking the latest signed release and its SHA-256...\\n'
release_json="$(curl --fail --silent --show-error --location --get \\
  --data-urlencode 'platform=android' \\
  --data-urlencode 'currentVersion=0.0.0' \\
  "$api/api/v1/app/update")"
mapfile -t release < <(python3 -c '
import json, sys
data = json.load(sys.stdin)
print(data.get("latestVersion", ""))
print(data.get("filename", ""))
print(data.get("sha256", ""))
' <<< "$release_json")
version="\${release[0]:-}"
filename="\${release[1]:-}"
checksum="\${release[2]:-}"
if [[ -z "$version" || ! "$filename" =~ ^[A-Za-z0-9._-]+\\.apk$ || ! "$checksum" =~ ^[A-Fa-f0-9]{64}$ ]]; then
  printf 'No valid Android release is available. Nothing was installed.\\n' >&2
  exit 1
fi
checksum="\${checksum,,}"

if [[ ! -x "$adb" ]]; then
  printf 'Google Android SDK license: https://developer.android.com/studio/terms\\n'
  read -r -p 'Review the SDK license, then type ACCEPT to download Platform-Tools: ' license
  if [[ "$license" != ACCEPT ]]; then
    printf 'Platform-Tools download cancelled.\\n' >&2
    exit 1
  fi
  printf 'Getting official Android Platform-Tools from Google...\\n'
  temporary="$(mktemp -d)"
  trap 'rm -rf "$temporary"' EXIT
  curl --fail --silent --show-error --location \\
    'https://dl.google.com/android/repository/platform-tools-latest-linux.zip' \\
    --output "$temporary/platform-tools.zip"
  mkdir "$temporary/extracted"
  unzip -q "$temporary/platform-tools.zip" -d "$temporary/extracted"
  if [[ ! -f "$temporary/extracted/platform-tools/adb" ]]; then
    printf 'The Google Platform-Tools archive did not contain adb.\\n' >&2
    exit 1
  fi
  mkdir -p "$tools"
  cp -a "$temporary/extracted/platform-tools/." "$tools/"
  chmod +x "$adb"
  rm -rf "$temporary"
  trap - EXIT
fi

cache_root="$root/apk-cache"
cache="$cache_root/\${checksum,,}"
apk="$cache/$filename"
mkdir -p "$cache"
if [[ -f "$apk" ]] && ! printf '%s  %s\\n' "$checksum" "$apk" | sha256sum --check --status; then
  rm -f "$apk"
fi
if [[ ! -f "$apk" ]]; then
  printf 'Downloading Kontaa v%s...\\n' "$version"
  mkdir -p "$cache"
  curl --fail --silent --show-error --location \\
    --get --data-urlencode "file=$filename" \\
    "$api/api/v1/app/download" --output "$apk"
fi
if ! printf '%s  %s\\n' "$checksum" "$apk" | sha256sum --check --status; then
  rm -f "$apk"
  printf 'APK checksum mismatch. The phone was not changed.\\n' >&2
  exit 1
fi
printf '\\033[1;32mVerified APK is cached on this computer.\\033[0m\\n'
printf 'Looking for authorized USB phones...\\n'
device_output="$("$adb" devices -l)"
mapfile -t devices < <(printf '%s\\n' "$device_output" | awk '$2 == "device" && /usb:/ { print $1 }')
if [[ "\${#devices[@]}" -eq 0 ]]; then
  printf 'No authorized USB phone found. Unlock it, approve the USB debugging prompt, then run this script again.\\n' >&2
  exit 1
fi
if [[ "\${#devices[@]}" -eq 1 ]]; then
  serial="\${devices[0]}"
else
  printf 'Authorized USB phones:\\n'
  printf '  %s\\n' "\${devices[@]}"
  while true; do
    read -r -p 'Type the serial of the phone to update: ' serial
    if printf '%s\\n' "\${devices[@]}" | grep -Fxq -- "$serial"; then break; fi
  done
fi

printf 'Kontaa v%s will be installed on %s.\\n' "$version" "$serial"
package='com.kontaa.app'
if ! installed_output="$("$adb" -s "$serial" shell pm path "$package")"; then
  printf 'Could not check whether Kontaa is installed. No app was removed.\\n' >&2
  exit 1
fi
mapfile -t installed_apks < <(
  printf '%s\\n' "$installed_output" |
    awk -F: '$1 == "package" { gsub(/\\r/, "", $2); if ($2 ~ /\\.apk$/) print $2 }'
)
if [[ -n "$installed_output" && "\${#installed_apks[@]}" -eq 0 ]]; then
  printf 'ADB returned an invalid installed APK path. No app was removed.\\n' >&2
  exit 1
fi
school_backup=''
backup_dir=''
device_backup='/sdcard/Download/kontaa-school-backup.kontaa'
old_apks=()
if ((\${#installed_apks[@]} > 0)); then
  printf 'The current Kontaa installation will be backed up, then removed before installing the release.\\n'
  printf 'First create the latest encrypted backup in Kontaa > Settings > School data backup.\\n'
  printf 'Save it in the phone Downloads folder as kontaa-school-backup.kontaa and keep its passphrase.\\n'
  printf 'This backup contains school records only; sign-in, licence, and device identity must be set up again.\\n'
else
  printf 'Kontaa is not installed; no existing app will be removed.\\n'
fi
read -r -p 'Type INSTALL to continue: ' confirm
if [[ "$confirm" != INSTALL ]]; then
  printf 'Install cancelled. The phone was not changed.\\n'
  exit 0
fi
if ((\${#installed_apks[@]} > 0)); then
  read -r -p 'After saving the current school-data backup, type BACKED UP: ' backup_confirm
  if [[ "$backup_confirm" != 'BACKED UP' ]]; then
    printf 'Backup not confirmed. The phone was not changed.\\n' >&2
    exit 1
  fi

  backup_dir="$data_root/device-backups/$(date -u +%Y%m%dT%H%M%S)-$$"
  mkdir -p "$backup_dir"
  school_backup="$backup_dir/kontaa-school-backup.kontaa"
  if ! "$adb" -s "$serial" pull "$device_backup" "$school_backup"; then
    printf 'Could not copy the encrypted school-data backup from Downloads. Kontaa was not removed.\\n' >&2
    exit 1
  fi
  if ! python3 - "$school_backup" <<'PY'
import json
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
if not 32 <= path.stat().st_size <= 200 * 1024 * 1024:
    raise SystemExit("The school-data backup is empty or exceeds 200 MB.")
envelope = json.loads(path.read_text(encoding="utf-8"))
if (
    envelope.get("format") != "kontaa-business-backup"
    or envelope.get("version") != 1
    or not envelope.get("ciphertext")
):
    raise SystemExit("The downloaded file is not a valid Kontaa school-data backup.")
PY
  then
    printf 'Kontaa was not removed. Create a fresh encrypted backup and try again.\\n' >&2
    exit 1
  fi

  index=0
  for remote_apk in "\${installed_apks[@]}"; do
    apk_name="$(basename "$remote_apk")"
    if [[ ! "$apk_name" =~ ^[A-Za-z0-9._-]+\\.apk$ ]]; then
      printf 'ADB returned an unsafe installed APK name. Kontaa was not removed.\\n' >&2
      exit 1
    fi
    local_apk="$backup_dir/installed-$index-$apk_name"
    if ! "$adb" -s "$serial" pull "$remote_apk" "$local_apk" || [[ ! -s "$local_apk" ]]; then
      printf 'Could not back up an installed APK. Kontaa was not removed; backup folder: %s\\n' "$backup_dir" >&2
      exit 1
    fi
    old_apks+=("$local_apk")
    index=$((index + 1))
  done
  printf 'Encrypted school data and existing APK(s) backed up to %s.\\n' "$backup_dir"
  if ! "$adb" -s "$serial" uninstall "$package"; then
    printf 'Could not remove the existing app. Backups are in %s.\\n' "$backup_dir" >&2
    exit 1
  fi
fi

if ! "$adb" -s "$serial" install "$apk"; then
  if ((\${#old_apks[@]} > 0)); then
    printf 'New install failed. Trying to restore the backed-up app package...\\n' >&2
    if ((\${#old_apks[@]} == 1)); then
      if ! "$adb" -s "$serial" install -r "\${old_apks[0]}"; then
        printf 'Automatic APK rollback failed. Previous APKs are in %s.\\n' "$backup_dir" >&2
      fi
    elif ! "$adb" -s "$serial" install-multiple -r "\${old_apks[@]}"; then
      printf 'Automatic APK rollback failed. Previous APKs are in %s.\\n' "$backup_dir" >&2
    fi
  fi
  printf 'Android refused the new install. The encrypted school-data backup remains available locally.\\n' >&2
  exit 1
fi
if [[ -n "$school_backup" ]]; then
  if ! "$adb" -s "$serial" push "$school_backup" "$device_backup"; then
    printf 'Could not copy the school-data backup back to the phone. It remains at %s.\\n' "$school_backup" >&2
  else
    printf 'The encrypted school-data backup is back in Downloads. Restore it from Kontaa > Settings > School data backup.\\n'
  fi
fi
printf '\\033[1;32mKontaa install completed successfully.\\033[0m\\n'
printf 'Turn off USB debugging on the phone now. If Developer options were enabled only for this install, turn those off too.\\n'
if ! "$adb" -s "$serial" shell am start -a android.settings.APPLICATION_DEVELOPMENT_SETTINGS >/dev/null; then
  printf 'Open Developer options manually to turn off USB debugging.\\n' >&2
fi`;
}
