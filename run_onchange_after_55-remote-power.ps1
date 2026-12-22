# Keep this machine reachable over Tailscale while it is on the charger: no sleep or
# hibernate timeout, and closing the lid does nothing, so it can sit closed on a
# desk and still take a Moonlight stream or SSH session. Battery behaviour keeps
# Windows' defaults, so a closed lid in a bag still sleeps. The settings land on
# the active power scheme, which the current user may change without elevation.
# Kept PowerShell 5.1-safe, like the other provisioners.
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
