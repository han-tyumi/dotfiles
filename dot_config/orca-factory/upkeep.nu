#!/usr/bin/env nu

# Finds work the owner did not ask for, writes the digest, and holds and lets go the factory's
# own starts.
#
# `detect --check` prints one JSON object, `detect --apply` one for each finding it acted on
# (or one that says there was none), and `digest` one object, with or without `--check`. `hold`
# prints plain lines on stdout. With --dry-run nothing changes: no issue, no comment, no state
# file, and what would run goes to stderr. A refusal prints one JSON object on stdout and one
# line for a person on stderr.
#
# Exit codes:
#   0   done; for `detect --check`, `--apply` would open an issue; for `digest --check`,
#       something changed since the last digest
#   1   something the script ran failed; for a `--check`, also nothing due, or the factory is
#       held
#   2   wrong arguments

use lib.nu *

# The policy file beside the script, read when `--policy` is not given, and the routing
# reference whose Snapshot the `routing` detector compares.
const OWN_POLICY = path self policy.toml
const OWN_ROUTING = path self routing.md

def slashed []: string -> string { str replace --all '\' '/' }

def one-line []: string -> string { str trim | str replace --all --regex '\s*\n\s*' ' ' }

# Ends the script with an object on stdout and one line on stderr.
def stop [exit_code: int, printed: record, words: string] {
  print ($printed | to json --raw)
  print --stderr ($words | one-line)
  exit $exit_code
}

def misuse [words: string] { stop 2 {refused: $words} $words }

def time-text [time: datetime]: nothing -> string { $time | format date "%Y-%m-%dT%H:%M:%S%:z" }

def announce [command: list<string>] { print --stderr $"Would run: ($command | to json --raw)" }

# The detectors `detect --kind` names, and those `detect` runs without `--kind`: the weekly
# set, whose `pins` also counts stale branches and leftover worktrees.
const DETECTORS = [ci-red pins security routing]
const WEEKLY_DETECTORS = [pins routing]

# What a detector's state file holds before the detector first writes it. `opened` lists the
# issues it opened, each {repo, kind, key, url}.
const EMPTY_DETECTOR = {last_run: null, last_error: null, consecutive_errors: 0, findings: [], opened: []}

# What `<state>/upkeep/digest.json` holds before the digest first writes it: besides the run
# counts, when the last digest was posted and what it showed of the weekly hold and red CI.
const EMPTY_DIGEST = {last_run: null, last_error: null, consecutive_errors: 0, digest_at: null, weekly_hold: false, red: []}

# How long the copies of a job's reports are kept after its item closed.
const REPORTS_KEPT = 90day

# The standing item the digest is posted on.
const DIGEST_TITLE = "Factory digest"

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
    mise: $flags.mise
    claude: $flags.claude
    usage: $flags.usage
    projects: ($flags.projects? | default "~/.claude/projects" | path expand | slashed)
    routing: $OWN_ROUTING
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
  let empty = if $context.kind == "digest" { $EMPTY_DIGEST } else { $EMPTY_DETECTOR }
  if not ($file | path exists) { return $empty }
  let read = try { open --raw $file | from json } catch { null }
  if ($read | describe) !~ '^record' { error make {msg: $"The detector state ($file) does not parse."} }
  $empty | merge $read
}

def save-detector [context: record, detector: record] {
  if $context.dry_run { return }
  mkdir ($"($context.state)/upkeep")
  $detector | to json | save --force --raw (detector-file $context)
}

