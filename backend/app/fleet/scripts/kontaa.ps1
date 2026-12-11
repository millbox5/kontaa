# ---------------------------------------------------------------------------
#  Kontaa rollout CLI (Windows)
#
#  Pasted by a school's IT person from the Kontaa admin panel, into cmd.exe,
#  PowerShell or Windows Terminal, on Windows 7 and every version after it:
#
#    powershell -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol=3072;iex ((New-Object Net.WebClient).DownloadString('__KONTAA_BASE__/k/<code>.ps1'))"
#
#  Run it from an Administrator window to cover every Windows user on the PC.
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
#  Written for Windows PowerShell 2.0 (no ConvertFrom-Json, Invoke-WebRequest,
#  Get-FileHash or Expand-Archive) and kept pure ASCII so it survives any code
#  page. Optional switches, set before pasting:  $env:KONTAA_DRY_RUN='1'
#  $env:KONTAA_NO_SYNC='1'  $env:KONTAA_NO_UPDATE='1'  $env:KONTAA_NO_LAUNCH='1'
#  $env:KONTAA_YES='1'
# ---------------------------------------------------------------------------

function Invoke-KontaaRollout {
  $ErrorActionPreference = 'Stop'
  $script:Base = '__KONTAA_BASE__'
  $script:Code = '__KONTAA_CODE__'
  $script:ScriptVersion = '__KONTAA_SCRIPT_VERSION__'
  $script:RunId = ''
  $script:RunToken = ''
  $script:Warnings = 0
  $script:WasRunning = $false
  $script:InstallDir = ''
  $script:NewVersion = ''

  try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]3072 } catch {
    try { [Net.ServicePointManager]::SecurityProtocol = 'Tls' } catch { }
  }

  $dry = ($env:KONTAA_DRY_RUN -eq '1')
  $doSync = ($env:KONTAA_NO_SYNC -ne '1')
  $doUpdate = ($env:KONTAA_NO_UPDATE -ne '1')
  $script:DoLaunch = ($env:KONTAA_NO_LAUNCH -ne '1')
  $noWait = ($env:KONTAA_YES -eq '1')

  Show-Logo

  try {
    # ------------------------------------------------------------ 1. inspect
    Show-Phase 1 'Looking at this computer'
    $is64 = ([IntPtr]::Size -eq 8) -or ($env:PROCESSOR_ARCHITEW6432 -ne $null) -or ($env:PROCESSOR_ARCHITECTURE -eq 'AMD64')
    $arch = if ($is64) { 'x64' } else { 'x86' }
    $hostName = $env:COMPUTERNAME
    $osVersion = Get-OsName
    $me = "$env:USERDOMAIN\$env:USERNAME"
    $script:IsAdmin = Test-Admin

    $profiles = Get-Profiles
    $script:InstallDir = Find-Install $profiles
    $appVersion = ''
    if ($script:InstallDir) { $appVersion = Read-AppVersion $script:InstallDir }
    $data = @(Find-Data $profiles)
    $dbCount = 0
    foreach ($d in $data) { $dbCount += $d.Count }

    Write-Pair 'Computer' "$hostName ($osVersion, $arch)"
    if ($script:IsAdmin) { Write-Pair 'Running as' "$me (administrator: every user)" } else { Write-Pair 'Running as' $me }
    if ($script:InstallDir) {
      $shown = $appVersion; if (-not $shown) { $shown = 'unknown version' }
      Write-Pair 'Kontaa' "$shown in $($script:InstallDir)"
    } else {
      Write-Pair 'Kontaa' 'not installed yet'
    }
    Write-Pair 'Data' "$dbCount database(s) in $($data.Count) folder(s)"

    # ---------------------------------------------------------- 2. register
    Show-Phase 2 'Connecting to Kontaa'
    $reply = $null
    try {
      $reply = Send-Form "$($script:Base)/api/v1/fleet/$($script:Code)/runs" @{
        hostname = $hostName; os = 'windows'; os_version = $osVersion; arch = $arch
        user = $me; admin = $(if ($script:IsAdmin) { '1' } else { '0' })
        install_dir = $script:InstallDir; app_version = $appVersion
        script_version = $script:ScriptVersion
      }
    } catch {
      Stop-Run "Kontaa could not be reached at $($script:Base). Check the internet connection. ($($_.Exception.Message))"
    }
    if ($reply['ok'] -ne '1') { Stop-Run (Get-ReplyError $reply) }
    $script:RunId = $reply['run']
    $script:RunToken = $reply['token']
    if ($reply['sync'] -ne '1') { $doSync = $false }
    if ($reply['update'] -ne '1') { $doUpdate = $false }
    if ($reply['relaunch'] -ne '1') { $script:DoLaunch = $false }
    $upd = $reply
    Write-Ok "Connected. Follow this computer live in the panel (run $($script:RunId))."
    $where = ''; if ($script:InstallDir) { $where = " in $($script:InstallDir)" }
    $verText = $appVersion; if (-not $verText) { $verText = 'not installed' }
    Send-Report 'info' 'inspect' "Kontaa $verText$where; $dbCount database(s) found" 10

    if ($upd['update_available'] -eq '1') {
      $from = $appVersion; if (-not $from) { $from = 'none' }
      Write-Pair 'Update' "$from -> $($upd['latest']) ($(Format-Size $upd['size']))"
    } elseif ($upd['latest']) {
      Write-Pair 'Update' "already on the latest version ($($upd['latest']))"
    } else {
      Write-Pair 'Update' 'no build is published for Windows yet'
    }

    if ($dry) {
      Write-Warn 'Dry run: nothing will be closed, copied, sent or installed.'
      Send-Report 'info' 'done' 'Dry run finished: nothing was changed' 100 @{ status = 'succeeded' }
      Show-Finish 'Dry run complete'
      return
    }

    # ---------------------------------------------------------- 3. close app
    Show-Phase 3 'Closing Kontaa'
    Stop-App $noWait

    # -------------------------------------------------------------- 4. backup
    Show-Phase 4 'Backing up the data on this computer'
    if ($dbCount -eq 0) {
      Write-Info 'No Kontaa data on this computer yet; nothing to back up.'
      Send-Report 'info' 'backup' 'No local data to back up' 30
    } else {
      try { Backup-Data $data }
      catch { Stop-Run "The backup failed, so nothing else was changed. $($_.Exception.Message)" 'backup' }
    }

    # ---------------------------------------------------------------- 5. sync
    Show-Phase 5 'Syncing existing data to Kontaa'
    if (-not $doSync) {
      Write-Info 'Skipped (turned off for this command).'
      Send-Report 'info' 'sync' 'Sync skipped' 50
    } elseif ($dbCount -eq 0) {
      Write-Info 'Nothing to sync.'
      Send-Report 'info' 'sync' 'Nothing to sync' 50
    } else {
      Sync-Data $data
    }

    # -------------------------------------------------------------- 6. update
    Show-Phase 6 'Updating Kontaa'
    $script:NewVersion = $appVersion
    if (-not $doUpdate) {
      Write-Info 'Skipped (turned off for this command).'
      Send-Report 'info' 'update' 'Update skipped' 90
    } elseif ($upd['update_available'] -ne '1') {
      Write-Ok "Kontaa is up to date. $appVersion"
      Send-Report 'ok' 'update' "Already up to date $appVersion" 90
    } elseif (-not $is64) {
      Write-Warn 'Kontaa needs 64-bit Windows; this computer runs 32-bit Windows.'
      Send-Report 'warn' 'update' 'Not updated: 32-bit Windows' 90
      $script:Warnings++
    } else {
      Install-Update $upd
    }

    # -------------------------------------------------------------- 7. launch
    Show-Phase 7 'Finishing'
    if ($script:InstallDir -and (Test-Bundle $script:InstallDir)) {
      Add-Shortcuts $script:InstallDir
    }
    Start-App

    # ------------------------------------------------------- 8. update agent
    Show-Phase 8 'Installing the auto-update service'
    Install-UpdaterService

    $status = 'succeeded'; if ($script:Warnings -gt 0) { $status = 'warning' }
    $final = $script:NewVersion; if (-not $final) { $final = 'not installed' }
    Send-Report 'ok' 'done' "Finished on ${hostName}: Kontaa $final, $($script:Warnings) warning(s)" 100 @{
      status = $status; app_version_after = $script:NewVersion; install_dir = $script:InstallDir
    }
    if ($script:Warnings -gt 0) { Show-Finish "Done, with $($script:Warnings) warning(s) - see above" }
    else { Show-Finish 'All done' }
  } catch {
    if ($_.Exception.Message -ne 'KONTAA_STOP') {
      Write-Err "Unexpected problem: $($_.Exception.Message)"
      Send-Report 'error' 'failed' "Unexpected problem: $($_.Exception.Message)" $null @{ status = 'failed' }
      Start-App
    }
    Write-Host ''
  }
}

