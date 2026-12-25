#!/usr/bin/env nu

# Claims the issues the owner labelled for the factory and hands each to a new job chat.
# `check` is the precheck of the scheduled intake run: it says whether the run has anything
# to do. `claim` is what the run does.
#
# `check` prints one JSON object on stdout. `claim` prints one for each issue it claimed, or
# one that says why it claimed none. Words for a person go to stderr. With --dry-run nothing
# changes: no label, no mail and no file, and the commands that would run go to stderr.
#
# Exit codes:
#   0   done; for `check`, an issue waits, a slot is free and today's claims are under the cap
#   1   `check`: nothing to claim now, or the factory is held; `claim`: something the script
#       ran failed
#   2   wrong arguments; for `check`, also something the script ran failed

use lib.nu *

# The policy file beside the script, read when `--policy` is not given.
const OWN_POLICY = path self policy.toml

# What the intake state file holds before intake first writes it. `failing` names the
# subcommand whose failures `consecutive_errors` counts.
const EMPTY_STATE = {
  last_check: null, last_ok: null, last_error: null, consecutive_errors: 0, failing: null, claims: {}
  day: {date: null, count: 0}
}

# The folders under the state folder whose files and folders are deleted once they are
# this old.
const CLEANED_FOLDERS = [draft handoffs briefs notes slices bodies tags events-off]
const KEPT_FOR = 14day

# How long a claim holds a slot while its job has not made its item yet.
const CLAIM_HOLDS_FOR = 2hr

# How old a lock of `claim` may get before the next `claim` breaks it.
const LOCK_BREAKS_AFTER = 10min

