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
Write-Host 'This uses adb install -r; it does not uninstall Kontaa or clear its local data.'
$confirm = Read-Host 'Type INSTALL to continue'
if ($confirm -cne 'INSTALL') { throw 'Install cancelled. The phone was not changed.' }
& $adb -s $serial install -r $apk
if ($LASTEXITCODE -ne 0) {
  throw 'Android refused the update or ADB failed. The script did not uninstall Kontaa or clear its data.'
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

api='${origin}'
for command_name in curl python3 unzip sha256sum awk grep; do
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
printf 'This uses adb install -r; it does not uninstall Kontaa or clear its local data.\\n'
read -r -p 'Type INSTALL to continue: ' confirm
if [[ "$confirm" != INSTALL ]]; then
  printf 'Install cancelled. The phone was not changed.\\n'
  exit 0
fi
"$adb" -s "$serial" install -r "$apk"
printf '\\033[1;32mKontaa install completed successfully.\\033[0m\\n'
printf 'Turn off USB debugging on the phone now. If Developer options were enabled only for this install, turn those off too.\\n'
if ! "$adb" -s "$serial" shell am start -a android.settings.APPLICATION_DEVELOPMENT_SETTINGS >/dev/null; then
  printf 'Open Developer options manually to turn off USB debugging.\\n' >&2
fi`;
}
