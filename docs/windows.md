# Windows dotfiles — how it works

This machine runs the native-Windows profile (nushell + PowerShell, Zed, git,
Claude Code), provisioned with **winget** and **mise** instead of the Mac's
Nix/Homebrew stack. Everything is driven by **chezmoi** (the engine) and
**`apploi`** (the one command you run).

## The model

- **chezmoi** renders the source repo (`~/.local/share/chezmoi`, upstream
  `han-tyumi/dotfiles`) onto the machine: it writes config files to their real
  locations and runs provisioner scripts. `.chezmoiignore` decides what is Windows
  vs macOS.
- **`apploi`** is the one command that drives chezmoi, defined in both the nushell
  config and the PowerShell profile.

## `apploi`

Mirrors the Mac `apploi`: **plain `apploi` does everything**; each flag runs only
that step.

| Command | What it does |
|---|---|
| `apploi` | pull + `chezmoi apply` + winget upgrades (`~/.config/winget/upgrade.ps1`) + `mise upgrade` |
| `apploi -c` | config only: pull + apply, skip the upgrades (a quick sync) |
| `apploi -w` | upgrade winget packages only |
| `apploi -m` | upgrade mise plugins + runtimes (and regenerate the nushell activations) |
| `apploi -f` | overwrite targets edited or deleted since chezmoi last wrote them |

Every run prints a step line and checks GitHub for a newer WinUtil release. A dirty
working tree (mid-edit) skips the pull; a dirty submodule does not.

The apply runs `--no-tty`, so a drifted or hand-deleted target is reported and left
alone instead of prompting — a prompt hangs a run with a terminal attached and aborts
one without. Everything else in the same apply still lands; `-f` overwrites the listed
targets.

## What `chezmoi apply` does

1. **Writes config files** — nushell/pwsh config, the winget manifest, the WinUtil
   config, `CLAUDE.md`, etc.
2. **Runs provisioner scripts:**