# Records a run of the detector: when it ran, the lines it keeps, the issues it opened, and its
# failures, of which the newest is `last_error`, and what else the detector keeps. `run` is
# {now, findings, opened, failures, is_clean, extra}, `findings` null to keep the lines as they
# are and `extra` the fields to write besides (`counts`, `fetched_at`). Only a clean run ends
# the count of failures in a row: an `--apply` with no failure, or a `--check` with none that
# found nothing to open, since a `--check` that finds an issue due says nothing of the
# `--apply` after it.
def record-run [context: record, run: record] {
  let detector = read-detector $context
  let ran = $detector | upsert last_run (time-text $run.now) | upsert opened ($detector.opened ++ $run.opened) | merge $run.extra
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

# The repos upkeep reads, as {repo, id, path, policy}: all that Orca lists but those with no
# row, not owned or with an invalid row, and those whose merged `maintenance` is `off`. An
# excluded repo stays, and only reports.
def upkeep-repos [context: record]: nothing -> list<any> {
  listed-repos $context.orca $context.gh $context.policy | where {|clone|
    $clone.policy.reason not-in ["no row" "not owned" "invalid policy"] and $clone.policy.maintenance != "off"
  } | select repo id path policy
}

# What the detector finds on one repo, as {found, private}: the findings, and whether the repo
# is private. `clone` is a row of `upkeep-repos`.
def find-on-repo [context: record, clone: record]: nothing -> record {
  let head = read-heads $context.gh $clone.repo
  {found: (head-findings $context {repo: $clone.repo, head: $head, clone: $clone.path}), private: $head.private}
}

# What mise prints as JSON for a clone, as {untrusted, value}: `untrusted` when mise refused
# the clone's config as not trusted, which the detector reports and never changes. `facts` is
# {clone, arguments}. Any other failure raises.
def mise-json [context: record, facts: record]: nothing -> record {
  let run = run-ext $context.mise [...$facts.arguments "-C" $facts.clone]
  if $run.exit_code != 0 {
    if ($run.stderr =~ 'are not trusted') { return {untrusted: true, value: null} }
    error make {msg: $"mise ($facts.arguments | first) failed: ($run.stderr | one-line)"}
  }
  let text = $run.stdout | str trim
  let parsed = if $text == "" { {} } else { try { $text | from json } catch { null } }
  if ($parsed | describe) !~ '^record' { error make {msg: $"mise ($facts.arguments | first) printed no JSON object"} }
  {untrusted: false, value: $parsed}
}

# The newest release of a GitHub repo, as {tag, problem}: `tag` null when it has none, and
# `problem` what went wrong, or null.
def newest-release [context: record, source: string]: nothing -> record {
  let run = run-ext $context.gh [
    release list "-R" $source "--limit" "1" "--exclude-drafts" "--exclude-pre-releases" "--json" tagName
  ]
  if $run.exit_code != 0 { return {tag: null, problem: $"gh release list failed: ($run.stderr | one-line)"} }
  let listed = try { $run.stdout | from json } catch { null }
  if ($listed | describe) !~ '^(list|table)' { return {tag: null, problem: "gh release list printed no list"} }
  {tag: ($listed | get -o 0.tagName), problem: null}
}

# Whether a repo's clone is at the default head: checked out at its commit, or on the default
# branch with no change to a tracked file and only local commits on top of the head, as when
# you commit straight to the default branch. `facts` is {repo, head, clone}.
def at-default-head [context: record, facts: record]: nothing -> bool {
  let clone = $facts.clone
  let at = run-ext $context.git ["-C" $clone rev-parse HEAD]
  if $at.exit_code != 0 { error make {msg: $"git rev-parse HEAD failed in ($clone): ($at.stderr | one-line)"} }
  if ($at.stdout | str trim) == $facts.head.sha { return true }
  let branch = run-ext $context.git ["-C" $clone symbolic-ref "--quiet" "--short" HEAD]
  if $branch.exit_code != 0 or ($branch.stdout | str trim) != $facts.head.default_branch { return false }
  let changes = run-ext $context.git ["-C" $clone status "--porcelain" "--untracked-files=no"]
  if $changes.exit_code != 0 or ($changes.stdout | str trim) != "" { return false }
  (run-ext $context.git ["-C" $clone merge-base "--is-ancestor" $facts.head.sha HEAD]).exit_code == 0
}

# What the `pins` detector finds in a repo's clone, which it reads only while the clone is at
# the default head. `facts` is {repo, head, clone}: the head as `read-heads` gives it and the
# clone's path. A pin counts only from a file git tracks in the clone and that has no local
# change, since mise reads the file as it is on disk. Each github-backed pin
# that `mise outdated` does not name is compared with its repo's newest release, read once
# per repo.
def pin-findings [context: record, facts: record]: nothing -> list<any> {
  let clone = $facts.clone
  let note = {|key, line| [{repo: $facts.repo, kind: pins, key: $key, line: $line, values: null}] }
  if not (at-default-head $context $facts) {
    let short = $facts.head.sha | str substring 0..11
    return (do $note $"skipped:($short)" $"pins: skipped, ($clone) is not at ($facts.head.default_branch)")
  }
  let untrusted = do $note untrusted $"($facts.repo): mise config not trusted on this machine"
  let outdated = mise-json $context {clone: $clone, arguments: [outdated "--bump" "--json" "--no-global"]}
  if $outdated.untrusted { return $untrusted }
  let current = mise-json $context {clone: $clone, arguments: [ls "--current" "--json" "--no-global" "-b" github]}
  if $current.untrusted { return $untrusted }
  let entries = pin-entries $clone {outdated: $outdated.value, current: $current.value}
  mut tracked = []
  for file in ($entries.outdated ++ $entries.github | get file | uniq) {
    let is_tracked = (run-ext $context.git ["-C" $clone ls-files "--error-unmatch" $file]).exit_code == 0
    let changed = if $is_tracked { run-ext $context.git ["-C" $clone status "--porcelain" "--" $file] }
    if $is_tracked and $changed.exit_code == 0 and ($changed.stdout | str trim) == "" { $tracked = $tracked | append $file }
  }
  let tracked_files = $tracked
  mut releases = {}
  mut released = []
  for pin in ($entries.github | where {|entry| $entry.file in $tracked_files }) {
    let tool = run-ext $context.mise [tool $pin.tool "--json" "-C" $clone]
    let backend = if $tool.exit_code == 0 { try { $tool.stdout | from json | get -o backend } catch { null } }
    let source = backend-repo $backend
    let release = if $tool.exit_code != 0 {
      {tag: null, problem: $"mise tool failed: ($tool.stderr | one-line)"}
    } else if $source == null {
      {tag: null, problem: $"the backend ($backend | default none) is not a GitHub repo"}
    } else if $source in ($releases | columns) {
      $releases | get $source
    } else {
      newest-release $context $source
    }
    if $source != null and $source not-in ($releases | columns) { $releases = $releases | insert $source $release }
    $released = $released | append ($pin | select tool requested file | merge $release)
  }
  detect-pins $facts.repo {outdated: ($entries.outdated | where {|entry| $entry.file in $tracked_files }), released: $released, now: (date now)}
}

# The completed runs on a repo's default head and the jobs of each run `red-runs` names, as
# {runs, jobs}, which `failed-runs` reads. `facts` is {repo, head}.
def read-head-runs [context: record, facts: record]: nothing -> record {
  let head = $facts.head
  let runs = gh-output $context.gh [
    run list "-R" $facts.repo "--branch" $head.default_branch "--commit" $head.sha "--status" completed "--limit" "20"
    "--json" "databaseId,conclusion,status,workflowName,updatedAt,url,headSha"
  ] | from json | require-each-fields "a workflow run" [databaseId conclusion status workflowName updatedAt url headSha]
  mut jobs = {}
  for run in (red-runs $head $runs) {
    let id = $run.databaseId | into string
    let listed = gh-output $context.gh [run view $id "-R" $facts.repo "--json" jobs] | from json
      | require-fields "a workflow run" [jobs] | get jobs | require-each-fields "a job" [name conclusion]
    $jobs = $jobs | insert $id ($listed | select name conclusion)
  }
  {runs: $runs, jobs: $jobs}
}

# The findings of the detector on a repo's default head. `facts` is {repo, head, clone}, the
# head as `read-heads` gives it and the clone's path.
def head-findings [context: record, facts: record]: nothing -> list<any> {
  let repo = $facts.repo
  let head = $facts.head
  if $context.kind == "pins" { return (pin-findings $context $facts) }
  if $context.kind == "ci-red" {
    if not $head.has_ci or not $head.head_checked { return (detect-ci-red $head {repo: $repo, runs: [], jobs: {}, now: (date now)}) }
    detect-ci-red $head ({repo: $repo, now: (date now)} | merge (read-head-runs $context {repo: $repo, head: $head}))
  } else {
    if not $head.alerts_enabled or $head.open_alerts == 0 { return [] }
    let pages = gh-output $context.gh [
      api "--paginate" "--slurp" $"repos/($repo)/dependabot/alerts?state=open&severity=high,critical&per_page=100"
    ] | from json
    detect-security $repo (alert-records $pages)
  }
}

# The factory's issues in a repo, open and closed, as {title, state}: the newest 100 by the
# owner, and those by the factory's own app when one is set up.
def factory-issues [context: record, facts: record]: nothing -> list<any> {
  let app = app-author $context.state
  let authors = [["--author" $facts.login]] ++ (if $app != null { [["--app" ($app | path basename)]] } else { [] })
  mut issues = []
  for author in $authors {
    let found = gh-output $context.gh [
      issue list "-R" $facts.repo "--state" all ...$author "--search" "factory in:title sort:created-desc"
      "--limit" "100"
      "--json" "number,title,state"
    ] | from json | require-each-fields "an issue" [title state]
    $issues = $issues ++ $found
  }
  $issues
}

# The line that ends an issue the factory opens, after a blank one, or nothing where none is due.
def attribution [context: record]: nothing -> string {
  let stamp = agent-stamp $context.git $context.identity
  if $stamp == "" { "" } else { $"\n($stamp)\n" }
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
  let created = write-with-gh $context $facts.repo $command
  if $created.exit_code != 0 { error make {msg: $"gh issue create failed: ($created.stderr | str trim)"} }
  $created.stdout | str trim
}

# The states of the bot's closed items, read six at a time. The first read that fails raises
# its error.
def closed-jobs [context: record]: nothing -> list<any> {
  let numbers = list-closed-items $context.orca $context.policy.factory.bot (0 | into datetime)
  let read = $numbers | par-each --keep-order --threads 6 {|number|
    try { {job: (parse-state (read-item $context.orca $number)), error: null} } catch {|problem| {job: null, error: $problem.msg} }
  }
  for entry in $read { if $entry.error != null { error make {msg: $entry.error} } }
  $read | get job
}

# The two counts the digest prints, by repo, as {counts, failures}: `counts` a list of {repo,
# stale_branches, leftover_worktrees}, each null where it could not be read, or null itself
# when the worktrees could not be listed. The bot's closed items are read once, and only when
# a repo has a worktree besides its main one that no open job made.
def read-counts [context: record, repos: list<any>]: nothing -> record {
  let listed = try { {worktrees: (list-worktrees $context.orca), error: null} } catch {|problem| {worktrees: [], error: ($problem.msg | one-line)} }
  if $listed.error != null { return {counts: null, failures: [$"counts: ($listed.error)"]} }
  let ids = $repos | get id
  let candidates = $listed.worktrees | where {|worktree| not $worktree.is_main and $worktree.repo_id in $ids }
  let leftover = if ($candidates | is-empty) { {ids: [], error: null} } else {
    try {
      let unclaimed = unclaimed-worktrees $candidates (list-job-items $context.orca $context.policy.factory.bot)
      {ids: (if ($unclaimed | is-empty) { [] } else { leftover-worktrees $unclaimed (closed-jobs $context) }), error: null}
    } catch {|problem| {ids: [], error: ($problem.msg | one-line)} }
  }
  mut failures = if $leftover.error != null { [$"counts: ($leftover.error)"] } else { [] }
  mut counts = []
  let now = date now
  for clone in $repos {
    let own = $listed.worktrees | where {|worktree| $worktree.repo_id == $clone.id }
    let stale = try {
      {count: (stale-branches (read-branches $context.gh $clone.repo) {worktree_branches: ($own | get branch), now: $now} | length), error: null}
    } catch {|problem| {count: null, error: ($problem.msg | one-line)} }
    if $stale.error != null { $failures = $failures | append $"($clone.repo): stale branches: ($stale.error)" }
    $counts = $counts | append {
      repo: $clone.repo, stale_branches: $stale.count
      leftover_worktrees: (if $leftover.error == null { $own | where {|worktree| $worktree.id in $leftover.ids } | length })
    }
  }
  {counts: $counts, failures: $failures}
}

# The routing review's source pages, by their name in the Snapshot's `[pages]`, each
# {status, body}, or null for a page that gave no answer (`page-answer`). The request carries
# nothing but the page's public address.
def fetch-pages [snapshot: record]: nothing -> record {
  mut pages = {}
  for page in ($snapshot.pages? | default {} | transpose name url) {
    let response = try { http get --raw --full --allow-errors --max-time 30sec $page.url } catch { null }
    $pages = $pages | insert $page.name (page-answer $response)
  }
  $pages
}

# The newest two routing-fit files, oldest first, each {week, flags}. A file that does not
# parse raises.
def routing-fit-files [context: record]: nothing -> list<any> {
  let files = glob $"($context.state)/routing-fit/*.json" | sort | last 2
  mut fit = []
  for file in $files {
    let read = try { open --raw $file | from json } catch { null }
    if ($read | describe) !~ '^record' { error make {msg: $"the routing-fit file ($file | slashed) does not parse"} }
    $fit = $fit | append {week: ($file | path parse | get stem), flags: ($read.flags? | default [])}
  }
  $fit
}

# What `orca --version` and `claude --version` print, as {orca, claude}.
def tool-versions [context: record]: nothing -> record {
  mut versions = {}
  for tool in [[name command]; [orca $context.orca] [claude $context.claude]] {
    let run = run-ext $tool.command ["--version"]
    if $run.exit_code != 0 { error make {msg: $"($tool.name) --version failed: ($run.stderr | one-line)"} }
    $versions = $versions | insert $tool.name ($run.stdout | str trim)
  }
  $versions
}

# The plumbing proof, or null when there is none or it does not parse: doctor reports both.
def read-proof [context: record]: nothing -> any {
  let read = try { open --raw $"($context.state)/routing-proof.json" | from json } catch { null }
  if ($read | describe) =~ '^record' { $read }
}

# Runs the `routing` detector, which only reports, and returns what `run-detector` returns.
# The source pages are read when `is-pages-due` says so, and `fetched_at` is set only when
# every page answered. Until then the page lines of earlier runs stay, and `silent` keeps when
# each page that gave no answer first gave none (`silent-pages`).
def run-routing [context: record, now: datetime]: nothing -> record {
  let detector = read-detector $context
  let read = try {
    let snapshot = read-snapshot $context.routing
    let is_due = is-pages-due $detector.fetched_at? {now: $now, checked: $snapshot.checked?}
    let pages = if $is_due { fetch-pages $snapshot }
    let urls = $snapshot.pages? | default {}
    let silence = if $pages != null { silent-pages ($detector.silent? | default {}) {pages: $pages, urls: $urls, now: $now} }
    let facts = {
      models: (list-models $context.orca), series: (read-usage $context.usage $now).series
      fit: (routing-fit-files $context), versions: (tool-versions $context), proof: (read-proof $context)
      pages: $pages, now: $now
    }
    let has_every_page = $pages != null and ($pages | values | all {|answer| $answer != null })
    let earlier_pages = if $has_every_page { [] } else {
      $detector.findings | where {|entry| ($entry.key? | default "") =~ '^(T2|T3|shape|silent):' } | each {|entry| $entry | insert values null }
    }
    let silent_found = if $silence != null { $silence.found } else { [] }
    {
      found: ((detect-routing $snapshot $facts) ++ $silent_found ++ $earlier_pages), error: null
      extra: (
        (if $has_every_page { {fetched_at: (time-text $now)} } else { {} })
        | merge (if $silence != null { {silent: $silence.silent} } else { {} })
      )
    }
  } catch {|problem| {found: [], extra: {}, error: ($problem.msg | one-line)} }
  if $read.error != null {
    return {lines: [], kept: $detector.findings, opened: [], failures: [$"routing: ($read.error)"], extra: {}}
  }
  let found = $read.found | uniq-by key
  {
    lines: ($found | each {|finding| {repo: $finding.repo, kind: $finding.kind, key: $finding.key, done: reported, line: $finding.line} })
    kept: $found, opened: [], failures: [], extra: $read.extra
  }
}

# Finds, decides and, with `apply`, opens. Returns {lines, kept, opened, failures, extra}: what
# to print for each finding, the report lines to keep, the issues opened, the failures, and
# what else the detector keeps (`pins` keeps the two counts).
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
      let head = find-on-repo $context $clone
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
  let counted = if $context.kind == "pins" { read-counts $context $repos } else { {counts: null, failures: []} }
  let extra = if $counted.counts != null { {counts: $counted.counts} } else { {} }
  {lines: $lines, kept: $kept, opened: $opened_issues, failures: ($failures ++ $counted.failures), extra: $extra}
}

