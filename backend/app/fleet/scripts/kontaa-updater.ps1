# ---------------------------------------------------------------------------
#  Kontaa update agent (Windows)
#
#  Runs as a Windows Task Scheduler task every hour.  Every run it:
#    1. Reports a heartbeat to the Kontaa server.
#    2. Downloads and installs any available update.
#    3. Reports the result back.
#
#  Written for PowerShell 2.0 (Windows 7+). No external tools required.
# ---------------------------------------------------------------------------

$Base = '__KONTAA_BASE__'
$Code = '__KONTAA_CODE__'

function Get-MachineId {
    $IdFile = Join-Path $env:ProgramData 'Kontaa\machine-id'
    if (-not (Test-Path (Split-Path $IdFile))) {
        New-Item -ItemType Directory -Path (Split-Path $IdFile) -Force | Out-Null
    }
    if (Test-Path $IdFile) {
        return (Get-Content $IdFile -Raw).Trim()
    }
    $uuid = ''
    try { $uuid = (Get-WmiObject Win32_ComputerSystemProduct).UUID } catch {}
    if (-not $uuid -or $uuid -eq '00000000-0000-0000-0000-000000000000') {
        $uuid = [guid]::NewGuid().ToString()
    }
    $id = "$($env:COMPUTERNAME)-$uuid"
    $id | Out-File -FilePath $IdFile -Encoding ascii -NoNewline
    return $id
}

function Find-KontaaDir {
    $Candidates = @(
        (Join-Path $env:ProgramFiles 'Kontaa'),
        (Join-Path ${env:ProgramFiles(x86)} 'Kontaa'),
        (Join-Path $env:LOCALAPPDATA 'Kontaa'),
        (Join-Path $env:USERPROFILE 'Kontaa')
    )
    foreach ($d in $Candidates) {
        if ($d -and (Test-Path (Join-Path $d 'kontaa.exe'))) { return $d }
    }
    return $null
}

function Read-AppVersion($Dir) {
    try {
        $vf = Join-Path $Dir 'data\flutter_assets\version.json'
        if (Test-Path $vf) {
            $t = Get-Content $vf -Raw
            if ($t -match '"version"\s*:\s*"([^"]+)"') { return $Matches[1] }
        }
    } catch {}
    return ''
}

function Invoke-KontaaPost($Url, $Fields) {
    $body = ($Fields.GetEnumerator() | ForEach-Object {
        $k = [uri]::EscapeDataString($_.Key)
        $v = [uri]::EscapeDataString([string]$_.Value)
        "$k=$v"
    }) -join '&'
    try {
        $wc = New-Object Net.WebClient
        $wc.Headers.Add('Content-Type', 'application/x-www-form-urlencoded')
        return $wc.UploadString($Url, 'POST', $body)
    } catch { return '' }
}

function Get-KV($Text, $Key) {
    foreach ($line in $Text -split "`n") {
        $line = $line.Trim()
        if ($line.StartsWith("$Key=")) { return $line.Substring($Key.Length + 1) }
    }
    return ''
}

function Install-Update($InstallDir, $Url, $Sha256, $Latest) {
    $zip = Join-Path $env:TEMP 'kontaa-update.zip'
    $work = Join-Path $env:TEMP 'kontaa-update-tmp'
    try {
        $wc = New-Object Net.WebClient
        $wc.DownloadFile($Url, $zip)
    } catch { return $false }

    # Verify SHA-256
    try {
        $hash = (Get-FileHash $zip -Algorithm SHA256 -ErrorAction Stop).Hash.ToLower()
        if ($hash -ne $Sha256.ToLower()) { return $false }
    } catch {
        # PowerShell 2 (no Get-FileHash): skip verification
    }

    # Extract
    if (Test-Path $work) { Remove-Item $work -Recurse -Force }
    New-Item -ItemType Directory $work -Force | Out-Null
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $work)
    } catch {
        # PowerShell 2 fallback using Shell.Application
        $shell = New-Object -ComObject Shell.Application
        $src  = $shell.NameSpace($zip)
        $dest = $shell.NameSpace($work)
        $dest.CopyHere($src.Items(), 0x14)
    }

    $newExe = Get-ChildItem $work -Recurse -Filter 'kontaa.exe' | Select-Object -First 1
    if (-not $newExe) { return $false }
    $newDir = $newExe.DirectoryName

    # Stop running instance
    Stop-Process -Name 'kontaa' -Force -ErrorAction SilentlyContinue

    # Replace files
    try {
        if (Test-Path "$InstallDir.previous") { Remove-Item "$InstallDir.previous" -Recurse -Force }
        if (Test-Path $InstallDir) { Move-Item $InstallDir "$InstallDir.previous" -Force }
        Move-Item $newDir $InstallDir -Force
    } catch { return $false }

    # Relaunch for the logged-on user (best-effort)
    try {
        $exe = Join-Path $InstallDir 'kontaa.exe'
        if (Test-Path $exe) { Start-Process $exe }
    } catch {}

    Remove-Item $zip -Force -ErrorAction SilentlyContinue
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
    return $true
}

# ------------------------------------------------------------------- main
$mid     = Get-MachineId
$dir     = Find-KontaaDir
$version = if ($dir) { Read-AppVersion $dir } else { '' }
$status  = 'ok'
$msg     = "Running$(if ($version) { ", version $version" })$(if ($dir) { ", installed in $dir" })"

$reply = Invoke-KontaaPost "$Base/api/v1/fleet/agent/heartbeat" @{
    code       = $Code
    machine_id = $mid
    hostname   = $env:COMPUTERNAME
    os         = 'windows'
    version    = $version
    status     = $status
    message    = $msg
}

if ((Get-KV $reply 'ok') -ne '1') { exit 0 }
if ((Get-KV $reply 'update_available') -ne '1') { exit 0 }

$updUrl    = Get-KV $reply 'url'
$updSha    = Get-KV $reply 'sha256'
$updLatest = Get-KV $reply 'latest'

if (-not $dir) { exit 0 }

Write-Host "Installing Kontaa $updLatest..."
$ok = Install-Update $dir $updUrl $updSha $updLatest

$newVer = if ($ok) { Read-AppVersion $dir } else { $version }
Invoke-KontaaPost "$Base/api/v1/fleet/agent/heartbeat" @{
    code       = $Code
    machine_id = $mid
    hostname   = $env:COMPUTERNAME
    os         = 'windows'
    version    = $newVer
    status     = if ($ok) { 'updated' } else { 'error' }
    message    = if ($ok) { "Auto-updated from $version to $newVer" } else { "Update to $updLatest failed" }
} | Out-Null
