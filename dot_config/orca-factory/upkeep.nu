#!/usr/bin/env nu

# Finds work the owner did not ask for, and holds and lets go the factory's own starts.
# `detect --kind ci-red` and `--kind security` are built; the weekly detectors and `digest`
# are not.
#
# `detect --check` prints one JSON object, `detect --apply` one for each finding it acted on
# (or one that says there was none). `hold` prints plain lines on stdout. With --dry-run
# nothing changes: no issue, no state file, and what would run goes to stderr. A refusal
# prints one JSON object on stdout and one line for a person on stderr.
#
# Exit codes:
#   0   done; for `detect --check`, `--apply` would open an issue
#   1   something the script ran failed; for `detect --check`, also no issue to open, or the
#       factory is held
#   2   wrong arguments
#   13  the part that was asked for is not built

use lib.nu *

# The policy file beside the script, read when `--policy` is not given.
const OWN_POLICY = path self policy.toml

def slashed []: string -> string { str replace --all '\' '/' }

def one-line []: string -> string { str trim | str replace --all --regex '\s*\n\s*' ' ' }

# Ends the script with an object on stdout and one line on stderr.
def stop [exit_code: int, printed: record, words: string] {
  print ($printed | to json --raw)
  print --stderr ($words | one-line)
  exit $exit_code
}

def refuse-unbuilt [part: string] {
  stop 13 {refused: "not built", part: $part} $"Not built yet: ($part)."
}

def misuse [words: string] { stop 2 {refused: $words} $words }

def time-text [time: datetime]: nothing -> string { $time | format date "%Y-%m-%dT%H:%M:%S%:z" }

def announce [command: list<string>] { print --stderr $"Would run: ($command | to json --raw)" }

# The detectors `detect --kind` names, and those of them that are built.
const DETECTORS = [ci-red pins security routing]
const BUILT_DETECTORS = [ci-red security]

# What a detector's state file holds before the detector first writes it. `opened` lists the
# issues it opened, each {repo, kind, key, url}.
const EMPTY_DETECTOR = {last_run: null, last_error: null, consecutive_errors: 0, findings: [], opened: []}

# The line that ends an issue the factory opens on Windows, before the agent's identity, and
# what that identity must look like: `<harness>:<model>`.
const ASSISTED_BY = "🤖 Assisted-by: "
const IDENTITY_PATTERN = '^[a-z0-9-]+:[A-Za-z0-9._\[\]-]+$'

# Runs a subcommand's work. An error ends the script with the error's text.
def run-command [work: closure] {
  try { do $work } catch {|problem|
    print --stderr ($problem.msg | one-line)
    exit 1
  }
}

def main [] {
  print --stderr "Usage: upkeep.nu <detect|digest|hold> [flags]"
  exit 2
}

# What `detect` needs: the commands, the state folder, the policy, the kind and whether this
# is a dry run.
def detect-context [flags: record]: nothing -> record {
  {
    orca: $flags.orca
    gh: $flags.gh
    git: $flags.git
    identity: ($flags.identity | default "~/.local/bin/agent-identity" | path expand | slashed)
    state: ($flags.state | default "~/.local/state/orca-factory" | path expand | slashed)
    policy: (load-policy ($flags.policy | default $OWN_POLICY))
    kind: $flags.kind
    dry_run: $flags.dry_run
  }
}

def detector-file [context: record]: nothing -> string { $"($context.state)/upkeep/($context.kind).json" }

# The detector's state. A file that does not parse is an error, so that it is never written
# over.
def read-detector [context: record]: nothing -> record {
  let file = detector-file $context
  if not ($file | path exists) { return $EMPTY_DETECTOR }
  let read = try { open --raw $file | from json } catch { null }
  if ($read | describe) !~ '^record' { error make {msg: $"The detector state ($file) does not parse."} }
  $EMPTY_DETECTOR | merge $read
}

def save-detector [context: record, detector: record] {
  if $context.dry_run { return }
  mkdir ($"($context.state)/upkeep")
  $detector | to json | save --force --raw (detector-file $context)
}

# Records a run of the detector: when it ran, the lines it keeps, the issues it opened, and its
# failures, of which the newest is `last_error`. `run` is {now, findings, opened, failures,
# is_clean}, `findings` null to keep the lines as they are. Only a clean run ends the count of
# failures in a row: an `--apply` with no failure, or a `--check` with none that found nothing
# to open, since a `--check` that finds an issue due says nothing of the `--apply` after it.
def record-run [context: record, run: record] {
  let detector = read-detector $context
  let ran = $detector | upsert last_run (time-text $run.now) | upsert opened ($detector.opened ++ $run.opened)
  let kept = if $run.findings != null { $ran | upsert findings $run.findings } else { $ran }
  let counted = if ($run.failures | is-not-empty) {
    $kept | upsert last_error ($run.failures | last) | upsert consecutive_errors ($detector.consecutive_errors + 1)
  } else if $run.is_clean {
    $kept | upsert consecutive_errors 0
  } else {
    $kept
  }
  save-detector $context $counted
}

# Records a `--check` under the owner's hold, which ran nothing: when it ran, and no more.
def record-held [context: record, now: datetime] {
  save-detector $context (read-detector $context | upsert last_run (time-text $now))
}

# The repos upkeep reads, as {repo, policy}: all that Orca lists but those with no row, not
# owned or with an invalid row, and those whose merged `maintenance` is `off`. An excluded
# repo stays, and only reports.
def upkeep-repos [context: record]: nothing -> list<any> {
  listed-repos $context.orca $context.gh $context.policy | where {|clone|
    $clone.policy.reason not-in ["no row" "not owned" "invalid policy"] and $clone.policy.maintenance != "off"
  } | select repo policy
}

# What the detector finds on one repo, from GitHub, as {found, private}: the findings, and
# whether the repo is private.
def find-on-repo [context: record, repo: string]: nothing -> record {
  let head = read-heads $context.gh $repo
  {found: (head-findings $context {repo: $repo, head: $head}), private: $head.private}
}

# The findings of the detector on a repo's default head. `facts` is {repo, head}, the head as
# `read-heads` gives it.
def head-findings [context: record, facts: record]: nothing -> list<any> {
  let repo = $facts.repo
  let head = $facts.head
  if $context.kind == "ci-red" {
    if not $head.has_ci or not $head.head_checked { return (detect-ci-red $head {repo: $repo, runs: [], jobs: {}, now: (date now)}) }
    let runs = gh-output $context.gh [
      run list "-R" $repo "--branch" $head.default_branch "--commit" $head.sha "--status" completed "--limit" "20"
      "--json" "databaseId,conclusion,status,workflowName,updatedAt,url,headSha"
    ] | from json | require-each-fields "a workflow run" [databaseId conclusion status workflowName updatedAt url headSha]
    mut jobs = {}
    for run in (red-runs $head $runs) {
      let id = $run.databaseId | into string
      let listed = gh-output $context.gh [run view $id "-R" $repo "--json" jobs] | from json
        | require-fields "a workflow run" [jobs] | get jobs | require-each-fields "a job" [name conclusion]
      $jobs = $jobs | insert $id ($listed | select name conclusion)
    }
    detect-ci-red $head {repo: $repo, runs: $runs, jobs: $jobs, now: (date now)}
  } else {
    if not $head.alerts_enabled or $head.open_alerts == 0 { return [] }
    let pages = gh-output $context.gh [
      api "--paginate" "--slurp" $"repos/($repo)/dependabot/alerts?state=open&severity=high,critical&per_page=100"
    ] | from json
    detect-security $repo (alert-records $pages)
  }
}

# The factory's issues in a repo, open and closed, as {title, state}: the newest 100.
def factory-issues [context: record, facts: record]: nothing -> list<any> {
  gh-output $context.gh [
    issue list "-R" $facts.repo "--state" all "--author" $facts.login "--search" "factory in:title sort:created-desc"
    "--limit" "100"
    "--json" "number,title,state"
  ] | from json | require-each-fields "an issue" [title state]
}

# The line that ends an issue the factory opens: on Windows `Assisted-by` with what
# `agent-identity` prints, run with Git's bash; elsewhere none. Raises unless the script
# exits 0 and prints one line of the form `<harness>:<model>`.
def attribution [context: record]: nothing -> string {
  if $nu.os-info.name != "windows" { return "" }
  let exec_path = run-ext $context.git ["--exec-path"]
  if $exec_path.exit_code != 0 { error make {msg: $"git --exec-path failed: ($exec_path.stderr | one-line)"} }
  let bash = find-bash $exec_path.stdout
  let run = run-ext $bash [$context.identity]
  let printed = $run.stdout | str trim --right --char "\n" | str trim --right --char "\r" | lines
  if $run.exit_code != 0 or ($printed | length) != 1 or not ($printed.0 =~ $IDENTITY_PATTERN) {
    error make {msg: $"($context.identity) printed no one identity of the form harness:model, so no issue is opened"}
  }
  $"\n($ASSISTED_BY)($printed.0)\n"
}

# Opens the issue of a finding and returns its URL. `facts` is {issue, label, tail}: the
# title and body, whether it gets the intake label, and the line that ends the body. Each
# body file has a name of its own.
def open-issue [context: record, facts: record]: nothing -> string {
  let stamp = $"(date now | format date '%Y%m%d-%H%M%S')-(random chars --length 6)"
  let body_file = $"($context.state)/bodies/upkeep-($context.kind)-($stamp).md"
  let label = if $facts.label { ["--label" $context.policy.factory.intake_label] } else { [] }
  let command = [issue create "-R" $facts.repo "--title" $facts.issue.title "--body-file" $body_file ...$label]
  if $context.dry_run {
    announce [$context.gh ...$command]
    return ""
  }
  mkdir ($body_file | path dirname)
  $"($facts.issue.body)($facts.tail)" | save --force --raw $body_file
  gh-output $context.gh $command | str trim
}

# Finds, decides and, with `apply`, opens. Returns {lines, kept, opened, failures}: what to
# print for each finding, the report lines to keep, the issues opened, and the failures.
def run-detector [context: record, apply: bool]: nothing -> record {
  let detector = read-detector $context
  let repos = upkeep-repos $context
  let login = gh-output $context.gh [api user "--jq" ".login"] | str trim
  mut lines = []
  mut kept = []
  mut opened_issues = []
  mut failures = []
  mut tail: any = null
  for clone in $repos {
    let read = try {
      let head = find-on-repo $context $clone.repo
      let has_issue_values = $head.found | any {|finding|
        $finding.values != null and ($head.private or $finding.kind != "security")
      }
      let is_filing = $has_issue_values and $clone.policy.maintenance == "issues"
      let issues = if $is_filing { factory-issues $context {repo: $clone.repo, login: $login} } else { [] }
      let facts = {issues: $issues, opened: $detector.opened, policy: $clone.policy, private: $head.private}
      {decided: (select-detections $head.found $facts), error: null}
    } catch {|problem| {decided: [], error: ($problem.msg | one-line)} }
    if $read.error != null {
      $failures = $failures | append $"($clone.repo): ($read.error)"
      $kept = $kept | append ($detector.findings | where {|entry| $entry.repo == $clone.repo })
      continue
    }
    for finding in $read.decided {
      let shown = {repo: $finding.repo, kind: $finding.kind, key: $finding.key}
      if $finding.decision == "report" {
        $kept = $kept | append $finding
        $lines = $lines | append ($shown | merge {done: reported, line: $finding.line})
      } else if $finding.decision == "skip" {
        $lines = $lines | append ($shown | merge {done: skipped})
      } else if not $apply {
        $lines = $lines | append ($shown | merge {done: due, title: $finding.issue.title})
      } else {
        if $tail == null {
          $tail = try { {text: (attribution $context)} } catch {|problem| {error: ($problem.msg | one-line)} }
        }
        let ending = $tail
        let opened = if $ending.error? != null { $ending } else {
          try {
            {url: (open-issue $context {repo: $finding.repo, issue: $finding.issue, label: $finding.label, tail: $ending.text})}
          } catch {|problem| {error: ($problem.msg | one-line)} }
        }
        if $opened.error? != null {
          $failures = $failures | append $"($finding.repo) ($finding.key): ($opened.error)"
          $lines = $lines | append ($shown | merge {done: failed, error: $opened.error})
        } else {
          $opened_issues = $opened_issues | append ($shown | insert url $opened.url)
          $lines = $lines | append ($shown | merge {done: opened, url: $opened.url, labelled: $finding.label})
        }
      }
    }
  }
  {lines: $lines, kept: $kept, opened: $opened_issues, failures: $failures}
}

# Runs one detector over the repos. `--check` is the precheck: it records the report lines
# and exits 0 only when `--apply` would open an issue. `--apply` opens those issues as well.
# A repo that cannot be read is a failure that keeps its earlier lines and leaves the other
# repos be. Without `--kind` the weekly set is meant, which is not built.
def "main detect" [
  --check
  --apply
  --kind: string
  --usage: path
  --git: path = "git"
  --identity: path  # The script that prints the agent's identity, by default ~/.local/bin/agent-identity.
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  if $kind == null { refuse-unbuilt "upkeep.nu detect" }
  if $kind not-in $DETECTORS { misuse $"--kind is one of ($DETECTORS | str join ', ')." }
  if $kind not-in $BUILT_DETECTORS { refuse-unbuilt $"upkeep.nu detect --kind ($kind)" }
  if $check == $apply { misuse "Give one of --check and --apply." }
  let context = try {
    detect-context {orca: $orca, gh: $gh, git: $git, identity: $identity, state: $state, policy: $policy, kind: $kind, dry_run: $dry_run}
  } catch {|problem|
    print --stderr ($problem.msg | one-line)
    exit 1
  }
  let now = date now
  let shown = {|line| print ($line | merge (if $dry_run { {dry_run: true} } else { {} }) | to json --raw) }
  if $check and ($"($context.state)/hold" | path exists) {
    run-command {|| record-held $context $now }
    do $shown {due: false, reason: held}
    exit 1
  }
  let outcome = try { run-detector $context $apply } catch {|problem|
    {lines: [], kept: null, opened: [], failures: [($problem.msg | one-line)]}
  }
  let findings = if $outcome.kept != null { keep-findings (read-detector $context).findings $outcome.kept $now }
  let due = $outcome.lines | where {|line| $line.done == "due" }
  let is_clean = $apply or ($due | is-empty)
  run-command {||
    record-run $context {now: $now, findings: $findings, opened: $outcome.opened, failures: $outcome.failures, is_clean: $is_clean}
  }
  for failure in $outcome.failures { print --stderr $failure }
  if $check {
    do $shown {
      due: ($due | is-not-empty), open: ($due | length)
      reported: ($outcome.lines | where {|line| $line.done == "reported" } | length), failed: ($outcome.failures | length)
    }
    exit (if ($due | is-not-empty) { 0 } else { 1 })
  }
  for line in $outcome.lines { do $shown $line }
  if ($outcome.lines | is-empty) { do $shown {done: nothing} }
  if ($outcome.failures | is-not-empty) { exit 1 }
}

def --wrapped "main digest" [...arguments: string] { refuse-unbuilt "upkeep.nu digest" }

def "main hold" [] {
  print --stderr "Usage: upkeep.nu hold <on|off|status>"
  exit 2
}

# The owner's hold file and the policy, from the flags every `hold` subcommand takes.
def hold-context [flags: record]: nothing -> record {
  let state_folder = $flags.state | default "~/.local/state/orca-factory" | path expand | slashed
  {file: $"($state_folder)/hold", policy: (load-policy ($flags.policy | default $OWN_POLICY)), usage: $flags.usage}
}

# Prints `held` or `running`, then `weekly-hold <n>%` while the weekly limit holds new jobs.
def print-hold [context: record, is_held: bool] {
  let now = date now
  let gate = usage-gate (read-usage $context.usage $now) $context.policy $now
  print (if $is_held { "held" } else { "running" })
  if $gate.weekly_hold { print $"weekly-hold ($gate.weekly)%" }
}

# Holds the factory's own starts: writes the owner's hold file, or writes it again, which
# starts its 7 days over, then prints what `hold status` prints.
def "main hold on" [
  --usage: path
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  run-command {||
    let context = hold-context {state: $state, policy: $policy, usage: $usage}
    if $dry_run {
      print --stderr $"Would write ($context.file)."
    } else {
      mkdir ($context.file | path dirname)
      date now | format date "%Y-%m-%dT%H:%M:%S%:z" | save --force --raw $context.file
    }
    print-hold $context true
  }
}

# Lets the factory's own starts go: removes the owner's hold file, then prints what
# `hold status` prints. The weekly limit is not the owner's hold, and this leaves it be.
def "main hold off" [
  --usage: path
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  run-command {||
    let context = hold-context {state: $state, policy: $policy, usage: $usage}
    if ($context.file | path exists) {
      if $dry_run { print --stderr $"Would remove ($context.file)." } else { rm --force $context.file }
    }
    print-hold $context false
  }
}

# Prints `held` while the owner's hold file exists and `running` while it does not, then
# `weekly-hold <n>%` while the weekly limit holds new jobs.
def "main hold status" [
  --usage: path
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  run-command {||
    let context = hold-context {state: $state, policy: $policy, usage: $usage}
    print-hold $context ($context.file | path exists)
  }
}