# Runs the detectors over the repos: the one `--kind` names, else the weekly set. `--check` is
# the precheck: it records the report lines and exits 0 only when `--apply` would open an
# issue. `--apply` opens those issues as well. A repo that cannot be read is a failure that
# keeps its earlier lines and leaves the other repos be, and a detector whose state file
# cannot be read is a failure that leaves the other detectors be.
def "main detect" [
  --check
  --apply
  --kind: string
  --usage: path
  --git: path = "git"
  --mise: path = "mise"
  --claude: path = "claude"
  --identity: path  # The script that prints the agent's identity, by default ~/.local/bin/agent-identity.
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  if $kind != null and $kind not-in $DETECTORS { misuse $"--kind is one of ($DETECTORS | str join ', ')." }
  if $check == $apply { misuse "Give one of --check and --apply." }
  let kinds = if $kind == null { $WEEKLY_DETECTORS } else { [$kind] }
  let flags = {
    orca: $orca, gh: $gh, git: $git, mise: $mise, claude: $claude, usage: $usage, identity: $identity, state: $state
    policy: $policy, kind: ($kinds | first), dry_run: $dry_run
  }
  let base = try { detect-context $flags } catch {|problem|
    print --stderr ($problem.msg | one-line)
    exit 1
  }
  let now = date now
  let shown = {|line| print ($line | merge (if $dry_run { {dry_run: true} } else { {} }) | to json --raw) }
  if $check and ($"($base.state)/hold" | path exists) {
    for each_kind in $kinds {
      try { record-held ($base | update kind $each_kind) $now } catch {|problem| print --stderr ($problem.msg | one-line) }
    }
    do $shown {due: false, reason: held}
    exit 1
  }
  mut lines = []
  mut failures = []
  for each_kind in $kinds {
    let context = $base | update kind $each_kind
    let outcome = try {
      if $each_kind == "routing" { run-routing $context $now } else { run-detector $context $apply }
    } catch {|problem|
      {lines: [], kept: null, opened: [], failures: [($problem.msg | one-line)], extra: {}}
    }
    let is_clean = $apply or ($outcome.lines | all {|line| $line.done != "due" })
    let unrecorded = try {
      let findings = if $outcome.kept != null { keep-findings (read-detector $context).findings $outcome.kept $now }
      record-run $context {
        now: $now, findings: $findings, opened: $outcome.opened, failures: $outcome.failures, is_clean: $is_clean
        extra: $outcome.extra
      }
      []
    } catch {|problem| [($problem.msg | one-line)] | where {|text| $text not-in $outcome.failures } }
    $lines = $lines ++ $outcome.lines
    $failures = $failures ++ $outcome.failures ++ $unrecorded
  }
  for failure in $failures { print --stderr $failure }
  let due = $lines | where {|line| $line.done == "due" }
  if $check {
    do $shown {
      due: ($due | is-not-empty), open: ($due | length)
      reported: ($lines | where {|line| $line.done == "reported" } | length), failed: ($failures | length)
    }
    exit (if ($due | is-not-empty) { 0 } else { 1 })
  }
  for line in $lines { do $shown $line }
  if ($lines | is-empty) { do $shown {done: nothing} }
  if ($failures | is-not-empty) { exit 1 }
}

