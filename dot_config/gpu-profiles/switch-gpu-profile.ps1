<#
.SYNOPSIS
Switches each game in gpu-profiles.json to the settings for the GPU present.

.DESCRIPTION
The first GPU in the manifest whose name matches a working display adapter
picks the profile. The eGPU can only change while the machine is off, so a
logon task runs this once per boot.

Switching saves the game's live settings file as the outgoing GPU's copy, then
restores the incoming GPU's saved copy, so changes made in the game's menus
stay with the GPU they were made on. A GPU with no saved copy yet gets the
manifest's settings applied to the live file.

A JSON settings file is swapped whole, with settings keyed by dotted path. An
INI file usually also holds key bindings and UI options that belong to every
GPU, so only the keys the game's profiles name (SECTION.key) are saved and
restored, and the rest of the file is left as it is. -Reseed applies the manifest's
settings to the current GPU's file again, after the manifest changes. Each
profile's rtssLimit sets the game's RTSS frame cap; watch-games.ps1 applies its
panelHz while the game runs.

A running game is left alone. Saved copies, the active profile per game and a
log live under %LOCALAPPDATA%\gpu-profiles.

.EXAMPLE
pwsh -NoProfile -File switch-gpu-profile.ps1

.EXAMPLE
pwsh -NoProfile -File switch-gpu-profile.ps1 -Reseed

.EXAMPLE
pwsh -NoProfile -File switch-gpu-profile.ps1 -GpuProfile 890m
#>
#Requires -Version 7.2
param(
  [string] $GpuProfile,
  [switch] $Reseed,
  [string] $ManifestPath = (Join-Path $PSScriptRoot 'gpu-profiles.json'),
  [string] $StoreDirectory = (Join-Path $env:LOCALAPPDATA 'gpu-profiles')
)
$ErrorActionPreference = 'Stop'

$manifest = Get-Content -Raw -LiteralPath $ManifestPath | ConvertFrom-Json -AsHashtable
New-Item -ItemType Directory -Force -Path $StoreDirectory | Out-Null
$logPath = Join-Path $StoreDirectory 'switch.log'
$statePath = Join-Path $StoreDirectory 'state.json'

