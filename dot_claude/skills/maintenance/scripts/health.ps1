<#
.SYNOPSIS
Read-only health report for this Windows machine and its dotfiles.

.DESCRIPTION
Checks the dotfiles source and chezmoi drift, pending reboots, Windows Update,
winget packages still behind (pinned self-updaters included), tool versions
beyond mise's constraints, the WinUtil pin, GPU drivers and BIOS, duplicate
commands on PATH, recent crashes, disks, Defender and WSL. Changes nothing
except a `git fetch` of the dotfiles source.

Rows print as "ok", "!!" (needs attention) or indented detail. Exits 1 when any
row needs attention.

.EXAMPLE
pwsh -NoProfile -File health.ps1

.EXAMPLE
pwsh -NoProfile -File health.ps1 -SkipWindowsUpdate
#>
param([switch] $SkipWindowsUpdate)

$script:attentionCount = 0

function Write-Section {
  param([string] $Title)
  Write-Output ''
  Write-Output "== $Title"
}

function Write-Ok {
  param([string] $Message)
  Write-Output "  ok  $Message"
}

function Write-Attention {
  param([string] $Message)
  $script:attentionCount++
  Write-Output "  !!  $Message"
}

function Write-Detail {
  param([string] $Message)
  Write-Output "      $Message"
}

Write-Section 'Dotfiles'
$sourceDir = chezmoi source-path
git -C $sourceDir fetch --quiet 2>$null
$branchLine = git -C $sourceDir status --short --branch | Select-Object -First 1
if ($branchLine -match '\[(.+)\]') { Write-Attention "Source is $($Matches[1]) relative to origin" } else { Write-Ok 'Source matches origin' }
$dirtyFiles = git -C $sourceDir status --porcelain --ignore-submodules=dirty
if ($dirtyFiles) {
  Write-Attention 'Source has uncommitted changes (apploi skips its pull):'
  $dirtyFiles | ForEach-Object { Write-Detail $_ }
} else {
  Write-Ok 'Source tree is clean'
}
$chezmoiStatus = chezmoi status --exclude=scripts 2>&1
if ($chezmoiStatus) {
  Write-Attention 'chezmoi reports targets that differ from the source (MM = edited on both sides):'
  $chezmoiStatus | ForEach-Object { Write-Detail $_ }
} else {
  Write-Ok 'chezmoi has nothing to apply'
}