# Every file of a state folder's subfolder that parses as a JSON object, each {file, read}, and
# the failures, one for each file that does not.
def state-records [context: record, folder: string]: nothing -> record {
  mut records = []
  mut failures = []
  for file in (glob $"($context.state)/($folder)/*.json" | sort) {
    let read = try { open --raw $file | from json } catch { null }
    if ($read | describe) =~ '^record' {
      $records = $records | append {file: ($file | slashed), read: $read}
    } else {
      $failures = $failures | append $"digest: ($file | slashed) does not parse"
    }
  }
  {records: $records, failures: $failures}
}

# The weekly reading of the first digest of a week, as {fit, usage_lines, failures}:
# `routing-fit`'s result, or null, and what `usage-lines` returns for the week's jobs, read
# from the jobs closed in the 28 days before `facts.now` and on or after the time in
# `<state>/routing-fit/from` when that file exists, and from one read of the transcripts of
# the week's jobs' sessions and of every session whose file changed in the 7 days. The lead's
# chats are the sessions among the latter that ran in the bot's own folder. Usage that cannot
# be told leaves the routing-fit whole.
def read-fit [context: record, facts: record]: nothing -> record {
  try {
    let now = $facts.now
    let window_start = $now - 7day
    let root = $context.projects
    let folder = $"($context.state)/routing-fit"
    let from = if ($"($folder)/from" | path exists) { open --raw $"($folder)/from" | str trim | into datetime }
    let week_jobs = $facts.jobs | where {|job|
      $job.closed and $job.closed_at != null and $job.closed_at >= $window_start and $job.closed_at <= $now
    }
    let job_sessions = $week_jobs | each {|job| job-starts $job | get -o sessions } | flatten | flatten | uniq
    let changed = try { ls ($"($root)/*/*.jsonl" | into glob) | where {|file| $file.modified >= $window_start } } catch { [] }
    let all_sessions = $changed | each {|file| $file.name | path parse | get stem }
    let rows = read-transcripts $root ($job_sessions ++ $all_sessions | uniq)
    let job_rows = $rows | where {|row| $row.session in $job_sessions }
    let in_window = $rows | where {|row|
      let at = try { $row.timestamp | into datetime } catch { null }
      $at != null and $at >= $window_start and $at <= $now
    }
    let week = $now | format date "%G-W%V"
    let earlier = glob $"($folder)/*.json" | sort | each {|file|
      let read = try { open --raw $file | from json } catch { null }
      let name = $file | path parse | get stem
      if ($read | describe) =~ '^record' and $name != $week { {week: $name, footer: ($read.footer? | default {})} }
    } | compact
    let snapshot = read-snapshot $context.routing
    let fit = routing-fit $facts.jobs {
      now: $now, week: $week, tokens: (sum-tokens $job_rows), all_tokens: (sum-tokens $in_window), ends: (session-ends $job_rows)
      usage: (read-usage $context.usage $now), snapshot: $snapshot
      fable_point: $context.policy.rates?.fable_point?, earlier: $earlier
      from: $from, file: (if $context.dry_run { null } else { $"($folder)/($week).md" })
    }
    let usage = try {
      let lead_folder = project-folder $"~/.orca/bots/($context.policy.factory.bot_folder)"
      let lead_sessions = $changed | where {|file| ($file.name | path dirname | path basename) == $lead_folder } | each {|file|
        $file.name | path parse | get stem
      }
      let lead_rows = $in_window | where {|row| $row.session in $lead_sessions and $row.session not-in $job_sessions }
      {lines: (usage-lines $week_jobs {rows: $job_rows, lead_rows: $lead_rows, snapshot: $snapshot}), failures: []}
    } catch {|problem| {lines: [], failures: [$"digest: usage: ($problem.msg | one-line)"]} }
    {fit: ($fit | insert week $week), usage_lines: $usage.lines, failures: $usage.failures}
  } catch {|problem| {fit: null, usage_lines: [], failures: [$"digest: routing-fit: ($problem.msg | one-line)"]} }
}