# --------------------------------------------------------------------------- #
# Terminal UI
# --------------------------------------------------------------------------- #

function Test-Unicode {
  try {
    $bytes = [Console]::OutputEncoding.GetBytes([string][char]0x2588)
    return -not ($bytes.Length -eq 1 -and $bytes[0] -eq 63)
  } catch { return $false }
}

function Show-Logo {
  $script:Fancy = Test-Unicode
  Write-Host ''
  if ($script:Fancy) {
    # Box-drawing characters are rebuilt from ASCII so this file stays ASCII.
    $art = @(
      '##7  ##7 ######7 ###7   ##7########7 #####7  #####7 ',
      '##| ##FJ##F===##7####7  ##|L==##F==J##F==##7##F==##7',
      '#####FJ ##|   ##|##F##7 ##|   ##|   #######|#######|',
      '##F=##7 ##|   ##|##|L##7##|   ##|   ##F==##|##F==##|',
      '##|  ##7L######FJ##| L####|   ##|   ##|  ##|##|  ##|',
      'L=J  L=J L=====J L=J  L===J   L=J   L=J  L=JL=J  L=J'
    )
    $map = @{ '#' = 0x2588; '7' = 0x2557; 'F' = 0x2554; 'J' = 0x255D; 'L' = 0x255A; '=' = 0x2550; '|' = 0x2551 }
    $i = 0
    foreach ($line in $art) {
      $sb = New-Object Text.StringBuilder
      foreach ($c in $line.ToCharArray()) {
        $k = [string]$c
        if ($map.ContainsKey($k)) { [void]$sb.Append([char]$map[$k]) } else { [void]$sb.Append($c) }
      }
      $colour = 'Green'; if ($i -eq 5) { $colour = 'DarkGreen' }
      Write-Host ('  ' + $sb.ToString()) -ForegroundColor $colour
      $i++
    }
  } else {
    Write-Host '   _  __  ___   _  _  _____    _      _   ' -ForegroundColor Green
    Write-Host '  | |/ / / _ \ | \| ||_   _|  /_\    /_\  ' -ForegroundColor Green
    Write-Host '  | '' < | (_) || .` |  | |   / _ \  / _ \ ' -ForegroundColor Green
    Write-Host '  |_|\_\ \___/ |_|\_|  |_|  /_/ \_\/_/ \_\' -ForegroundColor Green
  }
  Write-Host '  School stock, kept safe.' -ForegroundColor White -NoNewline
  Write-Host "  Rollout CLI v$($script:ScriptVersion)" -ForegroundColor DarkGray
  Write-Host ''
}