def slashed []: string -> string { str replace --all '\' '/' }

def one-line []: string -> string { str trim | str replace --all --regex '\s*\n\s*' ' ' }

def time-text [time: datetime]: nothing -> string { $time | format date "%Y-%m-%dT%H:%M:%S%:z" }

def day-text [time: datetime]: nothing -> string { $time | format date "%Y-%m-%d" }

def show [context: record, result: record] {
  print ($result | merge (if $context.dry_run { {dry_run: true} } else { {} }) | to json --raw)
}

def announce [command: list<string>] { print --stderr $"Would run: ($command | to json --raw)" }

def main [] {
  print --stderr "Usage: intake.nu <check|claim> [flags]"
  exit 2
}

# What every step needs: the two commands, the state folder, the policy, the usage file and
# whether this is a dry run.
def open-context [flags: record]: nothing -> record {
  {
    orca: $flags.orca
    gh: $flags.gh
    state: ($flags.state | default "~/.local/state/orca-factory" | path expand | slashed)
    policy: (load-policy ($flags.policy | default $OWN_POLICY))
    usage: $flags.usage
    dry_run: $flags.dry_run
  }
}

def state-file [context: record]: nothing -> string { $"($context.state)/intake.json" }

# The intake state. A file that does not parse is an error, so that its claims are never
# written over.
def read-intake [context: record]: nothing -> record {
  let file = state-file $context
  if not ($file | path exists) { return $EMPTY_STATE }
  let read = try { open --raw $file | from json } catch { null }
  if ($read | describe) !~ '^record' { error make {msg: $"The intake state ($file) does not parse."} }
  $EMPTY_STATE | merge $read
}

def save-intake [context: record, intake: record] {
  if $context.dry_run { return }
  mkdir $context.state
  $intake | to json | save --force --raw (state-file $context)
}

# Changes the saved intake state with a closure from it to the new one.
def change-intake [context: record, change: closure] {
  save-intake $context (do $change (read-intake $context))
}

# Records a failure of `check` or `claim`. `failure` is {from, text, now}; a failure of
# `check` also records when it ran.
def record-failure [context: record, failure: record] {
  change-intake $context {|intake|
    let counted = $intake | upsert last_error $failure.text | upsert failing $failure.from
      | upsert consecutive_errors ($intake.consecutive_errors + 1)
    if $failure.from == "check" { $counted | upsert last_check (time-text $failure.now) } else { $counted }
  }
}

# Records a run of `check` or `claim` that failed in nothing. It ends the count of that
# subcommand's failures, and leaves the other's standing.
def record-success [context: record, success: record] {
  change-intake $context {|intake|
    let checked = if $success.from == "check" {
      $intake | upsert last_check (time-text $success.now) | upsert last_ok (time-text $success.now)
    } else { $intake }
    if $intake.failing in [null $success.from] { $checked | upsert consecutive_errors 0 | upsert failing null } else { $checked }
  }
}

# Why nothing may start by itself now, or null: the owner's hold, or the weekly limit.
def hold-reason [context: record, now: datetime]: nothing -> any {
  if ($"($context.state)/hold" | path exists) { return "held" }
  let gate = usage-gate (read-usage $context.usage $now) $context.policy $now
  if $gate.weekly_hold { $"weekly limit at ($gate.weekly)%" }
}

# The repos intake claims in: those Orca lists that the policy neither excludes nor keeps
# out of intake.
def intake-repos [context: record]: nothing -> list<string> {
  listed-repos $context.orca $context.gh $context.policy
  | where {|clone| not $clone.policy.excluded and $clone.policy.intake != false } | get repo
}

# The open issues by the owner or the factory's own app that carry the intake label, as {url,
# number, repo, title}. A row whose link is no plain link to an issue is left out.
def search-issues [context: record]: nothing -> list<any> {
  let label = $context.policy.factory.intake_label
  let app = app-author $context.state
  let authors = [["--author" "@me"]] ++ (if $app != null { [["--app" ($app | path basename)]] } else { [] })
  mut rows = []
  for author in $authors {
    let run = run-ext $context.gh [
      search issues ...$author "--label" $label "--state" open "--limit" "50" "--json" "url,number,repository,title"
    ]
    if $run.exit_code != 0 { error make {msg: $"gh search issues failed: ($run.stderr | one-line)"} }
    $rows = $rows ++ ($run.stdout | from json | require-each-fields "an issue of the search" [url number repository title])
  }
  mut issues = []
  for row in $rows {
    let place = issue-place $row.url
    if $place == null { continue }
    $issues = $issues | append {url: $place.url, number: $place.number, repo: $place.repo, title: $row.title}
  }
  $issues
}

# An issue's state and label names, as {state, labels}.
def read-issue [context: record, issue: record]: nothing -> record {
  let run = run-ext $context.gh [issue view $"($issue.number)" "-R" $issue.repo "--json" "labels,state"]
  if $run.exit_code != 0 { error make {msg: $"gh issue view ($issue.number) -R ($issue.repo) failed: ($run.stderr | one-line)"} }
  let view = $run.stdout | from json | require-fields "an issue" [labels state]
  {state: $view.state, labels: ($view.labels | require-each-fields "a label" [name] | get name)}
}

# Moves an issue's label from one to the other. Raises with gh's words when it fails. The new
# label goes on before the old one comes off: one `gh issue edit` that does both takes the
# old label off even when the repo lacks the new one, and the issue then carries neither.
def move-label [context: record, issue: record, labels: record] {
  for change in [["--add-label" $labels.to] ["--remove-label" $labels.from]] {
    let command = [issue edit $"($issue.number)" "-R" $issue.repo ...$change]
    if $context.dry_run {
      announce [$context.gh ...$command]
      continue
    }
    let run = write-with-gh $context $issue.repo $command
    if $run.exit_code != 0 { error make {msg: $"gh issue edit ($issue.number) -R ($issue.repo) ($change | str join ' ') failed: ($run.stderr | one-line)"} }
  }
}

# The items that link an issue, open or closed, as `list-linking-rows` gives them.
def linking-items [context: record, issue: record]: nothing -> list<any> {
  list-linking-rows $context.orca $context.policy.factory.bot $issue.url
}

# What `requeue-action` needs to know of one claim's issue.
def claim-facts [context: record, issue: record, now: datetime]: nothing -> record {
  let view = read-issue $context $issue
  {
    state: $view.state, labels: $view.labels, items: (linking-items $context $issue), now: $now
    intake_label: $context.policy.factory.intake_label, claimed_label: $context.policy.factory.claimed_label
  }
}

# A saved claim, its time read and its missing fields filled in.
def claim-record [saved: record]: nothing -> record {
  let claim = {requeues: 0, dropped: false} | merge $saved
  $claim | upsert claimed_at ($claim.claimed_at | into datetime)
}

# Puts back, drops or forgets each claim of this machine's state as `requeue-action` says,
# saving the state after each change. A claim whose issue or items cannot be read, or whose
# label cannot be moved back, is left as it is, and the others go on. Returns those
# failures, one line each.
def requeue-claims [context: record, now: datetime]: nothing -> list<string> {
  let labels = {from: $context.policy.factory.claimed_label, to: $context.policy.factory.intake_label}
  mut failures = []
  for entry in ((read-intake $context).claims | transpose url claim) {
    let issue = issue-place $entry.url
    if $issue == null { continue }
    let read = try {
      let claim = claim-record $entry.claim
      let action = requeue-action $claim (claim-facts $context $issue $now)
      if $action == "requeue" { move-label $context $issue $labels }
      {claim: $claim, action: $action, error: null}
    } catch {|problem| {error: $"($entry.url): ($problem.msg | one-line)"} }
    if $read.error != null {
      $failures = $failures | append $read.error
      continue
    }
    let changed = match $read.action {
      "requeue" => ($entry.claim | upsert requeues ($read.claim.requeues + 1))
      "drop" => ($entry.claim | upsert dropped true)
      _ => null
    }
    if $changed != null {
      change-intake $context {|intake| $intake | upsert claims ($intake.claims | upsert $entry.url $changed) }
    } else if $read.action == "remove" {
      change-intake $context {|intake| $intake | upsert claims ($intake.claims | reject $entry.url) }
    }
  }
  $failures
}

# How many of this machine's claims hold a slot: those under `CLAIM_HOLDS_FOR` old, not
# dropped, whose job has not made its item yet.
def pending-claims [context: record, now: datetime]: nothing -> int {
  mut pending = 0
  for entry in ((read-intake $context).claims | transpose url claim) {
    let issue = issue-place $entry.url
    let claim = claim-record $entry.claim
    if $issue == null or $claim.dropped or ($now - $claim.claimed_at) > $CLAIM_HOLDS_FOR { continue }
    let items = linking-items $context $issue | where {|item| is-claim-item $item $claim.claimed_at }
    if ($items | is-empty) { $pending = $pending + 1 }
  }
  $pending
}

# Today's claims so far.
def claims-today [intake: record, now: datetime]: nothing -> int {
  if $intake.day.date? == (day-text $now) { $intake.day.count? | default 0 } else { 0 }
}

# What the selection gives now: the issues to claim, in order, the free slots, and how many
# more claims today allows. A claim whose job has not made its item yet holds a slot.
def read-selection [context: record, now: datetime]: nothing -> record {
  let issues = select-issues (search-issues $context) (intake-repos $context)
  let jobs = list-job-items $context.orca $context.policy.factory.bot
  let free = [((free-slots $context.policy.factory.max_jobs $jobs) - (pending-claims $context $now)) 0] | math max
  let left_today = [($context.policy.factory.max_intake_per_day - (claims-today (read-intake $context) $now)) 0] | math max
  {issues: $issues, free: $free, left_today: $left_today}
}

# Says whether the scheduled intake run has anything to do. Exit 0 runs it, 1 skips it, and
# 2 is an error, which the state records.
def "main check" [
  --usage: path
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  let now = date now
  let opened = try {
    {context: (open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, usage: $usage, dry_run: $dry_run}), error: null}
  } catch {|problem| {context: null, error: $problem.msg} }
  if $opened.error != null {
    print --stderr ($opened.error | one-line)
    exit 2
  }
  let context = $opened.context
  let outcome = try {
    let intake = read-intake $context
    let reason = hold-reason $context $now
    if $reason != null {
      save-intake $context ($intake | upsert last_check (time-text $now))
      {due: false, reason: $reason, error: null}
    } else {
      let unread = requeue-claims $context $now
      let selection = read-selection $context $now
      let due = ($selection.issues | is-not-empty) and $selection.free > 0 and $selection.left_today > 0
      if ($unread | is-empty) {
        record-success $context {from: check, now: $now}
      } else {
        for line in $unread { print --stderr $line }
        record-failure $context {from: check, text: ($unread | last), now: $now}
      }
      {
        due: $due, waiting: ($selection.issues | length), free: $selection.free, left_today: $selection.left_today
        error: null
      }
    }
  } catch {|problem| {error: ($problem.msg | one-line)} }
  if $outcome.error != null {
    try { record-failure $context {from: check, text: $outcome.error, now: $now} }
    print --stderr $outcome.error
    exit 2
  }
  show $context ($outcome | reject error)
  if not $outcome.due { exit 1 }
}

