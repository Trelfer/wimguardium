<#
wimguardium-software.ps1 -- first-logon software stage for unattended Windows builds served by
WIMguardium: drivers, runtimes, your own software, then your provisioning packages.

Runs from the answer file's FirstLogon commands (WIMguardium inserts the call ahead of the
answer file's own first-logon commands, so it finishes before them, the final restart
included). It never fails the build and never restarts the machine: every step logs and moves
on. Everything is installed for all users. Its last step registers a startup task that runs
the update rounds (-Updates) from the build's final restart on.

  -DriverTools        drivers from the hardware makers, lightweight and independent tools only:
                      1. the model's OEM driver pack, if the manufacturer publishes one
                      2. the OEM's business update CLI where it supports the model, which the
                         update rounds then run: Dell Command Update, HP Image Assistant, Lenovo
                         updates (LSUClient, plus Lenovo System Update on Think models)
                      3. a board/vendor tool (wimguardium-software.json) where no business CLI
                         supports the model: GIGABYTE @BIOS, MSI Live Update, ASUS DriverHub and
                         more. These cannot update unattended, so they are only installed, for
                         someone to run (the log says so)
                      4. the chip vendors' driver tools (wimguardium-software.json): Intel Driver
                         & Support Assistant, the ZenitH-AT NVIDIA updater (current display driver,
                         silent, driver only), AMD Software
                      Where CONSUMER_APPS is on and the maker's companion app covers the same job,
                      the overlapping tool above is skipped in its favour. Off by default; without
                      it, drivers come from Windows Update and the update rounds alone.
  -ConsumerApps       the maker's companion app for the brand, apart from the driver tools above
                      and installed for the user to run (wimguardium-software.json): Dell
                      SupportAssist, HP Support Assistant, Lenovo Vantage, MyASUS, ASUS Armoury
                      Crate, MSI Center, Razer Synapse, Acer Care Center, dynabook Support Utility,
                      the NVIDIA App. Off by default.
  -Runtimes           5. runtimes still supported by their makers: Visual C++ 2015 and later,
                         every supported .NET (Desktop x64 + x86, ASP.NET Core), .NET Framework
                         3.5, and every Java LTS Eclipse Temurin ships (JRE). Off: no runtimes.
  -Software           6. your software: C:\Windows\Setup\Software\software.txt (winget, Store
                         and download lines) and any installers dropped next to it
  (always)            7. winget upgrade --all
                      8. the Windows license: activation, and a notice at every sign-in while
                         Windows isn't activated (e.g. Pro on a device sold with Home)
                      9. the startup task for the update rounds
  -Provisioning      10. your provisioning packages: C:\Windows\Setup\Provisioning\*.ppkg, the
                         Entra enrollment package first (then the join is confirmed), the rest
                         in name order; each is deleted once applied (they carry tokens or keys)
  -Include NAME       install these wimguardium-software.json entries whatever the hardware (testing)

Run by the startup and sign-in tasks it registers, not by hand:
  -Updates            one update round (SYSTEM, at startup): the OEM's business tool, then
                      everything Microsoft Update offers, optional updates included; restarts for
                      the next round while nobody is signed in, and removes its task when done
  -License            checks the license again (SYSTEM, at startup); removes the notice once activated
  -Notice             re-shows Windows' own activation notification (SYSTEM, at every sign-in)

Built on other projects, downloaded at run time and not part of this one:
  OSD module (OSDCloud), David Segura / Recast Software, GPL-3.0  https://github.com/OSDeploy/OSD
  LSUClient, jantari, MIT                                         https://github.com/jantari/LSUClient
  nvidia-update (NVIDIA driver), ZenitH-AT, MIT                   https://github.com/ZenitH-AT/nvidia-update
  Get-MSStoreInstaller (Store download links), HJA, MIT           https://www.powershellgallery.com/packages/Get-MSStoreInstaller
Support checks follow OEMScout (consigcody94, MIT, https://github.com/consigcody94/OEMScout).

Logs: C:\ProgramData\Build\Software.log, Updates.log, License.log
#>
[CmdletBinding()]
param(
    [switch]$DriverTools,
    [switch]$ConsumerApps,
    [switch]$Runtimes,
    [switch]$Software,
    [switch]$Provisioning,
    [string[]]$Include = @(),
    [switch]$Updates,
    [switch]$License,
    [switch]$Notice
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
# ---------------------------------------------------------------- Windows license
# The active Windows license, and the edition the firmware's built-in key is for ("Core" is
# Home): Pro installed on a device bought with Home has no license until it's given one.
function Get-WindowsLicense {
    $p = @(Get-CimInstance -ClassName SoftwareLicensingProduct -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' and PartialProductKey is not null" -ErrorAction SilentlyContinue)
    $oem = "$((Get-CimInstance -ClassName SoftwareLicensingService -ErrorAction SilentlyContinue).OA3xOriginalProductKeyDescription)"
    $edition = "$((Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').EditionID)"
    [pscustomobject]@{
        Known        = $p.Count -gt 0
        Activated    = [bool]($p | Where-Object { $_.LicenseStatus -eq 1 })
        Edition      = $edition
        Firmware     = $oem
        HomeFirmware = $oem -match '\bCore' -and $edition -notmatch '^Core'
    }
}
$LogDir = 'C:\ProgramData\Build'
$Mode = if ($Updates) { 'Updates' } elseif ($License -or $Notice) { 'License' } else { 'Software' }
# Each mode has its own log and work folder: the startup tasks run side by side.
$Work = Join-Path $env:windir "Temp\wimguardium-$($Mode.ToLower())"
$SoftDir = Join-Path $env:windir 'Setup\Software'
$ProvDir = Join-Path $env:windir 'Setup\Provisioning'
New-Item -Path $LogDir, $Work -ItemType Directory -Force | Out-Null
Start-Transcript -Path (Join-Path $LogDir "$Mode.log") -Append | Out-Null
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

function Step([string]$Message) { Write-Host "[$(Get-Date -Format HH:mm:ss)] $Message" -ForegroundColor Cyan }
function Done([string]$Message = 'Software stage finished.') {
    Remove-Item -Path $Work -Recurse -Force -ErrorAction SilentlyContinue
    Step $Message; Stop-Transcript | Out-Null; exit 0
}

# Define one function from a script file in the global scope, without running the rest
# of the file (OSD helper scripts and Get-MSStoreInstaller execute code at load time).
# Files are read as UTF-8 (PowerShell 5.1 misreads UTF-8 files without a BOM).
function Import-FunctionFrom([string]$Path, [string]$Name) {
    $errs = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8), [ref]$null, [ref]$errs)
    $def = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name }, $true) | Select-Object -First 1
    if (-not $def) { return $false }
    . ([scriptblock]::Create(($def.Extent.Text -replace '^\s*function\s+', 'function global:')))
    return $true
}
# Same, for a function anywhere in the OSD module (found by name, so a moved file still works).
function Import-OsdFunction([string]$Name) {
    if (Get-Command $Name -ErrorAction SilentlyContinue) { return $true }
    $hit = Get-ChildItem -Path (Get-Module OSD).ModuleBase -Recurse -Include *.ps1, *.psm1 -File -ErrorAction SilentlyContinue |
        Select-String -Pattern "^\s*function\s+$([regex]::Escape($Name))\b" -List | Select-Object -First 1
    if ($hit -and (Import-FunctionFrom $hit.Path $Name)) { return $true }
    Step "OSD function $Name not found in this OSD release"; return $false
}

function Get-File([string]$Url, [string]$OutFile, [string]$Referer) {
    $h = @{ 'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' }
    if ($Referer) { $h['Referer'] = $Referer }
    # Servers have bad moments (a 503 from Microsoft's Office CDN in testing): 3 tries.
    for ($t = 1; ; $t++) {
        try { Invoke-WebRequest -Uri $Url -OutFile $OutFile -Headers $h -UseBasicParsing -TimeoutSec 900 -ErrorAction Stop; return }
        catch { if ($t -ge 3) { throw }; Step "  $($_.Exception.Message) Trying again ($($t + 1) of 3)"; Start-Sleep -Seconds 30 }
    }
}
# Download that continues a partial file (HTTP Range) instead of starting over. Throws when
# the server refuses (e.g. 403 from an expired link) or the transfer stops short.
function Save-Resumable([string]$Url, [string]$OutFile) {
    $have = if (Test-Path -LiteralPath $OutFile) { (Get-Item -LiteralPath $OutFile).Length } else { [long]0 }
    $rq = [Net.HttpWebRequest]::Create($Url)
    $rq.UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'; $rq.Timeout = 60000; $rq.ReadWriteTimeout = 120000
    if ($have) { $rq.AddRange([long]$have) }
    try { $rs = $rq.GetResponse() }
    catch [Net.WebException] {
        if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 416) { return }   # already complete
        throw
    }
    try {
        $append = $have -and [int]$rs.StatusCode -eq 206
        $total = if ($append -and $rs.Headers['Content-Range'] -match '/(\d+)$') { [long]$Matches[1] } elseif ($rs.ContentLength -ge 0) { $rs.ContentLength } else { -1 }
        $out = New-Object IO.FileStream($OutFile, $(if ($append) { [IO.FileMode]::Append } else { [IO.FileMode]::Create }), [IO.FileAccess]::Write)
        try { $rs.GetResponseStream().CopyTo($out, 1MB) } finally { $out.Close() }
    }
    finally { $rs.Close() }
    $now = (Get-Item -LiteralPath $OutFile).Length
    if ($total -ge 0 -and $now -ne $total) { throw "stopped at $now of $total bytes" }
}
# PowerShell Gallery calls have no time limit of their own, so one stalled request (seen in
# testing) would hold the build forever. Each runs as a background job, stopped after $Minutes
# and tried again, up to $Tries times; throws the last error when every try failed.
function Invoke-Gallery([string]$What, [scriptblock]$Command, [object[]]$Arguments = @(), [int]$Minutes = 10, [int]$Tries = 3) {
    $err = $null
    for ($t = 1; $t -le $Tries; $t++) {
        $job = Start-Job -ScriptBlock $Command -ArgumentList $Arguments
        if (Wait-Job $job -Timeout ($Minutes * 60)) {
            try { Receive-Job $job -ErrorAction Stop | Out-Null; Remove-Job $job -Force; return }
            catch { $err = $_.Exception.Message }
        }
        else { Stop-Job $job; $err = "no answer within $Minutes minutes" }
        Remove-Job $job -Force -ErrorAction SilentlyContinue
        if ($t -lt $Tries) { Step "  $What`: $err; trying again ($($t + 1) of $Tries)" }
    }
    throw $err
}
# Authenticode: valid, and (when given) signed by the expected publisher.
function Test-Signed([string]$File, [string]$Signer) {
    $s = Get-AuthenticodeSignature -FilePath $File
    if ($s.Status -ne 'Valid') { Step "  signature of $(Split-Path $File -Leaf): $($s.Status)"; return $false }
    if ($Signer -and $s.SignerCertificate.Subject -notmatch $Signer) { Step "  $(Split-Path $File -Leaf) is signed by $($s.SignerCertificate.Subject), expected $Signer"; return $false }
    return $true
}
# Runs an installer and waits, at most $Minutes: one that waits on a hidden prompt is
# stopped (with its child processes) so the build carries on.
function Invoke-Installer([string]$File, [string]$Arguments, [int]$Minutes = 30, [int[]]$OkCodes = @()) {
    Step "  running $(Split-Path $File -Leaf) $Arguments"
    $sp = @{ FilePath = $File; PassThru = $true }
    if ($Arguments) { $sp.ArgumentList = $Arguments }
    $p = Start-Process @sp
    $null = $p.Handle   # keeps the exit code readable once it ends (PowerShell 5.1)
    if (-not $p.WaitForExit($Minutes * 60000)) {
        & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null
        Step "  still running after $Minutes minutes (probably waiting for input); stopped it"
        return $false
    }
    $code = $p.ExitCode
    $ok = $code -in (@(0, 3010, 1641) + $OkCodes)
    Step "  exit code $code$(if ($code -in 3010, 1641) { ' (restart needed; it happens at the end of the build)' })"
    return $ok
}