function Show-Phase($n, $title) {
  Write-Host ''
  Write-Host "[$n/8] " -ForegroundColor Green -NoNewline
  Write-Host $title -ForegroundColor White
}
function Write-Ok($t) { Write-Host '  + ' -ForegroundColor Green -NoNewline; Write-Host $t }
function Write-Info($t) { Write-Host '  - ' -ForegroundColor DarkGray -NoNewline; Write-Host $t }
function Write-Warn($t) { Write-Host '  ! ' -ForegroundColor Yellow -NoNewline; Write-Host $t }
function Write-Err($t) { Write-Host '  x ' -ForegroundColor Red -NoNewline; Write-Host $t -ForegroundColor Red }
function Write-Pair($k, $v) { Write-Host ('  ' + $k.PadRight(12)) -ForegroundColor DarkGray -NoNewline; Write-Host $v }

function Show-Bar($pct, $label) {
  $width = 30
  $filled = [int][Math]::Floor($pct * $width / 100)
  $full = '#'; $empty = '.'
  if ($script:Fancy) { $full = [string][char]0x2588; $empty = [string][char]0x2591 }
  $bar = ($full * $filled) + ($empty * ($width - $filled))
  Write-Host ("`r  " + $bar + ' ' + ([string]$pct).PadLeft(3) + '%  ' + $label + '      ') -ForegroundColor Green -NoNewline
}

function Show-Finish($t) {
  Write-Host ''
  Write-Host '  ----------------------------------------------------' -ForegroundColor Green
  Write-Host "  + $t" -ForegroundColor Green
  if ($script:RunId) { Write-Host "  See the full log in the Kontaa panel, IT rollout, run $($script:RunId)." -ForegroundColor DarkGray }
  Write-Host ''
}

function Format-Size($bytes) {
  $b = [double]0; [void][double]::TryParse([string]$bytes, [ref]$b)
  if ($b -ge 1GB) { return ('{0:N1} GB' -f ($b / 1GB)) }
  if ($b -ge 1MB) { return ('{0:N1} MB' -f ($b / 1MB)) }
  if ($b -ge 1KB) { return ('{0:N0} KB' -f ($b / 1KB)) }
  return "$b B"
}

# --------------------------------------------------------------------------- #
# HTTP (System.Net only, so PowerShell 2.0 works)
# --------------------------------------------------------------------------- #

function ConvertFrom-Kv([string]$text) {
  $map = @{}
  foreach ($line in ($text -split "`n")) {
    $l = $line.TrimEnd("`r")
    $i = $l.IndexOf('=')
    if ($i -gt 0) { $map[$l.Substring(0, $i)] = $l.Substring($i + 1) }
  }
  $map['__raw'] = $text
  return $map
}

# The server's error line, or what it actually sent when it is not ours (a
# proxy page, a redirect turned into a GET), so a failure is never blank.
function Get-ReplyError($reply) {
  if ($reply -ne $null -and $reply['error']) { return $reply['error'] }
  $raw = ''
  if ($reply -ne $null -and $reply['__raw']) { $raw = $reply['__raw'] }
  $first = ($raw -split "`n" | Where-Object { $_.Trim() } | Select-Object -First 1)
  if (-not $first) { $first = 'empty reply' }
  if ($first.Length -gt 160) { $first = $first.Substring(0, 160) }
  return "The Kontaa server gave an unexpected answer ($first). Try again in a minute; if it keeps happening, send this to Kontaa support."
}