# Sends a saved body to a new chat of the bot, as {sent, refused}. Nothing of the receipt
# is kept: a chat would take Orca's words in it for an instruction.
def send-job [context: record, issue: record, body_file: string]: nothing -> record {
  let command = [
    orchestration send "--to" $"bot:($context.policy.factory.bot)" "--chat" new "--type" handoff
    "--subject" $"Job: ($issue.repo)#($issue.number)" "--body-file" $body_file "--json"
  ]
  if $context.dry_run {
    announce [$context.orca ...$command]
    return {sent: false, refused: null}
  }
  let envelope = try { orca-envelope (run-ext $context.orca $command) } catch {|problem|
    {ok: false, error: {code: orca_failed, message: ($problem.msg | one-line)}}
  }
  if $envelope.ok { {sent: true, refused: null} } else {
    print --stderr $"($envelope.error.code): ($envelope.error.message | one-line)"
    {sent: false, refused: $envelope.error.code}
  }
}

# Claims one issue: records the claim, moves the label, and writes the handoff body.
# Returns the body file, or null when the issue was skipped. The claim is recorded before
# the label moves, so a run that ends between the two leaves a claim the requeue pass
# handles; a move that fails puts the record back as it was.
#
# An issue an open item links gets its label moved and is skipped. One that carries the
# claimed label beside the intake label is taken only while no live claim of this machine
# names it: the owner relabelled it to run again.
def claim-issue [context: record, issue: record, now: datetime]: nothing -> any {
  let labels = {from: $context.policy.factory.intake_label, to: $context.policy.factory.claimed_label}
  let open_items = linking-items $context $issue | where {|item| not $item.closed }
  if ($open_items | is-not-empty) {
    move-label $context $issue $labels
    return null
  }
  let view = read-issue $context $issue
  let before = read-intake $context
  let earlier = $before.claims | get -o $issue.url
  let is_live = $earlier != null and $earlier.dropped? != true
  let is_waiting = $view.state =~ '(?i)^open$' and $labels.from in $view.labels and (
    $labels.to not-in $view.labels or not $is_live
  )
  if not $is_waiting { return null }

  let requeues = if $is_live { $earlier.requeues? | default 0 } else { 0 }
  let claim = {claimed_at: (time-text $now), requeues: $requeues, dropped: false}
  change-intake $context {|intake|
    let count = (claims-today $intake $now) + 1
    $intake | upsert claims ($intake.claims | upsert $issue.url $claim) | upsert day {date: (day-text $now), count: $count}
  }
  let moved = try { move-label $context $issue $labels; null } catch {|problem| $problem.msg }
  if $moved != null {
    change-intake $context {|intake|
      let claims = if $earlier == null { $intake.claims | reject $issue.url } else { $intake.claims | upsert $issue.url $earlier }
      $intake | upsert claims $claims | upsert day $before.day
    }
    error make {msg: $moved}
  }
  let body_file = $"($context.state)/handoffs/($issue.repo | str replace '/' '-')-($issue.number).md"
  if not $context.dry_run {
    mkdir ($body_file | path dirname)
    handoff-body {repo: $issue.repo, issue: $issue.url} | save --force --raw $body_file
  }
  $body_file
}

