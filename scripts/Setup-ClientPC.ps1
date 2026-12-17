<#
.SYNOPSIS
    Sets up a Farmora client (cashier / warehouse) PC in one run.

.DESCRIPTION
    Run it signed in as the cashier Windows account, WITHOUT "Run as administrator"
    (double-click Setup-ClientPC.cmd). It asks for admin rights once (UAC) for the
    machine-wide steps and does the per-user steps as the cashier.

    Machine-wide (elevated):
      - Time zone UTC+8 (Singapore Standard Time = WITA), automatic time sync on,
        automatic time zone off
      - Cortana turned off by policy, Cortana app removed (Windows 10 / early 11)
      - Taskbar search hidden by policy (Windows 11), so updates do not bring it back
      - Printer drivers from the drivers\ folder next to this script, one folder or installer
        per driver: .inf drivers for this Windows (x64/x86) installed silently; a folder
        without one, or a vendor .exe/.msi, opened for you to click through
      - Google Chrome installed or updated from the Chrome Enterprise MSI
      - Farmora web app installed as a Chrome app (PWA) by Chrome policy
        WebAppInstallForceList, with a desktop shortcut

    Per user (cashier):
      - Region Indonesia, regional format English (Indonesia) (en-ID), short date dd/MM/yyyy
      - Search box and Cortana button hidden on the taskbar
      - Farmora Tray installed with the release Setup.exe (skipped if already installed)

    Every step is independent: a failed step is reported at the end and the rest still run.
    Running the script again is safe.

.PARAMETER AppUrl
    The Farmora web app URL to install as a Chrome app.

.PARAMETER TimeZoneId
    Windows time zone id. Default "Singapore Standard Time" (UTC+8, WITA).
    Use "SE Asia Standard Time" for WIB (UTC+7) or "Tokyo Standard Time" for WIT (UTC+9).

.PARAMETER TraySetup
    Path to a Farmora Tray Setup.exe. Default: FarmoraTrayApp-win-<arch>-Setup.exe next to
    this script, else downloaded from the latest GitHub release.

.PARAMETER ChromeMsi
    Path to a Chrome Enterprise MSI. Default: googlechromestandaloneenterprise[64].msi next
    to this script, else downloaded from Google.

.PARAMETER PreferChromeDownload
    Download the newest Chrome MSI first and use the bundled one only when the download
    fails. The setup wizard (installer\FarmoraSetup.iss) passes this, because its bundled
    copy is only as new as the wizard build.

.NOTES
    The setup wizard runs this script twice: once elevated with -MachinePart, then as the
    user who started the wizard with -UserPart, which reads the admin results and writes
    the summary the wizard shows.

.EXAMPLE
    .\Setup-ClientPC.ps1
.EXAMPLE
    .\Setup-ClientPC.ps1 -AppUrl https://farmora.customer.example -SkipChrome