function Read-Response($request) {
  try {
    $response = $request.GetResponse()
  } catch {
    # PowerShell may wrap the WebException; an HTTP error still has a body
    # (the server's key=value reason), so dig it out.
    $ex = $_.Exception
    while ($ex -ne $null -and -not ($ex -is [Net.WebException])) { $ex = $ex.InnerException }
    if ($ex -eq $null -or $ex.Response -eq $null) { throw }
    $response = $ex.Response
  }
  $reader = New-Object IO.StreamReader($response.GetResponseStream(), [Text.Encoding]::UTF8)
  try { return $reader.ReadToEnd() } finally { $reader.Close(); $response.Close() }
}

function New-Request($url, $method, $timeoutSeconds) {
  $request = [Net.HttpWebRequest]::Create($url)
  $request.Method = $method
  $request.Timeout = $timeoutSeconds * 1000
  $request.ReadWriteTimeout = $timeoutSeconds * 1000
  $request.UserAgent = "KontaaRollout/$($script:ScriptVersion) (Windows)"
  if ($script:RunToken) { $request.Headers.Add('Authorization', "Bearer $($script:RunToken)") }
  return $request
}

function Send-Form($url, [hashtable]$fields) {
  $parts = @()
  foreach ($key in $fields.Keys) {
    $value = [string]$fields[$key]
    $parts += ([Uri]::EscapeDataString($key) + '=' + [Uri]::EscapeDataString($value))
  }
  $bytes = [Text.Encoding]::UTF8.GetBytes(($parts -join '&'))
  $request = New-Request $url 'POST' 30
  $request.ContentType = 'application/x-www-form-urlencoded'
  $request.ContentLength = $bytes.Length
  $stream = $request.GetRequestStream()
  try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Close() }
  return ConvertFrom-Kv (Read-Response $request)
}

# Never fails the run: the panel missing one line is better than stopping.
function Send-Report($level, $step, $message, $progress, [hashtable]$extra) {
  if (-not $script:RunId) { return }
  $fields = @{ level = $level; step = $step; message = $message; progress = [string]$progress }
  if ($extra) { foreach ($k in $extra.Keys) { $fields[$k] = [string]$extra[$k] } }
  try { [void](Send-Form "$($script:Base)/api/v1/fleet/runs/$($script:RunId)/events" $fields) } catch { }
}

function Stop-Run($message, $step) {
  if (-not $step) { $step = 'failed' }
  Write-Err $message
  Send-Report 'error' $step $message $null @{ status = 'failed' }
  Start-App
  throw 'KONTAA_STOP'
}

# Streams [path] through gzip into a PUT, so big databases never sit in memory.
function Send-Snapshot($path, $name, $part, $user) {
  $url = "$($script:Base)/api/v1/fleet/runs/$($script:RunId)/snapshot?name=" +
    [Uri]::EscapeDataString($name) + '&part=' + $part + '&user=' + [Uri]::EscapeDataString($user)
  $temp = [IO.Path]::GetTempFileName()
  try {
    # Copy with sharing allowed, in case something still holds the file.
    $in = New-Object IO.FileStream($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    $out = [IO.File]::Create($temp)
    $gz = New-Object IO.Compression.GZipStream($out, [IO.Compression.CompressionMode]::Compress)
    try { Copy-Stream $in $gz } finally { $gz.Close(); $out.Close(); $in.Close() }

    $request = New-Request $url 'PUT' 900
    $request.ContentType = 'application/gzip'
    $request.AllowWriteStreamBuffering = $false
    $request.SendChunked = $false
    $length = (Get-Item $temp).Length
    $request.ContentLength = $length
    $body = $request.GetRequestStream()
    $source = [IO.File]::OpenRead($temp)
    try { Copy-Stream $source $body } finally { $source.Close(); $body.Close() }
    return ConvertFrom-Kv (Read-Response $request)
  } finally {
    Remove-Item $temp -Force -ErrorAction SilentlyContinue
  }
}

function Copy-Stream($from, $to) {
  $buffer = New-Object byte[] 65536
  while (($read = $from.Read($buffer, 0, $buffer.Length)) -gt 0) { $to.Write($buffer, 0, $read) }
}

# --------------------------------------------------------------------------- #
# Discovery
# --------------------------------------------------------------------------- #

function Test-Admin {
  try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  } catch { return $false }
}

function Get-OsName {
  try {
    $os = Get-WmiObject Win32_OperatingSystem
    return ("$($os.Caption) $($os.Version)").Trim()
  } catch { return [Environment]::OSVersion.VersionString }
}

# Each Windows profile whose data this run may touch: name, roaming AppData and
# the folders a downloaded copy of Kontaa might have been unzipped into.
function Get-Profiles {
  $list = @()
  if ($script:IsAdmin) {
    $root = Split-Path $env:USERPROFILE -Parent
    foreach ($dir in @(Get-ChildItem $root -ErrorAction SilentlyContinue | Where-Object { $_.PSIsContainer })) {
      $appData = Join-Path $dir.FullName 'AppData\Roaming'
      if (Test-Path $appData) {
        $list += New-Object PSObject -Property @{ Name = $dir.Name; Home = $dir.FullName; AppData = $appData; LocalAppData = (Join-Path $dir.FullName 'AppData\Local') }
      }
    }
  }
  if ($list.Count -eq 0) {
    $local = $env:LOCALAPPDATA; if (-not $local) { $local = Join-Path $env:USERPROFILE 'AppData\Local' }
    $list += New-Object PSObject -Property @{ Name = $env:USERNAME; Home = $env:USERPROFILE; AppData = $env:APPDATA; LocalAppData = $local }
  }
  return $list
}