function Write-SwitchLog([string] $message) {
  Add-Content -LiteralPath $logPath -Value ('{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $message) -Encoding utf8
  Write-Host $message
}

function Get-PresentGpuProfile {
  $workingAdapters = @(Get-CimInstance Win32_VideoController | Where-Object ConfigManagerErrorCode -EQ 0 | ForEach-Object Name)
  foreach ($gpu in $manifest.gpus) {
    if ($workingAdapters | Where-Object { $_ -like $gpu.match }) { return $gpu.name }
  }
}

function Set-JsonValue($document, [string] $path, $value) {
  $segments = $path.Split('.')
  $node = $document
  foreach ($segment in ($segments | Select-Object -SkipLast 1)) {
    $node = $node.$segment
    if ($null -eq $node) { throw "No '$segment' on the way to '$path'." }
  }
  $leaf = $segments[-1]
  if ($node.PSObject.Properties.Name -contains $leaf) {
    $node.$leaf = $value
  } else {
    $node | Add-Member -NotePropertyName $leaf -NotePropertyValue $value
  }
}

# Games write their settings tab-indented, so convert ConvertTo-Json's
# two-space indent back and keep the file's line endings and trailing newline.
function Update-JsonFile([string] $settingsPath, $settings) {
  $original = [IO.File]::ReadAllText($settingsPath)
  $document = $original | ConvertFrom-Json
  foreach ($path in $settings.Keys) { Set-JsonValue $document $path $settings[$path] }
  $lineEnding = if ($original.Contains("`r`n")) { "`r`n" } else { "`n" }
  $tabbedLines = ($document | ConvertTo-Json -Depth 32) -split "`r?`n" | ForEach-Object {
    $trimmed = $_.TrimStart(' ')
    ("`t" * (($_.Length - $trimmed.Length) / 2)) + $trimmed
  }
  $trailingNewline = if ($original.EndsWith("`n")) { $lineEnding } else { '' }
  [IO.File]::WriteAllText($settingsPath, ($tabbedLines -join $lineEnding) + $trailingNewline, [Text.UTF8Encoding]::new($false))
}

function ConvertTo-IniValue($value) {
  if ($value -is [bool]) { return $value.ToString().ToLowerInvariant() }
  return [string] $value
}

function Split-IniKey([string] $path) {
  $section, $key = $path.Split('.', 2)
  if (-not $key) { throw "INI setting '$path' needs the form SECTION.key." }
  return $section, $key
}

function Read-IniValues([string] $settingsPath, [string[]] $paths) {
  $lines = [IO.File]::ReadAllLines($settingsPath)
  $values = [ordered]@{}
  foreach ($path in $paths) {
    $section, $key = Split-IniKey $path
    $currentSection = $null
    foreach ($line in $lines) {
      if ($line -match '^\s*\[(.+)\]\s*$') { $currentSection = $Matches[1]; continue }
      if ($currentSection -eq $section -and $line.StartsWith("$key=")) { $values[$path] = $line.Substring($key.Length + 1); break }
    }
  }
  return $values
}

# Keeps the file's byte order mark, line endings and key order; a missing key
# goes at the end of its section.
function Update-IniFile([string] $settingsPath, $settings) {
  $bytes = [IO.File]::ReadAllBytes($settingsPath)
  $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
  $original = [IO.File]::ReadAllText($settingsPath)
  $lineEnding = if ($original.Contains("`r`n")) { "`r`n" } else { "`n" }
  $lines = [Collections.Generic.List[string]]::new([string[]] ($original -split "`r?`n"))
  $trailingNewline = $lines.Count -gt 0 -and $lines[-1] -eq ''
  if ($trailingNewline) { $lines.RemoveAt($lines.Count - 1) }

  foreach ($path in $settings.Keys) {
    $section, $key = Split-IniKey $path
    $newLine = "$key=$(ConvertTo-IniValue $settings[$path])"
    $sectionStart = $lines.FindIndex({ param($line) $line.Trim() -eq "[$section]" })
    if ($sectionStart -lt 0) { throw "No [$section] section in $settingsPath." }
    $sectionEnd = $sectionStart + 1
    while ($sectionEnd -lt $lines.Count -and -not $lines[$sectionEnd].TrimStart().StartsWith('[')) { $sectionEnd++ }
    $keyLine = -1
    for ($lineIndex = $sectionStart + 1; $lineIndex -lt $sectionEnd; $lineIndex++) {
      if ($lines[$lineIndex].StartsWith("$key=")) { $keyLine = $lineIndex; break }
    }
    if ($keyLine -ge 0) { $lines[$keyLine] = $newLine } else { $lines.Insert($sectionEnd, $newLine) }
  }

  $suffix = if ($trailingNewline) { $lineEnding } else { '' }
  [IO.File]::WriteAllText($settingsPath, ($lines -join $lineEnding) + $suffix, [Text.UTF8Encoding]::new($hasBom))
}

function Set-RtssLimit([string] $exeName, [int] $limit) {
  $profilesDirectory = Join-Path ${env:ProgramFiles(x86)} 'RivaTuner Statistics Server\Profiles'
  if (-not (Test-Path -LiteralPath $profilesDirectory)) { return }
  $profilePath = Join-Path $profilesDirectory "$exeName.cfg"
  $lines = [Collections.Generic.List[string]]::new()
  if (Test-Path -LiteralPath $profilePath) { $lines.AddRange([IO.File]::ReadAllLines($profilePath)) }
  $original = $lines -join "`r`n"
  $sectionStart = $lines.IndexOf('[Framerate]')
  if ($sectionStart -lt 0) {
    $lines.Add('[Framerate]')
    $lines.Add("Limit=$limit")
  } else {
    $sectionEnd = $sectionStart + 1
    while ($sectionEnd -lt $lines.Count -and -not $lines[$sectionEnd].StartsWith('[')) { $sectionEnd++ }
    $limitLine = -1
    for ($lineIndex = $sectionStart + 1; $lineIndex -lt $sectionEnd; $lineIndex++) {
      if ($lines[$lineIndex] -like 'Limit=*') { $limitLine = $lineIndex; break }
    }
    if ($limitLine -ge 0) { $lines[$limitLine] = "Limit=$limit" } else { $lines.Insert($sectionStart + 1, "Limit=$limit") }
  }
  $updated = $lines -join "`r`n"
  if ($updated -ne $original) { [IO.File]::WriteAllText($profilePath, "$updated`r`n", [Text.Encoding]::ASCII) }
}

$targetGpu = if ($GpuProfile) { $GpuProfile } else { Get-PresentGpuProfile }
if (-not $targetGpu) {
  Write-SwitchLog 'No GPU in the manifest is present; nothing switched.'
  exit 1
}

$state = if (Test-Path -LiteralPath $statePath) { Get-Content -Raw -LiteralPath $statePath | ConvertFrom-Json -AsHashtable } else { @{} }

foreach ($gameKey in $manifest.games.Keys) {
  $game = $manifest.games[$gameKey]
  $targetProfile = $game.profiles[$targetGpu]
  if (-not $targetProfile) { continue }
  $activeGpu = $state[$gameKey]

  if (Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($game.exe)) -ErrorAction SilentlyContinue) {
    if ($activeGpu -ne $targetGpu) { Write-SwitchLog "${gameKey}: running, so left on $activeGpu." }
    continue
  }
  if ($targetProfile.rtssLimit) { Set-RtssLimit $game.exe $targetProfile.rtssLimit }
  if (-not $game.settingsFile -or ($activeGpu -eq $targetGpu -and -not $Reseed)) { continue }

  $settingsPath = [Environment]::ExpandEnvironmentVariables($game.settingsFile)
  if (-not (Test-Path -LiteralPath $settingsPath)) {
    Write-SwitchLog "${gameKey}: no settings file at $settingsPath; skipped."
    continue
  }
  $isIni = $settingsPath.EndsWith('.ini', [StringComparison]::OrdinalIgnoreCase)
  $copyName = if ($isIni) { 'settings.json' } else { Split-Path -Leaf $settingsPath }
  $managedIniKeys = if ($isIni) { @($game.profiles.Values | ForEach-Object { $_.settings.Keys } | Sort-Object -Unique) }

  if ($activeGpu -and $activeGpu -ne $targetGpu) {
    $outgoingDirectory = Join-Path $StoreDirectory "$gameKey\$activeGpu"
    New-Item -ItemType Directory -Force -Path $outgoingDirectory | Out-Null
    $outgoingCopy = Join-Path $outgoingDirectory $copyName
    if ($isIni) {
      Read-IniValues $settingsPath $managedIniKeys | ConvertTo-Json | Set-Content -LiteralPath $outgoingCopy -Encoding utf8
    } else {
      Copy-Item -LiteralPath $settingsPath -Destination $outgoingCopy -Force
    }
  }

  $savedCopy = Join-Path $StoreDirectory "$gameKey\$targetGpu\$copyName"
  if (-not $Reseed -and (Test-Path -LiteralPath $savedCopy)) {
    if ($isIni) {
      Update-IniFile $settingsPath (Get-Content -Raw -LiteralPath $savedCopy | ConvertFrom-Json -AsHashtable)
    } else {
      Copy-Item -LiteralPath $savedCopy -Destination $settingsPath -Force
    }
    $change = "restored the $targetGpu copy"
  } elseif ($isIni) {
    Update-IniFile $settingsPath $targetProfile.settings
    $change = 'applied the manifest settings'
  } else {
    Update-JsonFile $settingsPath $targetProfile.settings
    $change = 'applied the manifest settings'
  }
  $state[$gameKey] = $targetGpu
  $from = if ($activeGpu) { $activeGpu } else { '(none)' }
  $rtssNote = if ($targetProfile.rtssLimit) { ", RTSS limit $($targetProfile.rtssLimit)" } else { '' }
  Write-SwitchLog "${gameKey}: $from -> $targetGpu; $change$rtssNote."
}

$state | ConvertTo-Json | Set-Content -LiteralPath $statePath -Encoding utf8