#>
[CmdletBinding()]
param(
    [string]$AppUrl = 'https://prima.harten.id',
    [string]$TimeZoneId = 'Singapore Standard Time',
    [string]$TraySetup,
    [string]$ChromeMsi,
    [switch]$SkipTray,
    [switch]$SkipChrome,
    [switch]$SkipPwa,
    [switch]$SkipDrivers,
    [switch]$SkipTime,
    [switch]$SkipRegion,
    [switch]$SkipTaskbar,
    [switch]$PreferChromeDownload,

    # Internal: the elevated half of the script, and its result file.
    [switch]$MachinePart,
    [string]$ResultFile,
    # Internal (setup wizard): the per-user half, when the wizard already ran -MachinePart.
    [switch]$UserPart,
    [string]$AdminResultFile,
    [string]$SummaryFile,
    # Internal (setup wizard): how the -MachinePart run ended, for the summary when it left no results.
    [string]$AdminNote
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest is very slow with the progress bar in Windows PowerShell
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$TrayRepo = 'nano-devs/farmora-tray'
$IndonesiaGeoId = 111
$CortanaPackage = 'Microsoft.549981C3F5F10'

$script:Results = New-Object System.Collections.Generic.List[object]

function Invoke-Step {
    param([string]$Name, [scriptblock]$Action)
    Write-Host ""
    Write-Host "==> $Name" -ForegroundColor Cyan
    try {
        $detail = & $Action
        if ($null -eq $detail) { $detail = '' }
        $detail = ($detail | Out-String).Trim()
        $script:Results.Add([pscustomobject]@{ Step = $Name; Status = 'OK'; Detail = $detail })
        Write-Host "    OK $detail" -ForegroundColor Green
    }
    catch {
        $msg = $_.Exception.Message
        $script:Results.Add([pscustomobject]@{ Step = $Name; Status = 'FAILED'; Detail = $msg })
        Write-Host "    FAILED: $msg" -ForegroundColor Red
    }
}

function Add-Skipped {
    param([string]$Name, [string]$Why)
    $script:Results.Add([pscustomobject]@{ Step = $Name; Status = 'SKIPPED'; Detail = $Why })
}

function Set-RegValue {
    param([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord')
    # New-Item -Force on an existing key would wipe its values, so only create it when missing.
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
}

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-OsArch {
    $arch = $env:PROCESSOR_ARCHITEW6432
    if (-not $arch) { $arch = $env:PROCESSOR_ARCHITECTURE }
    switch ($arch) {
        'AMD64' { 'x64' }
        'x86'   { 'x86' }
        default { $arch }   # ARM64: not supported by Farmora Tray
    }
}

function Get-SystemChrome {
    foreach ($p in @("$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
                     "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe")) {
        if ($p -and (Test-Path $p)) { return $p }
    }
    return $null
}

function Save-Download {
    param([string]$Url, [string]$OutFile)
    Write-Host "    Downloading $Url"
    Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing
    return $OutFile
}

# ---------------------------------------------------------------------------
# Machine-wide steps (elevated)
# ---------------------------------------------------------------------------
function Invoke-MachineSteps {
    if ($SkipTime) { Add-Skipped "Time zone and clock" "-SkipTime" }
    else {
    Invoke-Step "Time zone $TimeZoneId" {
        Set-TimeZone -Id $TimeZoneId
        # Location-based automatic time zone would undo this, so turn it off.
        Set-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Services\tzautoupdate' 'Start' 4
        $tz = Get-TimeZone
        "$($tz.Id) ($($tz.DisplayName))"
    }

    Invoke-Step "Automatic time sync" {
        Set-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters' 'Type' 'NTP' 'String'
        Set-Service -Name w32time -StartupType Automatic
        if ((Get-Service w32time).Status -ne 'Running') { Start-Service w32time }
        # w32tm writes failures to stderr; with 'Stop' Windows PowerShell would throw on them.
        $ErrorActionPreference = 'Continue'
        $out = & w32tm /resync /force 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) { "sync service on; resync failed now (no internet?), Windows retries later: $($out.Trim())" }
        else { "clock synced, now $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" }
    }
    }

    if ($SkipTaskbar) { Add-Skipped "Turn off Cortana, hide taskbar search" "-SkipTaskbar" }
    else {
    Invoke-Step "Turn off Cortana, hide taskbar search" {
        Set-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search' 'AllowCortana' 0
        # Windows 11: hide search on the taskbar by policy (0 = hidden) so updates cannot bring it back.
        Set-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search' 'SearchOnTaskbarMode' 0
        $removed = @()
        $pkgs = @(Get-AppxPackage -AllUsers -Name $CortanaPackage -ErrorAction SilentlyContinue)
        foreach ($p in $pkgs) {
            Remove-AppxPackage -Package $p.PackageFullName -AllUsers
            $removed += $p.PackageFullName
        }
        $prov = @(Get-AppxProvisionedPackage -Online | Where-Object { $_.DisplayName -eq $CortanaPackage })
        foreach ($p in $prov) { Remove-AppxProvisionedPackage -Online -PackageName $p.PackageName | Out-Null }
        if ($removed.Count -gt 0 -or $prov.Count -gt 0) { "policies set, Cortana app removed" }
        else { "policies set (Cortana app not installed)" }
    }
    }

    $driverDir = Join-Path $PSScriptRoot 'drivers'
    if ($SkipDrivers) { Add-Skipped "Printer drivers" "-SkipDrivers" }
    elseif (-not (Test-Path $driverDir)) { Add-Skipped "Printer drivers" "no drivers folder next to the script" }
    else {
        $osArch = Get-OsArch
        $items = @(Get-ChildItem $driverDir | Sort-Object Name)
        if ($items.Count -eq 0) { Add-Skipped "Printer drivers" "drivers folder is empty" }

        # Each entry in drivers\ is one driver: a folder (unzipped package) or a vendor installer file.
        foreach ($item in $items) {
            if ($item.PSIsContainer) {
                $allInfs = @(Get-ChildItem $item.FullName -Recurse -File -Filter *.inf)
                # Driver packages often carry 32- and 64-bit drivers side by side. Keep the .inf files
                # this Windows can use: their model sections are decorated NTamd64 (64-bit) or
                # NTx86 / undecorated (32-bit).
                $infs = @($allInfs | Where-Object {
                    $text = Get-Content $_.FullName -Raw -ErrorAction SilentlyContinue
                    if ($osArch -eq 'x64') { $text -match '(?i)NTamd64' }
                    else { ($text -match '(?i)NTx86') -or ($text -notmatch '(?i)NT(amd64|arm64|ia64)') }
                })
                if ($infs.Count -gt 0) {
                    Invoke-Step "Printer driver $($item.Name)" {
                        # Adds the driver to the Windows driver store and installs it on a plugged-in
                        # printer. A printer plugged in later picks it up by itself.
                        $ErrorActionPreference = 'Continue'
                        $added = @()
                        foreach ($inf in $infs) {
                            $out = & pnputil.exe /add-driver $inf.FullName /install 2>&1 | Out-String
                            $code = $LASTEXITCODE
                            # 259: already in the store, nothing new. 3010: added, restart needed.
                            if (@(0, 259, 3010) -notcontains $code) {
                                $why = ($out -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 2) -join ' '
                                throw "pnputil failed on $($inf.Name) (exit code $code): $why"
                            }
                            $state = switch ($code) { 259 { 'already installed' } 3010 { 'added, restart needed' } default { 'added' } }
                            $added += "$($inf.Name) $state"
                        }
                        "$osArch driver: $($added -join ', ')"
                    }
                    continue
                }

                # No usable .inf: fall back to the package's own installer.
                $exes = @(Get-ChildItem $item.FullName -Recurse -File | Where-Object { @('.exe', '.msi') -contains $_.Extension.ToLowerInvariant() })
                $setups = @($exes | Where-Object { $_.BaseName -match '(?i)^setup' })
                if ($osArch -eq 'x64' -and @($setups | Where-Object { $_.BaseName -match '64' }).Count -gt 0) { $setups = @($setups | Where-Object { $_.BaseName -match '64' }) }
                if ($osArch -eq 'x86') { $setups = @($setups | Where-Object { $_.BaseName -notmatch '64' }) }
                if ($setups.Count -eq 1) { $installer = $setups[0] }
                elseif ($exes.Count -eq 1) { $installer = $exes[0] }
                else {
                    $why = if ($allInfs.Count -gt 0) { "its .inf files are not for $osArch Windows" } elseif ($exes.Count -eq 0) { "no .inf, .exe or .msi inside" } else { "several installers inside, run the right one by hand" }
                    $script:Results.Add([pscustomobject]@{ Step = "Printer driver $($item.Name)"; Status = 'FAILED'; Detail = $why })
                    continue
                }
            }
            elseif (@('.exe', '.msi') -contains $item.Extension.ToLowerInvariant()) { $installer = $item }
            else { continue }

            Invoke-Step "Printer driver $($item.Name)" {
                # Vendor installers have no common silent switch: open it and wait for it.
                $rel = $installer.FullName.Substring($driverDir.Length).TrimStart('\')
                Write-Host "    Opening $rel. Finish the installer window to continue." -ForegroundColor Yellow
                if ($installer.Extension -ieq '.msi') {
                    $p = Start-Process msiexec.exe -ArgumentList @('/i', "`"$($installer.FullName)`"") -Wait -PassThru
                }
                else {
                    $p = Start-Process $installer.FullName -WorkingDirectory $installer.DirectoryName -Wait -PassThru
                }
                if (@(0, 1641, 3010) -notcontains $p.ExitCode) { throw "installer exit code $($p.ExitCode) (cancelled or failed?)" }
                "installer $rel finished"
            }
        }
    }

    if ($SkipChrome) { Add-Skipped "Install / update Google Chrome" "-SkipChrome" }
    else {
        Invoke-Step "Install / update Google Chrome" {
            $before = $null
            $exe = Get-SystemChrome
            if ($exe) { $before = (Get-Item $exe).VersionInfo.ProductVersion }

            $is64 = [Environment]::Is64BitOperatingSystem
            $msiName = if ($is64) { 'googlechromestandaloneenterprise64.msi' } else { 'googlechromestandaloneenterprise.msi' }
            $msiUrl = "https://dl.google.com/dl/chrome/install/$msiName"
            $msi = $ChromeMsi
            if (-not $msi) {
                $local = Join-Path $PSScriptRoot $msiName
                if ($PreferChromeDownload -or -not (Test-Path $local)) {
                    try { $msi = Save-Download $msiUrl (Join-Path $env:TEMP $msiName) }
                    catch {
                        if (-not (Test-Path $local)) { throw }
                        Write-Host "    Download failed ($($_.Exception.Message)); using the bundled MSI." -ForegroundColor Yellow
                        $msi = $local
                    }
                }
                else { $msi = $local }
            }

            # A running Chrome only switches to the new version after a restart; close it now.
            Get-Process chrome -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 2

            $p = Start-Process msiexec.exe -ArgumentList @('/i', "`"$msi`"", '/qn', '/norestart') -Wait -PassThru
            if (@(0, 1641, 3010) -notcontains $p.ExitCode) { throw "msiexec exit code $($p.ExitCode)" }

            $exe = Get-SystemChrome
            if (-not $exe) { throw "Chrome not found after install" }
            $after = (Get-Item $exe).VersionInfo.ProductVersion
            if (-not $before) { "installed $after" }
            elseif ($before -eq $after) { "already up to date ($after)" }
            else { "$before -> $after" }
        }
    }

    if ($SkipPwa) { Add-Skipped "Chrome app $AppUrl" "-SkipPwa" }
    else {
        Invoke-Step "Chrome app $AppUrl" {
            $key = 'HKLM:\SOFTWARE\Policies\Google\Chrome\WebAppInstallForceList'
            if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }

            $entry = [ordered]@{
                url                      = $AppUrl
                default_launch_container = 'window'
                create_desktop_shortcut  = $true
            } | ConvertTo-Json -Compress

            # Reuse this URL's entry if there is one; keep any other apps already in the list.
            $norm = $AppUrl.TrimEnd('/').ToLowerInvariant()
            $props = @()
            $item = Get-ItemProperty $key -ErrorAction SilentlyContinue
            if ($item) { $props = @($item.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' }) }
            $name = $null
            foreach ($p in $props) {
                try { $u = ([string]((ConvertFrom-Json $p.Value).url)).TrimEnd('/').ToLowerInvariant() } catch { continue }
                if ($u -eq $norm) { $name = $p.Name; break }
            }
            if (-not $name) {
                $used = @($props | ForEach-Object { $_.Name })
                $i = 1
                while ($used -contains "$i") { $i++ }
                $name = "$i"
            }
            Set-RegValue $key $name $entry 'String'
            "policy set; Chrome installs it on next start (check chrome://policy and chrome://apps)"
        }
    }
}

if ($MachinePart) {
    $adminLog = Join-Path $env:TEMP ("farmora-setup-admin-{0:yyyyMMdd-HHmmss}.log" -f (Get-Date))
    try { Start-Transcript -Path $adminLog | Out-Null } catch { }
    try { Invoke-MachineSteps }
    catch {
        # Steps catch their own errors; this is an error between steps. Report it instead of
        # leaving no results, so the summary says what stopped the admin steps.
        $script:Results.Add([pscustomobject]@{ Step = 'Admin steps'; Status = 'FAILED'
            Detail = "stopped early at line $($_.InvocationInfo.ScriptLineNumber): $($_.Exception.Message) (log: $adminLog)" })
    }
    finally {
        # -InputObject with an array keeps a one-step list a JSON array (piping would unwrap it).
        # Use ToArray(): ConvertTo-Json -InputObject @($list) throws "Argument types do not match".
        if ($ResultFile) { ConvertTo-Json -InputObject $script:Results.ToArray() -Depth 3 | Set-Content -Path $ResultFile -Encoding UTF8 }
        try { Stop-Transcript | Out-Null } catch { }
    }
    exit 0
}

# ---------------------------------------------------------------------------
# Per-user part (run as the cashier)
# ---------------------------------------------------------------------------
if (-not $UserPart -and (Test-Admin)) {
    Write-Host ""
    Write-Host "This window is running as administrator." -ForegroundColor Yellow
    Write-Host "Close it and run Setup-ClientPC.cmd by double-clicking it, signed in as the cashier." -ForegroundColor Yellow
    Write-Host "Region, taskbar and Farmora Tray are per-user settings and must be set as the cashier;" -ForegroundColor Yellow
    Write-Host "the script asks for admin rights itself for the rest." -ForegroundColor Yellow
    exit 1
}

$logFile = Join-Path $env:TEMP ("farmora-setup-{0:yyyyMMdd-HHmmss}.log" -f (Get-Date))
try { Start-Transcript -Path $logFile | Out-Null } catch { }

Write-Host "Farmora client PC setup" -ForegroundColor White
Write-Host "  Windows user : $env:USERDOMAIN\$env:USERNAME  (must be the cashier account)"
Write-Host "  Computer     : $env:COMPUTERNAME"
Write-Host "  Farmora URL  : $AppUrl"
if (-not $SkipChrome) { Write-Host "  Chrome will be closed while it updates." -ForegroundColor Yellow }

# 1. Machine-wide steps: already run by the setup wizard, or in an elevated copy of this script.
function Add-AdminResults([string]$Path) {
    if (-not (Test-Path $Path)) { return $false }
    try {
        # Assign first: Windows PowerShell's ConvertFrom-Json emits a JSON array as ONE object,
        # so @(... | ConvertFrom-Json) would wrap the whole list as a single result.
        $adminResults = Get-Content $Path -Raw | ConvertFrom-Json
        foreach ($r in $adminResults) { $script:Results.Add($r) }
        Remove-Item $Path -ErrorAction SilentlyContinue
    }
    catch {
        $script:Results.Add([pscustomobject]@{ Step = 'Admin steps'; Status = 'FAILED'
            Detail = "the admin steps ran, but their results could not be read: $($_.Exception.Message)" })
    }
    return $true
}

if ($UserPart) {
    if ($AdminResultFile -and -not (Add-AdminResults $AdminResultFile)) {
        $how = if ($AdminNote) { " ($AdminNote)" } else { '' }
        $script:Results.Add([pscustomobject]@{ Step = 'Admin steps'; Status = 'FAILED'
            Detail = "the admin steps ended without results$how. Their log is farmora-setup-admin-*.log in the admin account's %TEMP%." })
    }
}
else {
Write-Host ""
Write-Host "==> Admin steps (time zone, Cortana and search, printer drivers, Chrome, Chrome app). Approve the Windows prompt." -ForegroundColor Cyan
$resultFile = Join-Path $env:TEMP ("farmora-setup-admin-{0}.json" -f [guid]::NewGuid())
$argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-MachinePart',
             '-ResultFile', "`"$resultFile`"", '-AppUrl', "`"$AppUrl`"", '-TimeZoneId', "`"$TimeZoneId`"")
if ($ChromeMsi)  { $argList += @('-ChromeMsi', "`"$((Resolve-Path $ChromeMsi).Path)`"") }
if ($SkipChrome) { $argList += '-SkipChrome' }
if ($SkipPwa)    { $argList += '-SkipPwa' }
if ($SkipDrivers) { $argList += '-SkipDrivers' }
if ($SkipTime)    { $argList += '-SkipTime' }
if ($SkipTaskbar) { $argList += '-SkipTaskbar' }
try {
    Start-Process powershell.exe -ArgumentList $argList -Verb RunAs -Wait
    if (-not (Add-AdminResults $resultFile)) {
        $script:Results.Add([pscustomobject]@{ Step = 'Admin steps'; Status = 'FAILED'; Detail = 'the admin window ended without results' })
    }
}
catch {
    $script:Results.Add([pscustomobject]@{ Step = 'Admin steps'; Status = 'FAILED'; Detail = "not run: $($_.Exception.Message) (UAC prompt declined?)" })
}
}

# 2. Region.
if ($SkipRegion) { Add-Skipped "Region Indonesia, format English (Indonesia)" "-SkipRegion" }
else {
Invoke-Step "Region Indonesia, format English (Indonesia)" {
    Set-WinHomeLocation -GeoId $IndonesiaGeoId
    # English (Indonesia): English day and month names with Indonesian conventions.
    Set-Culture -CultureInfo 'en-ID'
    # Pin the short date so it is dd/MM/yyyy whatever this Windows version's en-ID default is.
    Set-ItemProperty -Path 'HKCU:\Control Panel\International' -Name 'sShortDate' -Value 'dd/MM/yyyy'
    $shortDate = (Get-ItemProperty 'HKCU:\Control Panel\International').sShortDate
    "home location $((Get-WinHomeLocation).HomeLocation), format $((Get-Culture).Name), short date $shortDate (applies after sign-out)"
}
}

# 3. Taskbar: search box and Cortana button.
if ($SkipTaskbar) { Add-Skipped "Hide taskbar search box and Cortana button" "-SkipTaskbar" }
else {
Invoke-Step "Hide taskbar search box and Cortana button" {
    Set-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' 'SearchboxTaskbarMode' 0
    Set-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'ShowCortanaButton' 0
    Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 3
    if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
    "Explorer restarted"
}
}

# 4. Farmora Tray.
$trayExe = Join-Path $env:LOCALAPPDATA 'FarmoraTrayApp\current\FarmoraTray.exe'
$trayConfig = Join-Path $env:LOCALAPPDATA 'FarmoraTray\config.json'

function Get-TrayHealth {
    $port = 9123
    if (Test-Path $trayConfig) {
        try { $c = Get-Content $trayConfig -Raw | ConvertFrom-Json; if ($c.port) { $port = [int]$c.port } } catch { }
    }
    try { Invoke-RestMethod "http://127.0.0.1:$port/health" -TimeoutSec 2 } catch { $null }
}

function Wait-TrayHealth([int]$Seconds) {
    for ($i = 0; $i -lt $Seconds; $i++) {
        $h = Get-TrayHealth
        if ($h) { return $h }
        Start-Sleep -Seconds 1
    }
    return $null
}

if ($SkipTray) { Add-Skipped "Farmora Tray" "-SkipTray" }
else {
    Invoke-Step "Farmora Tray" {
        $note = ''
        if (Test-Path $trayExe) {
            $note = 'already installed (it updates itself)'
            if (-not (Get-TrayHealth)) { Start-Process $trayExe }
        }
        else {
            $arch = Get-OsArch
            if (@('x64', 'x86') -notcontains $arch) { throw "unsupported CPU architecture $arch" }
            $setupName = "FarmoraTrayApp-win-$arch-Setup.exe"
            $setup = $TraySetup
            if (-not $setup) {
                $local = Join-Path $PSScriptRoot $setupName
                if (Test-Path $local) { $setup = $local }
                else { $setup = Save-Download "https://github.com/$TrayRepo/releases/latest/download/$setupName" (Join-Path $env:TEMP $setupName) }
            }
            $p = Start-Process $setup -ArgumentList '--silent' -Wait -PassThru
            if ($p.ExitCode -ne 0) { throw "Setup.exe exit code $($p.ExitCode)" }
            if (-not (Test-Path $trayExe)) { throw "Setup finished but $trayExe is missing" }
            $note = "installed $setupName"
        }

        $h = Wait-TrayHealth 20
        if (-not $h -and (Test-Path $trayExe)) {
            Start-Process $trayExe
            $h = Wait-TrayHealth 20
        }
        if (-not $h) { throw "$note, but /health does not answer" }
        "$note; running version $($h.version)"
    }
}

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
# Plain-text summary too, for the setup wizard's results page.
$summary = New-Object System.Collections.Generic.List[string]
Write-Host ""
Write-Host "================ Summary ================" -ForegroundColor White
foreach ($r in $script:Results) {
    $color = switch ($r.Status) { 'OK' { 'Green' } 'SKIPPED' { 'DarkGray' } default { 'Red' } }
    $line = "{0,-8} {1}" -f $r.Status, $r.Step
    Write-Host $line -ForegroundColor $color
    $summary.Add($line)
    if ($r.Detail) {
        Write-Host "         $($r.Detail)" -ForegroundColor DarkGray
        $summary.Add("         $($r.Detail)")
    }
}

if (Test-Path $trayConfig) {
    try {
        $key = (Get-Content $trayConfig -Raw | ConvertFrom-Json).apiKey
        if ($key) {
            Set-Clipboard -Value $key
            Write-Host ""
            Write-Host "Farmora Tray API key (copied to clipboard): $key" -ForegroundColor White
            Write-Host "Paste it into Farmora's printer settings on this PC."
            $summary.Add("")
            $summary.Add("Farmora Tray API key (copied to the clipboard): $key")
            $summary.Add("Paste it into Farmora's printer settings on this PC.")
        }
    }
    catch { }
}

$failed = @($script:Results | Where-Object { $_.Status -eq 'FAILED' }).Count
$rerun = if ($UserPart) { 'run the setup again' } else { 'run the script again' }
if ($failed -gt 0) { $closing = "$failed step(s) failed. Fix them and $rerun; finished steps are skipped or redone safely." }
else { $closing = "All done. Next: open Chrome once so it installs the Farmora app, then continue with printer setup." }
Write-Host ""
Write-Host $closing -ForegroundColor $(if ($failed -gt 0) { 'Red' } else { 'Green' })
Write-Host "Log: $logFile"
$summary.Add("")
$summary.Add($closing)
$summary.Add("Log: $logFile")
if ($SummaryFile) { $summary | Set-Content -Path $SummaryFile -Encoding UTF8 }
try { Stop-Transcript | Out-Null } catch { }
if ($failed -gt 0) { exit 2 }