function Test-Bundle($dir) {
  if (-not $dir) { return $false }
  return (Test-Path (Join-Path $dir 'rssms.exe')) -and (Test-Path (Join-Path $dir 'data\flutter_assets'))
}

function Find-Install($profiles) {
  # A running copy is the surest answer.
  foreach ($p in @(Get-Process -Name rssms -ErrorAction SilentlyContinue)) {
    try {
      $dir = Split-Path $p.Path -Parent
      if ($dir -notlike '*\updates\staged\*' -and (Test-Bundle $dir)) { return $dir }
    } catch { }
  }
  # Shortcuts on desktops and in Start menus.
  $shell = $null
  try { $shell = New-Object -ComObject WScript.Shell } catch { }
  if ($shell) {
    $places = @("$env:PUBLIC\Desktop", "$env:ProgramData\Microsoft\Windows\Start Menu\Programs")
    foreach ($p in $profiles) {
      $places += (Join-Path $p.Home 'Desktop')
      $places += (Join-Path $p.AppData 'Microsoft\Windows\Start Menu\Programs')
    }
    foreach ($place in $places) {
      if (-not (Test-Path $place)) { continue }
      foreach ($lnk in @(Get-ChildItem $place -Filter *.lnk -Recurse -ErrorAction SilentlyContinue)) {
        if ($lnk.Name -notmatch 'kontaa|rssms') { continue }
        try {
          $target = $shell.CreateShortcut($lnk.FullName).TargetPath
          if ($target) { $dir = Split-Path $target -Parent; if (Test-Bundle $dir) { return $dir } }
        } catch { }
      }
    }
  }
  # The usual folders.
  $candidates = @("$env:ProgramFiles\Kontaa", "$env:ProgramFiles\kontaa", 'C:\Kontaa', 'C:\kontaa')
  if (${env:ProgramFiles(x86)}) { $candidates += "${env:ProgramFiles(x86)}\Kontaa" }
  foreach ($p in $profiles) { $candidates += (Join-Path $p.LocalAppData 'Programs\Kontaa') }
  foreach ($c in $candidates) { if (Test-Bundle $c) { return $c } }
  # Last resort: a shallow search where people unzip downloads.
  foreach ($p in $profiles) {
    foreach ($sub in @('Desktop', 'Downloads', 'Documents')) {
      $found = Search-Exe (Join-Path $p.Home $sub) 3
      if ($found) { return $found }
    }
  }
  return ''
}

function Search-Exe($dir, $depth) {
  if ($depth -lt 0 -or -not (Test-Path $dir)) { return '' }
  if (Test-Bundle $dir) { return $dir }
  foreach ($child in @(Get-ChildItem $dir -ErrorAction SilentlyContinue | Where-Object { $_.PSIsContainer })) {
    if ($child.FullName -like '*\updates\staged*') { continue }
    $found = Search-Exe $child.FullName ($depth - 1)
    if ($found) { return $found }
  }
  return ''
}

function Read-AppVersion($dir) {
  try {
    $json = [IO.File]::ReadAllText((Join-Path $dir 'data\flutter_assets\version.json'))
    if ($json -match '"version"\s*:\s*"([^"]+)"') { return $matches[1] }
  } catch { }
  try { return (Get-Item (Join-Path $dir 'rssms.exe')).VersionInfo.ProductVersion } catch { return '' }
}

# Flutter keeps data in %APPDATA%\<CompanyName>\<ProductName>.
function Find-Data($profiles) {
  $found = @()
  foreach ($p in $profiles) {
    if (-not $p.AppData) { continue }
    foreach ($rel in @('com.kontaa.app\Kontaa', 'com.kontaa.app\kontaa', 'com.example\rssms', 'com.example\kontaa')) {
      $dir = Join-Path $p.AppData $rel
      if (-not (Test-Path $dir)) { continue }
      $dbs = @(Get-ChildItem $dir -Filter *.db -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer })
      if ($dbs.Count -gt 0) {
        $found += New-Object PSObject -Property @{ Dir = $dir; Owner = $p.Name; Count = $dbs.Count; Files = $dbs }
      }
    }
  }
  return $found
}

# --------------------------------------------------------------------------- #
# Steps
# --------------------------------------------------------------------------- #

