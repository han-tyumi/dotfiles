---
name: maintenance
description: Runs routine maintenance on this Windows machine. It runs `apploi` (pulls and applies the dotfiles, then upgrades winget and mise packages and checks the WinUtil pin), then a read-only health check covering chezmoi drift, Windows Update and drivers, pinned apps that fell behind, crashes, disks and Defender, and reports what needs the user.
when_to_use: User asks for routine maintenance, "the usual", updates, to update or upgrade everything, or to check the machine's health, on Windows.
---

# maintenance

Two passes: **sync and upgrade**, then **health check**. Then one report. Never
install drivers, firmware or WinUtil tweaks, commit, push, or uninstall anything
without the user's go-ahead. A UAC prompt focuses **No**, so before any step
that raises one, tell the user to expect it.

## 1. Sync and upgrade

Run `apploi` in the background (installers can take many minutes) and wait for
the notification:

```powershell
. $PROFILE; apploi *>&1 | Where-Object { $_ -notmatch '^\s*[-\\|/]?\s*$|█|▒' } | Out-String -Width 220
```

- **Local changes present, skipping pull**: the source tree holds uncommitted
  work, often another session's (a `tune-game` record, say). Leave it alone.
  `git fetch` and check `git status -sb` to say whether origin is ahead.
- **Targets left untouched**: run `chezmoi diff <target>` for each one. Adopt a
  wanted live edit with `chezmoi re-add <target>`. If the source should win, run
  `apploi -f`. Ask when it isn't clear which side is right.
- **`You cancelled the installation` / exit 1602**: a UAC prompt was declined.
  Machine-wide packages go through the elevated task without prompting, so the
  prompt came from a fallback or a new install. Tell the user to expect a
  prompt, then retry that package alone:
  `winget upgrade --id <id> --exact --silent --accept-package-agreements --accept-source-agreements --disable-interactivity`.
- **Git upgrade deferred**: a Git Bash is open, and this session has one. It
  lands on the first run with none open.
- Claude Code and mise upgraded while running take effect in new sessions.

## 2. Health check

```powershell
pwsh -NoProfile -File "${CLAUDE_SKILL_DIR}/scripts/health.ps1"
```

It changes nothing and takes about a minute. Act on each `!!` row:

| Row | What to do |
| --- | --- |
| Optional Windows Update item | Report it. Install only on request: `pwsh -NoProfile -File "${CLAUDE_SKILL_DIR}/scripts/install-updates.ps1" -TitlePattern '<part of title>'` (one UAC prompt). |
| Pinned package behind | Check its reason in `~/.config/winget/pins.json`. Self-updaters such as Bitwarden and Orca apply their update on restart. Orca hosts the agent sessions, so ask the user to restart it between sessions. The Claude desktop app and Zed update only while open: suggest opening them, or offer a one-off `winget upgrade --id <id>`. Held on purpose: PowerShell 7.7 (the machine stays on the 7.6 LTS MSI, which Microsoft Update patches) and ViGEmBus (retired project; GPD's controller tools need it). |
| Unpinned package behind | An upgrade failed or was cancelled; see the 1602 row above. |
| Elevated upgrade task missing or failed | Re-run `chezmoi apply` to reinstall it (one UAC prompt), or read `C:\Program Files\dotfiles\winget-elevated\last-run.log`. |
| WinUtil release newer than the pin | Before you suggest a bump, diff `config/tweaks.json` between the two tags (`gh api repos/ChrisTitusTech/winutil/contents/config/tweaks.json?ref=<tag>`) for every ID in `~/.config/winutil/config.json`. Confirm each ID still exists and summarize behavior changes. On approval, bump `$PinnedVersion` in the source's `dot_config/winutil/manage.ps1` and apply it. Running `winutil-apply` is a separate question: it needs UAC, edits HKLM, runs for about 10 minutes, and logs to `%LOCALAPPDATA%\winutil\logs`. |
| Command resolves to more than one install | A stale machine-wide copy is shadowing the current one. Offer to uninstall the stale copy (UAC). |
| mise bumps or prunable versions | Report them. Run `mise prune` only when asked: project configs that are no longer tracked can still want those versions. |
| Bugchecks or unexpected shutdowns | Read the dumps in `C:\Windows\Minidump`. A driver list parsed from the dump is often enough; WinDbg isn't required. |
| Low disk space | Report the biggest consumers and delete nothing without approval. |
| chezmoi drift, uncommitted source | Report it, as in pass 1. |

The script doesn't flag GPU drivers or BIOS, because they need a web lookup.
Compare the printed Adrenalin version and BIOS version with the newest releases
for this hardware. AMD's driver pages need an amd.com `Referer` header. If an
AMD driver update exists, warn that a driver swap on the iGPU + eGPU setup can
crash Windows mid-install, so the user should save their work first. A rerun of
the installer repairs a half-finished install.

## 3. Report

Lead with the outcome, then group:

- **Updated**: package `from → to`, including mise runtimes.
- **Needs you**: each decision, as a question.
- **Left alone on purpose**: the held pins above, so the same items don't come
  back as open questions next time.

Commit dotfiles changes straight to `main` when the user asks. Push only when
asked, after `gh api user --jq .login` confirms the account. After a reboot the
user asked for, re-run the health check and confirm the versions that were
waiting on it.
