# AGENTS.md

This file provides guidance to coding agents working in this repository.

## Repository Overview

This is a personal dotfiles repository managed by chezmoi, primarily for macOS (aarch64-darwin), with a lighter native-Windows profile for Windows machines. The macOS environment is built from:
- **Nix Darwin** with flakes for system-level package management
- **Home Manager** for user-level configuration
- **mise** for language version management
- **Homebrew** for macOS-specific applications

Windows can't run the Nix/Homebrew stack, so the same chezmoi source drives a
lighter native-Windows profile (shell + editor + Claude Code) provisioned with
**winget** and **mise** instead of Nix — see [Bootstrap on Windows](#bootstrap-on-windows).

## Architecture

### Layers

Configuration is composed from **layers**, selected per machine by chezmoi data:

- **shared** (`modules/shared/`) — always applied: dev core plus every-machine apps
- **in-repo layers** (`modules/<name>/`) — e.g. `personal`: hobby/games/media, personal
  git identity, V/Roc, personal mise runtimes. A layer needs no Nix modules: the
  `gpd-win-max-2` device layer is only a `.chezmoilayers/` manifest gating its
  targets (the `tune-game` skill and a winget manifest in `dot_config/winget/layers/`),
  and so is `factory`, the Orca factory (see [The Orca factory](#the-orca-factory))
- **overlay layers** (`overlays/<name>/`) — private repos declared per machine in
  chezmoi data and cloned by a chezmoi external next to the flake. Their
  `darwin.nix`/`home.nix` are imported when the layer is enabled, and chezmoi
  templates splice optional fragments from them (e.g. `claude-permissions.json.tmpl`
  into the Claude Code allow list, `agents.md.tmpl` into `~/.agents/AGENTS.md`). Home
  Manager symlinks an overlay's `skills/` into both `~/.agents/skills/` and
  `~/.claude/skills/` via `mkOutOfStoreSymlink`, so the clone stays the live,
  editable copy. Shared skills differ: they are chezmoi-managed copies under
  `dot_claude/skills/`, so you edit the source and `chezmoi apply`.

**Shared skills** are real copies under `dot_claude/skills/`, which Claude Code reads as
`~/.claude/skills`; a layer's `.ignore` file lists the ones it owns.

**Agent instructions** are written once. `dot_agents/AGENTS.md.tmpl`
renders `~/.agents/AGENTS.md` from `.chezmoitemplates/agent-conventions.md` plus each
layer's `agents.md.tmpl` fragment (in-repo `modules/<name>/` first, then overlays).
Claude Code gets it through an `@` import in
`dot_claude/CLAUDE.md.tmpl` (the destination file is still `~/.claude/CLAUDE.md`,
hence the import; the template also carries the RTK import). Windows does not apply
`~/.agents`, so there `CLAUDE.md` renders
the conventions inline. Put a rule in `agent-conventions.md` if it applies everywhere and in
a layer's fragment if it does not; never edit the rendered files.

A layer may exist in-repo, as an overlay, or both; any combination of layers works.
Selection flows from chezmoi data into the flake through the generated `machine.nix`:

```bash
# Space-separated; overlays are name=url pairs. --prompt makes the promptStringOnce
# prompts take these values even when the machine already has a selection, but it
# re-asks every one of them: pass both keys, or the missing one blocks on a prompt
# (Enter clears it).
chezmoi init --prompt --promptString "layers=personal work,overlays=work=git@github.com:user/repo.git"
chezmoi data   # inspect current selection
```

`machine.nix` derives `hostname` from `scutil --get LocalHostName` (what
`darwin-rebuild` matches flake attrs against), not `.chezmoi.hostname` — they differ.

The flake exposes eval-only fixtures: `test-minimal` (shared only), `test-<name>` for
each in-repo layer, and `test-all` (every in-repo layer plus any overlay clone present
on disk):

```bash
nix eval ~/.config/nix-darwin#darwinConfigurations.test-all.system.drvPath
```

Eval only instantiates. A change that moves package versions — a channel bump above
all — also needs a build, because a derivation that fails (a package's own test
suite, a nushell plugin compiled against a different nu) evaluates fine:

```bash
nix build --no-link ~/.config/nix-darwin#darwinConfigurations.test-all.system
```

Caveats:
- Toggling a layer **off** orphans already-applied files (chezmoi never removes
  newly-ignored targets): manually `rm` a disabled layer's leftover targets;
  Homebrew's zap cleanup (`--force-cleanup --zap` extraFlags) removes the
  casks/brews itself. On Windows nothing uninstalls a layer's winget packages, and
  `apploi` keeps upgrading them, so `winget uninstall` them by hand.
- Renaming the Mac (LocalHostName) breaks `darwin-rebuild`'s attr lookup until the
  next `chezmoi apply` re-renders `machine.nix` — the failure is loud, the fix is
  one apply.
- `bootstrap.sh` clones enabled overlays (with a prompted ssh key) before the first
  apply, so the initial rebuild already includes them. If bootstrapping by hand
  instead: clone overlays before the first rebuild — chezmoi's own external clone
  may lack ssh auth, and external clone failures are non-fatal and easy to miss
  (the flake just builds without the layer until the clone lands); each overlay
  repo's README documents its exact clone command.

### Where a change goes

When adding or moving config, decide its owner in this order:

1. **Work-account data, internal tooling, secrets** → the overlay's clone, not
   this repo. This repo only wires generic machinery (the external clone, the
   fragment splices, `machine.nix`'s layer list) — never an overlay's URL,
   hostnames, or target names.
2. **Hobby/personal-machine things** (games, the personal git identity, V/Roc,
   Steam) → an in-repo layer: `modules/<name>/`, `.chezmoiscripts/<name>/`, a
   `conf.d/<name>.toml` fragment, gated by `.chezmoilayers/<name>.ignore`.
3. **Every machine, Windows included** → `modules/shared/` and the shared
   targets — provided the target is Windows-safe; anything the `.chezmoiignore`
   Windows block skips is Mac-profile work.
4. **Unsure between shared and a layer** → put the *mechanism* in shared and
   the *content* in the layer: Nix options claimed with `lib.mkIf` on
   `machine.layers` membership, chezmoi templates that splice per-layer
   fragments (`claude-*.json.tmpl`, `agents.md.tmpl`, `factory-repos.toml.tmpl`),
   mise `conf.d` fragments.
   A layer then adds content without shared ever naming it, and demoting
   shared→layer later is just moving the fragment.

Ask chezmoi for the selection instead of trusting memory: `chezmoi data`
(`layerList`, `enabledOverlays`). An overlay clone carries its own `AGENTS.md`
and README, so an agent started inside one has the map back to this
checkout; an agent started here finds the clones under
`~/.config/nix-darwin/overlays/`.

### Configuration Hierarchy

1. **Chezmoi Layer** (root level): Manages all dotfiles with templating support
   - `.chezmoi.toml.tmpl`: Main chezmoi config with layer prompts
   - `.chezmoiexternals/`: External resources (git repos, archives), one file per
     concern; plain TOML except the data-driven overlays template
   - `.chezmoilayers/<layer>.ignore`: Targets owned by a layer — regular files and
     external targets alike — ignored (and the externals skipped) when the layer is off
   - `.chezmoiignore`: Always-ignored paths plus a generic loop over `.chezmoilayers/`.
     An external is gated by its own target path, so a directory that contains one
     needs the `dir/**` form — a bare `dir` skips the regular files under it and
     still fetches the external
   - `.chezmoiremove`: Destination paths deleted on every apply — the only way to
     converge a target that is no longer in the source state, since chezmoi leaves
     already-applied files in place

2. **Nix Darwin Layer** (`dot_config/nix-darwin/`): System configuration
   - `flake.nix`: Inputs/outputs; assembles modules per `machine.nix`
   - `machine.nix.tmpl`: Per-machine hostname/username/layer list (chezmoi-rendered)
   - `modules/shared/{darwin,home}.nix`: Always-on system + Home Manager config
   - `modules/<layer>/{darwin,home}.nix`: In-repo layer config (e.g. `personal`)
   - `overlays/<layer>/{darwin,home}.nix`: Overlay layers (external clones, not in this repo)

3. **Tool Configuration Layer** (`dot_config/`): Individual tool configs
   - `mise/config.toml`: Language runtime versions (personal/work runtimes layer in via `conf.d` fragments)
   - `starship.toml`: Shell prompt configuration

### Nix Darwin Structure

The Nix configuration uses a flake-based setup:
- `flake.nix` defines inputs (nixpkgs, nix-darwin, home-manager) and a `mkSystem`
  that imports `modules/shared` plus each enabled layer's modules from `modules/<name>`
  and `overlays/<name>` (missing files skipped)
- `*/darwin.nix` modules handle system-level concerns:
  - Homebrew taps, brews, casks, and Mac App Store apps
  - System defaults (Dark mode, finder settings, the Terminal.app profile +
    its nushell shell command, etc.)
  - User packages installed via Nix
- `*/home.nix` modules configure the user environment:
  - Shell configurations (nushell, zsh)
  - Git configuration with conditional includes for work/personal
  - Development tools and their settings
  - Session variables and PATH configuration
- List options (casks, packages, `git.includes`) merge across modules; a layer can
  claim a default-when-absent option with `lib.mkIf` on `machine.layers` membership
  (e.g. an overlay's git identity becomes global default when `personal` is off)

### Run Scripts

Chezmoi runs scripts in lexical order of their source path, and `.chezmoiscripts/`
entries sort before repo-root scripts; the installers therefore live in
`.chezmoiscripts/0-install/`, whose leading digit sorts before any layer directory:
- `.chezmoiscripts/0-install/`: One-time installers, ordered before every layer's
  scripts
  - `run_once_after_1-homebrew-nix.sh`: Installs Homebrew and Nix
  - `run_once_after_2-nix-darwin.sh`: Installs Nix Darwin (channel ref read from
    the flake's nix-darwin input)
  - `run_once_after_3-claude-code.sh`: Installs Claude Code
- `run_onchange_after_*`: Scripts that run when tracked files change
  - `1-mise-config.toml.tmpl`: Upgrades and installs mise tools
  - `3-claude-mcp.sh`: Removes the retired github MCP registration (kept until
    every machine has converged)
- `.chezmoiscripts/<layer>/`: Layer-owned scripts; they derive their layer name from
  their own path (`.chezmoi.sourceFile`) rather than hardcoding it
  - `personal/run_onchange_after_v.sh.tmpl`: Updates V; renders empty (skipped)
    unless `~/v` exists (the V external)

A post-install step that depends on a Homebrew/cask tool belongs in a Home
Manager `home.activation` entry, not a `run_onchange` script. Home Manager
activation runs after the Homebrew bundle within the same `darwin-rebuild
switch`, so the freshly installed tool is on hand; a `run_onchange` script runs
earlier during `chezmoi apply`, before `apploi`'s switch installs the tool, so on
an already-provisioned machine it skips on the first apply and only fires on the
next one. `modules/shared/home.nix` has two: `agentBrowserChrome` fetches
agent-browser's Chrome for Testing build right after the brew lands, and `rtkInit`
re-runs `rtk init` after the bundle has upgraded rtk, so the `~/.claude/RTK.md`
rtk generates always comes from the rtk that is installed. Keep a step
as a `run_onchange` script when it instead needs chezmoi templating over layer
files (as `1-mise-config` does).

`ghStackExtension` is a third activation entry for a different reason: it depends
on no Homebrew tool, but `gh stack` is a gh extension whose nixpkgs package trails
the channel, so installing it from activation re-runs the upgrade on every switch
instead of pinning the machine to the packaged build.

`orcaSkills` is a fourth, and deliberately only a first-install: Orca's global
skills (`orca-cli`, `orca-computer-use`, `orchestration`) are installed by
`npx skills add`, which records provenance in `~/.agents/.skill-lock.json` so the
Orca app's own updater can rewrite the copies under `~/.agents/skills` (symlinked
into `~/.claude/skills`). Chezmoi never tracks those files — a tracked copy would
read as "Needs attention" to the app updater and churn diffs; the activation entry
just guarantees the install on a fresh machine, guarded by the placement's absence.
Windows mirrors it with `run_once_after_25-orca-skills.ps1` and installs Orca itself
as the pinned winget package `StablyAI.Orca`.
Orca's user settings split three ways. `~/.orca/keybindings.json` is shared and
checked in; `~/.orca/jira-sites.json` and `jira-tokens/` are work account data
(and secret) and stay out of shared. The global app settings themselves live in a
SQLite store (`profiles/local-default/profile-state.db`), the only ordinary
writable backend: startup ignores edits to the compatibility JSON
`orca-data.json`, and the one adoption path (`orca profile state rollback
--current-json`) requires a quit app and replaces the whole state rather than
merging. So `dot_config/orca-setup/settings.json` holds the settings every machine
should have, and reaches Orca once: where Orca has no data folder yet, chezmoi
places it as the profile's `orca-data.json`, which the first launch imports. On a
machine already in use, `nu ~/.config/orca-setup/check.nu` prints each setting,
theme plugin and Orca skill that differs, and you change it in Orca. The file keeps
only values that differ from Orca's defaults, and nothing private or particular to
one machine; Jira task-source prefs stay out (work). `docs/orca.md` lists what is
still done by hand on a new machine.

### The Orca factory

The `factory` layer runs an Orca bot, **Pallas**, as the lead of a small coding
factory: it takes your requests and labelled issues, starts Claude Code workers in
worktrees, and brings you each finished pull request to approve or to merge yourself.

- **The bot definition** — `dot_orca/bots/pallas/` (`SOUL.md`, the lead's
  skills, and two settings files under `.claude/`) and the worker skill
  `dot_claude/skills/factory-worker/`. `.chezmoiignore` skips the bot folder until
  `~/.orca/bots/pallas/bot.json` exists: Orca creates the folder itself and will
  not adopt one that is already there, so the bot is made in Orca first and chezmoi
  manages its files from the next apply on. Orca names the folder after the name the bot
  is created with, and a rename leaves it: create the bot as `Pallas`. The policy's
  `bot_folder` holds the folder's name.
- **The scripts** — `dot_config/orca-factory/` → `~/.config/orca-factory/`:
  `factory.nu` (jobs), `intake.nu`, `upkeep.nu` (detectors, the digest, the hold),
  `provision.nu` (the bot's automations; run by hand), `doctor.nu` (read-only checks),
  `lib.nu`, `feedback.nu` (what people write on a pull request, below), `history.nu` (what
  happened on a job, below), `as-bot` (the factory's own GitHub identity, below),
  `guard-push` (the push guard below), the rendered `policy.toml` and `routing.md`. Their
  state is under `~/.local/state/orca-factory/`. Both CI jobs run
  `.github/scripts/*-tests.nu`, and the Windows job checks the rendered policy's rows.
- **Who writes what** — chezmoi alone writes `SOUL.md`, `skills/`, the bot's two
  settings files, the worker skill and `~/.config/orca-factory` (except
  `repos.local.toml`); the bot writes `MEMORY.md` and `memory/`; Orca writes the
  bot's `AGENTS.md`, `CLAUDE.md` and `bot.json`; the scripts write their state folder.
- **Small lead chats** — the two settings files keep the lead's chats small by turning
  off what it never uses. A new Claude Code tool or skill that shows up in the lead's
  chats is measured, then added to the files.
- **Repos join on first use** — an `[owners."<owner>"]` row in the policy covers every repo
  of that owner's, and a `[repos."<owner>/<name>"]` row changes a key for one repo. The first
  job for a repo that Orca does not list makes it join: `factory.nu job` clones it to
  `<clone_root>/github.com/<owner>/<name>` (`clone_root` is a key of the policy), sets the
  push guard (below), makes the two labels that intake reads and adds the clone to Orca last.
  A clone that is there already is used as it is; a repo with no commit yet cannot join.
  `factory.nu join --repo <owner>/<name>` does the same without a job. A repo you added to
  Orca yourself takes jobs as it is, and its first one sets the push guard; `join` makes
  whatever else it lacks, which is the two labels, and points `gh` at the repo itself where it
  would take another one: in the clone of a fork, whose parent it takes, and in one with
  several remotes, which `doctor.nu` warns of. `factory.nu repos --all` also lists your own
  repos (those under the login `gh` is signed in as) that have not joined, without archived
  ones, forks and empty ones. A repo renamed on GitHub needs the origin of its clone set to
  the new address: until then `doctor.nu` warns, and a job under the new name is refused.
  Intake, upkeep and the sweep read only repos that Orca lists.
- **Rows** — `policy.toml.tmpl` splices each enabled layer's
  `factory-repos.toml.tmpl`, then `~/.config/orca-factory/repos.local.toml`, an
  untracked file on the machine. A tracked fragment names public repos only; a private
  repo's row, and the `[rates]` table, go in `repos.local.toml`, so no tracked file
  names a private repo or holds a cost figure. A row takes effect at the next
  `apploi -c`. A row's `review_min` sets the lowest review level its jobs get, and
  `landing = "excluded"` keeps a repo out. A repo with no row of its own or its owner's takes
  no job and no upkeep; a repo given a row in both a fragment and `repos.local.toml` is a TOML
  error that stops every script until one row goes. `doctor.nu --repo <owner>/<name>` prints
  what a repo lacks before it joins. In the dotfiles repo upkeep only reports. The pins
  detector finds no pin there, since the mise pins render from
  `dot_config/mise/config.toml.tmpl`; the security detector is silent in any repo whose
  Dependabot alerts are off, which the doctor warns of.
- **Jobs in this repo** — the clone the factory is made from takes a job only when its own
  row says `landing = "ask"`; its owner's row does not open it. `personal`'s fragment opens
  it on the Mac profile (a job asked for on another system is refused), with
  `review_min = "risk"`, the highest review row, for every job, and with `intake = false`,
  so a label alone starts nothing: a job starts from your request, a chosen idea or an
  issue you pick from the list. The row's `protected_extra` adds to the protected paths the
  factory's own files, the agents' rules and permissions, chezmoi's own config, run scripts
  and externals, the bootstrap scripts, the `~/.local/bin` commands, and the git and ssh
  config that chezmoi writes. The Nix modules (which hold the Mac's git identity and
  signing), the mise and winget lists and the other templates are not protected, though
  `apploi` runs or installs from them. Protection is a rule for the worker and blocks
  nothing by itself: the worker changes a protected path only when your request names it,
  or after you allowed it when the worker asked, and the ask for the merge lists the
  protected paths the pull request touches. The tests and this file are protected by
  default (`.github/**`, `**/AGENTS.md`), so a request that needs them names them. A job
  works in its own worktree and opens a pull request like any other, whose text is public:
  it names no private repo, machine or person. It never runs `chezmoi apply`, `apploi` or a
  rebuild, so a merged change reaches a machine only when you run `apploi` there (`-c` is
  enough for the factory's own files). Until the source has pulled it the doctor fails
  there; the doctor does not see whether the change was applied. `apploi` skips its pull
  while the source has uncommitted changes, and with commits of your own that are not
  pushed yet the pull cannot fast-forward: `git pull --rebase` in the source brings the
  two together. The doctor also fails for this clone until the push guard is set in it,
  which the first job does (or the two commands below). The guard then refuses a push to
  `main` from a linked worktree of this checkout, an agent's own included, so land on
  `main` from the main checkout.
- **The push guard** — goes in the clone's own config, which its worktrees share. It is set
  when a repo joins, and by every job whose clone lacks it; `doctor.nu` fails for a clone
  without it. From a worktree that `as-bot setup` prepared, it also refuses to push an unsigned
  commit to a branch. To set it sooner, on either OS, run
  `factory.nu join --repo <owner>/<name>`, or by hand:

  ```bash
  git -C <clone> config hook.factory-guard-push.event pre-push
  git -C <clone> config hook.factory-guard-push.command '~/.config/orca-factory/guard-push'
  ```
- **Its own GitHub identity** — with a GitHub App set up on the machine, the factory's
  commits, pushes, PRs and comments are the app's (`<slug>[bot]`), through `as-bot`. A worker
  pushes with `as-bot push`, which first has GitHub sign the new commits, so their ids change
  at the push.
  Merges, and the issues and chats you write, stay yours. The app is a private one on your
  account, with write access to contents, issues, pull requests, actions and workflows,
  and installed on every repo the factory may work in. Its webhook is optional (see
  **GitHub events** below). Its two files go in `~/.local/state/orca-factory/app/`, by
  hand and never in this repo: `app.json` (`{"slug", "client_id", "bot_id"}`, where
  `bot_id` is the `id` that `gh api 'users/<slug>[bot]'` prints) and `key.pem`, the
  private key. Without `app.json` the factory acts under your login, and does not see what
  the app opened, so every machine that runs the factory needs both files. A job keeps the
  identity it was opened with. A repo joins only when the app is installed on it, which
  installing it on all your repos settles: `doctor.nu` fails for a listed repo without it,
  and `doctor.nu --repo` has a line for it.
- **Approving a pull request** — a reviewed one waits on its item with an `Approve` button,
  and with the app set up it also asks for your review on GitHub. The button or an approving
  review merges it, at the reviewed commit only: a new commit, further work or anything you
  write on the item after it takes the approval back. Only your answer to a later question of
  the job's own leaves the button's approval standing, unless it refuses. With
  `carry_approval = "conflict"` in a repo's row or its owner's, an approval holds through an
  update that only resolved conflicts with the base and, when it moved the head, passed review
  again with nothing found. Anything else after it still takes it back, and so does work that
  was still under way when you gave it. A review's findings, small ones too, go back to the worker
  before you are asked. When a second review in a row asks for changes, or two rounds after
  a pass still leave more than nits, a fresh planner steps back once: it looks for the cause and
  decides whether the work carries on, restarts another way or needs your choice (your
  answer then goes to a new planner). Both counts start anew when you add something. The ask
  begins with what happened on the job, then says where the work differs from what was asked,
  and lists the findings still open, with the worker's reasons.
  Merge it yourself and the factory closes the job. For a change, answer the item in your
  own words, or on GitHub in a repo that has `pr_feedback` on (below); in any other,
  "Request changes" there takes an approval back but starts no work. GitHub takes no review
  of your own pull request, so without the app there is only the button and the merge.
- **Reviewing on GitHub** — with `pr_feedback = "on"` in a repo's row or its owner's, and the app set up,
  what you write on the factory's pull request there goes to the worker as your words: a
  review, a comment on a line or one in the conversation. A 👀 shows that it was taken up,
  and goes away once it is answered. The worker makes the change or answers the question, and
  the factory posts the answer under your comment. An answer that names a folder of the machine or a private repo is shown
  on the item instead. Your words take an approval back, also those in an approving review
  unless they are only thanks or an "LGTM"; "merge it" in a comment is no approval. After a
  question of the factory's a short "yes" or "ok" is an answer, in an approving review too. What
  other people write starts no work: it is shown on the item, and you say there what to do
  with it. A bot's comment, such as a security finding, is shown the same way; only bots that
  repeat what the checks show (coverage, previews, CLAs) are left out, by the list in
  `feedback.nu`. What an agent posts under your login is told from your words by its
  `Assisted-by` line, so one without that line counts as you. What you write on the item stays
  in Orca, and is not repeated on GitHub. An edit to a comment already taken up is not seen,
  and neither is anything written after the merge. Turning the key on takes up every earlier
  comment on the jobs that are open. A submitted review is picked up as below; a comment
  outside one waits for the hourly sweep.
- **What happened on a job** — every ask for a merge begins with it: each step, the model that took it,
  what a review found and when you acted. Where `pr_feedback` is on and the app is set up, the
  app keeps the same steps in one comment on its pull request, which it updates as the job goes on and
  posts again, as the newest comment there, each time the work is ready for you. That
  one holds no words of a worker's or of yours: it only counts a review's findings, and the
  findings themselves stay in Orca. A copy of each recorded report stays in
  `~/.local/state/orca-factory/reports/<item>/` until the first weekly digest more than
  90 days after the job closed.
- **The check before the work** — a job that is not small, mechanical or already well
  specified starts with a planner that asks whether the problem is real, whether the request
  names its cause and what the simplest correct fix is. A bug with no known cause starts with
  the investigator. When the request would solve the wrong problem you are asked first.
  To try or confirm something already built is a job too: the planner tries it where that is
  safe and says what it could not try. When nothing needs changing, the job's item shows you why
  and waits: `Done`, or words that only thank or say it is enough ("ok", "thanks"), ends the job.
  Anything else sends a worker to look again with your words: a question, "build it anyway", also a
  bare yes or no. For an issue that a planner checked, the item asks whether to close the issue
  instead; an issue that was only investigated stays as it is.
- **Asking a question** — ask for an answer and no change ("ask the planner whether …", "plan X,
  change nothing") and a planner, or for a "why" the investigator, looks into it and changes
  nothing. The answer comes on the job's item, with the plan or the evidence below it. Ask
  further there in your own words and a new answer comes, for `max_consult_rounds` rounds before
  you are asked for more. `Done` ends the job. `Build it`, which is there when the answer
  proposes a change, makes it an ordinary job with the answer as its plan. Your own words count
  like either button when they say no more than that. What you write after either, before the bot
  has acted, decides: thanks change nothing, "never mind" stops the job, and anything more is a
  further question. Nothing of the answer is posted on GitHub, and an issue that you ask about
  stays as it is.
- **Asking what there is to do** — ask the bot in its Home chat ("what is there to do?") and it
  lists the open issues it could start, five for each repo, bugs first, with a count of what
  else is open. Name a repo to see more of it, also one that has not joined. Answer "start 2
  and 5" and it starts a job for each. The list holds the issues you or the factory's app
  wrote that have no job, also those whose earlier job has ended; intake takes one marked
  "queued" by itself. An issue that is no longer open starts no job, unless the job follows
  up an earlier one: reopen it, or type the request.
- **Looking for ideas** — ask "look for things to do in <repo>", with a focus if you like, and a
  planner reads that repo for work that no issue or pull request covers. It changes nothing and
  brings at most eight ideas, which the bot posts in its Home chat when the look ends. They are also
  on its item and in the list above: three for each repo, all of them when you name one. "Start 4"
  makes an idea an ordinary job, whose planner checks it first, and opens no issue; "drop 4" takes
  it off the list. When you wrote nothing since the bot's last list, the new one is numbered on from
  it, so each number means one thing. A later look is told of both for 90 days, so that it brings
  neither back. An idea leaves the list 30 days after it was found. One look runs at a time in each
  repo. The ideas are in `~/.local/state/orca-factory/ideas/`.
- **Stopping a job** — answer its ask with the button that refuses (`Stop`, `Cancel` or
  `Do not merge`, whichever it has), or on any ask in your own words ("never mind"). A pull
  request it opened, and its issue, stay as they are. On the ask to close an issue, your typed
  yes or no counts like its buttons; on every other ask, words of your own approve and merge
  nothing.
- **GitHub events** — what you do on GitHub is picked up by the hourly sweep, or within
  seconds through `Factory events`, the automation `provision.nu` writes on a machine signed
  in to Orca Cloud. It is started by your own reviews, merges and closes, and the script
  then reads GitHub itself. To set it up: `orca auth login`, run `provision.nu`, and enable
  the automation, which is written disabled. Then turn on
  the app's own webhook, which covers every repo it is installed on: in the app's settings,
  the URL from **Copy URL** on the automation's card in Orca and no secret, and under
  "Permissions & events" only the events "Pull request" and "Pull request review". The URL is
  a secret, is this machine's own, and stays the same until the automation is deleted. The
  app holds one URL, so a second machine, or one without the app, needs a webhook in each
  repo's settings instead, with content type `application/json` and the same two events. A
  repo with both starts the automation twice for each event.
- **Your side** — the digest is posted on the `Factory digest` item when something
  changed since the last one, and on the week's first run, which also shows where the
  usage of the jobs closed in the 7 days before went (its shares by role count the lead's
  chats of those days too); the factory's own asks
  arrive on the `Factory health` item. `nu ~/.config/orca-factory/upkeep.nu hold on`
  pauses intake, upkeep, the digest and the sweep's detectors (`hold off` lets them go,
  `hold status` reads it); jobs already running carry on. After 7 days a hold fails the
  doctor until `hold on` is run again.
- **Changing the definition** — edit the source, commit and push to `main`, or merge a
  job's pull request (see **Jobs in this repo**), then run
  `apploi -c` on each machine; until then that machine keeps the old text. After a lead
  skill changes, `/clear` the bot's Home chat if it has loaded that skill.
- **Recovery** — `chezmoi diff --recursive ~/.orca/bots/pallas` shows what the
  bot or Orca changed (without `--recursive` a folder prints nothing). Copy a wanted
  edit into the source by hand — never `chezmoi re-add` here, which would adopt
  whatever the bot wrote, unread — then run
  `chezmoi apply --force ~/.orca/bots/pallas`. A bot deleted and re-created needs
  that `--force` once.

### Adding a new layer or overlay

To add a layer named `<name>` — in-repo, overlay, or both:

1. **Modules** — `modules/<name>/darwin.nix` and/or `home.nix` (in-repo), or
   `overlays/<name>/{darwin,home}.nix` (overlay clone). Either file may be omitted. A
   layer with no Nix module at all goes in the flake's `moduleLessLayers` list, or each
   rebuild warns that its name may be a typo.
2. **Ignore manifest** — `.chezmoilayers/<name>.ignore` listing the targets and externals
   that layer owns, so they're skipped (and the externals not fetched) when it's off.
3. **Layer scripts** (optional) — `.chezmoiscripts/<name>/`; they derive their layer name
   from `.chezmoi.sourceFile`, not a hardcoded string. `.chezmoiscripts/**` is
   ignored on Windows, so a Windows layer's provisioners are root `run_*.ps1`
   scripts listed in its manifest by attribute-stripped name.
4. **mise runtimes and winget packages** (optional) — a `conf.d/<name>.toml` fragment for
   layer-specific tools; on Windows, a `dot_config/winget/layers/<name>.json` manifest
   (packages.json's schema), listed in the ignore manifest by its target path.
5. **Claude Code fragments** (optional) — a layer dir can provide a
   `claude-settings.json.tmpl` (top-level keys such as the env block and `model`
   pin, spliced ahead of the shared base) and/or a `claude-permissions.json.tmpl`
   (extra `permissions.allow` rules merged into the single allow array). Both are
   evaluated as templates, so they can resolve machine-local secrets. In-repo
   fragments are read from the source tree (so they work on Windows too) and are
   spliced before overlay fragments, so an overlay wins a key both set — e.g. the
   `personal` layer's Opus `model` yields to a work overlay's pin. A layer dir can
   also provide a `factory-repos.toml.tmpl`: the Orca factory's `[owners]` and
   `[repos]` rows, spliced into `~/.config/orca-factory/policy.toml` in the same order.
   Unlike a settings key, a row two fragments both give is not a win but a TOML error.
   It names public repos only (see [The Orca factory](#the-orca-factory)).
6. **Verify** — in-repo layers with a `modules/<name>/` dir get a `test-<name>` fixture automatically:
   `nix eval ~/.config/nix-darwin#darwinConfigurations.test-<name>.system.drvPath`.
7. **Enable it** — add `<name>` to `layers` (overlays as `name=url` pairs) in
   `~/.config/chezmoi/chezmoi.toml` and run `chezmoi apply --init` to regenerate
   `layerList`. `chezmoi init --prompt --promptString` also works, but only with
   both `layers` and `overlays` given (see [Layers](#layers)); without `--prompt`, an
   existing selection wins.

## Common Commands

### Bootstrap a fresh Mac

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/han-tyumi/dotfiles/main/bootstrap.sh)"
```

Per-machine setup:
- **GitHub token**: run `gh auth login` after bootstrap — it stores an OAuth token
  in `~/.config/gh/hosts.yml` (0600). No token lives in the repo or a standing env
  var. Repo work goes through the `gh` CLI (the github MCP server was retired:
  every tool it had has a `gh` equivalent, and `gh` calls run in the shell where
  any inspecting hook sees them)
- **Steam Web API key** (personal layer): run
  `nu ~/.claude/skills/steam/scripts/steam.nu setup` — it stores the key and the
  account's SteamID64 in the OS credential store (Keychain / Credential Manager)
  through the Python keyring CLI, which the `steam` skill reads on each call
- **private overlays**: a fresh SSH key per machine — `bootstrap.sh` offers to
  generate them and prints the public keys to register with the matching GitHub
  account; keys are referenced by name, so per-machine material works without
  transporting anything
- **App Store**: sign in before bootstrapping any machine whose layers include
  `masApps` — an unsigned `mas` hangs the first activation indefinitely (it
  retries rather than failing). For that reason `masApps` live only in layers
  that imply a signed-in Apple ID (personal), never in shared

For headless/unattended bootstraps, preset the interactive prompts and apply-time
data via environment variables; prompts that can't be answered (no terminal and no
preset) fail fast instead of hanging:
- `DOTFILES_SSH_KEYS="git_a git_b"` — SSH keys to generate (set empty to skip)
- `DOTFILES_OVERLAY_KEYS="work=git_b"` — ssh key name per overlay clone
- `DOTFILES_NO_APP_STORE=1` — renders `machine.nix` with `appStore = false`,
  dropping all `masApps` (an unsigned `mas` would hang activation waiting on the
  sign-in dialog)

To smoke-test in a local VM (Apple Silicon):

```bash
brew install cirruslabs/cli/tart
tart clone ghcr.io/cirruslabs/macos-sequoia-base:latest dotfiles-test
tart run dotfiles-test   # log in (admin/admin), open Terminal, run the curl one-liner
```

### Bootstrap on Windows

Windows can't run the Nix/Homebrew stack, so the same chezmoi source drives a
lighter native-Windows profile for Windows machines: shell + editor + Claude Code,
provisioned with **winget** and **mise** instead of Nix.

- `.chezmoiignore` splits targets by `.chezmoi.os`: on Windows the whole
  `dot_config/nix-darwin` tree, the Mac installers (`.chezmoiscripts/**`, the root
  `*.sh`/`*.toml` run scripts), and the Mac shell/editor targets (`.config/zed`,
  `.config/nvim`, `.config/ghostty`, the `.local/bin` CLIs except `agent-identity`,
  `Library`) are skipped; on
  macOS the Windows targets (`AppData`, `Documents`, `.config/winget`, `.gitconfig`,
  `.ssh/config`, the `*.ps1` provisioners) are skipped. Root run-scripts are ignored by their
  attribute-stripped name (e.g. `1-mise-config.toml`, `10-winget-packages.ps1`).
- `bootstrap.ps1` (flash-drive or `irm https://raw.githubusercontent.com/han-tyumi/dotfiles/main/bootstrap.ps1 | iex`)
  installs Git + chezmoi via winget, then `chezmoi init` + `chezmoi apply` (a re-run
  pulls the already-cloned source `--ff-only` first, mirroring `bootstrap.sh`), which
  fires the provisioners. Pass `--promptString "layers=personal"` to pick layers (or,
  for the `irm | iex` form which can't forward args, set `$env:DOTFILES_LAYERS`); a
  non-interactive run with neither fails fast instead of hanging on the prompt. It
  also generates a per-machine ed25519 key (`git_han-tyumi`, `$env:DOTFILES_SSH_KEY="none"`
  to skip) and prints the public key to register on GitHub as both an Authentication
  and a Signing key — enabling SSH commit signing (see the git identity note below)
  and SSH remotes: `private_dot_ssh/config.tmpl` offers that key for github.com and
  checks GitHub against the host keys pinned in `known_hosts.github`.
- Provisioning is hash-gated `run_onchange` PowerShell, kept PowerShell 5.1-safe
  since pwsh 7 isn't present on the first apply: `10-winget-packages` imports
  `dot_config/winget/packages.json` plus each enabled layer's
  `dot_config/winget/layers/<layer>.json` with `--no-upgrade` (and verifies each declared
  package installed), then adds any missing pin from `dot_config/winget/pins.json` —
  the apps left to their own updaters; `run_after_15-winget-elevated-task` keeps a
  highest-privileges scheduled task, which runs an admin-only copy of
  `elevated-upgrade.ps1`, in step with the manifest entries marked `"Scope": "machine"`,
  so `apploi` upgrades them without a UAC prompt each (one prompt when the allowlist
  changes; see `docs/windows.md`);
  `20-mise-install` runs `mise install` against the shared `dot_config/mise/config.toml.tmpl`
  and the layer fragments, both OS-gated down on Windows to the runtimes something
  there runs (node for the Orca skills' npx install, uv for the steam skill, bun for
  personal projects), and appends `%LOCALAPPDATA%\mise\shims` to the User PATH, for apps
  that never run `mise activate`; `30-nushell-activations` generates nushell's mise/starship/zoxide
  modules. `run_once_after_60-nerdfont.ps1` installs Iosevka Nerd Font (Mono)
  per-user; it fails loudly so a transient error re-fires on the next apply instead
  of recording the run_once done with nothing done. `run_once_after_25-orca-skills.ps1`
  installs Orca's global skills the same way, mirroring the Mac `orcaSkills`, and
  the personal layer's `run_once_after_50-clone-hero-launcher.ps1` installs the
  self-updating Clone Hero Launcher (hash-checked against clonehero.net, one
  elevation prompt) under `%LOCALAPPDATA%\Programs`.
- One-command sync mirrors the Mac `apploi` (plain = do everything): `apploi`
  (defined in the PowerShell profile and the Windows nushell config) does an
  `--ff-only` pull, `chezmoi apply`, then `dot_config/winget/upgrade.ps1` + `mise plugins
  upgrade` + `mise upgrade`, and checks for a newer WinUtil release. Flags scope it
  to one step: `-c` config only (pull + apply, no upgrades), `-w` winget-only, `-m`
  mise-only. Opt-in commands `winutil-apply` (WinUtil tweak config) and
  `windows-features` (Windows optional features) apply the captured system state;
  both self-elevate. See `docs/windows.md` for the full picture.
- Windows config lives under OS-native paths: PowerShell profile in
  `Documents/PowerShell/`, nushell + Zed under `AppData/Roaming/`, Windows Terminal
  settings under `AppData/Local/Packages/.../LocalState/` (Zed on Windows reads
  `%APPDATA%\Zed`, not `~/.config/zed`), git identity in `dot_gitconfig` (single
  identity; the GitHub CLI is a winget package authed once via `gh auth login`, and
  SSH commit signing turns on when `dot_gitconfig`'s `stat` gate sees the bootstrap
  key; a config-defined `prepare-commit-msg` hook runs `~/.config/git/stamp-attribution`,
  which stamps an agent's commits with the `Assisted-by:` trailer from
  `agent-identity` and runs beside each repository's own hooks). `.claude`
  applies on Windows too — settings.json (with the rtk hook, unix statusline, and
  `/tmp` gated to macOS), the global CLAUDE.md, the portable `create-skill` skill, the Windows-only
  `maintenance` skill (`apploi` plus a read-only health check),
  (with the `personal` layer on) the `steam` and `character` skills, (with the `gpd-win-max-2`
  layer on) the `tune-game` skill, and (with the `factory` layer on) the `factory-worker` skill;
  the bash statusline, the agent-browser symlink, and the skills whose CLI only the
  Mac profile provides (the `gh stack` extension, `wt`) stay Mac-only via
  `.chezmoiignore`.
- CI (`.github/workflows/eval.yml`, `windows` job) validates the Windows path the way
  the `nix eval` matrix covers the Mac: it renders every template as `os = windows`,
  Test-Jsons the manifests, runs PSScriptAnalyzer, and parses the provisioners under
  Windows PowerShell 5.1 to guard the first-apply-safety invariant. `windows-sandbox.wsb`
  is the throwaway-VM smoke test (counterpart to the Mac tart recipe).

Remaining parity gaps (on-device follow-ups): Zed's primary buffer/UI font is
PragmataPro (paid); machines without it fall back to the bundled Iosevka Nerd Font
Mono, a close condensed coding face. Zed default-app / file associations are manual
(prefer the MIT/no-WMIC PS-SFTA over SetUserFTA); neither shell wires fzf key bindings
yet (PSFzf is the pwsh route); and if OneDrive Known Folder redirection is on, the
pwsh profile must live under `%USERPROFILE%\OneDrive\Documents` or it (and `apploi`)
won't load.

### System Management

Apply chezmoi changes:
```bash
chezmoi apply
```

`apploi` runs that apply with `--no-tty`, so a target edited or deleted since
chezmoi last wrote it is reported and left alone rather than prompting — a
prompt hangs a run whose terminal is attached and aborts one without. Everything
else in the same apply still lands. Re-run with `apploi -f` to overwrite the
listed targets.

A switch that replaced Orca underneath a running copy ends by relaunching it, so the
new version is the one serving remote clients. Terminal agents keep running in Orca's
daemon; if a chat is mid-turn the relaunch is left to a later run.

Update and apply chezmoi:
```bash
chezmoi update
```

Rebuild Nix Darwin configuration:
```bash
darwin-rebuild switch --flake ~/.config/nix-darwin
```

Update Nix flake inputs:
```bash
cd ~/.config/nix-darwin && nix flake update
```

### Language/Tool Management

Update mise tools:
```bash
mise plugins upgrade
mise upgrade
```

### Chezmoi Operations

Edit a file in the source directory:
```bash
chezmoi edit <file>
```

View differences before applying:
```bash
chezmoi diff
```

Add a new file to chezmoi:
```bash
chezmoi add <file>
```

### Git Configuration

Git identities are provided by layers:
- **Personal layer**: default identity (han-tyumi), SSH key `~/.ssh/git_han-tyumi`
- **Overlay layers** can add identities scoped via `includeIf` (directory and remote
  patterns) and become the global default when the personal layer is absent — see the
  overlay repo's README

## Key Technical Details

### File Naming Conventions

Chezmoi uses special prefixes:
- `dot_`: Converts to `.` (e.g., `dot_config` → `.config`)
- `private_`: Creates files with restricted permissions
- `.tmpl`: Template files processed by chezmoi

### Shell Integration

Multiple shells are configured:
- **Nushell**: Primary interactive shell with custom config/env files
- **Zsh**: Enabled as system shell

Nushell parses `config.nu` as one unit and resolves `use` at parse time, so a
parse error in any imported module discards the whole file. Module imports
therefore live in `autoload/` fragments, each its own parse unit and all parsed
after `config.nu` has fully run, in filename order: `10-community.nu` (the
`nu_scripts` external), `20-commands.nu` (the first-party `commands/` dir, second so
a first-party name shadows an upstream alias), `30-mise.nu` and `40-broot.nu` (both
import modules generated on the machine — mise's by `config.nu` at runtime, broot's
by Home Manager — so a `use` in `config.nu` would resolve before they exist), and
`menus.nu` (the zoxide menu and its keybindings). Home Manager adds
`90-shell-aliases.nu`, which sorts last so `home.shellAliases` beats a same-named
upstream alias. `config.nu` itself keeps only settings and that mise write.

Nu-based CLIs (`apploi`, `wt`, `onboard`, `lid`) live in `~/.local/bin` as `#!/usr/bin/env nu`
scripts so they run from any shell or automated session. Each is also exposed
as a completable nu command via a `symlink_<name>.nu.tmpl` in the nushell
`commands/` dir plus an `export use` line in its `mod.nu` (a shebang parses as
a comment, so the one source serves both). Such scripts must stay module-clean:
consts and defs only, no top-level statements.

All shells integrate:
- Homebrew environment via `/opt/homebrew/bin/brew shellenv`
- mise activation for runtime management

### External Resources

External resources are managed in `.chezmoiexternals/`:
- `personal.toml` — **V language** (git clone at `~/v`) and **Roc** nightlies; pure
  TOML, gated by `.chezmoilayers/personal.ignore`
- `overlays.toml.tmpl` — per-machine overlay repos (from chezmoi data) cloned to
  `~/.config/nix-darwin/overlays/<name>`; `refreshPeriod = "24h"` so a pushed
  overlay change lands on a plain `apploi` within a day (`apploi -R` forces it now)
- `shared.toml` — **Nushell community scripts** (`nu_scripts`) under the nushell
  scripts dir, pinned to a revision in `clone.args`/`pull.args`: upstream targets
  the newest nushell release while nixpkgs holds nu still for a whole release
  cycle, so main eventually carries syntax the local nu can't parse.
  `.github/scripts/nu-parse.sh` is the gate — it parses every first-party nu source
  against a revision and asserts each path the fragments reference exists — and the
  `nu-scripts-pin` workflow runs it weekly against upstream main, opening a PR that
  moves both args when it passes. Run it by hand the same way:
  `bash .github/scripts/nu-parse.sh "$(which nu)" [sha]`. Also the **`gh-stack`
  skill** (`.claude/skills/gh-stack`), an archive external of GitHub's own skill
  for the `gh stack` CLI: it tracks the default branch on a weekly refresh, since
  the `ghStackExtension` activation keeps the CLI on the newest release and a
  pinned skill would document a CLI the machine has moved past

### Neovim Configuration

Neovim config is managed as an external git submodule (`dot_config/external_nvim/`) based on kickstart.nvim with custom plugins.

## Important Notes

- The flake's machine attr is generated per host from `scutil --get LocalHostName`
  (via `machine.nix`), so `darwin-rebuild switch --flake ~/.config/nix-darwin` needs
  no explicit attribute
- Node.js is pinned to version 24 via nixpkgs overlay
- Remote access runs over Tailscale. The personal layer turns on Screen Sharing and
  Remote Login (SSH) at activation; on macOS 26, SSH also unlocks FileVault after a
  restart, but only over the LAN, because Tailscale isn't up before login. The
  layer's `remote-access-apps` launchd agent opens Tailscale and Orca at login. The shared
  `lid` CLI (`lid awake` / `lid sleep`, `lid status` to read it) toggles
  `pmset disablesleep` through a sudoers rule scoped to exactly those two calls, so a
  closed MacBook stays reachable. The GPD's side is in `docs/windows.md` (Device
  layer → Remote access)
- Homebrew auto-updates and upgrades on activation
- `modules/shared/home.nix` runs an hourly APFS snapshot as a Home Manager launchd
  agent (`org.nix-community.home.apfs-snapshot`), keeping a 7-day window. It needs
  no Time Machine destination and no privileges. Snapshots are same-disk and marked
  purgeable, so this is a volume-wide undo for accidental deletion, not a backup:
  macOS reclaims them under space pressure and they don't survive drive failure.
  Failures land in `~/Library/Logs/apfs-snapshot.log`; nothing is written on
  success. To recover from one, mount it read-only and copy out (needs sudo):

  ```bash
  tmutil listlocalsnapshots /
  mkdir -p /tmp/snap
  sudo mount_apfs -o ro -s com.apple.TimeMachine.<date>.local /System/Volumes/Data /tmp/snap
  ls /tmp/snap/Users/<user>
  sudo umount /tmp/snap
  ```

  Leaving it mounted is harmless but pins that snapshot against thinning.
- Git ignores `.claude/*.local.*`, `.env.local`, `.mcp.local.json`, `CLAUDE.local.md`, and `mise.local.toml` globally