function Stop-App($noWait) {
  $running = @(Get-Process -Name rssms -ErrorAction SilentlyContinue)
  if ($running.Count -eq 0) {
    Write-Ok 'Kontaa is not open.'
    Send-Report 'info' 'close' 'Kontaa was not open' 20
    return
  }
  $script:WasRunning = $true
  if (-not $noWait) {
    Write-Warn 'Kontaa is open. It will close in 10 seconds so its data can be copied safely.'
    Write-Info 'Press Ctrl+C now to stop.'
    for ($i = 10; $i -gt 0; $i--) {
      Write-Host ("`r  Closing in {0,2}s " -f $i) -ForegroundColor DarkGray -NoNewline
      Start-Sleep -Seconds 1
    }
    Write-Host "`r                       `r" -NoNewline
  }
  Send-Report 'info' 'close' 'Closing Kontaa' 20
  foreach ($p in $running) { try { [void]$p.CloseMainWindow() } catch { } }
  for ($i = 0; $i -lt 15; $i++) {
    if (@(Get-Process -Name rssms -ErrorAction SilentlyContinue).Count -eq 0) { break }
    Start-Sleep -Seconds 1
  }
  Get-Process -Name rssms -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 1
  if (@(Get-Process -Name rssms -ErrorAction SilentlyContinue).Count -gt 0) {
    Stop-Run 'Kontaa could not be closed. Close it by hand and run the command again.' 'close'
  }
  Write-Ok 'Kontaa closed.'
}

function Backup-Data($data) {
  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  if ($script:IsAdmin) { $root = Join-Path $env:ProgramData 'Kontaa\backups' }
  else {
    $local = $env:LOCALAPPDATA; if (-not $local) { $local = Join-Path $env:USERPROFILE 'AppData\Local' }
    $root = Join-Path $local 'Kontaa\backups'
  }
  $target = Join-Path $root $stamp
  [void](New-Item -ItemType Directory -Path $target -Force)
  foreach ($d in $data) {
    $dest = Join-Path $target ($d.Owner + '-' + (Split-Path $d.Dir -Leaf))
    [void](New-Item -ItemType Directory -Path $dest -Force)
    # Everything except staged app updates, which are large and re-downloadable.
    foreach ($item in @(Get-ChildItem $d.Dir -Force -ErrorAction SilentlyContinue)) {
      if ($item.Name -eq 'updates') { continue }
      Copy-Item $item.FullName -Destination $dest -Recurse -Force
    }
    $size = 0
    foreach ($f in @(Get-ChildItem $dest -Recurse -Force | Where-Object { -not $_.PSIsContainer })) { $size += $f.Length }
    Write-Ok "Backed up $($d.Dir) ($(Format-Size $size))"
  }
  # Keep the five most recent backups.
  $all = @(Get-ChildItem $root | Where-Object { $_.PSIsContainer } | Sort-Object Name -Descending)
  if ($all.Count -gt 5) { $all[5..($all.Count - 1)] | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue }
  Write-Info "Saved in $target"
  Send-Report 'ok' 'backup' "Local backup saved in $target" 35
}

function Sync-Data($data) {
  $sent = 0; $failed = 0
  foreach ($d in $data) {
    foreach ($file in $d.Files) {
      Write-Info "Sending $($file.Name) for $($d.Owner) ($(Format-Size $file.Length))..."
      try {
        $wal = $file.FullName + '-wal'
        if ((Test-Path $wal) -and ((Get-Item $wal).Length -gt 0)) {
          [void](Send-Snapshot $wal $file.Name 'wal' $d.Owner)
        }
        $r = Send-Snapshot $file.FullName $file.Name 'db' $d.Owner
      } catch {
        Write-Warn "$($file.Name) could not be sent: $($_.Exception.Message)"
        $failed++; continue
      }
      if ($r['ok'] -ne '1') { Write-Warn "$($file.Name): $($r['error'])"; $failed++; continue }
      $sent++
      $label = $r['school']; if (-not $label) { $label = $file.Name }
      if (($r['refused'] -and $r['refused'] -ne '0') -or $r['sync_state'] -ne 'done') {
        Write-Warn "${label}: $($r['unsynced']) waiting. $($r['message'])"
        $script:Warnings++
      } else {
        Write-Ok "${label}: $($r['items']) items, $($r['unsynced']) unsynced, $($r['synced']) now in the cloud."
      }
      if ($r['healthy'] -ne '1') { Write-Warn "$($file.Name) did not pass the database health check."; $script:Warnings++ }
    }
  }
  if ($failed -gt 0) {
    $script:Warnings++
    Write-Warn "$failed database(s) could not be sent. They are safe in the local backup and the app will sync them itself."
  }
  Send-Report 'info' 'sync' "Sent $sent database(s), $failed failed" 55
}

function Get-Sha256($path) {
  $sha = [Security.Cryptography.SHA256]::Create()
  $stream = [IO.File]::OpenRead($path)
  try { $hash = $sha.ComputeHash($stream) } finally { $stream.Close() }
  return (($hash | ForEach-Object { $_.ToString('x2') }) -join '')
}

