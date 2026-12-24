# Keep this machine reachable and up to date with nobody at it: it stays awake on
# the charger with the lid closed, Tailscale stays connected with nobody signed in,
# Orca opens at sign-in, and packages upgrade every night. Nothing here needs
# elevation. Kept PowerShell 5.1-safe, like the other provisioners.

# On the charger: no sleep or hibernate timeout, and closing the lid does nothing.
# Battery behaviour keeps Windows' defaults, so a closed lid in a bag still sleeps.
$acSettings = @(
  @{ Group = 'SUB_SLEEP'; Setting = 'STANDBYIDLE'; Value = 0 },
  @{ Group = 'SUB_SLEEP'; Setting = 'HIBERNATEIDLE'; Value = 0 },
  @{ Group = 'SUB_BUTTONS'; Setting = 'LIDACTION'; Value = 0 }
)

foreach ($acSetting in $acSettings) {
  & powercfg.exe /setacvalueindex SCHEME_CURRENT $acSetting.Group $acSetting.Setting $acSetting.Value
  if ($LASTEXITCODE -ne 0) {
    Write-Warning "powercfg could not set $($acSetting.Setting) (exit $LASTEXITCODE); re-run apply to retry."
    exit 1
  }
}

# Values written to the active scheme take effect once it is re-applied.
& powercfg.exe /setactive SCHEME_CURRENT
if ($LASTEXITCODE -ne 0) {
  Write-Warning "powercfg could not re-apply the active scheme (exit $LASTEXITCODE); re-run apply to retry."
  exit 1
}

# Orca serves the phone app and runs the scheduled work, and doesn't register itself
# as a login item. A second start only reaches the copy already running.
$orcaPath = Join-Path $env:LOCALAPPDATA 'Programs\orca\Orca.exe'
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
if (-not (Test-Path $runKey)) { New-Item -Path $runKey -Force | Out-Null }
New-ItemProperty -Path $runKey -Name 'Orca' -PropertyType String -Value "`"$orcaPath`"" -Force | Out-Null

# The upgrades run in the signed-in session because the elevated upgrade task does.
# -Unattended leaves out whatever would wait on a UAC prompt.
$pwshPath = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
if (-not (Test-Path $pwshPath)) {
  Write-Warning 'pwsh not found; re-run the apply once the winget layer has installed it.'
  exit 1
}
$logDir = Join-Path $env:LOCALAPPDATA 'dotfiles'
New-Item -ItemType Directory -Path $logDir -Force | Out-Null
$logPath = Join-Path $logDir 'nightly-upgrade.log'
$upgradeCommand = "apploi -Winget -Mise -Unattended *> '$logPath'"
$userId = "$env:USERDOMAIN\$env:USERNAME"
$action = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless `"$pwshPath`" -NoLogo -NonInteractive -Command `"$upgradeCommand`""
$trigger = New-ScheduledTaskTrigger -Daily -At '05:00'
$principal = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
  -ExecutionTimeLimit (New-TimeSpan -Hours 2) -MultipleInstances IgnoreNew
try {
  Register-ScheduledTask -TaskName 'NightlyUpgrade' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force `
    -Description 'Upgrades winget and mise packages without raising a UAC prompt (dotfiles).' -ErrorAction Stop | Out-Null
} catch {
  Write-Warning "The nightly upgrade task was not registered: $($_.Exception.Message)"
  exit 1
}

# Without this, Tailscale disconnects at sign-out and stays down after a restart
# until someone signs in. Last, because it fails until `tailscale up` has signed in.
$tailscalePath = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe'
if (-not (Test-Path $tailscalePath)) {
  Write-Warning 'Tailscale not found; re-run the apply once the winget layer has installed it.'
  exit 1
}
& $tailscalePath set --unattended
if ($LASTEXITCODE -ne 0) {
  Write-Warning "Tailscale's unattended mode was not turned on (exit $LASTEXITCODE); run ``tailscale up``, then re-run the apply."
  exit 1
}
exit 0