# Saves a week's routing-fit as `<state>/routing-fit/<yyyy>-W<ww>.md`, the table, and `.json`,
# {flags, footer}, which the `routing` detector and the later footers read.
def save-fit [context: record, fit: record] {
  if $context.dry_run { return }
  let folder = $"($context.state)/routing-fit"
  mkdir $folder
  $fit.table | append "" | str join "\n" | save --force --raw $"($folder)/($fit.week).md"
  {flags: $fit.flags, footer: $fit.footer} | to json | save --force --raw $"($folder)/($fit.week).json"
}

# Removes the kept reports of each item closed for longer than `REPORTS_KEPT`: the folders under
# `<state>/reports/` named after an item. A folder changed since then is of no such item, and
# is passed over without asking Orca. An item that cannot be read, or is gone from Orca, keeps
# its reports. A failure goes to stderr only, as the digest is already posted and saved.
def prune-reports [context: record, now: datetime] {
  let root = $"($context.state)/reports"
  if not ($root | path exists) { return }
  let closed_before = $now - $REPORTS_KEPT
  let listed = try { ls $root } catch {|problem|
    print --stderr $"The kept reports could not be listed: ($problem.msg | one-line)"
    []
  }
  let folders = $listed | where {|entry| $entry.type == "dir" and $entry.modified < $closed_before } | get name | path basename
  for number in ($folders | where {|name| $name =~ '^[1-9][0-9]*$' }) {
    try {
      let item = read-item $context.orca ($number | into int)
      if $"($item.number)" != $number or $item.status not-in [done canceled] or $item.closed_at == null or $item.closed_at >= $closed_before { continue }
      let folder = $"($root)/($number)"
      if $context.dry_run { print --stderr $"Would remove ($folder)." } else { rm --recursive --force $folder }
    } catch {|problem| print --stderr $"The reports of item ($number) were kept: ($problem.msg | one-line)" }
  }
}