Write-Section 'Reboot'
$lastBoot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
$rebootPending = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or
  (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
if ($rebootPending) { Write-Attention "A reboot is pending (last boot $lastBoot)" } else { Write-Ok "No reboot pending (last boot $lastBoot)" }

if (-not $SkipWindowsUpdate) {
  Write-Section 'Windows Update'
  try {
    $searcher = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
    $pendingUpdates = @($searcher.Search('IsInstalled=0 and IsHidden=0').Updates)
    if ($pendingUpdates.Count -eq 0) { Write-Ok 'Nothing pending' }
    foreach ($update in $pendingUpdates) {
      $category = ($update.Categories | Select-Object -First 1).Name
      $isOptional = -not $update.AutoSelectOnWebSites
      if ($isOptional) { Write-Attention "Optional [$category] $($update.Title)" } else { Write-Detail "Installs on its own [$category] $($update.Title)" }
    }
  } catch {
    Write-Attention "Windows Update search failed: $($_.Exception.Message)"
  }
}

Write-Section 'winget'
$pinnedIds = @(winget pin list --disable-interactivity 2>$null | ForEach-Object { if ($_ -match '\s(\S+\.\S+)\s') { $Matches[1] } })
$upgradeRows = winget upgrade --include-pinned --accept-source-agreements --disable-interactivity 2>$null |
  Where-Object { $_ -match '\s(winget|msstore)\s*$' }
$pinnedBehind = @(); $unpinnedBehind = @()
foreach ($row in $upgradeRows) {
  $isPinned = $pinnedIds | Where-Object { $row -match ('\s' + [regex]::Escape($_) + '\s') }
  if ($isPinned) { $pinnedBehind += $row.Trim() } else { $unpinnedBehind += $row.Trim() }
}
if ($unpinnedBehind) {
  Write-Attention 'Upgrades apploi should have installed (failed, cancelled or deferred):'
  $unpinnedBehind | ForEach-Object { Write-Detail $_ }
} else {
  Write-Ok 'Every unpinned package is current'
}
if ($pinnedBehind) {
  Write-Attention 'Pinned packages behind (their own updaters, Microsoft Update or the elevated task own these):'
  $pinnedBehind | ForEach-Object { Write-Detail $_ }
}
$nightlyTask = Get-ScheduledTask -TaskName 'NightlyUpgrade' -ErrorAction SilentlyContinue
if ($nightlyTask) {
  $nightlyRun = (Get-ScheduledTaskInfo -InputObject $nightlyTask).LastRunTime
  $nightlyMessage = "Nightly upgrade last ran $nightlyRun; output in $env:LOCALAPPDATA\dotfiles\nightly-upgrade.log"
  if ($nightlyRun -gt (Get-Date).AddDays(-2)) { Write-Ok $nightlyMessage } else { Write-Attention $nightlyMessage }
}
$elevatedTask = Get-ScheduledTask -TaskPath '\dotfiles\' -TaskName 'winget-elevated-upgrade' -ErrorAction SilentlyContinue
if ($elevatedTask) {
  $elevatedInfo = Get-ScheduledTaskInfo -InputObject $elevatedTask
  if ($elevatedInfo.LastTaskResult -eq 0) { Write-Ok "Elevated upgrade task last ran $($elevatedInfo.LastRunTime)" } else { Write-Attention "Elevated upgrade task last result $($elevatedInfo.LastTaskResult); see C:\Program Files\dotfiles\winget-elevated\last-run.log" }
} else {
  Write-Attention 'Elevated upgrade task is missing; machine-wide upgrades will prompt (re-run chezmoi apply to install it)'
}

Write-Section 'mise'
$miseBumps = mise outdated --bump 2>$null
if ($miseBumps) {
  Write-Attention 'Newer versions beyond the configured constraints:'
  $miseBumps | ForEach-Object { Write-Detail $_ }
} else {
  Write-Ok 'Runtimes are at the newest versions'
}
$prunableVersions = @(mise prune --dry-run 2>&1 | ForEach-Object { if ("$_" -match '(\S+@\S+) is prunable') { $Matches[1] } })
if ($prunableVersions) { Write-Detail "Prunable (no tracked config needs them): $($prunableVersions -join ', ')" }

Write-Section 'WinUtil'
$winutilManager = Join-Path $HOME '.config\winutil\manage.ps1'
if (Test-Path $winutilManager) {
  $pinnedWinutil = if ((Get-Content $winutilManager -Raw) -match "\`$PinnedVersion = '([^']+)'") { $Matches[1] }
  try {
    $latestWinutil = (Invoke-RestMethod 'https://api.github.com/repos/ChrisTitusTech/winutil/releases/latest' -Headers @{ 'User-Agent' = 'dotfiles-health' }).tag_name
    if ($latestWinutil -ne $pinnedWinutil) { Write-Attention "WinUtil $latestWinutil is out (pinned $pinnedWinutil)" } else { Write-Ok "WinUtil pin $pinnedWinutil is the latest release" }
  } catch {
    Write-Attention "Could not check the latest WinUtil release: $($_.Exception.Message)"
  }
}

Write-Section 'Drivers and firmware'
Get-CimInstance Win32_VideoController | ForEach-Object { Write-Detail ('GPU {0}: driver {1} ({2:yyyy-MM-dd})' -f $_.Name, $_.DriverVersion, $_.DriverDate) }
$amdDisplayClass = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0*' -ErrorAction SilentlyContinue |
  Where-Object { $_.RadeonSoftwareVersion } | Select-Object -First 1
if ($amdDisplayClass) { Write-Detail "AMD Software: Adrenalin $($amdDisplayClass.RadeonSoftwareVersion)" }
$bios = Get-CimInstance Win32_BIOS
Write-Detail ('BIOS {0} ({1:yyyy-MM-dd}), {2}' -f $bios.SMBIOSBIOSVersion, $bios.ReleaseDate, (Get-CimInstance Win32_ComputerSystem).Model)

Write-Section 'Commands on PATH'

# mise shims are left out: they stand in for project-pinned versions and sit
# last on PATH, so they never shadow the machine's own install.
$miseShimDir = Join-Path $env:LOCALAPPDATA 'mise\shims'
$duplicateFound = $false
foreach ($commandName in 'git', 'gh', 'nu', 'pwsh', 'starship', 'chezmoi', 'mise', 'claude') {
  $commandPaths = @(Get-Command $commandName -All -CommandType Application -ErrorAction SilentlyContinue |
    Where-Object { -not $_.Source.StartsWith($miseShimDir, [StringComparison]::OrdinalIgnoreCase) } |
    ForEach-Object { $item = Get-Item $_.Source; if ($item.LinkTarget) { $item.LinkTarget } else { $item.FullName } } |
    Sort-Object -Unique)
  if ($commandPaths.Count -gt 1) {
    $duplicateFound = $true
    Write-Attention "$commandName resolves to more than one install (the first one wins):"
    $commandPaths | ForEach-Object { Write-Detail $_ }
  } elseif ($commandPaths.Count -eq 0) {
    Write-Attention "$commandName is not on PATH"
  }
}
if (-not $duplicateFound) { Write-Ok 'Core commands each resolve to a single install' }

Write-Section 'Stability (last 14 days)'
$crashEvents = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 41, 1001, 6008; StartTime = (Get-Date).AddDays(-14) } -ErrorAction SilentlyContinue |
  Where-Object { $_.Id -ne 1001 -or $_.ProviderName -match 'WER-SystemErrorReporting' })
