# Upgrades the machine-wide winget packages named in allowlist.txt, elevated
# but without a UAC prompt. run_after_15-winget-elevated-task.ps1 copies this
# script and the allowlist into an admin-only folder under Program Files and
# registers a scheduled task that runs that copy with highest privileges;
# upgrade.ps1 (`apploi`) starts the task and prints last-run.log.
#
# The process runs elevated inside the user's environment, so it relies on
# nothing an unelevated process can write: the module path is reset to the
# system modules before any cmdlet loads, winget is resolved from its HKLM
# package registration rather than the per-user WindowsApps alias, and every
# package is upgraded from the winget source with fixed arguments.
$env:PSModulePath = [IO.Path]::Combine([Environment]::SystemDirectory, 'WindowsPowerShell\v1.0\Modules')
$ErrorActionPreference = 'Stop'

$logPath = [IO.Path]::Combine($PSScriptRoot, 'last-run.log')
$logLines = New-Object System.Collections.Generic.List[string]

function Add-LogLine {
  param([string] $Message)
  $logLines.Add(('{0:yyyy-MM-dd HH:mm:ss} {1}' -f [DateTime]::Now, $Message))
  [IO.File]::WriteAllLines($logPath, $logLines)
}

function Get-WingetPath {
  $repositoryPath = 'SOFTWARE\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\PackageRepository\Packages'
  $repository = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($repositoryPath)
  $candidates = foreach ($packageName in $repository.GetSubKeyNames()) {
    if ($packageName -notlike 'Microsoft.DesktopAppInstaller_*_x64__8wekyb3d8bbwe') { continue }
    $packageDir = $repository.OpenSubKey($packageName).GetValue('Path')
    if (-not $packageDir) { continue }
    $candidatePath = [IO.Path]::Combine($packageDir, 'winget.exe')
    if ([IO.File]::Exists($candidatePath)) {
      [pscustomobject]@{ Version = [version]$packageName.Split('_')[1]; Path = $candidatePath }
    }
  }
  ($candidates | Sort-Object Version -Descending | Select-Object -First 1).Path
}

$noApplicableUpgrade = -1978335189
$packageNotInstalled = -1978335212
$anyFailed = $false

try {
  $wingetPath = Get-WingetPath
  if (-not $wingetPath) { throw 'App Installer (winget) is not registered for this machine.' }

  $allowlistPath = [IO.Path]::Combine($PSScriptRoot, 'allowlist.txt')
  $packageIds = [IO.File]::ReadAllLines($allowlistPath) | ForEach-Object { $_.Trim() } | Where-Object { $_ }
  Add-LogLine "Upgrading $(@($packageIds).Count) machine-wide package(s) with $wingetPath"

  foreach ($packageId in $packageIds) {
    $upgradeArgs = @(
      'upgrade', '--id', $packageId, '--exact', '--source', 'winget', '--silent',
      '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity'
    )

    # Git for Windows refuses to upgrade while any Git Bash runs; /SKIPIFINUSE
    # turns that refusal into a clean skip, so it lands on a later run.
    if ($packageId -eq 'Git.Git') { $upgradeArgs += @('--custom', '/SKIPIFINUSE') }

    $wingetOutput = & $wingetPath @upgradeArgs 2>&1 | Out-String
    $wingetExit = $LASTEXITCODE
    if ($wingetExit -eq $noApplicableUpgrade -or $wingetOutput -match 'No available upgrade found|No newer package versions') {
      Add-LogLine "${packageId}: current"
    } elseif ($wingetExit -eq $packageNotInstalled) {
      Add-LogLine "${packageId}: not installed"
    } elseif ($wingetExit -eq 0) {
      Add-LogLine "${packageId}: upgraded"
    } else {
      $anyFailed = $true
      $lastLines = ($wingetOutput -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 3) -join ' | '
      Add-LogLine "${packageId}: failed (winget exit $wingetExit) $lastLines"
    }
  }
} catch {
  $anyFailed = $true
  Add-LogLine "error: $($_.Exception.Message)"
}

if ($anyFailed) { exit 1 }
exit 0