# What the digest reads, as {facts, failures, is_first_of_week}: the facts `digest-lines` takes,
# and what could not be read but leaves the digest whole. The bot's jobs are read whole or the
# digest fails. With `with_fit`, the first digest of a week also reads the routing-fit and saves
# its files; `is_first_of_week` says so.
def digest-facts [context: record, facts: record]: nothing -> record {
  let now = $facts.now
  let since = try { $facts.last.digest_at | into datetime } catch { null }
  let is_fit_week = $facts.with_fit and (is-week-first $since $now)
  let window_start = $now - 7day
  let closed_since = if $since == null or ((is-week-first $since $now) and $window_start < $since) { $window_start } else { $since }
  let read_since = if $is_fit_week and ($now - 28day) < $closed_since { $now - 28day } else { $closed_since }
  let read_jobs = list-job-items $context.orca $context.policy.factory.bot --closed-since $read_since
  let jobs = $read_jobs | where {|job| not $job.closed or $job.closed_at == null or $job.closed_at >= $closed_since }
  let health = state-records $context health

  # Nothing writes `<state>/tags/` until the lenses are built; the reader waits for them.
  let tags = state-records $context tags
  let fit = if $is_fit_week { read-fit $context {now: $now, jobs: $read_jobs} } else { {fit: null, usage_lines: [], failures: []} }
  let unsaved = if $fit.fit == null { [] } else {
    try { save-fit $context $fit.fit; [] } catch {|problem| [$"digest: routing-fit: ($problem.msg | one-line)"] }
  }
  mut failures = $health.failures ++ $tags.failures ++ $fit.failures ++ $unsaved
  mut findings = []
  mut counts: any = null
  for kind in $DETECTORS {
    let read = try { {detector: (read-detector ($context | update kind $kind)), error: null} } catch {|problem| {detector: null, error: ($problem.msg | one-line)} }
    if $read.error != null {
      $failures = $failures | append $"digest: ($read.error)"
      continue
    }
    $findings = $findings ++ $read.detector.findings
    if $kind == "pins" { $counts = $read.detector.counts? }
  }
  let repos = upkeep-repos $context

  # A head is red when a check outside GitHub Actions failed, or as the `ci-red` detector reads
  # its runs, so a cancelled run is not red.
  let heads = $repos | each {|clone|
    let read = try {
      let head = read-heads $context.gh $clone.repo
      let is_red = (may-be-red $head) and (
        ($head.failing_checks? | default [] | is-not-empty)
        or (failed-runs $head (read-head-runs $context {repo: $clone.repo, head: $head}) | is-not-empty)
      )
      {head: $head, red: $is_red}
    } catch {
      {head: null, red: false}
    }
    {repo: $clone.repo} | merge $read
  }
  for entry in ($heads | where {|entry| $entry.head == null }) { $failures = $failures | append $"digest: ($entry.repo): the default head could not be read" }
  let reviews = $tags.records | each {|entry|
    let repo = $entry.read.repo? | default "-"
    $entry.read.reviews? | default [] | each {|review|
      {repo: $repo, at: (try { $review.at | into datetime } catch { null }), matched: ($review.matched? | default []), extra: ($review.extra? | default [])}
    }
  } | flatten
  let lens_extra = $repos | reduce --fold {} {|clone, all| $all | insert $clone.repo ($clone.policy.lens_extra? | default {} | columns) }
  {
    facts: {
      now: $now, jobs: $jobs, health: ($health.records | get read), findings: $findings, heads: $heads, counts: $counts
      usage: (usage-facts $context $now), tags: $reviews
      path_tags: ($context.policy.path_tags? | default {} | columns), lens_extra: $lens_extra
      fable_point: $context.policy.rates?.fable_point?, fit: $fit.fit, usage_lines: $fit.usage_lines
    }
    failures: $failures
    is_first_of_week: $is_fit_week
  }
}