if ($crashEvents) {
  Write-Attention "$($crashEvents.Count) bugcheck or unexpected-shutdown event(s):"
  $crashEvents | Select-Object -First 5 | ForEach-Object { Write-Detail ('{0:yyyy-MM-dd HH:mm} id {1}: {2}' -f $_.TimeCreated, $_.Id, ($_.Message -split "`n")[0].Trim()) }
} else {
  Write-Ok 'No bugchecks or unexpected shutdowns'
}

Write-Section 'Storage'
foreach ($volume in Get-Volume | Where-Object { $_.DriveLetter -and $_.Size -gt 0 -and $_.DriveType -eq 'Fixed' }) {
  $freePercent = [math]::Round(100 * $volume.SizeRemaining / $volume.Size)
  $volumeSummary = '{0}: {1:N0} GB free of {2:N0} GB ({3}%), {4}' -f $volume.DriveLetter, ($volume.SizeRemaining / 1GB), ($volume.Size / 1GB), $freePercent, $volume.HealthStatus
  if ($freePercent -lt 15 -or $volume.HealthStatus -ne 'Healthy') { Write-Attention $volumeSummary } else { Write-Ok $volumeSummary }
}
foreach ($disk in Get-PhysicalDisk) {
  $diskSummary = '{0}: {1}, {2}' -f $disk.FriendlyName, $disk.HealthStatus, $disk.OperationalStatus
  if ($disk.HealthStatus -ne 'Healthy') { Write-Attention $diskSummary } else { Write-Ok $diskSummary }
}

Write-Section 'Defender'
$defender = Get-MpComputerStatus -ErrorAction SilentlyContinue
if ($defender) {
  $signatureAgeDays = [math]::Round(((Get-Date) - $defender.AntivirusSignatureLastUpdated).TotalDays, 1)
  if (-not $defender.RealTimeProtectionEnabled) { Write-Attention 'Real-time protection is off' }
  if ($signatureAgeDays -gt 3) { Write-Attention "Signatures are $signatureAgeDays days old" } else { Write-Ok "Signatures $signatureAgeDays days old, real-time protection on" }
}

Write-Section 'WSL'
$wslVersionLine = (wsl --version 2>$null | Select-Object -First 1) -replace "`0", ''
if ($wslVersionLine) { Write-Detail $wslVersionLine.Trim() } else { Write-Detail 'WSL not installed' }

Write-Output ''
if ($script:attentionCount -gt 0) {
  Write-Output "$($script:attentionCount) item(s) need attention."
  exit 1
}
Write-Output 'All checks passed.'
exit 0
