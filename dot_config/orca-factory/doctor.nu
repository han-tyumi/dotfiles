#!/usr/bin/env nu

# Checks, read-only, that the factory can run on this machine. Each check runs on its own:
# one that fails or cannot run prints its line, and the rest still run. With `--repo` it
# prints instead what a repo lacks before it joins.
#
# Exit codes:
#   0   no failure line (warnings may stand)
#   1   a failure line was printed, or a read of `--repo` failed

use lib.nu *

# The policy file beside the script, read when `--policy` is not given.
const OWN_POLICY = path self policy.toml

# The folder the factory's scripts are in.
const CFG = path self .

const SOUL_LIMIT = 2500

# What `orca orchestration send --help` says of a status that the lead's rules rely on.
const SEND_HELP_PHRASES = ["recorded on an item instead of delivered" "Status never wakes"]

def slashed []: string -> string { str replace --all '\' '/' }

def one-line []: string -> string { str trim | str replace --all --regex '\s*\n\s*' ' ' }

def failure [text: string]: nothing -> record { {level: fail, text: ($text | one-line)} }

def warning [text: string]: nothing -> record { {level: warn, text: ($text | one-line)} }

# Runs git without letting it wait on a prompt for credentials.
def run-git [context: record, arguments: list<string>]: nothing -> record {
  with-env {GIT_TERMINAL_PROMPT: "0"} { run-ext $context.git $arguments }
}

# The last line a command wrote on stderr, or its exit code when it wrote none.
def last-words [run: record]: nothing -> string {
  $run.stderr | str trim | lines | last | default $"exit ($run.exit_code)"
}

def require-policy [context: record]: nothing -> record {
  if $context.policy == null { error make {msg: "the policy file does not load"} }
  $context.policy
}

def bot-folder [context: record]: nothing -> string {
  $"($context.home)/.orca/bots/((require-policy $context).factory.bot_folder)"
}

# Every target chezmoi manages, with forward slashes.
def managed-targets [context: record]: nothing -> list<string> {
  let run = run-ext $context.chezmoi [managed "--path-style" absolute]
  if $run.exit_code != 0 { error make {msg: $"chezmoi managed failed: (last-words $run)"} }
  $run.stdout | lines | each { str trim | slashed } | where {|line| $line != "" }
}

def listed-clones [context: record]: nothing -> list<any> {
  listed-repos $context.orca $context.gh (require-policy $context)
}

# The repos of Orca's list that the policy does not exclude.
def allowed-clones [context: record]: nothing -> list<any> {
  listed-clones $context | where {|clone| not $clone.policy.excluded }
}

# Runs one `gh api` read and keeps what it printed whatever the exit code.
def api-read [context: record, arguments: list<string>]: nothing -> record {
  run-ext $context.gh [api ...$arguments]
}

# The factory's bot as Orca lists it, {id, name}.
def factory-bot [context: record]: nothing -> record {
  let bot = (require-policy $context).factory.bot
  let found = list-bots $context.orca | where {|entry| $entry.name == $bot }
  if ($found | is-empty) { error make {msg: $"Orca has no bot named ($bot): run provision.nu"} }
  $found.0
}

# The automations of the factory's bot, the reminders that have just run left out.
def bot-automations [context: record]: nothing -> list<any> {
  let bot = factory-bot $context
  list-automations $context.orca | get automations | where {|entry| $entry.bot_id == $bot.id }
}

def check-version [context: record]: nothing -> list<any> {
  let run = run-ext $context.orca ["--version"]
  if $run.exit_code != 0 { return [(failure $"orca --version failed: (last-words $run)")] }
  let version = $run.stdout | str trim
  let tested = (require-policy $context).factory.tested_orca_version
  if $version != $tested { [(warning $"Orca is ($version); the factory was tested on ($tested)")] } else { [] }
}

def check-help [context: record]: nothing -> list<any> {
  $HELP_FLAGS | par-each --keep-order {|row|
    let run = run-ext $context.orca [...($row.command | split row " ") "--help"]
    let missing = missing-flags $run.stdout $row.flags
    if $run.exit_code != 0 {
      failure $"orca ($row.command) --help failed: (last-words $run)"
    } else if ($missing | is-not-empty) {
      failure $"orca ($row.command) --help lacks ($missing | str join ', ')"
    }
  } | compact
}

# The checks that read Orca's models or the Snapshot, which a run reads once for all of them.
const SHARED_READERS = [check-models check-routing-lint check-model-efforts check-ran-off-row]

def shared-reads [context: record]: nothing -> record {
  {
    models: (try { {value: (list-models $context.orca), error: null} } catch {|problem| {value: null, error: $problem.msg} })
    snapshot: (try {
      {value: (read-snapshot $"($context.cfg)/routing.md"), error: null}
    } catch {|problem| {value: null, error: $problem.msg} })
  }
}

def shared-value [context: record, name: string]: nothing -> any {
  let read = $context.shared | get $name
  if $read.error != null { error make {msg: $read.error} }
  $read.value
}

def snapshot-of [context: record]: nothing -> record { shared-value $context snapshot }

def offered-of [context: record]: nothing -> list<any> { shared-value $context models }

# Every model the policy names is offered, as an id or as what an alias resolves to.
def check-models [context: record]: nothing -> list<any> {
  let offered = offered-of $context
  let names = ($offered | get id) ++ ($offered | get resolved)
  routing-models (require-policy $context) | where {|model| $model not-in $names } | each {|model|
    failure $"orca agent models lists no ($model)"
  }
}

def check-gh-auth [context: record]: nothing -> list<any> {
  let run = run-ext $context.gh [auth status]
  if $run.exit_code != 0 { [(failure $"gh is not signed in: (last-words $run)")] } else { [] }
}

def check-managed [context: record]: nothing -> list<any> {
  let bot = bot-folder $context
  let targets = [
    $"($bot)/SOUL.md" $"($bot)/skills" $"($bot)/.claude/settings.json" $"($bot)/.claude/settings.local.json"
    $"($context.home)/.claude/skills/factory-worker" $context.cfg
  ]
  let managed = managed-targets $context
  mut findings = []
  for target in $targets {
    if $target not-in $managed {
      $findings = $findings | append (failure $"($target) is not managed")
      continue
    }
    let verify = run-ext $context.chezmoi [verify $target]
    if $verify.exit_code != 0 { $findings = $findings | append (failure $"($target) drifted: (last-words $verify)") }
  }
  $findings
}

def check-bot-folder [context: record]: nothing -> list<any> {
  let bot = bot-folder $context
  [
    (if not ($"($bot)/bot.json" | path exists) { failure $"($bot)/bot.json is missing" })
    (if ($"($bot)-2" | path exists) { failure $"($bot)-2 exists: Orca made a second bot folder" })
  ] | compact
}

def check-soul [context: record]: nothing -> list<any> {
  let file = $"(bot-folder $context)/SOUL.md"
  if not ($file | path exists) { return [(failure $"($file) is missing")] }
  let count = open --raw $file | into string | split chars | length
  if $count > $SOUL_LIMIT { [(failure $"($file) has ($count) characters, over ($SOUL_LIMIT)")] } else { [] }
}

def check-source [context: record]: nothing -> list<any> {
  let source = (require-policy $context).factory.source_dir | slashed
  if not ($source | path exists) { return [(failure $"the dotfiles source ($source) is missing")] }
  let remote = run-git $context ["-C" $source ls-remote origin refs/heads/main]
  if $remote.exit_code != 0 { return [(warning $"the dotfiles source could not reach origin: (last-words $remote)")] }
  let hash = $remote.stdout | str trim | split row "\t" | first
  if $hash == "" { return [(warning "origin has no main branch to compare the dotfiles source with")] }
  let behind = [(failure $"the dotfiles source in ($source) is behind origin/main: pull it")]
  let known = run-git $context ["-C" $source cat-file "-e" $"($hash)^{commit}"]
  if $known.exit_code != 0 { return $behind }
  let ancestor = run-git $context ["-C" $source merge-base "--is-ancestor" $hash HEAD]
  if $ancestor.exit_code == 0 { [] } else if $ancestor.exit_code == 1 { $behind } else {
    [(failure $"git could not compare ($source) with origin/main: (last-words $ancestor)")]
  }
}

def check-unmanaged [context: record]: nothing -> list<any> {
  let skills = $"(bot-folder $context)/skills"
  let roles = $"($context.home)/.claude/skills/factory-worker/roles"
  let entries = (ls --full-paths $skills | where type == dir) ++ (ls --full-paths $roles | where type == file)
  let managed = managed-targets $context
  $entries | get name | each { slashed } | where {|entry| $entry not-in $managed } | each {|entry|
    failure $"($entry) is not managed"
  }
}

def check-open-workers [context: record]: nothing -> list<any> {
  let since = (date now) - 7day
  list-work $context.orca (require-policy $context).factory.bot | where {|work|
    $work.state == "working" and not $work.settled and $work.started_at != null and $work.started_at < $since
  } | each {|work|
    failure $"the worker of ($work.dispatch) has been open since ($work.started_at | format date '%Y-%m-%d')"
  }
}

def check-adapters [context: record]: nothing -> list<any> {
  let jobs = list-job-items $context.orca (require-policy $context).factory.bot
  if ($jobs | is-empty) { return [] }
  let newest = $jobs | get item | math max
  let run = run-ext $nu.current-exe [
    "--no-config-file" $"($context.cfg)/factory.nu" state "--item" $"($newest)"
    "--orca" $context.orca "--gh" $context.gh "--policy" $context.policy_file
  ]
  if $run.exit_code == 0 { [] } else {
    [(failure $"factory.nu state --item ($newest) exited ($run.exit_code): (last-words $run)")]
  }
}

# The repos upkeep reads, excluded ones too: all but those with no row, not owned or with
# an invalid row, and those whose merged `maintenance` is `off`.
def check-alerts [context: record]: nothing -> list<any> {
  let watched = listed-clones $context | where {|clone|
    $clone.policy.reason not-in ["no row" "not owned" "invalid policy"] and $clone.policy.maintenance != "off"
  }
  mut silent = []
  for clone in $watched {
    if not (read-heads $context.gh $clone.repo).alerts_enabled { $silent = $silent | append $clone.repo }
  }
  if ($silent | is-empty) { return [] }
  [(warning $"Dependabot alerts are off in ($silent | str join ', '): the security detector is silent there")]
}

def check-events [context: record]: nothing -> list<any> {
  let evented = allowed-clones $context | where {|clone| $clone.policy.events == "auto" }
  if ($evented | is-empty) { return [] }
  let bot = (require-policy $context).factory.bot
  let auth_state = cloud-state $context.orca
  let options = orca-json $context.orca [automations trigger-options "--bot" $bot "--source" github]
  mut findings = []
  if $auth_state != "signed-in" {
    $findings = $findings | append (failure $"orca auth status reads ($auth_state | default 'nothing it could parse'), not signed-in")
  }
  if "github" not-in ($options.connected? | default []) {
    $findings = $findings | append (failure $"GitHub is not connected to the automations of ($bot)")
  }
  if "ci_finished" not-in ($options.events?.github? | default []) {
    $findings = $findings | append (warning "Orca offers no github ci_finished event")
  }
  for clone in $evented {
    if not (read-heads $context.gh $clone.repo).private {
      $findings = $findings | append (failure $"($clone.repo) has events auto but is public: Orca's GitHub app reaches private repos only")
    }
  }
  $findings
}

# The factory's automations match what `provision.nu` writes, and the rest are reminders of
# open items, one for each. An automation with event rules is a line, but for
# `Factory events`, which is a line on a machine that is signed out of Orca Cloud.
def check-automations [context: record]: nothing -> list<any> {
  let policy = require-policy $context
  let listed = bot-automations $context
  let places = machine-places {
    nu: $context.nushell, cfg: $context.cfg, orca: $context.orca, gh: $context.gh
    mise: $context.mise, git: $context.git, claude: $context.claude, usage: $context.usage
  }
  let owner = event-owner $context.orca $context.gh
  let wanted = factory-automations $policy $places --owner $owner
  mut findings = []
  for row in $wanted {
    let named = $listed | where {|entry| $entry.name == $row.name }
    if ($named | is-empty) {
      $findings = $findings | append (failure $"($row.name) is missing: run provision.nu")
    } else if ($named | length) > 1 {
      $findings = $findings | append (failure $"($named | length) automations are named ($row.name)")
    } else {
      let drift = automation-drift $named.0.settings $row.settings
      if ($drift | is-not-empty) {
        $findings = $findings | append (failure $"($row.name) differs in ($drift | str join ', '): run provision.nu")
      }
    }
  }
  let waits = $listed | where {|entry| $entry.name =~ '^Checks item \d+$' }
  let open = if ($waits | is-empty) { [] } else { list-open-items $context.orca $policy.factory.bot }
  for name in ($waits | get name | uniq) {
    let item = $name | str replace "Checks item " "" | into int
    let count = $waits | where {|entry| $entry.name == $name } | length
    if $item not-in $open { $findings = $findings | append (failure $"($name) waits on an item that is not open") }
    if $count > 1 { $findings = $findings | append (failure $"($count) automations are named ($name)") }
  }
  if $owner == null and ($listed | any {|entry| $entry.name == $EVENTS_AUTOMATION }) {
    $findings = $findings | append (failure $"($EVENTS_AUTOMATION) gets no events: this machine is signed out of Orca Cloud, run orca auth login")
  }
  let known = ($wanted | get name) ++ ($waits | get name) ++ [$EVENTS_AUTOMATION]
  for entry in ($listed | where {|entry| $entry.name not-in $known }) {
    $findings = $findings | append (failure $"the automation '($entry.name)' is not the factory's")
  }
  for entry in ($listed | where {|entry| $entry.rules > 0 and $entry.name != $EVENTS_AUTOMATION }) {
    $findings = $findings | append (failure $"($entry.name) has ($entry.rules) event rules; only ($EVENTS_AUTOMATION) has any")
  }
  $findings
}

# No run of a `Factory` automation has been unfinished for more than 15 minutes. A status
# Orca 1.4.316 did not have is a warning.
def check-stuck-runs [context: record]: nothing -> list<any> {
  let since = (date now) - 15min
  mut findings = []
  for entry in (bot-automations $context | where {|entry| $entry.name starts-with "Factory " }) {
    for run in (list-runs $context.orca $entry.id) {
      let is_old = $run.started_at != null and $run.started_at < $since
      if $run.status in $UNFINISHED_RUNS and $is_old {
        $findings = $findings | append (failure $"($entry.name) run ($run.number) is still ($run.status) after 15 minutes")
      } else if $run.status not-in ($UNFINISHED_RUNS ++ $FINISHED_RUNS) {
        $findings = $findings | append (warning $"($entry.name) run ($run.number) has the status ($run.status), unknown to the doctor")
      }
    }
  }
  $findings
}

# The machine's automations, the reminders that have just run left out, hold fewer than 80
# event rules in all: Orca lists the first 100 to its cloud.
def check-event-rules [context: record]: nothing -> list<any> {
  let total = (list-automations $context.orca).automations | reduce --fold 0 {|entry, sum| $sum + $entry.rules }
  if $total >= 80 { [(failure $"the machine's automations hold ($total) event rules, 80 or more")] } else { [] }
}

def check-send-help [context: record]: nothing -> list<any> {
  let run = run-ext $context.orca [orchestration send "--help"]
  if $run.exit_code != 0 { return [(warning $"orca orchestration send --help failed: (last-words $run)")] }
  $SEND_HELP_PHRASES | where {|phrase| not ($run.stdout | str contains $phrase) } | each {|phrase|
    warning $"orca orchestration send --help no longer says '($phrase)'"
  }
}

def check-policy [context: record]: nothing -> list<any> {
  let policy = require-policy $context
  let place = {login: "", path: null, os: $nu.os-info.name}
  let owners = $policy.owners? | default {} | columns | where {|owner| not (is-valid-owner-row $policy $owner) }
  let repos = $policy.repos? | default {} | columns | where {|repo|
    (policy-for $policy $repo $place).reason == "invalid policy"
  }
  ($owners | each {|owner| failure $"the policy row of the owner ($owner) is invalid" }) ++ (
    $repos | each {|repo| failure $"the policy row of ($repo) is invalid" }
  )
}

def check-bash [context: record]: nothing -> list<any> {
  if $nu.os-info.name != "windows" { return [] }
  let run = run-git $context ["--exec-path"]
  if $run.exit_code != 0 { return [(failure $"git --exec-path failed: (last-words $run)")] }
  let missing = try { find-bash $run.stdout; null } catch {|problem| $problem.msg }
  if $missing != null { [(failure $missing)] } else { [] }
}

def check-effort-settings [context: record]: nothing -> list<any> {
  let file = $"($context.home)/.claude/settings.json"
  let settings = if ($file | path exists) {
    try { open --raw $file | from json } catch { error make {msg: $"($file) does not parse"} }
  }
  effort-setting-lines $env $settings (routing-models (require-policy $context))
}

def check-lead-pair [context: record]: nothing -> list<any> {
  let lead = (require-policy $context).lead
  let saved = read-lead-pair $context.state
  if $saved == {model: $lead.model, effort: $lead.effort} { return [] }
  let held = if $saved == null { "missing" } else { $"($saved.model) ($saved.effort)" }
  [(failure $"the lead pair in ($context.state)/lead.json is ($held), not ($lead.model) ($lead.effort): run provision.nu")]
}

def check-routing-lint [context: record]: nothing -> list<any> {
  routing-lint (require-policy $context) (snapshot-of $context) | each {|line|
    if $line.level == "warn" { warning $line.text } else { failure $line.text }
  }
}

# Each pair of the table is offered with its effort; an alias that resolves to another id
# than the Snapshot's is a warning. A model Orca does not offer at all is check 3's.
def check-model-efforts [context: record]: nothing -> list<any> {
  let snapshot = snapshot-of $context
  let offered = offered-of $context
  let pairs = routing-rows (require-policy $context) | each {|row|
    [{model: $row.model, effort: $row.effort} {model: $row.fallback_model, effort: $row.fallback_effort}]
  } | flatten | where {|pair| $pair.model != null } | uniq
  mut findings = []
  for pair in $pairs {
    let entry = $offered | where {|model| $model.id == $pair.model } | get -o 0
    if $entry == null {
      if ($offered | any {|model| $model.resolved == $pair.model }) {
        $findings = $findings | append (failure $"orca agent models has no entry of its own for ($pair.model), so its efforts are unknown")
      }
    } else if $pair.effort not-in $entry.efforts {
      $findings = $findings | append (failure $"orca agent models lists no ($pair.effort) for ($pair.model)")
    }
  }
  let aliases = $snapshot.aliases? | default {}
  for alias in ($aliases | columns) {
    let entry = $offered | where {|model| $model.id == $alias } | get -o 0
    let pinned = $aliases | get $alias
    if $entry != null and $entry.resolved != $pinned {
      $findings = $findings | append (warning $"($alias) resolves to ($entry.resolved), not the Snapshot's ($pinned)")
    }
  }
  $findings | uniq
}

# The names a model goes by: itself, what Orca resolves it to and the Snapshot's id for it.
def model-names [model: string, offered: list<any>, snapshot: record]: nothing -> list<string> {
  let resolved = $offered | where {|entry| $entry.id == $model } | get -o 0.resolved
  [$model $resolved ($snapshot.aliases? | default {} | get -o $model)] | compact | uniq
}

# The time of the plumbing proof in `routing-proof.json`, or null when there is no proof or
# its `at` does not read as a time.
def proof-time [context: record]: nothing -> any {
  try { open --raw $"($context.state)/routing-proof.json" | from json | get at | into datetime } catch { null }
}

# The newest dispatch of each row, on the bot's open items and those closed in the last 7
# days, ran as its `FACTORY dispatch` says: what Orca was asked for, what it launched and,
# when a report names the session, the first response of its main transcript. A dispatch
# comment that lacks a field is left out, with one warning for all of them. A dispatch from
# before the plumbing proof ran under the routing the proof replaced, so it is left out too.
def check-ran-off-row [context: record]: nothing -> list<any> {
  let policy = require-policy $context
  let jobs = list-job-items $context.orca $policy.factory.bot --closed-since ((date now) - 7day)
  let snapshot = snapshot-of $context
  let offered = offered-of $context
  let fields = [role row model effort dispatch]
  let started = $jobs | each {|job|
    $job.dispatches | each {|dispatch|
      let report = $job.reports ++ $job.unconfirmed | where {|report| $report.dispatch? == $dispatch.dispatch? and ($report.session? | default none) != "none" }
      {
        item: $job.item, k: $dispatch.k?, role: $dispatch.role?, row: $dispatch.row?, model: $dispatch.model?
        effort: $dispatch.effort?, dispatch: $dispatch.dispatch?, at: $dispatch.at, session: ($report | get -o 0.session)
      }
    }
  } | flatten
  let lacking = $started | each {|dispatch|
    let missing = $fields | where {|field| ($dispatch | get $field) == null }
    if ($missing | is-not-empty) { $"item ($dispatch.item) k=($dispatch.k | default none) lacks ($missing | str join ', ')" }
  }
  let proven_at = proof-time $context
  let complete = $started | where {|dispatch|
    ($fields | all {|field| ($dispatch | get $field) != null }) and ($proven_at == null or $dispatch.at >= $proven_at)
  }
  let newest = $complete | group-by {|dispatch| $"($dispatch.role) ($dispatch.row)" } | values | each {|group| $group | sort-by at | last }
  let is_same = {|wanted, seen|
    $seen != null and $seen.effort? == $wanted.effort and ($seen.model? in (model-names $wanted.model $offered $snapshot))
  }
  mut findings = if ($lacking | is-empty) { [] } else {
    [(warning $"dispatch comments left out for a missing field: ($lacking | str join '; ')")]
  }
  let launches = $newest | par-each --keep-order --threads 6 {|dispatch|
    try { read-launch $context.orca $dispatch.dispatch } catch {|problem| {error: $problem.msg} }
  }
  for read in ($newest | zip $launches) {
    let dispatch = $read.0
    let launch = $read.1
    if $launch.error? != null {
      $findings = $findings | append (warning $"the launch of ($dispatch.dispatch) was not read: ($launch.error)")
      continue
    }
    let first = if $dispatch.session != null {
      read-transcripts $"($context.home)/.claude/projects" [$dispatch.session] | where {|row| $row.kind == "main" } | get -o 0
    }
    let seen = [
      {where: requested, pair: $launch.requested} {where: launched, pair: $launch.effective}
      (if $first != null { {where: "first response", pair: $first} })
    ] | compact
    let off = $seen | where {|entry| not (do $is_same $dispatch $entry.pair) } | get -o 0
    if $off != null {
      let what = $"($off.where) ($off.pair.model? | default none) ($off.pair.effort? | default none)"
      $findings = $findings | append (failure $"($dispatch.role) ($dispatch.row) ran off-row: ($what)")
    }
  }
  $findings
}

# The plumbing proof names the installed versions and leaves no pair unproven.
def check-proof [context: record]: nothing -> list<any> {
  let file = $"($context.state)/routing-proof.json"
  if not ($file | path exists) { return [(warning $"plumbing proof is missing from ($file): run it")] }
  let proof = try { open --raw $file | from json } catch { null }
  if not (($proof | describe) starts-with "record") { return [(warning $"plumbing proof ($file) does not parse: run it again")] }
  let orca = run-ext $context.orca ["--version"]
  let claude = run-ext $context.claude ["--version"]
  if $orca.exit_code != 0 { error make {msg: $"orca --version failed: (last-words $orca)"} }
  if $claude.exit_code != 0 { error make {msg: $"claude --version failed: (last-words $claude)"} }
  let versions = $"($orca.stdout | str trim) and ($claude.stdout | str trim)"
  let unproven = $proof.unproven? | default []
  [
    (if $proof.orca? != ($orca.stdout | str trim) or $proof.claude? != ($claude.stdout | str trim) {
      warning $"plumbing proof is for ($proof.orca?) and ($proof.claude?), not ($versions): run it again"
    })
    (if ($unproven | is-not-empty) { warning $"plumbing proof lacks ($unproven | str join ', '): run it for them" })
  ] | compact
}

def check-gate-reading [context: record]: nothing -> list<any> {
  let now = date now
  let usage = refresh-usage $context.orca (read-usage $context.usage $now) $now
  let is_fresh = [$usage.weekly $usage.fable_weekly] | all {|reading| is-fresh-reading $reading $now }
  if $is_fresh { [] } else { [(warning "gate reading stale: Fable rows are running on their fallback")] }
}

def check-waiting-chats [context: record]: nothing -> list<any> {
  let bot = (require-policy $context).factory.bot
  let chats = orca-json $context.orca [bot chats "--bot" $bot] | require-fields "chat list" [chats] | get chats
  mut agents = []
  mut cut = []
  for state in [waiting blocked] {
    let listed = orca-json $context.orca [agent list "--state" $state] | require-fields "agent list" [agents]
    $agents = $agents ++ $listed.agents
    if $listed.truncated? == true { $cut = $cut | append $state }
  }
  let waiting = $agents | get -o orcaSessionId | compact | uniq
  let lines = $chats | where {|chat| $chat.id? in $waiting } | each {|chat|
    failure $"the chat '($chat.title? | default $chat.id)' of ($bot) waits on a person"
  }
  $lines ++ ($cut | each {|state| warning $"orca agent list --state ($state) was cut short: a chat that waits may not show" })
}

# Intake is alive: while its automation is enabled, it checked for issues within a day and
# has not failed five times in a row. Each claim it dropped is a line of its own.
def check-intake [context: record]: nothing -> list<any> {
  let factory = (require-policy $context).factory
  let file = $"($context.state)/intake.json"
  let intake = if ($file | path exists) { try { open --raw $file | from json } catch { null } } else { {} }
  if ($intake | describe) !~ '^record' { return [(failure $"the intake state ($file) does not parse")] }
  let dropped = $intake.claims? | default {} | transpose url claim | where {|entry| $entry.claim.dropped? == true } | each {|entry|
    failure $"($entry.url) was claimed three times and never started; relabel it ($factory.intake_label) to retry or remove ($factory.claimed_label)."
  }
  let is_enabled = bot-automations $context | any {|entry| $entry.name == $INTAKE_AUTOMATION and $entry.enabled }
  if not $is_enabled { return $dropped }
  let checked = try { $intake.last_check? | into datetime } catch { null }
  let errors = $intake.consecutive_errors? | default 0
  let alive = [
    (if $checked == null {
      failure "intake has never checked for issues"
    } else if ((date now) - $checked) >= 24hr {
      failure $"intake has not checked for issues since ($checked | format date '%Y-%m-%d %H:%M')"
    })
    (if $errors >= 5 { failure $"intake failed ($errors) times in a row: ($intake.last_error? | default 'no error was recorded')" })
  ] | compact
  $alive ++ $dropped
}

# Upkeep is alive: each detector whose automation is enabled has not failed three times in a
# row, while `Factory upkeep` is enabled the weekly `pins` ran within 8 days, and while
# `Factory digest` is enabled the digest missed no two weekdays (`detector-health`).
def check-upkeep [context: record]: nothing -> list<any> {
  let enabled = bot-automations $context | where {|entry| $entry.enabled }
  mut findings = []
  for detector in ($DETECTOR_AUTOMATIONS | transpose kind automation) {
    let automation = $enabled | where {|entry| $entry.name == $detector.automation } | get -o 0
    if $automation == null { continue }
    let file = $"($context.state)/upkeep/($detector.kind).json"
    let read = if ($file | path exists) { try { open --raw $file | from json } catch { null } } else { {} }
    if ($read | describe) !~ '^record' {
      $findings = $findings | append (failure $"the upkeep state ($file) does not parse")
      continue
    }
    let facts = {detector: $read, automation: ($automation | select created_at last_run_at), now: (date now)}
    for line in (detector-health $detector.kind $facts) { $findings = $findings | append (failure $line) }
  }
  $findings
}

# The owner's hold is under 7 days old: `hold on` again starts the 7 days over.
def check-hold [context: record]: nothing -> list<any> {
  let file = $"($context.state)/hold"
  if not ($file | path exists) { return [] }
  let since = ls --all --directory $file | get 0.modified
  if ((date now) - $since) < 7day { return [] }
  let paused = "which pauses intake, upkeep, the digest and the detectors"
  [(failure $"The factory has been on hold since ($since | format date '%Y-%m-%d'), ($paused): run upkeep.nu hold off to end it, or hold on to keep it")]
}

# The standing items are Home's, and Home acts on what the sweep leaves for it: the health
# files and the answers on `Job did not start` items.
def check-standing [context: record]: nothing -> list<any> {
  let bot = (require-policy $context).factory.bot
  let rows = list-open-rows $context.orca $bot
  let files = glob $"($context.state)/health/*.json" | each {|file|
    {name: ($file | path basename), health: (try { open --raw $file | from json } catch { null })}
  }
  # An item whose ask is open again has no answer Home could have missed.
  let failed_starts = $rows | where {|row| $row.title == $FAILED_START_TITLE and $row.question == null } | each {|row|
    let answered = (parse-state (read-item $context.orca $row.number)).asks | where {|ask| $ask.answer != null } | last
    if $answered != null { {number: $row.number, answered_at: $answered.answer.at} }
  } | compact
  standing-findings {
    home: (list-home-chat $context.orca $bot), rows: $rows, files: $files, failed_starts: $failed_starts, now: (date now)
  }
}

def check-protection [context: record]: nothing -> list<any> {
  let read = try { {clones: (allowed-clones $context), error: null} } catch {|problem| {clones: [], error: $problem.msg} }
  if $read.error != null { return [(warning $"branch protection was not read: ($read.error)")] }
  mut findings = []
  for clone in $read.clones {
    let protection = try { read-protection $context.gh $clone.repo } catch {|problem| {error: $problem.msg} }
    if $protection.error? != null {
      $findings = $findings | append (warning $"($clone.repo): ($protection.error)")
    } else if not $protection.protected {
      $findings = $findings | append (warning $"($clone.repo): the default branch ($protection.branch) is ($protection.words)")
    }
  }
  $findings
}

def check-nul-ignored [context: record]: nothing -> list<any> {
  mut findings = []
  for clone in (allowed-clones $context) {
    let run = run-git $context ["-C" $clone.path check-ignore "-q" NUL]
    if $run.exit_code == 1 {
      $findings = $findings | append (failure $"($clone.repo): git does not ignore a file named NUL in ($clone.path)")
    } else if $run.exit_code != 0 {
      $findings = $findings | append (failure $"($clone.repo): git could not read the clone at ($clone.path)")
    }
  }
  $findings
}

# How to give a repo what it lacks.
def joining-words [repo: string]: nothing -> string { $"run factory.nu join --repo ($repo)" }

def lacking-labels [missing: list<string>, repo: string]: nothing -> string {
  $"($missing | str join ', ') missing; (joining-words $repo)"
}

# The clones that jobs run in: the first one Orca lists of each repo, unless the policy excludes
# it.
def job-clones [context: record]: nothing -> list<any> {
  listed-clones $context | uniq-by repo | where {|clone| not $clone.policy.excluded }
}

# Whether the push guard is on in each clone that jobs run in. A clone that git cannot read is
# left to `check-nul-ignored`.
def check-push-guard [context: record]: nothing -> list<any> {
  job-clones $context | each {|clone|
    let missing = try { missing-guard $context.git $clone.path } catch { [] }
    if $missing != [] { failure $"($clone.repo): the push guard is off in ($clone.path); (joining-words $clone.repo)" }
  } | compact
}

# Whether gh takes the repo itself for the one that each clone jobs run in is about, so that a
# worker's pull request is not opened in another. A clone that git cannot read is left to
# `check-nul-ignored`.
def check-gh-default [context: record]: nothing -> list<any> {
  job-clones $context | each {|clone|
    let read = try { {is_other: (takes-other-repo ($context | select git gh) $clone.path $clone.repo), error: null} } catch {|problem| {is_other: false, error: $problem.msg} }
    if $read.error != null {
      warning $"($clone.repo): ($read.error)"
    } else if $read.is_other {
      warning $"($clone.repo): its clone has several remotes, and gh does not take ($clone.repo) for its repo in ($clone.path); (joining-words $clone.repo)"
    }
  } | compact
}

# Whether GitHub has the repo of each clone that jobs run in under another name by now. A repo
# that GitHub does not show is left to `check-protection`.
def check-renamed [context: record]: nothing -> list<any> {
  job-clones $context | each {|clone|
    let run = api-read $context [$"repos/($clone.repo)"]
    let name = if $run.exit_code == 0 { try { $run.stdout | from json | get full_name | lowercase } catch { null } }
    if $name not-in [null $clone.repo] {
      warning $"($clone.repo) is called ($name) on GitHub by now: set the origin of ($clone.path) to its new address"
    }
  } | compact
}

# Whether each repo that intake reads has the labels it needs. An issue of a repo without them
# is never claimed.
def check-labels [context: record]: nothing -> list<any> {
  allowed-clones $context | where {|clone| $clone.policy.intake } | each {|clone|
    let read = try { {missing: (missing-labels $context.gh (require-policy $context) $clone.repo), error: null} } catch {|problem| {missing: [], error: $problem.msg} }
    if $read.error != null {
      warning $read.error
    } else if $read.missing != [] {
      failure $"($clone.repo): label (lacking-labels $read.missing $clone.repo)"
    }
  } | compact
}

# Whether the factory's GitHub App, when one is set up, may write to each repo the factory
# works in.
def check-app [context: record]: nothing -> list<any> {
  let author = try { app-author $context.state } catch {|problem| return [(failure $problem.msg)] }
  if $author == null { return [] }
  allowed-clones $context | each {|clone|
    let run = run-as-bot $context.state [check $clone.repo]
    if $run.exit_code != 0 { failure $"($clone.repo): (last-words $run)" }
  } | compact
}

# The checks, in order: each its number (with the step, for check 23), the command that
# makes its lines, and whether it reads the policy.
const CHECKS = [
  [check name reads_policy];
  ["1" check-version true] ["2" check-help false] ["3" check-models true] ["4" check-gh-auth false] ["5" check-managed true]
  ["6" check-bot-folder true] ["7" check-soul true] ["8" check-source true] ["9" check-intake true] ["10" check-unmanaged true]
  ["11" check-automations true] ["12" check-open-workers true] ["13" check-policy true]
  ["14" check-adapters true] ["15" check-bash false] ["16" check-stuck-runs true] ["17" check-event-rules false]
  ["18" check-alerts true] ["19" check-events true] ["20" check-send-help false] ["21" check-hold false]
  ["22" check-upkeep true]
  ["23a" check-routing-lint true] ["23b" check-model-efforts true] ["23d" check-effort-settings true]
  ["23e" check-lead-pair true] ["23f" check-ran-off-row true] ["23g" check-proof false] ["23h" check-gate-reading false]
  ["24" check-standing true] ["25" check-waiting-chats true]
  ["26" check-protection true]
  ["27" check-nul-ignored true]
  ["28" check-app true]
  ["29" check-labels true]
  ["30" check-push-guard true]
  ["31" check-renamed true]
  ["32" check-gh-default true]
]

def run-check [name: string, context: record]: nothing -> list<any> {
  match $name {
    "check-version" => (check-version $context)
    "check-help" => (check-help $context)
    "check-models" => (check-models $context)
    "check-routing-lint" => (check-routing-lint $context)
    "check-model-efforts" => (check-model-efforts $context)
    "check-ran-off-row" => (check-ran-off-row $context)
    "check-proof" => (check-proof $context)
    "check-gate-reading" => (check-gate-reading $context)
    "check-gh-auth" => (check-gh-auth $context)
    "check-managed" => (check-managed $context)
    "check-bot-folder" => (check-bot-folder $context)
    "check-soul" => (check-soul $context)
    "check-source" => (check-source $context)
    "check-unmanaged" => (check-unmanaged $context)
    "check-automations" => (check-automations $context)
    "check-stuck-runs" => (check-stuck-runs $context)
    "check-event-rules" => (check-event-rules $context)
    "check-lead-pair" => (check-lead-pair $context)
    "check-open-workers" => (check-open-workers $context)
    "check-policy" => (check-policy $context)
    "check-adapters" => (check-adapters $context)
    "check-bash" => (check-bash $context)
    "check-alerts" => (check-alerts $context)
    "check-upkeep" => (check-upkeep $context)
    "check-events" => (check-events $context)
    "check-send-help" => (check-send-help $context)
    "check-effort-settings" => (check-effort-settings $context)
    "check-waiting-chats" => (check-waiting-chats $context)
    "check-intake" => (check-intake $context)
    "check-hold" => (check-hold $context)
    "check-standing" => (check-standing $context)
    "check-protection" => (check-protection $context)
    "check-nul-ignored" => (check-nul-ignored $context)
    "check-app" => (check-app $context)
    "check-labels" => (check-labels $context)
    "check-push-guard" => (check-push-guard $context)
    "check-renamed" => (check-renamed $context)
    "check-gh-default" => (check-gh-default $context)
  }
}

# A file of a repo's default branch, or null when GitHub has none.
def repo-file [context: record, repo: string, name: string]: nothing -> any {
  let run = api-read $context [$"repos/($repo)/contents/($name)" "-H" "Accept: application/vnd.github.raw"]
  if $run.exit_code == 0 { return $run.stdout }
  if (api-status $run) == "404" { return null }
  error make {msg: $"($name) of ($repo) was not read: (last-words $run)"}
}

# Which of the factory's two labels a repo has and lacks, in one line.
def label-line [context: record, repo: string, repo_policy: any]: nothing -> string {
  if $context.policy == null { return "labels: not checked, since the policy file does not load" }
  if $repo_policy.intake? == false { return "labels: not needed, since intake is off for this repo" }
  let missing = missing-labels $context.gh (require-policy $context) $repo
  if $missing == [] { "labels: present" } else { $"labels: (lacking-labels $missing $repo)" }
}

# Whether the push guard is on in a repo's clone, in one line.
def guard-line [context: record, repo: string]: nothing -> string {
  let clone = list-repos $context.orca | where repo == $repo | get -o 0
  if $clone == null { return "push guard: set when the repo joins, since Orca lists no clone of it" }
  let missing = try { missing-guard $context.git $clone.path } catch {|problem| return $"push guard: not read \(($problem.msg | one-line)\)" }
  if $missing == [] { "push guard: on" } else { $"push guard: off; (joining-words $repo)" }
}

# What a repo lacks before it joins, one line each.
def repo-lines [context: record, repo: string]: nothing -> list<string> {
  let view_run = api-read $context [$"repos/($repo)"]
  if $view_run.exit_code != 0 { error make {msg: $"($repo) was not read: (last-words $view_run)"} }
  let view = $view_run.stdout | from json
  let heads = read-heads $context.gh $repo
  let branch = $heads.default_branch
  let repo_policy = try {
    let login = gh-output $context.gh [api user "--jq" ".login"] | str trim
    policy-for (require-policy $context) $repo {login: $login, path: null, os: $nu.os-info.name}
  } catch { null }
  let check_command = $repo_policy.check_command?
  let rules = api-read $context [$"repos/($repo)/rules/branches/($branch)"]
  let classic = api-read $context [$"repos/($repo)/branches/($branch)/protection"]
  let is_private = $view.private? | default $heads.private
  let protection = branch-protection $rules $classic --private=$is_private
  let agents = repo-file $context $repo AGENTS.md
  let contributing = repo-file $context $repo CONTRIBUTING.md
  let app = app-author $context.state
  let app_check = if $app != null { run-as-bot $context.state [check $repo] }
  [
    (if $heads.has_ci {
      $"CI: runs on ($branch)"
    } else if $check_command != null {
      $"CI: none on ($branch); the policy's check_command stands in"
    } else {
      $"CI: none on ($branch), and no check_command"
    })
    $"AGENTS.md: (if $agents != null { 'present' } else { 'missing' })"
    $"visibility: ($view.visibility? | default (if $is_private { 'private' } else { 'public' }))"
    $"Dependabot alerts: (if $heads.alerts_enabled { 'enabled' } else { 'off' })"
    $"squash merge commit: title ($view.squash_merge_commit_title?), message ($view.squash_merge_commit_message?)"
    $"delete branch on merge: (if $view.delete_branch_on_merge? == true { 'on' } else { 'off' })"
    $"default branch ($branch): ($protection.words)"
    (label-line $context $repo $repo_policy)
    (guard-line $context $repo)
  ] ++ (if $app_check != null {
    [$"GitHub App: (if $app_check.exit_code == 0 { $'($app | shown-author) may work here' } else { last-words $app_check })"]
  } else { [] }) ++ (if $agents != null { push-lines AGENTS.md $agents } else { [] }) ++ (
    if $contributing != null { push-lines CONTRIBUTING.md $contributing } else { [] }
  )
}

def main [
  --quiet
  --repo: string
  --home: path
  --state: path
  --orca: path = "orca", --gh: path = "gh", --chezmoi: path = "chezmoi", --git: path = "git"
  --nushell: path = "nu", --mise: path = "mise", --claude: path = "claude"
  --usage: path
  --policy: path
] {
  let policy_file = $policy | default $OWN_POLICY
  let loaded = try { {policy: (load-policy $policy_file), error: null} } catch {|problem| {policy: null, error: $problem.msg} }
  let context = {
    home: ($home | default "~" | path expand | slashed)
    cfg: ($CFG | path expand | slashed)
    policy: $loaded.policy
    policy_file: ($policy_file | path expand | slashed)
    state: ($state | default "~/.local/state/orca-factory" | path expand | slashed)
    orca: $orca, gh: $gh, chezmoi: $chezmoi, git: $git
    nushell: $nushell, mise: $mise, claude: $claude, usage: ($usage | default (default-usage-path))
  }

  if $repo != null {
    try {
      repo-lines $context ($repo | lowercase) | each { print $in } | ignore
    } catch {|problem|
      print --stderr ($problem.msg | one-line)
      exit 1
    }
    return
  }

  # A policy that does not load is the cause of every check that reads it, so its line
  # comes first and those checks do not run.
  mut findings = if $loaded.error != null { [((failure $loaded.error) | insert check "13")] } else { [] }
  let runnable = if $loaded.error != null { $CHECKS | where {|check| not $check.reads_policy } } else { $CHECKS }
  mut shared: any = null
  for check in $runnable {
    if $check.name in $SHARED_READERS and $shared == null { $shared = shared-reads $context }
    let checked = $context | insert shared $shared
    let lines = try { run-check $check.name $checked } catch {|problem| [(failure $"($UNRUN)($problem.msg)")] }
    $findings = $findings ++ ($lines | each {|line| $line | insert check $check.check })
  }
  doctor-lines $findings $quiet | each { print $in } | ignore
  if ($findings | any {|finding| $finding.level == "fail" }) { exit 1 }
}