# What the usage readings say of the weekly hold, as `usage-gate` gives it, with `is_known`
# false when the weekly reading has no reset time and is over 2 hours old: `usage-gate` then
# reads no hold, and the digest keeps the one it last showed.
def usage-facts [context: record, now: datetime]: nothing -> record {
  let usage = read-usage $context.usage $now
  let weekly = $usage.weekly
  let is_stale = $weekly != null and $weekly.resets_at == null and ($now - $weekly.at) >= 2hr
  usage-gate $usage $context.policy $now | insert is_known (not $is_stale)
}

# Posts the digest's text as a comment on the open `Factory digest` item, or as several where
# it is longer than Orca takes in one, each from a file of its own, and returns the item's
# number. Raises when there is no such item or Orca refuses a comment: those before the
# refused one stay on the item, and the next run posts them again.
def post-digest [context: record, text: string]: nothing -> int {
  let item = list-open-rows $context.orca $context.policy.factory.bot | where {|row| $row.title == $DIGEST_TITLE } | get -o 0.number
  if $item == null { error make {msg: $"no open item is titled ($DIGEST_TITLE)"} }
  let folder = $"($context.state)/bodies"
  let command = {|body_file| [bot item comment $"($item)" "--text-file" $body_file "--json"] }
  let pages = $text | paged $COMMENT_LIMIT $COMMENT_CUT | enumerate | each {|page|
    let name = if $page.index == 0 { "digest" } else { $"digest-($page.index + 1)" }
    {text: $page.item, file: $"($folder)/($name).md"}
  }
  if $context.dry_run {
    for page in $pages { announce [$context.orca ...(do $command $page.file)] }
    return $item
  }
  mkdir $folder
  for page in $pages {
    $page.text | save --force --raw $page.file
    let envelope = orca-envelope (run-ext $context.orca (do $command $page.file))
    if not $envelope.ok { error make {msg: $"orca: ($envelope.error.code): ($envelope.error.message)"} }
  }
  $item
}