# The item a note under `<state>/notes` belongs to, from its name `<item>-<n>.md`, or null.
def note-item [path: string]: nothing -> any {
  let number = $path | path basename | parse --regex '^(?<item>\d+)-' | get -o 0.item
  if $number != null { $number | into int }
}

# Deletes what the factory's chats left under the state folder that has not changed for
# `KEPT_FOR`: a folder counts as changed when anything inside it is. The notes of an item
# that is still open are kept.
def clean-state [context: record, now: datetime] {
  mut open_items: any = null
  for name in $CLEANED_FOLDERS {
    let folder = $"($context.state)/($name)"
    if ($folder | path type) != dir { continue }
    for entry in (ls --all $folder | get name) {
      let inside = if ($entry | path type) == dir { glob $"($entry | slashed)/**/*" } else { [] }
      mut newest = ls --all --directory $entry | get 0.modified
      for path in $inside {
        let modified = ls --all --directory $path | get 0.modified
        if $modified > $newest { $newest = $modified }
      }
      if ($now - $newest) <= $KEPT_FOR { continue }
      if $name == "notes" and (note-item $entry) != null {
        if $open_items == null { $open_items = list-open-items $context.orca $context.policy.factory.bot }
        if (note-item $entry) in $open_items { continue }
      }
      if $context.dry_run { announce [rm $entry] } else { rm --recursive --force $entry }
    }
  }
}