function Save-Download($url, $path, $total) {
  $request = New-Request $url 'GET' 3600
  $response = $request.GetResponse()
  $in = $response.GetResponseStream()
  $out = [IO.File]::Create($path)
  $buffer = New-Object byte[] 262144
  $got = [long]0; $lastReport = -1; $lastDraw = [DateTime]::MinValue
  $size = [long]0; [void][long]::TryParse([string]$total, [ref]$size)
  try {
    while (($read = $in.Read($buffer, 0, $buffer.Length)) -gt 0) {
      $out.Write($buffer, 0, $read)
      $got += $read
      if (([DateTime]::Now - $lastDraw).TotalMilliseconds -gt 300) {
        $pct = 0; if ($size -gt 0) { $pct = [int][Math]::Min(100, [Math]::Floor($got * 100 / $size)) }
        Show-Bar $pct "$(Format-Size $got) of $(Format-Size $size)"
        $lastDraw = [DateTime]::Now
        if ($pct -ge $lastReport + 10) {
          Send-Report 'info' 'update' "Downloading: $pct%" (60 + [int]($pct * 20 / 100))
          $lastReport = $pct
        }
      }
    }
  } finally { $out.Close(); $in.Close(); $response.Close() }
  Show-Bar 100 "$(Format-Size $size) downloaded"
  Write-Host ''
}

function Expand-Zip($zip, $dest) {
  [void](New-Item -ItemType Directory -Path $dest -Force)
  try {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($zip, $dest)
    return
  } catch { }
  # .NET 4.5 is missing, or PowerShell 2 runs on .NET 2: the shell's own
  # unzip. CopyHere can return before it finishes, so wait until the folder
  # holds the app and has stopped growing.
  $shell = New-Object -ComObject Shell.Application
  $shell.NameSpace($dest).CopyHere($shell.NameSpace($zip).Items(), 0x14)
  $last = -1; $stable = 0
  for ($i = 0; $i -lt 300; $i++) {
    $count = @(Get-ChildItem $dest -Recurse -Force -ErrorAction SilentlyContinue).Count
    if ($count -eq $last -and (Search-Exe $dest 3)) { $stable++ } else { $stable = 0 }
    if ($stable -ge 3) { return }
    $last = $count
    Start-Sleep -Seconds 1
  }
  throw 'Unzipping took too long.'
}