| Trigger | Scripts |
|---|---|
| `run_after` (every apply; acts only on a difference) | `15-winget-elevated-task` (the elevated upgrade task; one UAC prompt when its copy changes) |
| `run_onchange` (re-runs when *its content* changes) | `10-winget` (install apps) · `20-mise` (runtimes, and mise's shims on the User PATH) · `30-nushell` (shell activations) · `35-registry-tweaks` (dev/privacy registry — self-elevates for the HKLM bits) · `55-remote-access` (gpd-win-max-2 layer: awake with the lid closed, Tailscale and Orca always up, nightly upgrades) |
| `run_once` (once, then recorded) | `25-orca-skills` · `50-clone-hero-launcher` (personal layer) · `60-nerdfont` · `70-psfzf` |

`35-registry-tweaks` pops a single UAC prompt, but only when its HKLM keys have
drifted. Windows features are **not** in this table — they're the opt-in
`windows-features` command (see below), kept out of the auto-apply path.

## Winget upgrades

Apps with an updater of their own are left to it: `~/.config/winget/pins.json` lists
them, each with its reason, and `10-winget` adds any declared pin that is missing
(never removing one set by hand — drop a pin from the list *and* run `winget pin
remove --id <id>`). Unknown-version packages are skipped as well. Everything else
goes through `upgrade.ps1`, which upgrades without anyone closing apps first:

- **Running portables** (mise behind an MCP server, a tray app): Windows refuses to
  delete a running exe but allows moving it, so the locked files of a package with
  an upgrade pending are moved into `%TEMP%\winget-inuse` first. The old process
  keeps running from there; the new version starts next launch. A failed upgrade
  gets its files moved back.
- **Machine-wide packages** (services, drivers and kernel tools: Tailscale,
  Everything, Git, and the `gpd-win-max-2` layer's GPU-Z, HWiNFO, RTSS and
  Sunshine) are the
  manifest entries marked `"Scope": "machine"`. Each of their installers would
  raise its own UAC prompt, and the prompt focuses **No**, so a stray keypress
  cancels it. They upgrade instead through a scheduled task,
  `\dotfiles\winget-elevated-upgrade`, that runs with highest privileges and
  takes no prompt. `upgrade.ps1` starts it before the unelevated pass and prints
  its log. The task runs a copy of `elevated-upgrade.ps1` and its allowlist kept
  in `C:\Program Files\dotfiles\winget-elevated`, which only administrators can
  write, so nothing unelevated can change what runs elevated. That copy is
  checked on every apply by `run_after_15-winget-elevated-task` and reinstalled,
  with one UAC prompt, only when it differs. Adding a package to the allowlist
  therefore always needs consent. Every other CLI is installed per-user
  (`"Scope": "user"`, e.g. gh and starship as winget portables), which never
  prompts. If the task is missing, as after a declined prompt, the machine-wide
  packages fall back to the unelevated pass and prompt as before.
- **Git** refuses to upgrade while any Git Bash runs — and an agent session nearly
  always has one. It is pinned and upgraded by the elevated task with `/SKIPIFINUSE`, which
  turns the refusal into a clean skip; `apploi` reports it deferred and it lands on
  the first run with no Git Bash open (e.g. right after a reboot).
- **WSL** needs elevation a silent winget upgrade lacks, so it goes through `wsl
  --update`, which prompts once.
- **PowerShell 7** is installed from its MSI by `10-winget`, not from the manifest:
  winget's default installer for it is the MSIX, which breaks the DISM cmdlets
  (WinUtil's known issue). The MSI is opted into Microsoft Update (`UseMU`, also
  asserted by `35-registry-tweaks`) and pinned, so Windows Update keeps it current.
- **Dropped links**: some winget builds report a portable's command alias added
  without creating it, taking `mise` or `claude` off PATH; missing links are
  recreated at the end (symlinks need Developer Mode, which `35-registry-tweaks`
  turns on).
- **Flattened User PATH**: an installer that appends to the User PATH through .NET
  rewrites it as `REG_SZ`, so its `%USERPROFILE%`/`%LOCALAPPDATA%` entries stop
  expanding and winget (the WindowsApps alias) and the mise shims drop off PATH.
  `upgrade.ps1` restores `REG_EXPAND_SZ` first and calls winget by its full alias
  path; already-open shells keep the broken PATH until restarted.
- **Machine-wide installs of per-user packages** (Hytale's launcher): winget can't
  upgrade across scopes, and a launcher in `Program Files` may not manage its own
  update either. Reinstall per-user with `winget install --scope user --force`,
  then uninstall the old one; game data in `%APPDATA%` is shared by both.

## Orca

Orca is a winget package (pinned: its in-app updater offers new releases, and its
installer would close running agent sessions). `25-orca-skills` installs its global
skills once with `npx skills add`, as the Mac activation does; Orca's updater owns
them after that. `~/.orca/keybindings.json` is shared with the Mac. The Orca CLI is
bundled but not on PATH until registered once from **Settings → Orca CLI**. App
settings live in `%APPDATA%\Orca`. To match the Mac on a profile with no
`profile-state.db`, copy `dot_config/nix-darwin/modules/shared/orca-settings.json` from this repo to
`profiles\local-default\orca-data.json` there before launching, then run
`orca plugin install stablyai.orca-catppuccin-theme` for the theme it selects.

With the `factory` layer on, this machine also runs the Orca factory: the bot
**Balrog** and its scripts under `~/.config/orca-factory` (the
`AGENTS.md` section "The Orca factory" says how it is built, how a repo joins, the
push guard each clone needs by hand, and how to recover the bot's files). Orca starts
the factory's scheduled checks without your shell, so `nu` and `gh` must resolve in a
new shell and Orca must be restarted after a PATH change.
`nu ~/.config/orca-factory/doctor.nu` checks the setup read-only, and
`nu ~/.config/orca-factory/upkeep.nu hold on` pauses the factory's own starts until
`hold off`.

The global git ignore lists `NUL`: on Windows Orca's agent hook can leave a file of that
name in a session's working folder.

Tailscale is a winget package, as on the Mac: it lets Orca Mobile reach this machine
off-LAN through its 100.x address. Sign in once with `tailscale up`.

With the `personal` layer on, `50-clone-hero-launcher` installs the Clone Hero
Launcher, which installs the game and updates both itself and the game. It isn't in
winget, and its download URL is a moving tag, so the script checks the installer
against the SHA-256 clonehero.net lists. The installer has no per-user mode, so the
run asks for one elevation, but it installs under `%LOCALAPPDATA%\Programs` so the
launcher can update itself without one. Installing the game is a one-time click in
the launcher (its default, `%LOCALAPPDATA%\Clone Hero`, is the path `games.json`
expects). Settings and scores live in `Documents\Clone Hero`, outside the game
folder, so game updates leave them alone.

## WinUtil tweaks

The debloat / privacy / QoL tweaks are captured in `~/.config/winutil/config.json`
(a flat list of WinUtil tweak IDs, pinned to a specific WinUtil version).

**How they're chosen:** WinUtil's *Standard* (recommended) preset as the base, plus
only what fits a gaming handheld that's kept minimal — removing what's never used
(OneDrive, Widgets, Windows AI, Store search results, Edge's extras), Explorer
quality-of-life, and handheld conveniences (no lock screen, battery percentage). Not
taken: anything a handheld needs (hibernation, Modern Standby, IPv6, Teredo for some
games), the "not for laptops" power plans, and visual-effects or background-app
switches that trade polish for little.

**Telemetry has one owner: WinUtil.** Its Telemetry, Activity, Location, Windows AI
and Edge tweaks cover what O&O ShutUp10 would, so ShutUp10 isn't used — one less
tool to keep current. Two values are written by both WinUtil and `35-registry-tweaks`
with the same result, which is harmless: Explorer's `LaunchTo` (a side effect of
removing Home and Gallery) and `POWERSHELL_TELEMETRY_OPTOUT` (machine scope from
WinUtil, user scope here).

They are **not** re-applied every sync — they're one-time system state — so apply
them deliberately:

```
winutil-apply
```

`winutil-apply` runs `~/.config/winutil/manage.ps1 -Apply`, which **self-elevates**
(one UAC prompt), downloads the pinned WinUtil build to `%LOCALAPPDATA%\winutil`, and
runs WinUtil's own headless `-Config` mode, passing on its exit code (logs land in
`%LOCALAPPDATA%\winutil\logs`). It runs WinUtil in Windows PowerShell, its native
host: under pwsh 7 the AppX removals load through a proxy that WinUtil's own
temp-file cleanup deletes mid-run. A config naming a tweak the pinned build lacks
fails the whole run before anything is applied.

WinUtil counts some missing targets as errors, so a re-run can end "Finished with
problems" over the `BagMRU` key once it's gone. `CscService` only warns, since Home
editions don't have it. Any other error in the log is real. `config.json` leaves out
`WPFTweaksDisableStoreSearch`: it targets `store.db`, which current Store builds name
`store-<guid>.db`, so it can only fail. Run it on a fresh machine, after a Windows
update resets tweaks, or after bumping the pinned version.

**Update flow:** `apploi` prints a yellow notice when a newer WinUtil release exists.
To take it: bump `$PinnedVersion` in `manage.ps1`, re-verify `config.json` still
matches (WinUtil renames tweak IDs across versions), then `winutil-apply`.

chezmoi's `35-registry-tweaks` owns the dev/registry tweaks WinUtil doesn't (Explorer
dev settings, LongPaths, Developer Mode, GameDVR, Windows Update driver delivery, PS7
telemetry opt-out), so the two tools don't fight over the same keys.

## Windows features

The captured optional features — .NET 2/3/4, legacy media (WMP + DirectPlay), a daily
registry-backup task, and the OpenSSH server — are enabled by the **`windows-features`**
command. It's opt-in (not run by `apploi`, since enabling them is slow and elevated),
self-elevates (one UAC prompt), and each step is a no-op when already enabled. Only the
OpenSSH server has a runtime footprint (an `sshd` service + inbound TCP 22); the rest
stay dormant until used. To turn SSH off: `Stop-Service sshd; Set-Service sshd
-StartupType Manual`.

## Drivers

Drivers update themselves through Windows Update: `35-registry-tweaks` sets
`ExcludeWUDriversInQualityUpdate` to 0, so Wi-Fi, Bluetooth, chipset and other
vendor drivers arrive with quality updates instead of waiting under Optional
updates. Windows Update only installs a driver it ranks above the installed one,
so it doesn't downgrade a newer GPU driver from the vendor's own tool.

The GPU is the one to watch. AMD Adrenalin (or Intel Graphics) owns it through its
own updater, and its drivers normally outrank the ones published to Windows Update.
If Windows Update ever replaces a known-good GPU driver, roll it back in Device
Manager and set the value to 1 here to keep drivers out of quality updates. The OEM
driver pack and BIOS/EC firmware stay hand-installed.

## Games in Steam

Launchers hand a game off to a process Steam never started, so a plain non-Steam
shortcut reports "Playing" for a few seconds and then stops. `game-launch.ps1` stands
in for it: start the game, find its process, block until it exits. Steam reports the
shortcut as running for exactly as long as that script lives, which is what makes the
game show on the friends list.

Four files in `~/.config/windows/`, all owned by the `personal` layer:

| File | Role |
|---|---|
| `games.json` | registry — launchers, and the games that use them |
| `game-launch.ps1` | the runner (needs PowerShell 7) |
| `game-launch.vbs` | wscript front so no console flashes; takes the game key |
| `steam-shortcuts.ps1` | writes the Steam shortcuts and their artwork from the registry |

Steam shortcut fields, where `<key>` is a `games` key from the registry. They are
written by `steam-shortcuts.ps1` (see [Shortcuts do not travel](#shortcuts-do-not-travel)):

| Field | Value |
|---|---|
| Target | `C:\Windows\System32\wscript.exe` |
| Start In | `C:\Users\<you>\.config\windows` |
| Launch Options | `"C:\Users\<you>\.config\windows\game-launch.vbs" <key>` |

Every game reuses that one script pair and differs only in the trailing key. Progress
goes to `%LOCALAPPDATA%\game-launch.log`, which is the first place to look when a
launch does nothing.

### Strategies

A launcher declares how to get past its Play button:

- **`uri`** — the launcher handles a launch URI itself; nothing else needed.
- **`cdp`** — drive the launcher's embedded browser, for clients whose URI only
  navigates. Battle.net needs this.
- **`direct`** — run the game executable, for launcher-less installs.

Only `cdp` has been exercised. `uri` and `direct` are written but unproven — nothing
on this machine uses them.

Finding the game once it starts is shared by all three, and is the part that has to
be right: the runner records the time, issues the launch, then polls for a process
whose image sits under the game's install directory and that started after the stamp.
That beats matching on the executable name, which is ambiguous (`WowClassic.exe` is
four products) and wrong whenever a launcher hands off through a stub that exits — a
switcher for StarCraft II and Heroes of the Storm, an anti-cheat shim for many Epic
titles, `PlayGTAV.exe` for Rockstar.

The install directory is **discovered, not configured**. A launcher entry points
`installDb` at the launcher's own database — `product.db` for Battle.net — and the
runner reads the path back out of it for the uid in question. That keeps the registry
free of per-machine paths, and means a drive letter that differs on another machine,
or a folder that moves at a release, needs no edit. A game entry may still set
`installDir` to override, and if neither resolves the runner falls back to matching on
the name alone. The log line records which happened, and it is worth checking: a
failed lookup is invisible from the outside, because the fallback still launches the
game.

Notes for the launchers not yet configured here, none of them verified on a machine:

| Launcher | Approach |
|---|---|
| GOG | `direct` — DRM-free; going through Galaxy is discouraged |
| Ubisoft | `direct` is better than `uri`; games start `upc.exe` themselves, and the Steam overlay is reported to break when launched through the client |
| Epic | `uri`, but the short `apps/<AppName>` form was removed — current is `com.epicgames.launcher://apps/<Namespace>%3A<CatalogId>%3A<AppName>?action=launch&silent=true`, with the ids read from the `.item` manifests in `%PROGRAMDATA%\Epic\EpicGamesLauncher\Data\Manifests` |
| Riot | `RiotClientServices.exe --launch-product=<x> --launch-patchline=live`; note a League *match* is a different process from the client, so track the game directory |
| Rockstar | No documented URI or CLI for launching a specific title; the worst fit |

Every one of these clients is CEF, so `cdp` is in principle available for all of them,
but the flag only takes effect at a cold start — reaching it means killing a client
that is already open. Treat it as the last resort it is for Battle.net. Riot shipped
such a port and then removed it in a patch, which is the standing risk: a vendor can
withdraw that surface, and the selectors are remote-served anyway.

### Why Battle.net needs `cdp`

`battlenet://<uid>` only opens the client on that game, and `--exec="launch_uid <uid>"`
selects the product without pressing Play. Nor can the launcher's credentials be
reused: Battle.net mints a single-use token per Play press and writes it to
`HKCU\Software\Blizzard Entertainment\Battle.net\Launch Options\WoW`, and replaying a
spent one gets an external-auth challenge the client cannot answer. Pressing Play is
the only way in.

The client is a CEF app that leaves remote debugging unset, so starting it with
`--remote-debugging-port` exposes a DevTools endpoint on the game list page. The
runner clicks `button.play-btn.play-action` over that protocol. Selecting by class
rather than screen coordinates keeps it independent of DPI scaling, window position
and layout: a promo takeover painted over the button does not block a dispatched
click, and the page is never marked inert.

Two guards before it clicks — the button label must read exactly `Play`, so a pending
patch showing `Update` is never triggered, and where `productMatch` is set the product
selector must contain it.

While the game runs, the client's DOM is reachable by any local process on
127.0.0.1:9222. Loopback-only and bounded to the session, but it is a real widening of
that surface.

The port can only be attached at a cold start, which shapes what happens to the
client around a launch:

| Before the shortcut | During | After the game exits |
|---|---|---|
| Battle.net closed | started with the port | closed |
| Battle.net open | **force-restarted** with the port | reopened as it was, without the port |

The instance carrying the port is always closed at exit, for two reasons: the port
should not outlive the session, and any process this script starts lands in the tree
Steam watches — left running, it keeps the shortcut reading as "running" after the game
has closed. The reopened client is started through WMI's `Win32_Process.Create`, which
parents it under the WMI host rather than under the script, so it sits outside Steam's
tree. The restart on the way in is the one visible cost: a download in progress is
interrupted, though Battle.net resumes it on relaunch.

### Adding a Battle.net game

Read the uid off the machine rather than trusting a list: the `Product` column of
`.build.info` in the install folder, or the `Games` keys in
`%APPDATA%\Battle.net\Battle.net.config`.

```json
"overwatch": { "launcher": "battlenet", "id": "pro", "process": "Overwatch" }
```

`process` is the name without `.exe`. The install directory is looked up from the uid,
so it does not belong here — set `installDir` only to override a lookup that comes back
wrong. `productMatch` is optional and belongs only on games whose client shows a
version dropdown; setting it where there is no selector leaves a guard that can never
pass.

| Game | uid | Process | Selector |
|---|---|---|---|
| WoW retail | `wow` | `Wow` | version |
| WoW Classic Era | `wow_classic_era` | `WowClassic` | version |
| WoW Forever | `wowf` | `Wow` | version |
| Overwatch 2 | `pro` | `Overwatch` | none |
| Diablo IV | `fenris` | `Diablo IV` | none |
| Diablo II: Resurrected | `osi` | `D2R` | none |
| Hearthstone | `hsb` | `Hearthstone` | none |
| Heroes of the Storm | `hero` | `HeroesOfTheStorm_x64` | none |
| StarCraft II | `s2` | `SC2_x64` | region — unsupported |

StarCraft II and Heroes of the Storm start a switcher that exits once the real binary
is up. Because the runner polls by name instead of waiting on what it started, that
handoff is invisible — point `process` at the final binary.

### Known limits

- **Region pickers cannot be automated.** StarCraft II, Diablo III and Warcraft III
  put a region dropdown over Play with no way past it unattended.
- **The selectors are remote-served.** `play-btn` and friends come from
  `content-ui.battle.net` and appear in no installed file, so they can change with no
  client update. That is why they sit in `games.json` — a break is a config edit, not
  a code change.
- **Executable names are shared.** `WowClassic.exe` covers four WoW products, `WowB.exe`
  two, and `Wow.exe` both retail and Forever, so the process name alone cannot tell
  flavors apart when several are installed.
- **Call of Duty is a poor fit**: `cod.exe` is a shared shell across several titles.
- **A uid can expire.** A beta has its own uid, executable and flavor folder, none of
  which carry over to the release. The symptom is a shortcut that opens the client and
  stops with `wrong-product` in the log; re-read the uid and the executable name off the
  machine.

### Shortcuts do not travel

Steam Cloud syncs neither `shortcuts.vdf` nor the `config/grid/` artwork beside it;
both are per-machine. Non-Steam games appearing on another device is Remote Play
advertising from a running host rather than sync — they vanish when that host's Steam
closes. `steam-shortcuts.ps1` rebuilds them from `games.json` instead: every game with
a `steam` block gets a shortcut, matched by name, so a rerun updates rather than
duplicates.

```json
"clone-hero": {
  "launcher": "standalone",
  "exe": "%LOCALAPPDATA%\\Clone Hero\\Clone Hero.exe",
  "steam": {
    "name": "Clone Hero",
    "steamGridDb": "Clone Hero",
    "art": { "portrait": "https://cdn2.steamgriddb.com/grid/....png" }
  }
}
```

- A game behind a `uri` or `cdp` launcher gets the wscript shortcut from the table
  above. A game with no launcher, or a `direct` one, gets its `exe` as the target.
- Artwork slots are `portrait`, `wide`, `hero`, `logo` and `icon`. A URL pinned under
  `art` always wins. An empty slot is filled with SteamGridDB's top-scored image for
  `steamGridDb` (a game id, or a name to search), and the script prints the URLs to
  pin so every machine shows the same art. A slot that already has a file, such as
  art set by hand in Steam, is left alone.
- The SteamGridDB lookup needs a free API key (steamgriddb.com, Preferences → API),
  stored once per machine with a hidden prompt. Fully pinned games need no key.

  ```bash
  pwsh -NoProfile -File ~/.config/windows/steam-shortcuts.ps1 -Setup
  ```
- Steam rewrites `shortcuts.vdf` when it exits, so the script writes it only while
  Steam is closed, keeping the previous copy as `shortcuts.vdf.bak`. Artwork is
  written either way.

```bash
pwsh -NoProfile -File ~/.config/windows/steam-shortcuts.ps1
```

## Device layer: `gpd-win-max-2`

Pieces that only make sense on the GPD Win Max 2 live in their own layer, so other
Windows machines never get them. Today that is the `tune-game` Claude Code skill and the
winget packages it drives. Given
a game, it finds and backs up the game's settings, tunes them for this handheld's
eGPU setup, and checks for a steady 60 fps with PresentMon captures. It writes each
game's results to `games/<game>.md` in the chezmoi source, so they land in the repo.

To enable it, edit `~/.config/chezmoi/chezmoi.toml` so that
`layers = "personal gpd-win-max-2"`, then run `apploi -c` (its `apply --init`
regenerates `layerList`). `chezmoi init --promptString` alone keeps an existing
`layers` value. On a fresh machine, pass the layers to `bootstrap.ps1` or set
`$env:DOTFILES_LAYERS`.

The tools the skill drives (`Intel.PresentMon.Console`, `TechPowerUp.GPU-Z`,
`REALiX.HWiNFO`, `Microsoft.WinDbg`) come from the layer's winget manifest,
`~/.config/winget/layers/gpd-win-max-2.json`, which `10-winget` imports only while the
layer is on; `apploi` upgrades them like any other package. The AMD driver, the TDP
tool (Motion Assistant) and RTSS stay manual, and so does the Performance Log Users
membership that lets PresentMon run unelevated (elevated:
`Add-LocalGroupMember -SID S-1-5-32-559 -Member $env:USERNAME`, then sign out and back
in). Turning the layer off leaves `~/.claude/skills/tune-game`, that
manifest and the installed tools behind; remove them by hand.

### Remote access

The layer keeps the GPD reachable and up to date while you're away from it.
`55-remote-access`, which needs no elevation, sets up four things:

- **Power**: on the charger it never sleeps or hibernates and closing the lid does
  nothing; on battery a closed lid still sleeps.
- **Tailscale** stays connected with nobody signed in (`tailscale set --unattended`).
- **Orca** opens at sign-in, from the user's `Run` key.
- **`NightlyUpgrade`**, a scheduled task, runs `apploi -Winget -Mise -Unattended` at
  05:00 while you're signed in. `-Unattended` leaves out whatever would wait on a UAC
  prompt: WSL, and machine-wide packages the elevated task doesn't cover, such as
  Nushell. It never applies the dotfiles. The last run's output is in
  `%LOCALAPPDATA%\dotfiles\nightly-upgrade.log`.

The layer's
winget manifest installs **Sunshine** (`LizardByte.Sunshine`), a game-streaming host
that runs as a service; connect to it with Moonlight (iPhone, or the Mac's
`moonlight` cask from the personal layer) through the GPD's Tailscale address. Pair
once from Sunshine's web UI at `https://localhost:47990`.

Leave the lid open for Sunshine: with it closed and no other display connected,
Moonlight gets no picture, and `sunshine.log` repeats `Failed to collect path source
data`. Everything else keeps working. To keep the room dark, turn the brightness down
to 0%, which leaves the stream alone. An HDMI dummy plug should give Sunshine a display
with the lid closed, but is untested. A virtual display driver is the riskier way: a
graphics driver update with one installed can leave the PC starting to a black screen.

Windows Update installs by itself and restarts outside its active hours. Orca and the
nightly task need a signed-in session, so after a restart someone has to sign in,
through Sunshine if nobody is at the machine, unless Windows does it: **Settings →
Accounts → Sign-in options → Use my sign-in info to automatically finish setting up
after an update** is meant to sign back in, locked, after an update restart or
`shutdown /g`, but not after a power cut.

## Deferred

- **Device-specific categories**: a Windows gaming category (RTSS, Steam) has no
  manifest yet, and Fallout 4 config is still uncaptured.