# Saves a run of the digest. `run` is {record, failures, is_clean}: the record to write, the
# failures, of which the newest is `last_error`, and whether the run was clean, which alone ends
# the count of failures in a row. Each failure goes to stderr too.
def save-digest [context: record, run: record] {
  for failure in $run.failures { print --stderr $failure }
  let counted = if ($run.failures | is-not-empty) {
    $run.record | upsert last_error ($run.failures | last) | upsert consecutive_errors ($run.record.consecutive_errors + 1)
  } else if $run.is_clean {
    $run.record | upsert consecutive_errors 0
  } else {
    $run.record
  }
  try { save-detector $context $counted } catch {|problem| print --stderr ($problem.msg | one-line) }
}

# Writes the digest and posts it as a comment on the `Factory digest` item, which Home owns. With
# `--check` it is the precheck: it exits 0 when something changed since the last digest, or on
# the first run of an ISO week, and else 1. Only a posted digest moves `digest_at`, to the time
# after its reads, and keeps what it showed of the weekly hold and red CI. A digest that was not
# posted is a failure, and so is a file it could not read, which leaves the rest of the digest
# whole. It prints how many lines it posted; a dry run prints the lines. The first digest of an
# ISO week adds the usage lines and the routing-fit's and, outside a dry run, saves the
# routing-fit's table and flags under `<state>/routing-fit/`, even when the post then fails; a dry
# run prints the table on stderr.
# Once posted, it also removes the kept reports of items closed for longer than `REPORTS_KEPT`.
def "main digest" [
  --check
  --now: string  # The time the digest is written at, by default now; for a test or a trial. A time later than the clock needs --dry-run.
  --usage: path
  --projects: path  # Claude Code's transcripts, by default ~/.claude/projects; the routing-fit and the usage lines read them.
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  let flags = {
    orca: $orca, gh: $gh, git: null, mise: null, claude: null, usage: $usage, identity: null, state: $state
    policy: $policy, kind: digest, dry_run: $dry_run, projects: $projects
  }
  let at = if $now == null { date now } else {
    try { $now | into datetime } catch { misuse $"--now ($now) is not a time." }
  }
  if not $dry_run and $at > (date now) { misuse $"--now ($now) is later than the clock; give --dry-run to try it." }
  let read_state = try {
    let context = detect-context $flags
    {context: $context, last: (read-detector $context), error: null}
  } catch {|problem| {error: ($problem.msg | one-line)} }
  if $read_state.error != null {
    print --stderr $read_state.error
    exit 1
  }
  let context = $read_state.context
  let ran = $read_state.last | upsert last_run (time-text $at)
  let shown = {|line| print ($line | merge (if $dry_run { {dry_run: true} } else { {} }) | to json --raw) }
  if ($"($context.state)/hold" | path exists) {
    save-digest $context {record: $ran, failures: [], is_clean: false}
    do $shown (if $check { {due: false, reason: held} } else { {posted: false, reason: held} })
    exit 1
  }
  let read = try { digest-facts $context {now: $at, last: $read_state.last, with_fit: (not $check)} | insert error null } catch {|problem| {error: ($problem.msg | one-line)} }
  if $read.error != null {
    save-digest $context {record: $ran, failures: [$"digest: ($read.error)"], is_clean: false}
    do $shown (if $check { {due: false, failed: 1} } else { {posted: false, reason: $read.error} })
    exit 1
  }
  let digest = digest-lines $read.facts $read_state.last
  if $dry_run and $read.facts.fit? != null { print --stderr ($read.facts.fit.table | str join "\n") }
  if $check {
    let is_due = $digest.changes | is-not-empty
    save-digest $context {record: $ran, failures: $read.failures, is_clean: (not $is_due)}
    do $shown {due: $is_due, changes: $digest.changes, failed: ($read.failures | length)}
    exit (if $is_due { 0 } else { 1 })
  }
  let posted = try { {item: (post-digest $context ($digest.lines | str join "\n")), error: null} } catch {|problem| {item: null, error: ($problem.msg | one-line)} }
  if $posted.error != null {
    save-digest $context {record: $ran, failures: ($read.failures | append $"digest: ($posted.error)"), is_clean: false}
    do $shown {posted: false, reason: $posted.error}
    exit 1
  }
  let digest_at = if $now == null { date now } else { $at }
  let kept = $ran | merge $digest.keep | upsert digest_at (time-text $digest_at)
  save-digest $context {record: $kept, failures: $read.failures, is_clean: true}
  do $shown {posted: (not $dry_run), item: $posted.item, lines: (if $dry_run { $digest.lines } else { $digest.lines | length })}
  if $read.is_first_of_week { prune-reports $context $at }
}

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