function Install-Update($upd) {
  if ($upd['package'] -ne 'zip') {
    Write-Warn "The published Windows build is a .$($upd['package']), which this command cannot install."
    Send-Report 'warn' 'update' "Not updated: package type $($upd['package'])" 90
    $script:Warnings++; return
  }
  $work = Join-Path ([IO.Path]::GetTempPath()) ('kontaa-update-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
  [void](New-Item -ItemType Directory -Path $work -Force)
  $zip = Join-Path $work 'kontaa.zip'
  try {
    Send-Report 'info' 'update' "Downloading $($upd['latest']) ($(Format-Size $upd['size']))" 60
    try { Save-Download $upd['url'] $zip $upd['size'] }
    catch {
      Write-Host ''
      Write-Warn "The download failed: $($_.Exception.Message). Kontaa was left as it was."
      Send-Report 'error' 'update' 'Download failed; the installed app was not touched' 80
      $script:Warnings++; return
    }
    if ((Get-Sha256 $zip) -ne $upd['sha256'].ToLower()) {
      Write-Warn 'The download was damaged (checksum mismatch). Kontaa was left as it was.'
      Send-Report 'error' 'update' 'Checksum mismatch; not installed' 80
      $script:Warnings++; return
    }
    Write-Ok 'Checksum verified.'

    $unpacked = Join-Path $work 'x'
    try { Expand-Zip $zip $unpacked }
    catch {
      Write-Warn "The package could not be unpacked: $($_.Exception.Message)"
      Send-Report 'error' 'update' 'Package could not be unpacked' 80
      $script:Warnings++; return
    }
    $newDir = Search-Exe $unpacked 3
    if (-not $newDir) {
      Write-Warn 'The package does not contain the Kontaa app.'
      Send-Report 'error' 'update' 'Package has no rssms.exe' 80
      $script:Warnings++; return
    }

    $target = $script:InstallDir
    $fresh = $false
    if (-not $target) {
      $fresh = $true
      if ($script:IsAdmin) { $target = Join-Path $env:ProgramFiles 'Kontaa' }
      else {
        $local = $env:LOCALAPPDATA; if (-not $local) { $local = Join-Path $env:USERPROFILE 'AppData\Local' }
        $target = Join-Path $local 'Programs\Kontaa'
      }
    }
    $parent = Split-Path $target -Parent
    [void](New-Item -ItemType Directory -Path $parent -Force -ErrorAction SilentlyContinue)

    # Swap folders so a failure can always be rolled back.
    $previous = "$target.previous"
    if (Test-Path $previous) { Remove-Item $previous -Recurse -Force -ErrorAction SilentlyContinue }
    if (Test-Path $target) {
      try { Rename-Item $target (Split-Path $previous -Leaf) }
      catch {
        $hint = ''; if (-not $script:IsAdmin) { $hint = ' Run the command from an Administrator window.' }
        Write-Warn "The old version could not be moved aside: $($_.Exception.Message).$hint"
        Send-Report 'error' 'update' 'Could not move the old version aside (in use or no permission)' 80
        $script:Warnings++; return
      }
    }
    try {
      Copy-Item $newDir -Destination $target -Recurse -Force
    } catch {
      Remove-Item $target -Recurse -Force -ErrorAction SilentlyContinue
      if (Test-Path $previous) { Rename-Item $previous (Split-Path $target -Leaf) }
      Write-Warn "Installing failed; the previous version was put back. $($_.Exception.Message)"
      Send-Report 'error' 'update' 'Install failed; rolled back' 80
      $script:Warnings++; return
    }
    $script:InstallDir = $target
    $script:NewVersion = Read-AppVersion $target
    if (-not $script:NewVersion) { $script:NewVersion = $upd['latest'] }
    Write-Ok "Kontaa $($script:NewVersion) installed in $target."
    if (Test-Path $previous) { Write-Info "The previous version is kept in $previous." }
    Send-Report 'ok' 'update' "Installed $($script:NewVersion) in $target" 90 @{
      install_dir = $target; app_version_after = $script:NewVersion
    }
  } finally {
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
  }
}

function Add-Shortcuts($dir) {
  $failures = 0
  try { $shell = New-Object -ComObject WScript.Shell }
  catch {
    Write-Warn "Kontaa shortcuts could not be created: $($_.Exception.Message)"
    $script:Warnings++
    Send-Report 'warn' 'launcher' 'Could not create Kontaa shortcuts' 95
    return
  }
  if ($script:IsAdmin) {
    $places = @("$env:PUBLIC\Desktop", "$env:ProgramData\Microsoft\Windows\Start Menu\Programs")
  } else {
    $places = @([Environment]::GetFolderPath('Desktop'), (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'))
  }
  foreach ($place in $places) {
    if (-not $place) { $failures++; continue }
    try {
      if (-not (Test-Path $place)) {
        [void](New-Item -ItemType Directory -Path $place -Force)
      }
      $lnk = $shell.CreateShortcut((Join-Path $place 'Kontaa.lnk'))
      $lnk.TargetPath = Join-Path $dir 'rssms.exe'
      $lnk.WorkingDirectory = $dir
      $lnk.Description = 'Kontaa - school stock management'
      $lnk.IconLocation = Join-Path $dir 'rssms.exe'
      $lnk.Save()
    } catch { $failures++ }
  }
  if ($failures -gt 0) {
    Write-Warn 'Some Kontaa shortcuts could not be created; check folder permissions.'
    $script:Warnings++
    Send-Report 'warn' 'launcher' 'Some Kontaa shortcuts could not be created' 95
  } else {
    Write-Ok 'Added Kontaa shortcuts to the desktop and Start menu.'
    Send-Report 'ok' 'launcher' 'Kontaa desktop and Start menu shortcuts are ready' 95
  }
}

function Start-App {
  if (-not $script:WasRunning -or -not $script:DoLaunch) { return }
  if (-not $script:InstallDir) { return }
  $exe = Join-Path $script:InstallDir 'rssms.exe'
  if (-not (Test-Path $exe)) { return }
  try {
    # Through Explorer, so Kontaa opens as the signed-in user, not elevated.
    Start-Process explorer.exe -ArgumentList ('"' + $exe + '"')
    Write-Ok 'Kontaa reopened.'
    Send-Report 'info' 'launch' 'Kontaa reopened' 98
  } catch { }
  $script:WasRunning = $false
}

function Install-UpdaterService {
  $AgentUrl = "$($script:Base)/k/$($script:Code)/updater.ps1"
  $AgentScript = ''
  try {
    $wc = New-Object Net.WebClient
    $AgentScript = $wc.DownloadString($AgentUrl)
  } catch {}
  if (-not $AgentScript) {
    Write-Warn 'Could not fetch the update-agent script; auto-updates will not be enabled.'
    Send-Report 'warn' 'agent' 'Could not download update-agent script' 97
    $script:Warnings++
    return
  }

  $AgentDir = if ($script:IsAdmin) { Join-Path $env:ProgramFiles 'Kontaa' } else { Join-Path $env:LOCALAPPDATA 'Kontaa' }
  if (-not (Test-Path $AgentDir)) { New-Item -ItemType Directory $AgentDir -Force | Out-Null }
  $AgentFile = Join-Path $AgentDir 'kontaa-updater.ps1'
  $AgentScript | Out-File -FilePath $AgentFile -Encoding utf8 -Force

  $TaskName = 'KontaaAutoUpdater'
  try {
    $action  = New-ScheduledTaskAction -Execute 'powershell.exe' `
                 -Argument "-NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$AgentFile`""
    $trigger = New-ScheduledTaskTrigger -RepetitionInterval ([TimeSpan]::FromHours(1)) `
                 -Once -At (Get-Date).AddMinutes(10)
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -WakeToRun:$false
    if ($script:IsAdmin) {
      Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
        -Settings $settings -RunLevel Highest -Force | Out-Null
    } else {
      Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
        -Settings $settings -Force | Out-Null
    }
    Write-Ok 'Auto-update task registered; Kontaa will check for updates every hour.'
    Send-Report 'ok' 'agent' 'Update-agent task registered in Task Scheduler' 98
  } catch {
    Write-Warn "Task Scheduler registration failed: $($_.Exception.Message)"
    Write-Info "The agent script was saved to $AgentFile and can be run manually."
    Send-Report 'warn' 'agent' "Task Scheduler failed: $($_.Exception.Message)" 97
    $script:Warnings++
  }
}

Invoke-KontaaRollout