def lock-file [context: record]: nothing -> string { $"($context.state)/intake.lock" }

# Takes the lock of `claim`, so that two claims do not run at once, and returns its token, or
# null when another claim holds it. A lock older than `LOCK_BREAKS_AFTER` is broken.
#
# Nushell's `mkdir` does not fail on a folder that exists, so the lock is a file that `save`
# writes only when it is not there, read back to see that this run wrote it.
def take-lock [context: record, now: datetime]: nothing -> any {
  let file = lock-file $context
  if ($file | path exists) and ($now - (ls --all $file | get 0.modified)) > $LOCK_BREAKS_AFTER { rm --force $file }
  mkdir $context.state
  let token = random uuid
  let is_written = try { {token: $token, at: (time-text $now)} | to json | save --raw $file; true } catch { false }
  if not $is_written { return null }
  let read = try { open --raw $file | from json | get token } catch { null }
  if $read == $token { $token }
}

# Gives the lock back, when it is still this run's.
def drop-lock [context: record, token: string] {
  let file = lock-file $context
  let read = try { open --raw $file | from json | get token } catch { null }
  if $read == $token { rm --force $file }
}

# Claims the issues waiting for intake, up to the free slots and today's cap, and with
# --send hands each to a new chat of the bot.
def "main claim" [
  --send
  --usage: path
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  let now = date now
  let opened = try {
    {context: (open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, usage: $usage, dry_run: $dry_run}), error: null}
  } catch {|problem| {context: null, error: ($problem.msg | one-line)} }
  if $opened.error != null {
    print --stderr $opened.error
    exit 1
  }
  let context = $opened.context
  let held = try { {reason: (hold-reason $context $now), error: null} } catch {|problem|
    {reason: null, error: ($problem.msg | one-line)}
  }
  if $held.reason != null {
    show $context {claimed: 0, reason: $held.reason}
    return
  }
  let token = if $context.dry_run { "dry run" } else { take-lock $context $now }
  if $token == null {
    show $context {claimed: 0, reason: "another claim is running"}
    return
  }
  let failures = if $held.error != null {
    print --stderr $held.error
    [$held.error]
  } else {
    try { claim-waiting $context {send: $send, now: $now} } catch {|problem|
      let text = $problem.msg | one-line
      print --stderr $text
      [$text]
    }
  }
  try {
    if ($failures | is-empty) {
      record-success $context {from: claim, now: $now}
    } else {
      record-failure $context {from: claim, text: ($failures | last), now: $now}
    }
  }
  if not $context.dry_run { drop-lock $context $token }
  if ($failures | is-not-empty) { exit 1 }
}

# Claims what the selection gives, prints a line for each claim, and cleans the state
# folder. `options` is {send, now}. Returns what failed, one line each, each printed on
# stderr already.
def claim-waiting [context: record, options: record]: nothing -> list<string> {
  let now = $options.now
  let selection = read-selection $context $now
  let limit = [$selection.free $selection.left_today] | math min
  mut claimed = 0
  mut failures = []
  for issue in $selection.issues {
    if $claimed >= $limit { break }
    let body_file = try { {file: (claim-issue $context $issue $now), error: null} } catch {|problem|
      {file: null, error: ($problem.msg | one-line)}
    }
    if $body_file.error != null {
      print --stderr $body_file.error
      $failures = $failures | append $body_file.error
      continue
    }
    if $body_file.file == null { continue }
    let mail = if $options.send { send-job $context $issue $body_file.file } else { {sent: false, refused: null} }
    if $mail.refused != null { $failures = $failures | append $"($issue.url): ($mail.refused)" }
    show $context ({repo: $issue.repo, number: $issue.number, body_file: $body_file.file, sent: $mail.sent} | merge (
      if $mail.refused != null { {refused: $mail.refused} } else { {} }
    ))
    $claimed = $claimed + 1
  }
  if $claimed == 0 {
    let why = if $limit == 0 { if $selection.free == 0 { "no free slot" } else { "today's cap is reached" } } else { "no issue waits" }
    show $context {claimed: 0, reason: $why}
  }
  clean-state $context $now
  $failures
}
