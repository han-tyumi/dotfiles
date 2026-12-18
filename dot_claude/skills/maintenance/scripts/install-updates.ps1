<#
.SYNOPSIS
Installs the pending Windows Update items whose titles match a pattern.

.DESCRIPTION
Self-elevates (one UAC prompt), then searches Windows Update, downloads and
installs every pending item whose title matches -TitlePattern, and prints the
per-item result and whether a reboot is needed. Optional drivers only install
this way or through Settings, never on their own.

Result codes: 2 succeeded, 3 succeeded with errors, 4 failed, 5 aborted.

.EXAMPLE
pwsh -NoProfile -File install-updates.ps1 -TitlePattern 'Bluetooth'
#>
param(
  [Parameter(Mandatory)] [string] $TitlePattern,
  [string] $LogPath = (Join-Path $env:TEMP 'install-updates.log')
)

$currentPrincipal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Remove-Item $LogPath -ErrorAction SilentlyContinue
  $elevatedArgs = @('-NoProfile', '-File', "`"$PSCommandPath`"", '-TitlePattern', "`"$TitlePattern`"", '-LogPath', "`"$LogPath`"")
  $elevatedProcess = Start-Process pwsh -Verb RunAs -Wait -PassThru -WindowStyle Hidden -ArgumentList $elevatedArgs
  if (Test-Path $LogPath) { Get-Content $LogPath | Where-Object { $_ -notmatch '^\*+$|^(Start|End) time|^Username|^RunAs|^Configuration|^Machine|^Host Application|^Process ID|^PS|^BuildVersion|^CLRVersion|^WSManStackVersion|^SerializationVersion|^Windows PowerShell transcript|^PowerShell transcript' } }
  exit $elevatedProcess.ExitCode
}

Start-Transcript -Path $LogPath -Force | Out-Null
$exitCode = 1
try {
  $updateSession = New-Object -ComObject Microsoft.Update.Session
  $searchResult = $updateSession.CreateUpdateSearcher().Search('IsInstalled=0 and IsHidden=0')
  $selectedUpdates = New-Object -ComObject Microsoft.Update.UpdateColl
  foreach ($update in $searchResult.Updates) {
    if ($update.Title -notmatch $TitlePattern) { continue }
    if (-not $update.EulaAccepted) { $update.AcceptEula() }
    [void]$selectedUpdates.Add($update)
    Write-Output "Selected: $($update.Title)"
  }

  if ($selectedUpdates.Count -eq 0) {
    Write-Output "No pending update matches '$TitlePattern'."
  } else {
    $downloader = $updateSession.CreateUpdateDownloader()
    $downloader.Updates = $selectedUpdates
    [void]$downloader.Download()

    $installer = $updateSession.CreateUpdateInstaller()
    $installer.Updates = $selectedUpdates
    $installResult = $installer.Install()
    for ($updateIndex = 0; $updateIndex -lt $selectedUpdates.Count; $updateIndex++) {
      Write-Output ('{0}: result code {1}' -f $selectedUpdates.Item($updateIndex).Title, $installResult.GetUpdateResult($updateIndex).ResultCode)
    }
    Write-Output "Reboot required: $($installResult.RebootRequired)"
    if ($installResult.ResultCode -eq 2) { $exitCode = 0 }
  }
} catch {
  Write-Output "error: $($_.Exception.Message)"
} finally {
  Stop-Transcript | Out-Null
}
exit $exitCode