# ---------------------------------------------------------------- winget
$script:WingetShown = $false
$script:NoWinget = $false
# winget.exe of the newest registered App Installer. Looked up for every install: the Store
# updates App Installer in the background after the first sign-in, which moves winget.exe
# to a new folder (and cancels an install that is running at that moment).
function Find-Winget {
    $pkg = Get-AppxPackage -Name Microsoft.DesktopAppInstaller -ErrorAction SilentlyContinue | Sort-Object Version -Descending | Select-Object -First 1
    $exe = if ($pkg) { Join-Path $pkg.InstallLocation 'winget.exe' }
    if ($exe -and (Test-Path $exe)) { return $exe }
}
# A Windows without App Installer at all (LTSC, Tiny11 Core): winget from Microsoft's own
# installer for it, Repair-WinGetPackageManager (Microsoft.WinGet.Client module), at most 15
# minutes. https://learn.microsoft.com/windows/package-manager/winget/#install-winget-on-windows-sandbox
function Install-WingetClient {
    Step 'App Installer is not part of this Windows; installing winget with Microsoft.WinGet.Client'
    $job = Start-Job -ScriptBlock {
        $ProgressPreference = 'SilentlyContinue'
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Install-PackageProvider -Name NuGet -Force | Out-Null
        Install-Module -Name Microsoft.WinGet.Client -Repository PSGallery -Force -Scope AllUsers -AllowClobber | Out-Null
        Import-Module Microsoft.WinGet.Client
        Repair-WinGetPackageManager -AllUsers | Out-Null
    }
    if (Wait-Job $job -Timeout 900) { Receive-Job $job -ErrorAction SilentlyContinue 2>&1 | ForEach-Object { Step "  $_" } }
    else { Step '  still running after 15 minutes; stopped it' }
    Remove-Job $job -Force -ErrorAction SilentlyContinue
}
function Get-Winget {
    if ($script:NoWinget) { return $null }
    $family = 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe'
    $wg = $null
    # On a fresh install the Store registers App Installer some time after the first
    # sign-in; register it now (Microsoft's documented fix) and wait briefly. A Windows that
    # doesn't have App Installer at all says so when asked to register it.
    $absent = $false
    for ($i = 0; $i -lt 12; $i++) {
        $wg = Find-Winget; if ($wg) { break }
        if ($i -eq 0) {
            try { Add-AppxPackage -RegisterByFamilyName -MainPackage $family -ErrorAction Stop }
            catch { if ($_.Exception.Message -match 'could not find|0x80073CF1') { $absent = $true; break } }
        }
        Start-Sleep -Seconds 10
    }
    if (-not $wg -and $absent) { Install-WingetClient; $wg = Find-Winget }
    if (-not $wg) {
        Step "winget is not available on this device$(if ($absent) { '; its items use their other sources' })"
        if ($absent) { $script:NoWinget = $true }
    }
    elseif (-not $script:WingetShown) { Step "winget $(& $wg --version)"; $script:WingetShown = $true }
    return $wg
}
# One winget run, at most $Minutes (an installer waiting on a hidden prompt is stopped with
# its child processes). Returns the exit code; $null when winget could not be started, -1
# when it was stopped.
function Invoke-Winget([string[]]$Arguments, [int]$Minutes = 45) {
    $wg = Get-Winget; if (-not $wg) { return $null }
    # Quote arguments with spaces or quotes (Start-Process joins them as they are).
    $line = ($Arguments | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
    $out = Join-Path $Work ('winget-' + [guid]::NewGuid().ToString('N') + '.txt')
    try { $p = Start-Process -FilePath $wg -ArgumentList $line -NoNewWindow -PassThru -RedirectStandardOutput $out -ErrorAction Stop }
    catch { Step "  winget could not run: $($_.Exception.Message)"; return $null }
    $null = $p.Handle   # keeps the exit code readable once it ends (PowerShell 5.1)
    $done = $p.WaitForExit($Minutes * 60000)
    if (-not $done) { & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null; [void]$p.WaitForExit(30000) }
    # Keep winget's messages in the log, without its spinner and progress bars
    # (block characters, and the same when misread as code page 437).
    $bars = '[{0}{1}]|{2}{3}' -f [char]0x2588, [char]0x2592, [char]0x393, [char]0xFB
    if (Test-Path $out) {
        Get-Content -Path $out -Encoding UTF8 | ForEach-Object { $_ -split "`r" } | ForEach-Object { $_.Trim() } |
            Where-Object { $_ -and $_ -notmatch '^[-\\|/]$' -and $_ -notmatch $bars } | Out-Host
        Remove-Item -Path $out -Force -ErrorAction SilentlyContinue
    }
    if (-not $done) { Step "  still running after $Minutes minutes (probably waiting for input); stopped it"; return -1 }   # failed, not retried
    return $p.ExitCode
}
# $Override: your installer switches in place of the package's silent ones. $Architecture /
# $InstallerType: pick one of the package's installers. $Force: install even when winget
# counts the package as installed (e.g. the x86 build next to the x64 one).
function Install-Winget([string]$Id, [string]$Override, [string]$Architecture, [string]$InstallerType, [switch]$Force) {
    $common = @('install', '--id', $Id, '--exact', '--source', 'winget', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    if ($Override) { $common += @('--override', $Override) }
    if ($Architecture) { $common += @('--architecture', $Architecture) }
    if ($InstallerType) { $common += @('--installer-type', $InstallerType) }
    if ($Force) { $common += '--force' }
    Step "  winget install $Id$(if ($Architecture) { " ($Architecture)" }) (all users)$(if ($Override) { " with switches: $Override" })"
    $code = $null
    for ($try = 1; $try -le 2; $try++) {
        $code = Invoke-Winget ($common + @('--scope', 'machine'))
        # The package declares no machine-scope installer: retry with the package's default.
        if ($code -eq -1978335216) { Step '  no machine-scope installer declared; using the package default'; $code = Invoke-Winget $common }
        # Not started, or cancelled (E_ABORT) because App Installer was updating: once more.
        if ($try -eq 1 -and -not $script:NoWinget -and ($null -eq $code -or $code -eq -2147467260)) { Step '  winget was interrupted (App Installer updating?); trying again'; Start-Sleep -Seconds 20; continue }
        break
    }
    if ($null -eq $code) { Step '  winget did not run'; return $false }
    $ok = $code -in 0, -1978335189, -1978335135, -1978334967   # ok, no newer version, already installed, restart needed
    Step ("  winget exit code 0x{0:X8}" -f $code)
    return $ok
}

# ---------------------------------------------------------------- Microsoft Store
# Installer-based Store apps: the Store's own package manifest gives the vendor's current
# installer link and silent switches. MSIX apps: Get-MSStoreInstaller gets the package and
# framework files straight from Microsoft's Store delivery service (rg-adguard as fallback),
# and they are provisioned for all users (current and future accounts).
function Install-StoreApp([string]$Id, [string]$Signer) {
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
    try { $prod = Invoke-RestMethod -Uri "https://storeedgefd.dsx.mp.microsoft.com/v9.0/products/$($Id)?market=US&locale=en-us&deviceFamily=Windows.Desktop" -TimeoutSec 60 -ErrorAction Stop }
    catch { Step "  Store product $Id not found ($($_.Exception.Message))"; return $false }
    if (-not $prod.Payload.Skus[0].FulfillmentData) {
        try {
            $man = Invoke-RestMethod -Uri "https://storeedgefd.dsx.mp.microsoft.com/v9.0/packageManifests/$Id" -TimeoutSec 60 -ErrorAction Stop
            $ins = @($man.Data.Versions[0].Installers | Where-Object { $_.Architecture -in $arch, 'x86', 'neutral' })
            $pick = @($ins | Where-Object { $_.InstallerLocale -match '^en' }) + $ins | Select-Object -First 1
            if (-not $pick) { Step "  no $arch installer for Store product $Id"; return $false }
            $file = Join-Path $Work ([IO.Path]::GetFileName(([uri]$pick.InstallerUrl).AbsolutePath))
            Step "  Store installer: $($pick.InstallerUrl)"
            Get-File $pick.InstallerUrl $file
            if (-not (Test-Signed $file $Signer)) { return $false }
            return (Invoke-Installer $file $pick.InstallerSwitches.Silent)
        }
        catch { Step "  Store installer failed: $($_.Exception.Message)"; return $false }
    }
    # MSIX / APPX
    $files = @(Get-StorePackageFiles $Id $arch)
    if (-not $files) { return $false }
    $main = @($files | Where-Object { -not $_.Framework })
    $deps = @($files | Where-Object { $_.Framework })
    if ($main.Count -ne 1) { Step "  could not tell the app package from its frameworks ($($main.Count) candidates)"; return $false }
    foreach ($f in $files) {
        $path = Join-Path $Work $f.FileName
        $got = $false; $why = 'no link answered'
        # Store links are signed and expire, so a slow download can outlive its link (HTTP 403).
        # Then ask the Store for fresh links to the same file and continue where it stopped.
        for ($try = 1; $try -le 4 -and -not $got; $try++) {
            if ($try -gt 1) {
                Step "  $($f.FileName): download stopped ($why); fresh links from the Store, try $try of 4"
                $fresh = @(Get-StorePackageFiles $Id $arch | Where-Object { $_.Name -eq $f.Name }) | Select-Object -First 1
                if ($fresh) {
                    # The Store can answer with another version between calls: start that file anew.
                    if ($fresh.FileName -ne $f.FileName) {
                        Step "  the Store now offers $($fresh.FileName) instead; downloading that"
                        Get-ChildItem -Path "$path.*.part" -ErrorAction SilentlyContinue | Remove-Item -Force
                        $f.FileName = $fresh.FileName; $f.Version = $fresh.Version
                        $path = Join-Path $Work $f.FileName
                    }
                    $f.Urls = $fresh.Urls
                }
            }
            # Each file has two links: the package itself and a small metadata cabinet. App
            # packages are zip files, so keep the download that starts with "PK". Each link's
            # partial download is kept apart (by host), so a resume never mixes the two.
            foreach ($u in $f.Urls) {
                $part = "$path.$(([uri]$u).Host).part"
                try { Save-Resumable $u $part }
                catch { $why = $_.Exception.Message; continue }
                $fs = [IO.File]::OpenRead($part); $b = New-Object byte[] 2; [void]$fs.Read($b, 0, 2); $fs.Close()
                if ($b[0] -eq 0x50 -and $b[1] -eq 0x4B) { Move-Item -LiteralPath $part -Destination $path -Force; $got = $true; break }
                Remove-Item -LiteralPath $part -Force
            }
        }
        Get-ChildItem -Path "$path.*.part" -ErrorAction SilentlyContinue | Remove-Item -Force
        if (-not $got) { Step "  could not download $($f.FileName) ($why)"; return $false }
        $f | Add-Member -NotePropertyName Path -NotePropertyValue $path -Force
    }
    try {
        Step "  provisioning $($main[0].FileName) for all users ($($deps.Count) framework package(s))"
        # Windows checks each package's signature itself; Store packages carry no license
        # file here, so -SkipLicense (works for free apps).
        $prov = @{ Online = $true; PackagePath = $main[0].Path; SkipLicense = $true; ErrorAction = 'Stop' }
        if ($deps) { $prov.DependencyPackagePath = @($deps | ForEach-Object Path) }
        Add-AppxProvisionedPackage @prov | Out-Null
        $name = ($main[0].FileName -split '_')[0]
        $p = Get-AppxProvisionedPackage -Online | Where-Object DisplayName -eq $name | Select-Object -First 1
        if ($p) { Step "  provisioned for all users: $($p.DisplayName) $($p.Version)" } else { Step "  $name is not in the provisioned package list" }
        return [bool]$p
    }
    catch { Step "  provisioning failed: $($_.Exception.Message)"; return $false }
}
# The newest app bundle plus the newest of each framework, for this architecture.
# Encrypted packages (.eappx, .emsixbundle...) install only through the Store and are skipped.
function Get-StorePackageFiles([string]$Id, [string]$Arch) {
    $list = @()
    try {
        if (-not (Get-Command Get-StoreURLS -ErrorAction SilentlyContinue)) {
            Invoke-Gallery 'Get-MSStoreInstaller' { param($p) Save-Script -Name Get-MSStoreInstaller -Path $p -Repository PSGallery -Force -ErrorAction Stop } $Work
            foreach ($fn in 'Get-CookieXML', 'Get-WUIDReqXML', 'Get-FE3FileXML', 'Get-StoreURLS') { [void](Import-FunctionFrom (Join-Path $Work 'Get-MSStoreInstaller.ps1') $fn) }
        }
        $list = @(Get-StoreURLS -ProductNumber $Id -Architecture $Arch | Where-Object { $_.FileName } | ForEach-Object { [pscustomobject]@{ FileName = $_.FileName; Urls = @($_.URLS) } })
        Step "  Microsoft Store delivery: $($list.Count) file(s)"
    }
    catch { Step "  Microsoft Store delivery lookup failed: $($_.Exception.Message)" }
    if (-not $list) {
        try {
            $r = Invoke-WebRequest -Uri 'https://store.rg-adguard.net/api/GetFiles' -Method Post -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop `
                -Body @{ type = 'ProductId'; url = $Id; ring = 'RP'; lang = 'en-US' }
            $list = @([regex]::Matches($r.Content, '<a href="(?<u>[^"]+)"[^>]*>(?<n>[^<]+)</a>') | ForEach-Object { [pscustomobject]@{ FileName = $_.Groups['n'].Value; Urls = @([System.Net.WebUtility]::HtmlDecode($_.Groups['u'].Value)) } })
            Step "  rg-adguard: $($list.Count) file(s)"
        }
        catch { Step "  rg-adguard lookup failed: $($_.Exception.Message)" }
    }
    # Name_Version_Arch_ResourceId_PublisherId[_guid].ext
    $parsed = foreach ($f in $list) {
        if ($f.FileName -notmatch '^(?<name>[^_]+)_(?<ver>[\d.]+)_(?<arch>[^_]+)_[^_]*_[^_.]+(_[0-9a-f-]{36})?\.(?<ext>\w+)$') { continue }
        $m = $Matches.Clone()
        if ($m.ext -match '^e') { continue }
        if ($m.arch -notin $Arch, 'neutral') { continue }
        # The real package's link carries the file's GUID; try it first.
        $guid = if ($f.FileName -match '_([0-9a-f-]{36})\.\w+$') { $Matches[1] }
        $urls = @($f.Urls | Sort-Object { -not ($guid -and $_ -match [regex]::Escape($guid)) })
        [pscustomobject]@{ Name = $m.name; Version = [version]$m.ver; FileName = $f.FileName; Urls = $urls
                           Framework = ($m.name -like 'Microsoft.*' -and $m.ext -match '^(appx|msix)$') }
    }
    $parsed | Group-Object Name | ForEach-Object { $_.Group | Sort-Object Version -Descending | Select-Object -First 1 }
}

# ---------------------------------------------------------------- vendor pages / links
function Install-FromWeb($Source) {
    try {
        $url = $Source.url
        if ($Source.page) {
            $html = (Invoke-WebRequest -Uri $Source.page -UseBasicParsing -TimeoutSec 60 -Headers @{ 'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' } -ErrorAction Stop).Content
            $m = [regex]::Match($html, $Source.pattern)
            if (-not $m.Success) { Step "  no current download link on $($Source.page)"; return $false }
            $url = $m.Value
        }
        Step "  downloading $url"
        $file = Join-Path $Work ([IO.Path]::GetFileName(([uri]$url).AbsolutePath))
        Get-File $url $file $Source.referer
        # An archive: unpack it and run the named installer from inside (e.g. MSI Live Update).
        if ($Source.extract) {
            $xd = Join-Path $Work ('x_' + [IO.Path]::GetFileNameWithoutExtension($file))
            Remove-Item -Path $xd -Recurse -Force -ErrorAction SilentlyContinue
            Expand-Archive -Path $file -DestinationPath $xd -Force -ErrorAction Stop
            $inner = Get-ChildItem -Path $xd -Recurse -File -Filter $Source.extract | Select-Object -First 1
            if (-not $inner) { Step "  $($Source.extract) is not in the archive"; return $false }
            $file = $inner.FullName
        }
        if (-not (Test-Signed $file $Source.signer)) { return $false }
        $okCodes = if ($Source.okCodes) { @([int[]]$Source.okCodes) } else { @() }
        return (Invoke-Installer $file $Source.args -OkCodes $okCodes)
    }
    catch { Step "  download failed: $($_.Exception.Message)"; return $false }
}

# A PowerShell script from another project (not part of this one), downloaded and run once,
# then deleted. Used for the NVIDIA driver (ZenitH-AT/nvidia-update): it finds and installs the
# current display driver silently. It extracts the driver package with 7-Zip, so when none is
# present one is staged for the run and removed after (archiver: 7zip). No optional-components.cfg
# is written next to it, so only the display driver installs -- not the NVIDIA App or overlay.
function Install-FromScript($Source) {
    $file = $null; $added7z = $false
    try {
        if ($Source.archiver -eq '7zip') {
            if (Get-ItemProperty -Path 'HKLM:\SOFTWARE\7-Zip' -Name Path -ErrorAction SilentlyContinue) { Step '  7-Zip is present; using it to extract the driver' }
            else {
                Step '  staging 7-Zip to extract the driver (removed again afterwards)'
                $added7z = Install-Winget '7zip.7zip'
                if (-not $added7z) { Step '  7-Zip could not be staged; the driver cannot be extracted'; return $false }
            }
        }
        $file = Join-Path $Work ([IO.Path]::GetFileName(([uri]$Source.script).AbsolutePath))
        Step "  downloading $($Source.script)"
        Get-File $Source.script $file
        $log = Join-Path $LogDir 'Nvidia.log'
        $okCodes = if ($Source.okCodes) { @([int[]]$Source.okCodes) } else { @() }
        return (Invoke-Installer 'powershell.exe' "-NoProfile -ExecutionPolicy Bypass -File `"$file`" $($Source.args) -LogFilePath `"$log`"" -Minutes 40 -OkCodes $okCodes)
    }
    catch { Step "  script run failed: $($_.Exception.Message)"; return $false }
    finally {
        if ($file -and (Test-Path $file)) { Remove-Item -Path $file -Force -ErrorAction SilentlyContinue }
        if ($added7z) { Step '  removing the staged 7-Zip'; [void](Invoke-Winget @('uninstall', '--id', '7zip.7zip', '--exact', '--silent', '--accept-source-agreements', '--disable-interactivity')) }
    }
}

# A Windows optional feature (e.g. NetFx3, whose files come from Windows Update).
function Enable-Feature([string]$Name) {
    try {
        $f = Get-WindowsOptionalFeature -Online -FeatureName $Name -ErrorAction Stop
        if ($f.State -eq 'Enabled') { Step "  Windows feature $Name already on"; return $true }
        Step "  turning on Windows feature $Name"
        Enable-WindowsOptionalFeature -Online -FeatureName $Name -All -NoRestart -ErrorAction Stop | Out-Null
        return $true
    }
    catch { Step "  Windows feature $Name failed: $($_.Exception.Message)"; return $false }
}

# One wimguardium-software.json entry: its sources in order until one installs.
function Install-Tool($Tool) {
    Step "$($Tool.name)"
    foreach ($s in $Tool.sources) {
        $ok = if ($s.winget) { Install-Winget $s.winget -InstallerType $s.installerType }
              elseif ($s.store) { Step "  Microsoft Store product $($s.store)"; Install-StoreApp $s.store $s.signer }
              elseif ($s.feature) { Enable-Feature $s.feature }
              elseif ($s.script) { Install-FromScript $s }
              elseif ($s.page -or $s.url) { Install-FromWeb $s }
        if ($ok) { Step "  $($Tool.name) installed"; return $true }
    }
    Step "  $($Tool.name) could not be installed from any source"; return $false
}

# When CONSUMER_APPS installs the maker's companion app and it covers the same job as a driver
# tool, the driver tool is skipped. Returns the apps entry named by the tool's supersededByApp
# field, but only when CONSUMER_APPS is on and that app matches this hardware; otherwise $null.
function Get-SupersedingApp($Tool) {
    if (-not ($ConsumerApps -and $Tool.supersededByApp -and $tools.apps)) { return $null }
    @($tools.apps | Where-Object { $_.name -eq $Tool.supersededByApp -and (Test-Match $_.match) }) | Select-Object -First 1
}

# ---------------------------------------------------------------- runtimes
# .NET: every release channel from Microsoft's own release catalog, so new versions are
# picked up without changes here. Only channels their makers still support (support phase
# active or maintenance). x64 Desktop and ASP.NET Core runtimes come from winget first; the
# catalog's own links (SHA-512 published) are the fallback, and the only source for the x86
# Desktop runtime (32-bit apps).
function Get-DotNetFile($Release, [string]$Part, [string]$Rid) {
    $Release.$Part.files | Where-Object { $_.rid -eq $Rid -and $_.name -like '*.exe' } | Select-Object -First 1
}
function Install-DotNetFile($File, [string]$Label) {
    if (-not $File) { Step "  no $Label installer in Microsoft's catalog"; return $false }
    try {
        $path = Join-Path $Work $File.name
        Step "  $Label from Microsoft's .NET catalog"
        Get-File $File.url $path
        $h = (Get-FileHash -Path $path -Algorithm SHA512).Hash
        if ($h -ne $File.hash.ToUpper()) { Step "  $($File.name): SHA-512 does not match Microsoft's catalog; not installing"; return $false }
        if (-not (Test-Signed $path 'Microsoft Corporation')) { return $false }
        return (Invoke-Installer $path '/install /quiet /norestart')
    }
    catch { Step "  $Label download failed: $($_.Exception.Message)"; return $false }
}
function Install-DotNet {
    try { $idx = Invoke-RestMethod -Uri 'https://builds.dotnet.microsoft.com/dotnet/release-metadata/releases-index.json' -TimeoutSec 60 -ErrorAction Stop }
    catch { Step ".NET: Microsoft's release catalog is not reachable ($($_.Exception.Message))"; return }
    $arm = $env:PROCESSOR_ARCHITECTURE -eq 'ARM64'
    $chans = @($idx.'releases-index' | Where-Object { $_.'support-phase' -in 'active', 'maintenance' } | Sort-Object { [version]$_.'channel-version' })
    Step ".NET: $(($chans | ForEach-Object { "$($_.'channel-version') ($($_.'support-phase'))" }) -join ', ')"
    foreach ($c in $chans) {
        $v = $c.'channel-version'
        $suffix = if ($v -match '^(\d+)\.0$') { $Matches[1] } else { $v -replace '\.', '_' }   # 10.0 -> 10, 3.1 -> 3_1
        $rel = $null
        try {
            $cat = Invoke-RestMethod -Uri $c.'releases.json' -TimeoutSec 60 -ErrorAction Stop
            $rel = $cat.releases | Where-Object { $_.'release-version' -eq $cat.'latest-release' } | Select-Object -First 1
        }
        catch { Step "  .NET $($v): release details not reachable ($($_.Exception.Message))" }
        $native = if ($arm) { 'win-arm64' } else { 'win-x64' }
        Step ".NET $v Desktop Runtime ($native)"
        if (-not (Install-Winget "Microsoft.DotNet.DesktopRuntime.$suffix")) { [void](Install-DotNetFile (Get-DotNetFile $rel 'windowsdesktop' $native) ".NET $v Desktop Runtime") }
        Step ".NET $v Desktop Runtime (win-x86, for 32-bit apps)"
        if (-not (Install-Winget "Microsoft.DotNet.DesktopRuntime.$suffix" -Architecture x86 -Force)) { [void](Install-DotNetFile (Get-DotNetFile $rel 'windowsdesktop' 'win-x86') ".NET $v Desktop Runtime x86") }
        Step ".NET $v ASP.NET Core Runtime ($native)"
        if (-not (Install-Winget "Microsoft.DotNet.AspNetCore.$suffix")) { [void](Install-DotNetFile (Get-DotNetFile $rel 'aspnetcore-runtime' $native) ".NET $v ASP.NET Core Runtime") }
    }
}
# Java: an Eclipse Temurin JRE for every LTS release Adoptium currently ships (its API
# names them, so a new LTS is picked up on its own), oldest first. winget first; Adoptium's
# version-agnostic installer link is the fallback.
function Install-Java {
    try { $info = Invoke-RestMethod -Uri 'https://api.adoptium.net/v3/info/available_releases' -TimeoutSec 60 -ErrorAction Stop }
    catch { Step "Java: Adoptium's release list is not reachable ($($_.Exception.Message))"; return }
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'aarch64' } else { 'x64' }
    $lts = @($info.available_lts_releases | ForEach-Object { [int]$_ } | Sort-Object)
    Step "Java (Eclipse Temurin JRE): LTS releases $($lts -join ', ')"
    foreach ($n in $lts) {
        Step "Eclipse Temurin JRE $n"
        if (Install-Winget "EclipseAdoptium.Temurin.$n.JRE") { continue }
        try {
            $path = Join-Path $Work "temurin-$n-jre.msi"
            $url = "https://api.adoptium.net/v3/installer/latest/$n/ga/windows/$arch/jre/hotspot/normal/eclipse"
            Step "  downloading $url"
            Get-File $url $path
            if (Test-Signed $path 'Eclipse') { [void](Invoke-Installer 'msiexec.exe' "/i `"$path`" /qn /norestart") }
        }
        catch { Step "  Temurin JRE $n download failed: $($_.Exception.Message)" }
    }
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $jv = cmd.exe /c 'java -version 2>&1' | Select-Object -First 1
    if ($jv) { Step "Java on the PATH: $jv" }
}
function Install-Runtimes {
    $arm = $env:PROCESSOR_ARCHITECTURE -eq 'ARM64'
    Step 'Runtimes: the versions their makers still support'
    # Fixed entries (Visual C++, .NET Framework 3.5) from wimguardium-software.json
    foreach ($t in @($tools.runtimes | Where-Object { $arm -or -not $_.arm64 })) { [void](Install-Tool $t) }
    Install-DotNet
    Install-Java
}

# ---------------------------------------------------------------- your software
# Silent switches for an EXE installer, from the installer technology it was built with
# (its marker text in the first part of the file). $null: unknown, or it can't install for
# all users; the log says which, and a software.txt line can give the switches.
function Get-SilentSwitches([string]$File) {
    $fs = [IO.File]::OpenRead($File)
    try { $n = [Math]::Min($fs.Length, 32MB); $buf = New-Object byte[] $n; [void]$fs.Read($buf, 0, $n) } finally { $fs.Close() }
    $t = [Text.Encoding]::GetEncoding(28591).GetString($buf)   # Latin-1: one char per byte
    $kinds = @(
        @{ Name = 'WiX Burn bundle';    Mark = '.wixburn';            Switches = '/quiet /norestart' }
        @{ Name = 'Inno Setup';         Mark = 'Inno Setup';          Switches = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- /ALLUSERS' }
        @{ Name = 'NSIS';               Mark = 'Nullsoft';            Switches = '/S' }
        @{ Name = 'Advanced Installer'; Mark = 'Advanced Installer';  Switches = '/exenoui /qn /norestart' }
        @{ Name = 'InstallShield';      Mark = 'InstallShield';       Switches = '/s /v"/qn /norestart"' }
        @{ Name = 'Squirrel';           Mark = 'SquirrelSetup';       Switches = $null; Why = 'installs for one user only' }
    )
    foreach ($k in $kinds) {
        if ($t.Contains($k.Mark)) {
            if ($k.Switches) { Step "  $($k.Name) installer: $($k.Switches)" } else { Step "  $($k.Name) installer, which $($k.Why); skipped" }
            return $k.Switches
        }
    }
    Step "  installer type not recognised; skipped. Add a line '$(Split-Path $File -Leaf) | <silent switches>' to software.txt"
    return $null
}
# A local installer file. $Signed: refuse files without a valid signature (downloads).
function Install-File([string]$Path, [string]$Switches, [bool]$Signed) {
    $name = Split-Path $Path -Leaf
    $ext = [IO.Path]::GetExtension($Path).ToLower()
    if ($ext -in '.exe', '.msi') {
        $sig = Get-AuthenticodeSignature -FilePath $Path
        if ($sig.Status -eq 'Valid') { Step "  signed by $($sig.SignerCertificate.GetNameInfo('SimpleName', $false))" }
        elseif ($Signed) { Step "  $name has no valid signature ($($sig.Status)); not installing a download that is unsigned. Download it yourself and drop it in the software folder to install it anyway"; return $false }
        else { Step "  warning: $name has no valid signature ($($sig.Status)); installing because you placed it in the software folder" }
    }
    switch ($ext) {
        '.msi' {
            $a = "/i `"$Path`" /qn /norestart ALLUSERS=1 /L*v `"$LogDir\msi-$([IO.Path]::GetFileNameWithoutExtension($Path)).log`""
            $mst = [IO.Path]::ChangeExtension($Path, '.mst')
            if (-not $Switches -and (Test-Path $mst)) { $a += " TRANSFORMS=`"$mst`"" }
            if ($Switches) { $a += " $Switches" }
            return (Invoke-Installer 'msiexec.exe' $a -OkCodes 1638)   # 1638: this or a newer version is installed
        }
        '.exe' {
            if (-not $Switches) { $Switches = Get-SilentSwitches $Path }
            if (-not $Switches) { return $false }
            return (Invoke-Installer $Path $Switches)
        }
        '.xml' { return (Install-Office $Path) }
        # Scripts (a vendor's install script, for example) run as written; its arguments follow "|".
        '.ps1' { return (Invoke-Installer "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe" "-NoProfile -ExecutionPolicy Bypass -File `"$Path`" $Switches".TrimEnd()) }
        { $_ -in '.bat', '.cmd' } { $c = "`"$Path`" $Switches".TrimEnd(); return (Invoke-Installer "$env:windir\System32\cmd.exe" "/d /c `"$c`"") }
        { $_ -in '.msix', '.msixbundle', '.appx', '.appxbundle' } {
            try {
                Step "  provisioning $name for all users"
                Add-AppxProvisionedPackage -Online -PackagePath $Path -SkipLicense -ErrorAction Stop | Out-Null
                return $true
            }
            catch { Step "  provisioning failed: $($_.Exception.Message)"; return $false }
        }
        default { Step "  $name is not an installer this stage runs (msi, exe, msix, appx, Office configuration xml, ps1, bat, cmd)"; return $false }
    }
}
# Microsoft 365 Apps / Office: a configuration file (Office Deployment Tool XML, from Microsoft's
# Office Customization Tool at config.office.com or written by hand), used unchanged by the
# Office Deployment Tool's setup.exe, downloaded every build from Microsoft's Office CDN
# (always the current one) and checked to be signed by Microsoft. The tool itself judges the
# file; when it fails, its exit code and logs are kept with the build log. Office comes from
# wherever the file says (by default Microsoft's CDN).
$OfficeSetupUrl = 'https://officecdn.microsoft.com/pr/wsus/setup.exe'
# An Office configuration file: its root element is <Configuration> (or, if it isn't valid XML,
# it contains one, so the tool reports the problem rather than the file being passed over).
function Test-OfficeXml([string]$Path) {
    try { $d = New-Object System.Xml.XmlDocument; $d.Load($Path); return ($d.DocumentElement.get_Name() -ceq 'Configuration') }
    catch { return ((Get-Content -LiteralPath $Path -Raw -ErrorAction SilentlyContinue) -match '<Configuration') }
}
function Install-Office([string]$Path) {
    $name = Split-Path $Path -Leaf
    if (-not (Test-OfficeXml $Path)) { Step "  $name is not an Office configuration file (root element <Configuration>)"; return $false }
    if (-not $online) { Step '  skipped: no internet connection'; return $false }
    $dir = Join-Path $Work 'office'
    New-Item -Path $dir -ItemType Directory -Force | Out-Null
    $setup = Join-Path $dir 'setup.exe'
    try { Get-File $OfficeSetupUrl $setup }
    catch { Step "  could not download the Office Deployment Tool: $($_.Exception.Message)"; return $false }
    if (-not (Test-Signed $setup '^CN=Microsoft Corporation,')) { return $false }
    Step "  Office Deployment Tool $((Get-Item $setup).VersionInfo.FileVersion), signed by Microsoft"
    $xml = Join-Path $dir $name
    Copy-Item -LiteralPath $Path -Destination $xml -Force
    $start = Get-Date
    $ok = Invoke-Installer $setup "/configure `"$xml`"" -Minutes 120
    $c2r = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -ErrorAction SilentlyContinue
    if ($c2r -and $c2r.VersionToReport) { Step "  Office $($c2r.VersionToReport) ($($c2r.Platform)): $($c2r.ProductReleaseIds)" }
    elseif ($ok) { Step '  setup ended without an Office installation'; $ok = $false }
    if (-not $ok) {
        # The tool's own logs (it writes them to the SYSTEM account's temp folder) say why.
        $keep = Join-Path $LogDir 'Office'
        $logs = @(Get-ChildItem -Path "$env:SystemRoot\Temp" -Filter '*.log' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -ge $start })
        if ($logs) {
            New-Item -Path $keep -ItemType Directory -Force | Out-Null
            $logs | Copy-Item -Destination $keep -Force -ErrorAction SilentlyContinue
            Step "  the Office Deployment Tool's logs are in $keep ($($logs.Count) file(s)); check the configuration file at config.office.com (Import)"
        }
        else { Step "  the Office Deployment Tool left no log; check the configuration file at config.office.com (Import)" }
    }
    return $ok
}
# A download link: saved under the name the server gives (or the link's), checked, installed.
function Install-Link([string]$Url, [string]$Switches) {
    try {
        $tmp = Join-Path $Work ('dl-' + [guid]::NewGuid().ToString('N'))
        $r = Invoke-WebRequest -Uri $Url -OutFile $tmp -PassThru -UseBasicParsing -TimeoutSec 1800 -Headers @{ 'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' } -ErrorAction Stop
        $name = $null
        $cd = "$($r.Headers['Content-Disposition'])"
        if ($cd -match 'filename\*?=(?:UTF-8'''')?"?([^";]+)"?') { $name = [uri]::UnescapeDataString($Matches[1]) }
        if (-not $name) { $name = [IO.Path]::GetFileName($r.BaseResponse.ResponseUri.AbsolutePath) }
        $name = ($name -replace '[\\/:*?"<>|]', '_')
        if ([IO.Path]::GetExtension($name).ToLower() -notin '.exe', '.msi', '.msix', '.msixbundle', '.appx', '.appxbundle') {
            # No usable name: tell by content (MZ = exe, OLE = msi).
            $fs = [IO.File]::OpenRead($tmp); $b = New-Object byte[] 4; [void]$fs.Read($b, 0, 4); $fs.Close()
            $name = if ($b[0] -eq 0x4D -and $b[1] -eq 0x5A) { "download-$([IO.Path]::GetFileNameWithoutExtension($tmp)).exe" }
                    elseif ($b[0] -eq 0xD0 -and $b[1] -eq 0xCF -and $b[2] -eq 0x11 -and $b[3] -eq 0xE0) { "download-$([IO.Path]::GetFileNameWithoutExtension($tmp)).msi" }
            if (-not $name) { Step "  the download is not an installer this stage runs"; return $false }
        }
        $dir = Join-Path $Work ('dl-' + [guid]::NewGuid().ToString('N')); New-Item -Path $dir -ItemType Directory -Force | Out-Null
        $path = Join-Path $dir $name; Move-Item -Path $tmp -Destination $path -Force
        Step "  downloaded $name ($([Math]::Round((Get-Item $path).Length / 1MB, 1)) MB)"
        return (Install-File $path $Switches $true)
    }
    catch { Step "  download failed: $($_.Exception.Message)"; return $false }
}
# software.txt, top to bottom, then every installer in the folder the list did not name
# (in name order, so a 01-, 02- prefix sets the order).
function Install-YourSoftware {
    $list = Join-Path $SoftDir 'software.txt'
    $named = @{}; $active = 0
    $lines = if (Test-Path $list) { @(Get-Content -Path $list) } else { @() }
    foreach ($raw in $lines) {
        $line = ($raw -replace '(^|\s)#.*$', '').Trim()   # comments: whole lines, or after a space
        if (-not $line) { continue }
        $item = $line; $sw = $null
        $bar = $line.IndexOf('|')
        if ($bar -ge 0) { $item = $line.Substring(0, $bar).Trim(); $sw = $line.Substring($bar + 1).Trim() }
        $active++
        Step "Your software: $item"
        $ok = $false
        if ($item -match '^winget:(.+)$') { $ok = $online -and (Install-Winget $Matches[1].Trim() $sw) }
        elseif ($item -match '^store:(.+)$') { $ok = $online -and (Install-StoreApp $Matches[1].Trim() $null) }
        elseif ($item -match '^https?://') { $ok = $online -and (Install-Link $item $sw) }
        elseif ($item -match '^office:(.+)$') {
            $x = $Matches[1].Trim(); $named[$x.ToLower()] = $true
            $path = Join-Path $SoftDir $x
            if (Test-Path -LiteralPath $path -PathType Leaf) { $ok = Install-Office $path }
            else { Step "  $x is not in the software folder" }
        }
        else {
            $path = Join-Path $SoftDir $item
            $named[$item.ToLower()] = $true
            if (Test-Path -LiteralPath $path -PathType Leaf) { $ok = Install-File $path $sw $false }
            else { Step "  $item is not in the software folder" }
        }
        if (-not $online -and $item -match '^(winget:|store:|https?://)') { Step '  skipped: no internet connection' }
        Step "  $(if ($ok) { 'done' } else { 'not installed' })"
    }
    $files = @(Get-ChildItem -Path $SoftDir -File -ErrorAction SilentlyContinue |
        Where-Object { ($_.Extension -in '.exe', '.msi', '.msix', '.msixbundle', '.appx', '.appxbundle', '.ps1', '.bat', '.cmd' -or ($_.Extension -eq '.xml' -and (Test-OfficeXml $_.FullName))) -and -not $named[$_.Name.ToLower()] } |
        Sort-Object Name)
    foreach ($f in $files) {
        Step "Your software: $($f.Name)"
        $ok = Install-File $f.FullName $null $false
        Step "  $(if ($ok) { 'done' } else { 'not installed' })"
    }
    if (-not $active -and -not $files) { Step 'Your software: nothing in software.txt or the software folder' }
}

# Provisioning packages: applied as at runtime, without prompts, each with its own log next to
# the build log. The Entra enrollment package goes first and the join is confirmed before the
# rest (an RMM's package, for example) hands the device on. Each file is deleted once applied:
# packages carry an enrollment token or an install key.
$EnrollPackage = 'entra-enrollment.ppkg'
function Test-EntraJoined { [bool]((dsregcmd.exe /status) -match '^\s*AzureAdJoined\s*:\s*YES') }
function Install-ProvisioningPackages {
    $pkgs = @(Get-ChildItem -Path $ProvDir -Filter '*.ppkg' -File -ErrorAction SilentlyContinue |
        Sort-Object @{ Expression = { $_.Name -ne $EnrollPackage } }, Name)
    if (-not $pkgs) { Step 'Provisioning packages: none'; return }
    foreach ($p in $pkgs) {
        $enroll = $p.Name -eq $EnrollPackage
        Step "Provisioning package: $($p.Name)"
        if ($enroll -and (Test-EntraJoined)) { Step '  already joined to Entra ID; not applied' }
        else {
            $plog = Join-Path $LogDir "ppkg-$($p.BaseName)"
            try {
                Install-ProvisioningPackage -PackagePath $p.FullName -ForceInstall -QuietInstall -LogsDirectoryPath $plog -ErrorAction Stop | Out-Null
                Step '  applied'
                if ($enroll) {
                    $until = (Get-Date).AddMinutes(5)
                    while (-not (Test-EntraJoined) -and (Get-Date) -lt $until) { Start-Sleep -Seconds 10 }
                    if (Test-EntraJoined) { Step '  joined to Entra ID (Intune enrollment follows)' }
                    else { Step "  not joined to Entra ID after 5 minutes; see dsregcmd /status and $plog" }
                }
            }
            catch { Step "  applying failed: $($_.Exception.Message) (logs: $plog)" }
        }
        Remove-Item -LiteralPath $p.FullName -Force -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $ProvDir -Recurse -Force -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------- after the build: startup tasks
$UpdateTask = 'WIMguardium updates'
$LicenseTask = 'WIMguardium license check'
$NoticeTask = 'WIMguardium license notice'
$RearmTask = 'WIMguardium license rearm'
$UpdateKey = 'HKLM:\SOFTWARE\WIMguardium\Updates'
$MaxRounds = 6
# A scheduled task that runs this script with $Switches. It stays in C:\Windows\Setup\Scripts,
# where only administrators can change it.
function Register-StageTask([string]$Name, [string]$Switches, $Trigger, $Principal, [int]$Hours = 1) {
    $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Hours $Hours)
    # conhost --headless: no console window flashes up for the person signing in.
    $act = New-ScheduledTaskAction -Execute "$env:windir\System32\conhost.exe" -Argument "--headless `"$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe`" -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" $Switches"
    Register-ScheduledTask -TaskName $Name -Action $act -Trigger $Trigger -Principal $Principal -Settings $set -Force -ErrorAction Stop | Out-Null
}
# Every power-on. "At startup" alone misses most: with Fast Startup, shutting down hibernates
# Windows, and turning the device on resumes it. The kernel logs its event 27 (boot type) either
# way; a second start while the task runs is ignored.
function Get-StartupTrigger {
    $t = New-ScheduledTaskTrigger -AtStartup; $t.Delay = 'PT1M'; $t
    $e = New-CimInstance -CimClass (Get-CimClass -Namespace 'Root/Microsoft/Windows/TaskScheduler' -ClassName 'MSFT_TaskEventTrigger') -ClientOnly
    $e.Enabled = $true; $e.Delay = 'PT1M'
    $e.Subscription = '<QueryList><Query Id="0" Path="System"><Select Path="System">*[System[Provider[@Name=''Microsoft-Windows-Kernel-Boot''] and EventID=27]]</Select></Query></QueryList>'
    $e
}
function Get-SystemPrincipal { New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest }

# Activates Windows if it isn't. Returns whether it is now.
function Confirm-WindowsLicense {
    $lic = Get-WindowsLicense
    if (-not $lic.Activated) {
        Step 'Windows license: not activated yet; asking Microsoft'
        & "$env:windir\System32\cscript.exe" //nologo "$env:windir\System32\slmgr.vbs" /ato | Where-Object { $_ } | Out-Host
        $lic = Get-WindowsLicense
    }
    if ($lic.Activated) { Step "Windows license: activated ($($lic.Edition))"; return $true }
    Step "WARNING: Windows license: NOT ACTIVATED ($($lic.Edition) installed; built-in license: $(if ($lic.Firmware) { $lic.Firmware } else { 'none' }))"
    if ($lic.HomeFirmware) { Step 'WARNING:   this device was sold with Windows Home; it needs a Windows Pro license' }
    return $false
}
# Windows' own activation notification. The kernel publishes a licence-state signal
# (WNF_OLIC_OS_LICENSE_NON_GENUINE) after ~2.5 h of unactivated uptime; the Client Licensing
# service (ClipSVC) subscribes, runs Windows' own Activation Troubleshooter, and posts the
# native "Activation needed" toast. We publish the same signal so the notice appears at sign-in
# instead of hours later. ClipSVC runs the troubleshooter only once, then sets a throttle value
# in its registry key; Clear-LicenseThrottle resets it so Windows will show the notice again.
$WnfOsLicenceNonGenuine = [uint64]0x028f0222a3bc6875
$ClipSvcKey = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ClipSVC'

# ClipSVC's throttle value (ThrottleClipSVC) is writable only by ClipSVC's own service account
# and by TrustedInstaller, which owns the key. A task whose principal is the TrustedInstaller
# service runs with a token the key's permissions already allow, so it can reset the value
# without any change to the key's owner or permissions. (schtasks.exe, not the ScheduledTasks
# cmdlets: it sets a service-account principal without a password, which the cmdlets do not.)
function Clear-LicenseThrottle {
    $cmd = Join-Path $env:windir 'Temp\wg-rearm.cmd'
    Set-Content -Path $cmd -Value "reg add `"$ClipSvcKey`" /v ThrottleClipSVC /t REG_DWORD /d 0 /f" -Encoding Ascii
    try {
        & "$env:windir\System32\schtasks.exe" /Create /TN $RearmTask /TR $cmd /SC ONCE /ST 23:59 /RU 'NT SERVICE\TrustedInstaller' /RL HIGHEST /F 2>&1 | Out-Null
        & "$env:windir\System32\schtasks.exe" /Run /TN $RearmTask 2>&1 | Out-Null
        for ($i = 0; $i -lt 20; $i++) { Start-Sleep -Milliseconds 500; if ((Get-ScheduledTask -TaskName $RearmTask -ErrorAction SilentlyContinue).State -ne 'Running') { break } }
    }
    finally {
        & "$env:windir\System32\schtasks.exe" /Delete /TN $RearmTask /F 2>&1 | Out-Null
        Remove-Item -Path $cmd -Force -ErrorAction SilentlyContinue
    }
}
# Publishes the licence-state signal. Only SYSTEM may publish it, so this runs in the SYSTEM task.
# Returns the NTSTATUS (0 = success).
function Send-LicenseNotification {
    if (-not ([Management.Automation.PSTypeName]'WIMg.Wnf').Type) {
        Add-Type -Namespace WIMg -Name Wnf -MemberDefinition '[DllImport("ntdll.dll")] public static extern int NtUpdateWnfStateData(ref ulong name, System.IntPtr buffer, int length, System.IntPtr typeId, System.IntPtr scope, int matchingChangeStamp, int checkStamp);'
    }
    $n = $WnfOsLicenceNonGenuine
    return [WIMg.Wnf]::NtUpdateWnfStateData([ref]$n, [IntPtr]::Zero, 0, [IntPtr]::Zero, [IntPtr]::Zero, 0, 0)
}
# Re-arms and triggers Windows' own notification, then records what its troubleshooter decided.
function Show-NativeLicenseNotice {
    Step "Windows license: not activated; showing Windows' own activation notification"
    try {
        Clear-LicenseThrottle
        $hr = Send-LicenseNotification
        Step ('  licence signal published (status 0x{0:X8})' -f $hr)
        Start-Sleep -Seconds 8
        $ev = Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Client-Licensing-Platform/Admin'; Id = 176; StartTime = (Get-Date).AddMinutes(-2) } -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($ev) { Step "  Windows troubleshooter: $(($ev.Message -replace '\s+', ' ').Trim())" }
        else { Step '  Windows troubleshooter has not logged a result yet' }
    }
    catch { Step "  the activation notification could not be shown: $($_.Exception.Message)" }
}
function Register-LicenseNotice {
    try {
        Register-StageTask $LicenseTask '-License' (Get-StartupTrigger) (Get-SystemPrincipal)
        $t = New-ScheduledTaskTrigger -AtLogOn; $t.Delay = 'PT30S'
        Register-StageTask $NoticeTask '-Notice' $t (Get-SystemPrincipal)
        Step '  Windows'' activation notice is shown at every sign-in until it is activated'
    }
    catch { Step "  the sign-in notice could not be set up: $($_.Exception.Message)" }
}

function Test-SignedIn { [bool](Get-Process -Name explorer -ErrorAction SilentlyContinue) -or [bool](Get-CimInstance -ClassName Win32_ComputerSystem).UserName }
# Waits (at most 30 minutes) for installs by others to end before a restart: Windows Installer,
# and apps Intune is installing.
function Wait-OtherInstalls {
    $until = (Get-Date).AddMinutes(30); $said = $false
    while ((Get-Date) -lt $until) {
        $busy = $null
        try {
            $m = [Threading.Mutex]::OpenExisting('Global\_MSIExecute')
            try { if ($m.WaitOne(0)) { $m.ReleaseMutex() } else { $busy = 'Windows Installer' } } catch [Threading.AbandonedMutexException] { $m.ReleaseMutex() } finally { $m.Dispose() }
        }
        catch [Threading.WaitHandleCannotBeOpenedException] { }
        catch { $busy = 'Windows Installer' }
        $procs = @(Get-CimInstance -ClassName Win32_Process)
        $ime = @($procs | Where-Object { $_.Name -eq 'Microsoft.Management.Services.IntuneWindowsAgent.exe' } | ForEach-Object ProcessId)
        if ($ime -and ($procs | Where-Object { $_.ParentProcessId -in $ime -and $_.Name -ne 'conhost.exe' })) { $busy = 'Intune' }
        if (-not $busy) { return }
        if (-not $said) { Step "Waiting for an install by $busy to end before restarting"; $said = $true }
        Start-Sleep -Seconds 20
    }
}

# ---------------------------------------------------------------- Windows Update
# Everything Microsoft Update offers: updates, drivers, and the optional ones (optional drivers
# and preview updates). Not feature updates: the build already installs the current release.
# One at a time, so one that fails doesn't take others with it and the log shows each result.
# Repeats until nothing new is offered. Records in $State; returns $true when a restart is needed.
$MicrosoftUpdate = '7971f918-a847-4430-9279-4a52d1efe18d'
$FeatureUpdates = '3689bdc8-b205-4af4-8d4a-a63924c5e9d5'
function Install-WindowsUpdates($State) {
    $restart = $false; $tried = @{}
    $session = New-Object -ComObject Microsoft.Update.Session
    $session.ClientApplicationID = 'WIMguardium'
    $searcher = $session.CreateUpdateSearcher()
    try {
        [void](New-Object -ComObject Microsoft.Update.ServiceManager).AddService2($MicrosoftUpdate, 7, '')
        $searcher.ServerSelection = 3; $searcher.ServiceID = $MicrosoftUpdate
    }
    catch { Step "Windows Update: Microsoft Update not available ($($_.Exception.Message)); using the default service" }
    for ($pass = 1; $pass -le 5; $pass++) {
        $found = $null
        for ($try = 1; $try -le 3 -and -not $found; $try++) {
            try { $found = $searcher.Search("(IsInstalled=0 and IsHidden=0 and DeploymentAction='Installation') or (IsInstalled=0 and IsHidden=0 and DeploymentAction='OptionalInstallation')") }
            catch { Step "Windows Update: search failed ($($_.Exception.Message.Trim())), try $try of 3"; Start-Sleep -Seconds 60 }
        }
        if (-not $found) { $State.Failed += 'search'; break }
        $todo = @($found.Updates | Where-Object {
                $id = "$($_.Identity.UpdateID).$($_.Identity.RevisionNumber)"
                -not $tried[$id] -and $id -notin $State.Installed -and -not $_.InstallationBehavior.CanRequestUserInput -and
                -not @($_.Categories | Where-Object { $_.CategoryID -eq $FeatureUpdates })
            })
        Step "Windows Update: $($todo.Count) update(s) to install"
        if (-not $todo) { break }
        $n = 0
        foreach ($u in $todo) {
            $n++; $id = "$($u.Identity.UpdateID).$($u.Identity.RevisionNumber)"; $tried[$id] = $true
            try {
                if (-not $u.EulaAccepted) { $u.AcceptEula() }
                $one = New-Object -ComObject Microsoft.Update.UpdateColl; [void]$one.Add($u)
                if (-not $u.IsDownloaded) { $d = $session.CreateUpdateDownloader(); $d.Updates = $one; [void]$d.Download() }
                $i = $session.CreateUpdateInstaller(); $i.Updates = $one
                $r = $i.Install(); $one1 = $r.GetUpdateResult(0)
                $ok = $one1.ResultCode -in 2, 3
                if ($r.RebootRequired) { $restart = $true }
                $res = if ($ok) { "installed$(if ($r.RebootRequired) { ', restart needed' })" } else { 'FAILED 0x{0:X8}' -f $one1.HResult }
            }
            catch { $ok = $false; $res = "FAILED $($_.Exception.Message.Trim())" }
            if ($ok) { $State.Installed += $id } else { $State.Failed += $id }
            Step "  [$n/$($todo.Count)] $($u.Title): $res"
        }
    }
    try { if ((New-Object -ComObject Microsoft.Update.SystemInfo).RebootRequired) { $restart = $true } } catch { }
    return $restart
}

# ---------------------------------------------------------------- the manufacturer's updates
# BIOS and firmware can change after Intune turned BitLocker on: pause it until the next start,
# or the device asks for its recovery key. (Dell Command Update does this itself.)
function Suspend-BitLockerOnce {
    try {
        if ((Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop).ProtectionStatus -eq 'On') {
            Suspend-BitLocker -MountPoint $env:SystemDrive -RebootCount 1 -ErrorAction Stop | Out-Null
            Step '  BitLocker paused until the next start'
        }
    }
    catch { Step "  BitLocker state not changed: $($_.Exception.Message)" }
}
# Runs the manufacturer's tool unattended. Records in $State; returns $true when a restart is needed.
function Update-FromOem($State) {
    $restart = $false
    switch -Regex ($Make) {
        '^(Dell|Alienware)' {
            $dcu = Get-ChildItem -Path "$env:ProgramFiles\Dell\CommandUpdate\dcu-cli.exe", "${env:ProgramFiles(x86)}\Dell\CommandUpdate\dcu-cli.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
            if (-not $dcu) { Step 'Dell: Dell Command Update is not on this device'; break }
            & $dcu.FullName /configure -userConsent=disable -silent | Out-Null   # no usage data to Dell
            Step 'Dell Command Update: drivers, BIOS, firmware'
            # No -outputLog: the tool refuses folders under C:\ProgramData (exit code 107).
            $out = Join-Path $Work 'dcu.txt'
            $p = Start-Process -FilePath $dcu.FullName -ArgumentList '/applyUpdates', '-silent', '-reboot=disable', '-autoSuspendBitLocker=enable' -NoNewWindow -PassThru -RedirectStandardOutput $out
            $null = $p.Handle
            if (-not $p.WaitForExit(120 * 60000)) {
                & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null
                Step '  still running after 2 hours; stopped it'; $State.Failed += 'dell'; break
            }
            Get-Content -Path $out -ErrorAction SilentlyContinue | Where-Object { $_.Trim() } | ForEach-Object { Step "  $_" }
            $code = $p.ExitCode
            $why = @{ 0 = 'done'; 1 = 'done, restart needed'; 5 = 'restart pending from an earlier step'; 7 = 'model not supported'
                      8 = 'model not supported'; 107 = 'an option was refused'; 500 = 'no updates needed' }[$code]
            Step "  Dell Command Update exit code $code$(if ($why) { " ($why)" }); its own logs: C:\ProgramData\Dell\UpdateService\Log"
            if ($code -in 1, 5) { $restart = $true } elseif ($code -notin 0, 7, 8, 500) { $State.Failed += "dell $code" }
        }
        '^(HP|Hewlett)' {
            try { Import-Module -Name OSD -Force -ErrorAction Stop } catch { Step "HP: OSD module not available ($($_.Exception.Message))"; break }
            if (-not (Test-HPIASupport)) { Step 'HP: HP Image Assistant does not support this model'; break }
            Step 'HP Image Assistant: drivers, BIOS, firmware'
            Suspend-BitLockerOnce
            $out = @(Invoke-HPIA -Operation Analyze -Category Drivers, BIOS, Firmware -Selection All -Action Install -SilentMode -NoninteractiveMode 6>&1 | ForEach-Object { "$_" })
            $out | Where-Object { $_ } | ForEach-Object { Step "  $_" }
            if ($out -match 'Exit 3010') { $restart = $true } elseif ($out -match 'Exit 3020|Expecting 0|Failed to run') { $State.Failed += 'hp' }
        }
        '^LENOVO' {
            try { Import-Module -Name LSUClient -Force -ErrorAction Stop } catch { Step 'Lenovo: no update catalog for this model'; break }
            $pkgDir = Join-Path $Work 'lenovo'
            $u = @(Get-LSUpdate | Where-Object { $_.Installer.Unattended -and "lenovo $($_.ID)" -notin $State.Installed })
            Step "Lenovo (LSUClient): $($u.Count) unattended update(s): $(($u | ForEach-Object Title) -join '; ')"
            if (-not $u) { break }
            Suspend-BitLockerOnce
            $u | Save-LSUpdate -Path $pkgDir
            foreach ($x in $u) {
                $r = $x | Install-LSUpdate -Path $pkgDir
                Step "  $($x.Title): $(if ($r.Success) { 'installed' } else { "FAILED ($($r.FailureReason))" }), pending: $($r.PendingAction)"
                if ($r.Success) { $State.Installed += "lenovo $($x.ID)" } else { $State.Failed += "lenovo $($x.ID)" }
                if ($r.PendingAction -and "$($r.PendingAction)" -ne 'NONE') { $restart = $true }
            }
        }
    }
    return $restart
}

function Show-ProblemDevices {
    $problems = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne 'OK' })
    if ($problems) {
        Step "Devices still without a working driver: $($problems.Count)"
        $problems | Format-Table -AutoSize Class, FriendlyName, Status, InstanceId | Out-Host
    }
    else { Step 'Every present device has a working driver' }
}

# One update round, at a startup after the build: the manufacturer's tool, then Windows Update.
# It restarts for the next round when something needs a restart or failed for the first time,
# and only while nobody is signed in; otherwise the next startup continues. Ends when nothing
# is left, when the same updates fail twice in a row, or after $MaxRounds.
function Invoke-UpdateRound {
    $key = Get-ItemProperty -Path $UpdateKey -ErrorAction SilentlyContinue
    $round = [int]$key.Round
    $State = @{ Installed = @($key.Installed | Where-Object { $_ }); Failed = @() }
    $before = @($key.Failed | Where-Object { $_ })
    if ($round -lt $MaxRounds) {
        if (-not (Wait-Online)) { Step 'No internet connection; the next startup tries again'; return }
        $round++
        Step "Update round $round of at most $MaxRounds"
        New-Item -Path $UpdateKey -Force | Out-Null
        Set-ItemProperty -Path $UpdateKey -Name Round -Value $round -Type DWord
        Set-ItemProperty -Path $UpdateKey -Name Installed -Value ([string[]]$State.Installed) -Type MultiString
        $restart = $false
        if ($DriverTools) {
            try { if (@(Update-FromOem $State)[-1]) { $restart = $true } }
            catch { Step "Manufacturer's updates failed: $($_.Exception.Message)"; $State.Failed += 'oem' }
        }
        try { if (@(Install-WindowsUpdates $State)[-1]) { $restart = $true } }
        catch { Step "Windows Update failed: $($_.Exception.Message)"; $State.Failed += 'windows update' }
        $failed = @($State.Failed | Sort-Object -Unique)
        Set-ItemProperty -Path $UpdateKey -Name Installed -Value ([string[]]$State.Installed) -Type MultiString
        Set-ItemProperty -Path $UpdateKey -Name Failed -Value ([string[]]$failed) -Type MultiString
        if ($failed -and ($failed -join '|') -ne ($before -join '|')) { Step "$($failed.Count) failed; a restart and another try often fix that"; $restart = $true }
        if ($restart) {
            Wait-OtherInstalls
            if (Test-SignedIn) { Step 'Someone is signed in, so no restart: the next startup continues'; return }
            Step 'Nobody is signed in: restarting to continue'
            & "$env:windir\System32\shutdown.exe" /r /t 5 /d p:2:17
            return
        }
        if ($failed) { Step "$($failed.Count) update(s) failed twice; leaving them to Windows Update" }
    }
    else { Step "Stopping after $MaxRounds rounds; Windows Update carries on from here" }
    # Store apps: the call device management uses to start the Store's own update check.
    try {
        $r = Get-CimInstance -Namespace 'root\cimv2\mdm\dmmap' -ClassName 'MDM_EnterpriseModernAppManagement_AppManagement01' -ErrorAction Stop |
            Invoke-CimMethod -MethodName UpdateScanMethod -ErrorAction Stop
        Step "Microsoft Store: app update check started (result $($r.ReturnValue))"
    }
    catch { Step "Microsoft Store: update check did not start ($($_.Exception.Message))" }
    Show-ProblemDevices
    Unregister-ScheduledTask -TaskName $UpdateTask -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item -Path 'HKLM:\SOFTWARE\WIMguardium' -Recurse -Force -ErrorAction SilentlyContinue
    Step "Updates finished after $round round(s)"
}

# The stage's last steps, with or without internet.
function Complete-Stage {
    # 8. the Windows license
    if (-not (Confirm-WindowsLicense)) { Register-LicenseNotice }
    # 9. the update rounds, from the build's final restart on
    try {
        Remove-Item -Path $UpdateKey -Recurse -Force -ErrorAction SilentlyContinue
        Register-StageTask $UpdateTask "-Updates$(if ($DriverTools) { ' -DriverTools' })" (Get-StartupTrigger) (Get-SystemPrincipal) -Hours 8
        Step "Update rounds (Windows Update$(if ($DriverTools) { ", the manufacturer's updates" })): start with the next restart; log $LogDir\Updates.log"
    }
    catch { Step "The update rounds could not be set up: $($_.Exception.Message)" }
    # 10. your provisioning packages: the hand-off to your management tools, last
    if ($Provisioning) { Install-ProvisioningPackages }
    Done
}

# ---------------------------------------------------------------- device facts
$cs    = Get-CimInstance -ClassName Win32_ComputerSystem
$csp   = Get-CimInstance -ClassName Win32_ComputerSystemProduct
$board = Get-CimInstance -ClassName Win32_BaseBoard
$chassisTypes = @((Get-CimInstance -ClassName Win32_SystemEnclosure).ChassisTypes)
$isLaptop = [bool]($chassisTypes | Where-Object { $_ -in 8, 9, 10, 11, 12, 14, 18, 21, 30, 31, 32 })
$Make = $cs.Manufacturer
# -Include arrives as one comma-separated string when run with -File.
$Include = @($Include | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
function Test-Match($m) {
    if (-not $m) { return $true }
    if ($m.manufacturer -and $cs.Manufacturer -notmatch $m.manufacturer) { return $false }
    if ($m.model -and $cs.Model -notmatch $m.model) { return $false }
    if ($m.version -and $csp.Version -notmatch $m.version) { return $false }
    if ($m.board -and $board.Manufacturer -notmatch $m.board) { return $false }
    if ($m.chassis -eq 'laptop' -and -not $isLaptop) { return $false }
    if ($m.chassis -eq 'desktop' -and $isLaptop) { return $false }
    if ($m.pci) {
        $dev = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match "^PCI\\$($m.pci)" -and (-not $m.pciClass -or $_.Class -match $m.pciClass) })
        if (-not $dev) { return $false }
    }
    return $true
}

# Internet access (waits up to 5 minutes).
function Wait-Online {
    for ($i = 0; $i -lt 60; $i++) {
        try { Invoke-WebRequest -Uri 'https://www.powershellgallery.com/' -UseBasicParsing -Method Head -TimeoutSec 10 | Out-Null; return $true }
        catch { Start-Sleep -Seconds 5 }
    }
    return $false
}

# ---- the startup tasks' runs
if ($Updates) { Invoke-UpdateRound; Done 'End of this run.' }
if ($License) {
    if (Confirm-WindowsLicense) { Unregister-ScheduledTask -TaskName $NoticeTask, $LicenseTask -Confirm:$false -ErrorAction SilentlyContinue }
    Done 'License check finished.'
}
if ($Notice) {
    $lic = Get-WindowsLicense
    if (-not $lic.Known) { Done 'License notice: no Windows license on this device; nothing to show.' }
    if ($lic.Activated) {
        Unregister-ScheduledTask -TaskName $NoticeTask, $LicenseTask -Confirm:$false -ErrorAction SilentlyContinue
        Done "Windows license: activated ($($lic.Edition)); notice removed."
    }
    Show-NativeLicenseNotice
    Done 'License notice shown.'
}

Step 'Software stage (WIMguardium)'
Step "Device: $Make | $($cs.Model) | $($csp.Version) | board $($board.Manufacturer) $($board.Product) | $(if ($isLaptop) { 'laptop' } else { 'desktop' })"
$wpbt = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name DisableWpbtExecution -ErrorAction SilentlyContinue).DisableWpbtExecution
Step "Software installs from firmware (WPBT): $(if ($wpbt -eq 1) { 'blocked' } else { 'allowed' })"
Step "Settings: drivers=$(if ($DriverTools) { 'on' } else { 'off (Windows Update only)' }) apps=$(if ($ConsumerApps) { 'on' } else { 'off' }) runtimes=$(if ($Runtimes) { 'on' } else { 'off' })$(if ($Software) { ' your software' })$(if ($Include) { " include=$($Include -join ',')" })"

$tools = $null
try { $tools = Get-Content -Path (Join-Path $PSScriptRoot 'wimguardium-software.json') -Raw -ErrorAction Stop | ConvertFrom-Json }
catch { Step "Tool list wimguardium-software.json not readable ($($_.Exception.Message)); consumer and chip tools and fixed runtimes are skipped" }

# ---- network. Without it only installers already in the software folder can run; the update
# rounds still follow once there is a connection.
$online = Wait-Online
if (-not $online) {
    Step 'No internet connection: driver packs, runtimes and downloads are skipped'
    if ($Software) { Install-YourSoftware }
    Complete-Stage
}

# ---- PowerShell Gallery access, then the OSD module (latest release)
try {
    if (-not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue | Where-Object { $_.Version -ge [version]'2.8.5.201' })) {
        Invoke-Gallery 'NuGet provider' { Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope AllUsers -ErrorAction Stop }
    }
}
catch { Step "NuGet provider: $($_.Exception.Message)" }
$osd = $false
Step 'Driver work by the OSD module (OSDCloud), David Segura / Recast Software, GPL-3.0: https://github.com/OSDeploy/OSD'
try {
    Invoke-Gallery 'OSD module' { Install-Module -Name OSD -Force -Scope AllUsers -AllowClobber -SkipPublisherCheck -ErrorAction Stop }
    Import-Module -Name OSD -Force -ErrorAction Stop
    Step "OSD module $((Get-Module OSD).Version) loaded"; $osd = $true
}
catch { Step "Could not install the OSD module ($($_.Exception.Message)); its steps are skipped" }

# ---- 1. the model's OEM driver pack, the manufacturer's full driver set (OSD's catalogs cover
# these makes only). Dell, HP, Lenovo and Surface publish them mostly for business models.
if ($DriverTools -and $osd -and $Make -match '^(Dell|HP|Hewlett|LENOVO|Microsoft|Panasonic)') {
    try {
        $pack = Get-OSDCloudDriverPack
        if ($pack) {
            Step "OEM driver pack: $($pack.Name)"
            $dir = 'C:\Drivers'
            Save-MyDriverPack -DownloadPath $dir -Expand
            # Surface packs are MSI files, which OSD downloads but does not unpack.
            foreach ($m in @(Get-ChildItem -Path $dir -Filter '*.msi' -File)) {
                [void](Invoke-Installer 'msiexec.exe' "/a `"$($m.FullName)`" /qn TARGETDIR=`"$dir\msi`"")
            }
            $infs = @(Get-ChildItem -Path $dir -Filter '*.inf' -Recurse -File)
            if ($infs) {
                Step "  installing the pack's $($infs.Count) drivers"
                $res = @(pnputil.exe /add-driver "$dir\*.inf" /subdirs /install)
                $res | Out-File -FilePath (Join-Path $LogDir 'DriverPack.log') -Encoding utf8
                $res | Select-Object -Last 3 | Where-Object { $_ } | ForEach-Object { Step "  $_" }
            }
            else { Step '  the pack could not be downloaded or unpacked' }
            Remove-Item -Path $dir -Recurse -Force -ErrorAction SilentlyContinue
        }
        else { Step 'OEM driver pack: the manufacturer publishes none for this model' }
    }
    catch { Step "OEM driver pack step failed: $($_.Exception.Message)" }
}

# ---- 2. the OEM's business update tool (each vendor's own support check first). Installed
# here; the update rounds after the build run it.
$businessTool = $false     # a business update tool supports this model
if ($DriverTools) {
    try {
        switch -Regex ($Make) {
            '^(Dell|Alienware)' {
                if ($osd -and (Test-DCUSupport)) {
                    $businessTool = $true
                    Step 'Dell: Dell Command Update supports this model'
                    [void]((Install-Winget 'Dell.CommandUpdate.Universal') -or (Install-Winget 'Dell.CommandUpdate'))
                }
                elseif ($osd) { Step 'Dell: Dell Command Update does not support this model' }
            }
            '^(HP|Hewlett)' {
                if ($osd -and (Test-HPIASupport)) { $businessTool = $true; Step 'HP: HP Image Assistant supports this model' }
                elseif ($osd) { Step 'HP: HP Image Assistant does not support this model' }
            }
            '^LENOVO' {
                # Lenovo publishes a per-model update catalog (consumer models too); LSUClient
                # installs from it unattended, BIOS included, and skips anything that would prompt.
                $mt = if ($cs.Model.Length -ge 4) { $cs.Model.Substring(0, 4) }
                $cat = $false
                foreach ($osTag in 'Win11', 'Win10') {
                    try { Invoke-WebRequest -Uri "https://download.lenovo.com/catalog/$($mt)_$osTag.xml" -Method Head -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop | Out-Null; $cat = $true; break } catch { }
                }
                if ($cat) {
                    Step "Lenovo: update catalog found for machine type $mt; updates by LSUClient (jantari, MIT): https://github.com/jantari/LSUClient"
                    try { Invoke-Gallery 'LSUClient module' { Install-Module -Name LSUClient -Force -Scope AllUsers -SkipPublisherCheck -ErrorAction Stop } }
                    catch { Step "LSUClient could not be installed: $($_.Exception.Message)" }
                    if ($csp.Version -match '^Think') {
                        $businessTool = $true
                        Step 'Lenovo: installing Lenovo System Update for later updates'
                        [void](Install-Winget 'Lenovo.SystemUpdate')
                    }
                }
                else { Step "Lenovo: no update catalog for machine type $mt" }
            }
        }
    }
    catch { Step "OEM business tool step failed: $($_.Exception.Message)" }
}

# ---- 3. board/vendor tool, only where no business CLI supports the model. These cannot update
# unattended (unlike the business CLIs), so they are only installed, for someone to run.
if ($tools -and $DriverTools) {
    if ($businessTool) { Step 'Board/vendor tool: not needed (a business update CLI supports this model)' }
    else {
        $hit = @($tools.vendor | Where-Object { Test-Match $_.match } | Select-Object -First 1)
        if ($hit) {
            $sup = Get-SupersedingApp $hit[0]
            if ($sup) { Step "$($hit[0].name): skipped; the companion app $($sup.name) (CONSUMER_APPS) covers it" }
            elseif (Install-Tool $hit[0]) { Step "  $($hit[0].name): installed for review -- open it to apply any driver or BIOS updates; it does not update unattended" }
        }
        else { Step "Board/vendor tool: none listed for $Make (drivers come from Windows Update)" }
    }
}

# ---- 4. chip vendors' tools
if ($tools -and $DriverTools) {
    $hits = @($tools.chip | Where-Object { Test-Match $_.match })
    if ($hits) {
        foreach ($t in $hits) {
            $sup = Get-SupersedingApp $t
            if ($sup) { Step "$($t.name): skipped; the companion app $($sup.name) (CONSUMER_APPS) covers it" }
            else { [void](Install-Tool $t) }
        }
    }
    else { Step 'Chip vendor tools: no matching hardware' }
}

# ---- the makers' companion apps, a separate opt-in from the driver tools, installed for the
# user: the PC maker's app for the brand, and a component maker's where its hardware is present
# (the NVIDIA App), so a branded PC with an NVIDIA GPU gets both.
if ($tools -and $ConsumerApps) {
    $hits = @($tools.apps | Where-Object { Test-Match $_.match })
    if ($hits) {
        foreach ($t in $hits) {
            if (Install-Tool $t) { Step "  $($t.name): the maker's companion app, installed for the user" }
        }
    }
    else { Step "Companion app: none listed for $Make" }
}

# ---- named entries (testing). One -Include may carry several comma-separated names (that is how
# DRIVERS_INCLUDE arrives: a single quoted argument), so split them out here.
foreach ($n in @($Include | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
    $t = @($tools.vendor) + @($tools.apps) + @($tools.chip) + @($tools.runtimes) | Where-Object { $_.name -eq $n } | Select-Object -First 1
    if ($t) { [void](Install-Tool $t) } else { Step "No wimguardium-software.json entry named '$n'" }
}

# ---- 5. runtimes, the foundation your software builds on
if ($Runtimes) { Install-Runtimes }

# ---- 6. your software
if ($Software) { Install-YourSoftware }

# ---- 7. newer versions of everything winget knows, what came with Windows included. Office
# keeps itself current; winget would reinstall it without your configuration, so it's held back.
Step 'winget: upgrading everything it knows'
[void](Invoke-Winget @('pin', 'add', '--id', 'Microsoft.Office', '--exact', '--blocking', '--accept-source-agreements', '--disable-interactivity'))
try {
    # Upgrading App Installer, winget's own package, cancels the run (E_ABORT): run again for the rest.
    for ($t = 1; $t -le 3; $t++) {
        $code = Invoke-Winget @('upgrade', '--all', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity') -Minutes 90
        if ($null -ne $code) { Step ('  winget exit code 0x{0:X8}' -f $code) }
        if ($code -ne -2147467260) { break }
        Step '  winget updated itself; continuing with the rest'; Start-Sleep -Seconds 20
    }
}
finally { [void](Invoke-Winget @('pin', 'remove', '--id', 'Microsoft.Office', '--exact', '--disable-interactivity')) }

# ---- 8 to 10.
Complete-Stage
