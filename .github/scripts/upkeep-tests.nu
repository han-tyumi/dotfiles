#!/usr/bin/env nu

# Tests of upkeep: its helpers in `lib.nu`, and `upkeep.nu detect` run against a stand-in
# for `orca` and `gh`, each in a folder of its own. No test runs `orca` or `gh`.
#
# Usage: nu --no-config-file .github/scripts/upkeep-tests.nu

use std/assert
use ../../dot_config/orca-factory/lib.nu *
use stand-in.nu *

const UPKEEP = path self ../../dot_config/orca-factory/upkeep.nu
const LIB = path self ../../dot_config/orca-factory/lib.nu
const ROUTING = path self ../../dot_config/orca-factory/routing.md
const FIXTURE_FOLDER = path self fixtures
const REPO = "octo-dev/widgets"
const REPORT_REPO = "octo-dev/gadgets"
const EXCLUDED_REPO = "octo-dev/sprockets"
const OFF_REPO = "octo-dev/cogs"
const SHA = "0123456789abcdef0123456789abcdef01234567"
const OTHER_SHA = "fedcba9876543210fedcba9876543210fedcba98"
const RUN_URL = "https://github.com/octo-dev/widgets/actions/runs/"

def time-text [time: datetime]: nothing -> string { $time | format date "%Y-%m-%dT%H:%M:%S%:z" }

# A `read-heads` record of a default head.
def head [changes: record = {}]: nothing -> record {
  {
    default_branch: main, sha: $SHA, committed_at: 2026-01-05T09:00:00+00:00, head_checked: true, has_ci: true
    alerts_enabled: true, open_alerts: 0, private: true
  } | merge $changes
}

# A row of `gh run list`, finished this long ago.
def run-row [id: int, workflow: string, conclusion: string, age: duration, changes: record = {}]: nothing -> record {
  {
    databaseId: $id, conclusion: $conclusion, status: completed, workflowName: $workflow
    updatedAt: (time-text ((date now) - $age)), url: $"($RUN_URL)($id)", headSha: $SHA
  } | merge $changes
}

def job [name: string, conclusion: string]: nothing -> record { {name: $name, conclusion: $conclusion} }

def ci-facts [runs: list<any>, jobs: record]: nothing -> record {
  {repo: $REPO, runs: $runs, jobs: $jobs, now: (date now)}
}

def alert [number: int, severity: string, package: string = "lodash"]: nothing -> record {
  {number: $number, severity: $severity, ghsa: "GHSA-abcd-efgh-ijkl", package: $package}
}

# An alert as GitHub's REST API gives it.
def alert-row [number: int, severity: string, package: string = "lodash"]: nothing -> record {
  {
    number: $number, state: open
    security_advisory: {severity: $severity, ghsa_id: "GHSA-abcd-efgh-ijkl", summary: "Prototype pollution"}
    dependency: {package: {ecosystem: npm, name: $package}, manifest_path: "package-lock.json"}
  }
}

def ci-finding [changes: record = {}]: nothing -> record {
  {
    repo: $REPO, kind: ci-red, key: ($SHA | str substring 0..11), line: "octo-dev/widgets: main red at 0123456789ab"
    values: {branch: main, sha: $SHA, names: [test], url: $"($RUN_URL)7"}
  } | merge $changes
}

def security-finding [number: int]: nothing -> record {
  {repo: $REPO, kind: security, key: ($number | into string), line: $"alert ($number)", values: (alert $number high)}
}

def repo-policy [row: record]: nothing -> record {
  policy-for ($env.SHIPPED_POLICY | merge {repos: {$REPO: $row}}) $REPO {login: "octo-dev", path: "C:/Users/dev/widgets", os: "windows"}
}

def issue-row [title: string, state: string = "OPEN"]: nothing -> record { {number: 1, title: $title, state: $state} }

# The repository query's answer for a head. `contexts` are the nodes of its rollup.
def heads-answer [changes: record = {}]: nothing -> string {
  let head = {sha: $SHA, checked: true, state: SUCCESS, alerts: false, open_alerts: 0, private: true, contexts: []} | merge $changes
  {
    data: {repository: {
      isPrivate: $head.private, hasVulnerabilityAlertsEnabled: $head.alerts
      defaultBranchRef: {name: main, target: {
        oid: $head.sha, committedDate: "2026-01-05T09:00:00Z"
        statusCheckRollup: (if $head.checked { {state: $head.state, contexts: {nodes: $head.contexts}} })
      }}
      vulnerabilityAlerts: {totalCount: $head.open_alerts}
    }}
  } | to json
}

# Orca's repo list with each of these repos.
def repo-list [repos: list<string>]: nothing -> record {
  accepted {repos: ($repos | enumerate | each {|entry|
    {id: $"repo-($entry.index)", path: $"C:/Users/dev/($entry.item | path basename)", gitRemoteIdentity: {canonicalKey: $"github.com/($entry.item)"}}
  })}
}

# The calls that change something on GitHub.
def changes-of [calls: list<string>]: nothing -> list<string> {
  $calls | where {|call| $call starts-with "gh issue create" } | each { unstamped }
}

# A body file's name without the part that makes it the run's own.
def unstamped []: string -> string {
  str replace --all --regex 'upkeep-([a-z-]+)-[0-9]{8}-[0-9]{6}-[A-Za-z0-9]{6}\.md' 'upkeep-$1.md'
}

# The Snapshot block of a routing.md that a test writes, with `checked` today, the series the
# stand-in gives and the versions, ids and aliases of the shipped Snapshot, which the stand-in
# gives too, changed by `changes`.
def snapshot-text [changes: record = {}]: nothing -> string {
  let shipped = shipped-snapshot
  let snapshot = {
    checked: (date now | format date "%Y-%m-%d" | into datetime)
    orca: $shipped.orca, claude: $shipped.claude, ids: $shipped.ids
    series: [$USAGE_KEYS.weekly $USAGE_KEYS.fable]
    aliases: $shipped.aliases
    pages: {model_config: "http://127.0.0.1:9/model-config.md", models: "http://127.0.0.1:9/overview.md", pricing: "http://127.0.0.1:9/pricing.md"}
  } | merge $changes
  $"# Routing reference\n\n```toml\n($snapshot | to toml)```\n"
}

# A clone's path as the stand-in's repo list gives it.
def clone-of [repo: string]: nothing -> string { $"C:/Users/dev/($repo | path basename)" }

# A row of `mise outdated --bump --json` for a pin in a clone's file.
def outdated-row [requested: string, bump: any, file: string = 'C:\Users\dev\widgets\mise.toml']: nothing -> record {
  {requested: $requested, current: $requested, bump: $bump, latest: $bump, source: {type: "mise.toml", path: $file}}
}

# A tool of `mise ls --current --json -b github`.
def current-row [requested: string, file: string = 'C:\Users\dev\widgets\mise.toml']: nothing -> list<any> {
  [{version: $requested, requested_version: $requested, source: {type: "mise.toml", path: $file}, installed: true, active: true}]
}

# Runs `upkeep.nu detect` or `digest` against the stand-in, in a folder of its own, from a
# copy of the script beside a routing.md of the test's.
#
# `options`, all optional: `heads`, by repo, the changes to its head (`heads-answer`), every
# listed repo green (`state` SUCCESS) and with no alert otherwise; `runs` and `jobs`, by repo, its rows of `gh
# run list` and by run id the jobs of `gh run view`; `alerts`, by repo, the alert rows;
# `issues`, by repo, the factory's issues; `outdated` and `current`, by repo, what mise
# prints for its clone; `backends`, by tool, its `mise tool` backend; `releases`, by GitHub
# repo, its newest tag; `branches`, by repo, its ref nodes; `worktrees`, Orca's worktree
# rows; `snapshot`, changes to the routing.md Snapshot; `state_files`, by path under the
# state folder, records written there as JSON, and `state_text`, text written there as it
# is; `rows`, the policy's repo rows in place of the usual ones; `answers`, more replies as
# [{call, replies}], read first;
# `detector`, the state file's record or text for the kind run (`pins` without a kind), and
# `routing`, the `routing` detector's record, by default one whose pages were read today;
# `hold`, whether a hold file is there; `identity`, what the identity script prints, by
# default `claude-code:test-model`, or `identity_script`, the whole script; `rates`, the
# policy's `[rates]`; `without`, the cell paths the policy lacks; `usage`, the usage readings file; `transcripts`, by session id, the
# lines of its transcript under the `--projects` folder a digest reads, and `lead_transcripts`,
# alike, those of the bot's own chats; `kept_reports`, by name, when that folder of kept reports
# last changed.
#
# The result holds the exit code, both outputs, the `printed` lines as records, the `calls`
# as command lines, the `changes` among them, the `detector` state after the run (and the
# `routing` one), the text of each `bodies` file, and the `folder` and `state` paths.
def run-detect [arguments: list<string>, options: record = {}]: nothing -> record {
  let folder = mktemp --tmpdir-path $env.CASE_FOLDERS --directory | str replace --all '\' '/'
  let state = $"($folder)/state"
  let kind = $arguments | skip until {|argument| $argument == "--kind" } | get -o 1 | default pins
  let repos = [$REPO $REPORT_REPO $EXCLUDED_REPO $OFF_REPO "octo-dev/unlisted"]
  let heads = $options.heads? | default {}
  let per_repo = $repos | each {|repo|
    let runs = $options.runs? | default {} | get -o $repo | default []
    let jobs = $options.jobs? | default {} | get -o $repo | default {}
    let place = $repo | parse "{owner}/{name}" | first
    let clone = clone-of $repo
    let nodes = $options.branches? | default {} | get -o $repo | default []
    [
      {
        call: $"gh api graphql -f query=query { repository\(owner: \"($place.owner)\", name: \"($place.name)\"\)"
        replies: [(reply (heads-answer ($heads | get -o $repo | default {})))]
      }
      {
        call: $"gh api graphql --paginate --slurp -f owner=($place.owner) -f name=($place.name) "
        replies: [(reply ([{data: {repository: {defaultBranchRef: {name: main}, refs: {nodes: $nodes}}}}] | to json))]
      }
      {call: $"gh run list -R ($repo) --branch main --limit 1", replies: [(reply ($runs | first 1 | each {|run| {databaseId: $run.databaseId} } | to json))]}
      {call: $"gh run list -R ($repo) ", replies: [(reply ($runs | to json))]}
      ...($jobs | items {|id, listed| {call: $"gh run view ($id) -R ($repo) ", replies: [(reply ({jobs: $listed} | to json))]} })
      {
        call: $"gh api --paginate --slurp repos/($repo)/dependabot/alerts"
        replies: [(reply ([($options.alerts? | default {} | get -o $repo | default [])] | to json))]
      }
      {call: $"gh issue list -R ($repo) ", replies: [(reply ($options.issues? | default {} | get -o $repo | default [] | to json))]}
      {call: $"gh issue create -R ($repo) ", replies: [(reply $"https://github.com/($repo)/issues/40\n")]}
      {call: $"git -C ($clone) rev-parse HEAD", replies: [(reply $"($SHA)\n")]}
      {call: $"mise outdated --bump --json --no-global -C ($clone)", replies: [(reply ($options.outdated? | default {} | get -o $repo | default {} | to json))]}
      {call: $"mise ls --current --json --no-global -b github -C ($clone)", replies: [(reply ($options.current? | default {} | get -o $repo | default {} | to json))]}
    ]
  } | flatten
  let tools = $options.backends? | default {} | items {|tool, backend|
    {call: $"mise tool ($tool) --json", replies: [(reply ({backend: $backend} | to json))]}
  }
  let releases = $options.releases? | default {} | items {|source, tag|
    let listed = if $tag == null { [] } else { [{tagName: $tag}] }
    {call: $"gh release list -R ($source) ", replies: [(reply ($listed | to json))]}
  }
  let worktrees = $options.worktrees? | default ($repos | enumerate | each {|entry|
    {id: $"repo-($entry.index)::(clone-of $entry.item)", repoId: $"repo-($entry.index)", branch: "refs/heads/main", isMainWorktree: true}
  })
  let defaults = [
    {call: "orca repo list", replies: [(repo-list $repos)]}
    {call: "orca worktree list", replies: [(accepted {worktrees: $worktrees, truncated: false})]}
    {call: "orca bot item list", replies: [(accepted {items: []})]}
    {call: "orca agent models", replies: [(reply (snapshot-models (shipped-snapshot) | to json))]}
    {call: "orca --version", replies: [(reply $"((shipped-snapshot).orca)\n")]}
    {call: "claude --version", replies: [(reply $"((shipped-snapshot).claude)\n")]}
    {call: "gh api user", replies: [(reply "octo-dev\n")]}
    {call: "git --exec-path", replies: [(reply $"($env.REAL_GIT_EXEC_PATH)\n")]}
    ...$tools
    ...$releases
    ...$per_repo
    {call: "git -C ", replies: [(reply "")]}
    {call: "mise tool ", replies: [(reply "" 1 "mise ERROR tool not found\n")]}
    {call: "gh release list ", replies: [(reply "[]")]}
  ]
  write-stand-in $folder (($options.answers? | default []) ++ $defaults) --names [orca gh git mise claude]
  cp $UPKEEP $LIB $folder
  snapshot-text ($options.snapshot? | default {}) | save $"($folder)/routing.md"
  $options.usage? | default (usage-file {weekly: [], fable: []}) | save-usage $"($folder)/usage.json"
  let rows = $options.rows? | default {
    $REPO: {maintenance: issues}, $REPORT_REPO: {}, $EXCLUDED_REPO: {landing: excluded, maintenance: issues}
    $OFF_REPO: {maintenance: off}
  }
  $env.SHIPPED_POLICY | reject ...($options.without? | default []) | merge {repos: $rows, rates: ($options.rates? | default {})} | to toml | save $"($folder)/policy.toml"
  let identity_script = $options.identity_script? | default $"#!/bin/sh\nprintf '%s' '($options.identity? | default 'claude-code:test-model')'\n"
  $identity_script | save $"($folder)/identity.sh"
  mkdir $"($state)/upkeep"
  let routing = if "routing" in $options { $options.routing } else { {fetched_at: (date now | format date "%Y-%m-%dT%H:%M:%S%:z")} }
  if $routing != null { $routing | to json | save --force $"($state)/upkeep/routing.json" }
  if "detector" in $options {
    let text = if ($options.detector | describe) == "string" { $options.detector } else { $options.detector | to json }
    $text | save --force $"($state)/upkeep/($kind).json"
  }
  if ($options.hold? | default false) { "Held.\n" | save $"($state)/hold" }
  for file in ($options.state_files? | default {} | transpose name content) {
    mkdir ($"($state)/($file.name)" | path dirname)
    $file.content | to json | save --force $"($state)/($file.name)"
  }
  for file in ($options.state_text? | default {} | transpose name content) {
    mkdir ($"($state)/($file.name)" | path dirname)
    $file.content | save --force --raw $"($state)/($file.name)"
  }
  let lead_folder = project-folder $"~/.orca/bots/($env.SHIPPED_POLICY.factory.bot_folder)"
  for project in [[name sessions]; ["C--Users-dev-widgets" $options.transcripts?] [$lead_folder $options.lead_transcripts?]] {
    for session in ($project.sessions | default {} | transpose name rows) {
      mkdir $"($folder)/projects/($project.name)"
      $session.rows | each {|row| $row | to json --raw } | str join "\n" | save --force $"($folder)/projects/($project.name)/($session.name).jsonl"
    }
  }
  for kept in ($options.kept_reports? | default {} | transpose name changed_at) {
    mkdir $"($state)/reports/($kept.name)"
    "A report.\n" | save $"($state)/reports/($kept.name)/1-implement-f0.md"
    touch --modified --timestamp $kept.changed_at $"($state)/reports/($kept.name)"
  }
  let detect_flags = if ($arguments | first) == "digest" { ["--projects" $"($folder)/projects"] } else {
    [
      "--identity" $"($folder)/identity.sh" "--git" (stand-in-path $folder git) "--mise" (stand-in-path $folder mise)
      "--claude" (stand-in-path $folder claude)
    ]
  }
  let run = with-env (as-bot-stand-in $folder | merge (path-first $folder)) {
    cd $folder
    run-ext $nu.current-exe [
      "--no-config-file" $"($folder)/upkeep.nu" ...$arguments "--policy" $"($folder)/policy.toml" ...$detect_flags
      "--orca" (stand-in-path $folder orca) "--gh" (stand-in-path $folder gh) "--usage" $"($folder)/usage.json"
      "--state" $state
    ]
  }
  let calls = calls-in $folder | each { str join " " | str replace --all '\' '/' }
  let read_state = {|name|
    let file = $"($state)/upkeep/($name).json"
    if ($file | path exists) { try { open --raw $file | from json } catch { open --raw $file } }
  }
  $run | merge {
    printed: ($run.stdout | lines | each {|line| try { $line | from json } catch { $line } })
    calls: $calls
    changes: (changes-of $calls)
    detector: (do $read_state $kind)
    routing: (do $read_state routing)
    bodies: (glob $"($state)/bodies/*.md" | each {|file| {name: ($file | path basename | unstamped), text: (open --raw $file)} })
    folder: $folder
    state: $state
  }
}
# A red head on the test repo: one workflow whose job `test` failed this long ago.
def red-options [age: duration = 1hr]: nothing -> record {
  {
    heads: {$REPO: {}}
    runs: {$REPO: [(run-row 7 CI failure $age)]}
    jobs: {$REPO: {"7": [(job test failure) (job lint success)]}}
  }
}

def helper-cases []: nothing -> list<any> {
  [
    {name: "detect-ci-red: a failed job on a run that finished over 30 minutes ago is red", run: {||
      let found = detect-ci-red (head) (ci-facts [(run-row 7 CI failure 31min)] {"7": [(job test failure) (job lint success)]})
      assert equal ($found | reject line) [{repo: $REPO, kind: ci-red, key: "0123456789ab", values: {branch: main, sha: $SHA, names: [test], url: $"($RUN_URL)7"}}]
      assert equal $found.0.line "octo-dev/widgets: main red at 0123456789ab, failed jobs: test"
      assert equal (detect-ci-red (head) (ci-facts [(run-row 7 CI failure 29min)] {"7": [(job test failure)]})) []
    }}
    {name: "detect-ci-red: a run is red only once more than 30 minutes have passed since it finished", run: {||
      let finished = 2026-01-05T09:00:00+00:00
      let runs = [(run-row 7 CI failure 0sec {updatedAt: "2026-01-05T09:00:00+00:00"})]
      let at = {|now| detect-ci-red (head) {repo: $REPO, runs: $runs, jobs: {"7": [(job test failure)]}, now: $now} }
      assert equal (do $at ($finished + 30min)) []
      assert equal (do $at ($finished + 30min + 1sec) | length) 1
    }}
    {name: "detect-ci-red: a failed run whose jobs were only cancelled is not red", run: {||
      assert equal (detect-ci-red (head) (ci-facts [(run-row 7 CI failure 1hr)] {"7": [(job test cancelled)]})) []
    }}
    {name: "failed-runs: only a run with a failed job counts, whatever was cancelled or skipped beside it; may-be-red reads the checks", run: {||
      let runs = [(run-row 7 CI failure 5min) (run-row 8 Lint failure 5min) (run-row 9 Docs cancelled 5min)]
      let jobs = {"7": [(job test cancelled) (job build skipped)], "8": [(job lint failure) (job fmt cancelled)]}
      let failed = failed-runs (head) {runs: $runs, jobs: $jobs}
      assert equal ($failed | each {|run| {id: $run.databaseId, failed_jobs: $run.failed_jobs} }) [{id: 8, failed_jobs: [lint]}]
      assert equal ([FAILURE ERROR SUCCESS PENDING] | each {|state| may-be-red (head {check_state: $state}) }) [true true false false]
      assert not (may-be-red (head {check_state: FAILURE, head_checked: false}))
    }}
    {name: "detect-ci-red: a run still going, or one on another head, is not read", run: {||
      let going = run-row 7 CI failure 1hr {status: in_progress}
      assert equal (detect-ci-red (head) (ci-facts [$going] {"7": [(job test failure)]})) []
      let moved = run-row 7 CI failure 1hr {headSha: $OTHER_SHA}
      assert equal (detect-ci-red (head) (ci-facts [$moved] {"7": [(job test failure)]})) []
    }}
    {name: "detect-ci-red: of two runs of one workflow on the head only the newer counts", run: {||
      let runs = [(run-row 7 CI failure 2hr) (run-row 8 CI success 1hr)]
      assert equal (red-runs (head) $runs) []
      assert equal (detect-ci-red (head) (ci-facts $runs {"7": [(job test failure)]})) []
      let both_red = [(run-row 7 CI failure 2hr) (run-row 9 Lint failure 1hr)]
      assert equal (red-runs (head) $both_red | get databaseId) [9 7]
      let found = detect-ci-red (head) (ci-facts $both_red {"7": [(job test failure)], "9": [(job lint failure)]})
      assert equal $found.0.values.names [lint test]
      assert equal $found.0.values.url $"($RUN_URL)9"
    }}
    {name: "detect-ci-red: a head no check ran on is a note, and a repo with no CI says nothing", run: {||
      let note = detect-ci-red (head {head_checked: false}) (ci-facts [] {})
      assert equal $note [{repo: $REPO, kind: ci-red, key: "unchecked:0123456789ab", line: "octo-dev/widgets: the head 0123456789ab ran no check", values: null}]
      assert equal (detect-ci-red (head {head_checked: false, has_ci: false}) (ci-facts [] {})) []
    }}
    {name: "detect-security: high and critical alerts are findings, medium is not", run: {||
      let found = detect-security $REPO [(alert 1 high) (alert 2 CRITICAL) (alert 3 medium)]
      assert equal ($found | get key) ["1" "2"]
      assert equal $found.1.values.severity critical
      assert equal $found.0.line "octo-dev/widgets: Dependabot alert 1, high, on lodash"
      assert equal (detect-security $REPO []) []
    }}
    {name: "alert-records: every page's alerts, and an alert missing a field raises", run: {||
      let pages = [[(alert-row 1 high)] [(alert-row 2 critical "@scope/pkg")]]
      assert equal (alert-records $pages) [(alert 1 high) (alert 2 critical "@scope/pkg")]
      let missing = try { alert-records [[((alert-row 1 high) | reject dependency)]]; "" } catch {|problem| $problem.msg }
      assert str contains $missing "has no dependency"
      let no_name = try { alert-records [[((alert-row 1 high) | update dependency.package {ecosystem: npm})]]; "" } catch {|problem| $problem.msg }
      assert str contains $no_name "has no name"
    }}
    {name: "upkeep-issue: the ci-red template", run: {||
      let issue = upkeep-issue ci-red (ci-finding {values: {branch: main, sha: $SHA, names: [test "lint (node 24)"], url: "https://github.com/Octo-Dev/Widgets/actions/runs/7"}})
      assert equal $issue.title "[factory:ci-red] main red at 0123456789ab"
      assert equal $issue.body $"The default branch is red at `($SHA)`. Failed jobs: `test, lint \(node 24\)`. Run: `https://github.com/Octo-Dev/Widgets/actions/runs/7`. Make it green without weakening a check.\n"
    }}
    {name: "upkeep-issue: a job name may hold a comma, a colon and an ampersand", run: {||
      let names = ["build, test: lint & types"]
      let issue = upkeep-issue ci-red (ci-finding {values: {branch: main, sha: $SHA, names: $names, url: $"($RUN_URL)7"}})
      assert str contains $issue.body "Failed jobs: `build, test: lint & types`."
    }}
    {name: "upkeep-issue: the security and pins templates", run: {||
      let security = upkeep-issue security (security-finding 12)
      assert equal $security.title "[factory:security] alert 12: lodash"
      assert equal $security.body "Dependabot alert `12` (`high`) on `lodash`. Advisory: `GHSA-abcd-efgh-ijkl`. Move to a fixed version.\n"
      let pins = upkeep-issue pins {
        repo: $REPO, kind: pins, key: "2026-W02", line: "pins"
        values: {files: [mise.toml], major: true, pins: [{tool: node, requested: "22", bump: "24"} {tool: "github:cli/cli", requested: "2.40.0", bump: "2.108.0"}]}
      }
      assert equal $pins.title "[factory:pins] 2 pins behind, week 2026-W02"
      assert equal $pins.body "Bump these pins in `mise.toml` and change nothing else.\n\nMajor: yes\n\n`node 22 -> 24`\n`github:cli/cli 2.40.0 -> 2.108.0`\n"
    }}
    {name: "upkeep-issue: a value that does not fit its pattern raises and makes no title", run: {||
      let failing = [
        (ci-finding {values: {branch: main, sha: ($SHA | str substring 0..11), names: [test], url: $"($RUN_URL)7"}})
        (ci-finding {values: {branch: main, sha: $SHA, names: ["test`; rm"], url: $"($RUN_URL)7"}})
        (ci-finding {values: {branch: main, sha: $SHA, names: [test], url: "https://github.com/octo-dev/gadgets/actions/runs/7"}})
        (ci-finding {values: {branch: main, sha: $SHA, names: [test], url: $"($RUN_URL)7 and more"}})
        (ci-finding {values: {branch: "main`", sha: $SHA, names: [test], url: $"($RUN_URL)7"}})
      ]
      for finding in $failing {
        let raised = try { upkeep-issue ci-red $finding; null } catch {|problem| $problem.msg }
        assert ($raised != null) ($finding.values | to json --raw)
      }
      let bad_package = (security-finding 1) | update values.package "lodash`"
      let bad_ghsa = (security-finding 1) | update values.ghsa "GHSA-1"
      let bad_severity = (security-finding 1) | update values.severity medium
      for finding in [$bad_package $bad_ghsa $bad_severity] {
        assert ((try { upkeep-issue security $finding; null } catch {|problem| $problem.msg }) != null)
      }
      let bad_tool = {repo: $REPO, kind: pins, key: "2026-W02", values: {files: [mise.toml], major: false, pins: [{tool: "no de", requested: "1", bump: "2"}]}}
      assert ((try { upkeep-issue pins $bad_tool; null } catch {|problem| $problem.msg }) != null)
      assert equal (try { upkeep-issue ci-red (ci-finding {values: ((ci-finding).values | update sha "x")}); "" } catch {|problem| $problem.msg }) 'the sha "x" does not fit its pattern'
    }}
    {name: "title-key: a title gives its kind's key whole, and no other kind's", run: {||
      assert equal (title-key ci-red "[factory:ci-red] main red at 0123456789ab") "0123456789ab"
      assert equal (title-key security "[factory:security] alert 12: lodash") "12"
      assert equal (title-key pins "[factory:pins] 3 pins behind, week 2026-W02") "2026-W02"
      assert equal (title-key pins "[factory:ci-red] main red at 0123456789ab") null
      assert equal (title-key ci-red "Main red at 0123456789ab") null
    }}
    {name: "select-detections: each maintenance value, and an excluded repo only reports", run: {||
      let findings = [(ci-finding)]
      assert equal (select-detections $findings {opened: [], private: true, issues: [], policy: (repo-policy {maintenance: issues})} | get decision) [open]
      assert equal (select-detections $findings {opened: [], private: true, issues: [], policy: (repo-policy {maintenance: report})} | get decision) [report]
      assert equal (select-detections $findings {opened: [], private: true, issues: [], policy: (repo-policy {maintenance: issues, landing: excluded})} | get decision) [report]
      let note = ci-finding {key: "unchecked:0123456789ab", values: null}
      assert equal (select-detections [$note] {opened: [], private: true, issues: [], policy: (repo-policy {maintenance: issues})} | get decision) [report]
    }}
    {name: "select-detections: an issue of the same key, open or closed, skips the finding", run: {||
      let policy = repo-policy {maintenance: issues}
      for state in [OPEN CLOSED] {
        let issues = [(issue-row "[factory:ci-red] main red at 0123456789ab" $state)]
        assert equal (select-detections [(ci-finding)] {opened: [], private: true, issues: $issues, policy: $policy} | get decision) [skip]
      }
      let other_head = [(issue-row "[factory:ci-red] main red at 0123456789ac" CLOSED)]
      assert equal (select-detections [(ci-finding)] {opened: [], private: true, issues: $other_head, policy: $policy} | get decision) [open]
      let twelve = [(issue-row "[factory:security] alert 12: lodash" CLOSED)]
      assert equal (select-detections [(security-finding 1)] {opened: [], private: true, issues: $twelve, policy: $policy} | get decision) [open]
      assert equal (select-detections [(security-finding 12)] {opened: [], private: true, issues: $twelve, policy: $policy} | get decision) [skip]
    }}
    {name: "select-detections: max_maintenance_open issues of a kind open report the rest", run: {||
      let policy = repo-policy {maintenance: issues}
      let two_open = [(issue-row "[factory:security] alert 3: a") (issue-row "[factory:security] alert 4: b")]
      assert equal (select-detections [(security-finding 1)] {opened: [], private: true, issues: $two_open, policy: $policy} | get decision) [report]
      let one_open = [(issue-row "[factory:security] alert 3: a") (issue-row "[factory:security] alert 4: b" CLOSED)]
      let three = [(security-finding 1) (security-finding 2) (security-finding 5)]
      assert equal (select-detections $three {opened: [], private: true, issues: $one_open, policy: $policy} | get decision) [open report report]
      let other_kind = [(issue-row "[factory:ci-red] main red at 0123456789ac") (issue-row "[factory:ci-red] main red at 0123456789ad")]
      assert equal (select-detections [(security-finding 1)] {opened: [], private: true, issues: $other_kind, policy: $policy} | get decision) [open]
    }}
    {name: "select-detections: an issue the detector opened before skips its key, though no search lists it", run: {||
      let policy = repo-policy {maintenance: issues}
      let opened = [{repo: $REPO, kind: ci-red, key: ($SHA | str substring 0..11), url: "https://github.com/octo-dev/widgets/issues/9"}]
      assert equal (select-detections [(ci-finding)] {opened: $opened, private: true, issues: [], policy: $policy} | get decision) [skip]
      let elsewhere = $opened | update 0.repo $REPORT_REPO
      assert equal (select-detections [(ci-finding)] {opened: $elsewhere, private: true, issues: [], policy: $policy} | get decision) [open]
    }}
    {name: "select-detections: a security finding on a public repo is only reported, a ci-red one is filed", run: {||
      let facts = {opened: [], private: false, issues: [], policy: (repo-policy {maintenance: issues})}
      let decided = select-detections [(security-finding 3) (ci-finding)] $facts
      assert equal [($decided | get decision) ($decided | get issue | each { is-not-empty })] [[report open] [false true]]
      assert equal ((select-detections [(security-finding 3)] ($facts | update private true)).0.issue.title) "[factory:security] alert 3: lodash"
    }}
    {name: "select-detections: a finding that does not fit its template takes no slot from the next", run: {||
      let one_open = [(issue-row "[factory:security] alert 4: b")]
      let facts = {opened: [], private: true, issues: $one_open, policy: (repo-policy {maintenance: issues})}
      let unfit = (security-finding 1) | update values.package "lodash`"
      let decided = select-detections [$unfit (security-finding 2)] $facts
      assert equal ($decided | get decision) [report open]
      assert str contains $decided.0.line "alert 1 (no issue: the package "
    }}
    {name: "select-detections: while a pins issue is open a new pins finding is reported, once it is closed one is filed", run: {||
      let policy = repo-policy {maintenance: issues}
      let finding = {
        repo: $REPO, kind: pins, key: "2026-W03", line: "octo-dev/widgets: 1 pins behind: node 22 -> 24"
        values: {files: [mise.toml], major: true, pins: [{tool: node, requested: "22", bump: "24"}]}
      }
      let open = select-detections [$finding] {opened: [], private: true, issues: [(issue-row "[factory:pins] 1 pins behind, week 2026-W02")], policy: $policy}
      assert equal [$open.0.decision $open.0.line] [report "octo-dev/widgets: 1 pins behind: node 22 -> 24 (a pins issue is open)"]
      let closed = select-detections [$finding] {opened: [], private: true, issues: [(issue-row "[factory:pins] 1 pins behind, week 2026-W02" CLOSED)], policy: $policy}
      assert equal [$closed.0.decision $closed.0.line] [open $finding.line]
      let other_kind = select-detections [$finding] {opened: [], private: true, issues: [(issue-row "[factory:ci-red] main red at 0123456789ac")], policy: $policy}
      assert equal $other_kind.0.decision open
    }}
    {name: "select-detections: an opened issue is labelled only when its kind is in auto_admit", run: {||
      let found = [(ci-finding) (security-finding 1)]
      let admitted = select-detections $found {opened: [], private: true, issues: [], policy: (repo-policy {maintenance: issues, auto_admit: [ci-red]})}
      assert equal ($admitted | get label) [true false]
      assert equal (select-detections $found {opened: [], private: true, issues: [], policy: (repo-policy {maintenance: issues})} | get label) [false false]
    }}
    {name: "detector-health: three failures in a row, and a weekly run that is missing or late", run: {||
      let now = 2026-01-20T09:00:00+00:00
      let fresh = {created_at: ($now - 1day), last_run_at: null}
      let facts = {|detector, automation| {detector: $detector, automation: $automation, now: $now} }
      assert equal (detector-health ci-red (do $facts {consecutive_errors: 2, last_error: "x"} $fresh)) []
      assert equal (detector-health ci-red (do $facts {consecutive_errors: 3, last_error: "x"} $fresh)) ["upkeep ci-red failed 3 times in a row: x"]
      assert equal (detector-health security (do $facts {} $fresh)) []
      assert equal (detector-health pins (do $facts {} $fresh)) []
      assert equal (detector-health pins (do $facts {} {created_at: null, last_run_at: null})) []
      assert equal (detector-health pins (do $facts {} {created_at: ($now - 8day), last_run_at: null})) ["upkeep pins has never run"]
      assert equal (detector-health pins (do $facts {} ($fresh | update last_run_at ($now - 1hr)))) ["upkeep pins has never run"]
      let ran = {|age| {last_run: ($now - $age | format date "%Y-%m-%dT%H:%M:%S%:z")} }
      assert equal (detector-health pins (do $facts (do $ran 7day) $fresh)) []
      assert equal (detector-health pins (do $facts (do $ran 8day) $fresh)) ["upkeep pins has not run since 2026-01-12"]
    }}
    {name: "keep-findings: one repo, kind and key seen twice is one line with the first time", run: {||
      let earlier = [{repo: $REPO, kind: ci-red, key: k1, line: old, at: "2026-01-05T09:00:00+00:00"}]
      let now = 2026-01-06T09:00:00+00:00
      let found = [(ci-finding {key: k1, line: new}) (ci-finding {key: k1, line: again}) (ci-finding {key: k2, line: other})]
      assert equal (keep-findings $earlier $found $now) [
        {repo: $REPO, kind: ci-red, key: k1, line: new, at: "2026-01-05T09:00:00+00:00"}
        {repo: $REPO, kind: ci-red, key: k2, line: other, at: "2026-01-06T09:00:00+00:00"}
      ]
      assert equal (keep-findings $earlier [] $now) []
    }}
  ]
}

# The Snapshot of the shipped routing.md.
def shipped-snapshot []: nothing -> record { read-snapshot $ROUTING }

# The three source pages as the fixtures hold them, each answering 200.
def fixture-pages []: nothing -> record {
  {
    model_config: {status: 200, body: (open --raw ($FIXTURE_FOLDER | path join routing-page.model-config.md))}
    models: {status: 200, body: (open --raw ($FIXTURE_FOLDER | path join routing-page.models.md))}
    pricing: {status: 200, body: (open --raw ($FIXTURE_FOLDER | path join routing-page.pricing.md))}
  }
}

# The facts of `detect-routing` that fire nothing against the shipped Snapshot, changed by
# `changes`.
def routing-facts [changes: record = {}]: nothing -> record {
  let snapshot = shipped-snapshot
  let versions = {orca: $snapshot.orca, claude: $snapshot.claude}
  {
    models: (model-records (snapshot-models $snapshot | get result)), series: [$USAGE_KEYS.weekly $USAGE_KEYS.fable]
    fit: [], versions: $versions, proof: ($versions | insert unproven []), pages: null, now: 2027-01-10T09:00:00+00:00
  } | merge $changes
}

# Claude's models as Orca lists them with `opus` resolving to another id.
def repinned-models [opus: string]: nothing -> list<any> {
  (routing-facts).models | each {|model| if $model.id == "opus" { $model | update resolved $opus } else { $model } }
}

# The labels the pages give the Snapshot's `opus` and the other Opus row of the fixture
# pricing page, with that row's id, as {own, beside, beside_id}.
def opus-labels []: nothing -> record {
  let own = model-label (shipped-snapshot).aliases.opus
  let rows = (fixture-pages).pricing.body | parse --regex '(?m)^\| Claude (?<label>Opus [0-9]+\.[0-9]+) \|' | get label
  let beside = $rows | where {|label| $label != $own } | first
  {own: $own, beside: $beside, beside_id: ($beside | lowercase | str replace --all --regex '[ .]' '-' | $"claude-($in)")}
}

def routing-keys [changes: record = {}]: nothing -> list<string> {
  detect-routing (shipped-snapshot) (routing-facts $changes) | get key
}

def routing-cases []: nothing -> list<any> {
  [
    {name: "version-order: equal after one v, higher, lower, and a tag that is not dotted numbers", run: {||
      assert equal (version-order "1.2.0" "v1.2.0") same
      assert equal (version-order "v1.2" "1.2") same
      assert equal (version-order "1.2" "1.2.0") same
      assert equal (version-order "0.11.1" "v0.12.0") behind
      assert equal (version-order "1.2" "1.2.1") behind
      assert equal (version-order "1.10.0" "1.9.9") ahead
      assert equal (version-order "1.2.0" "nightly") unknown
      assert equal (version-order "b6.1.1" "b6.1.2") unknown
      assert equal (version-order "vv1" "v1") unknown
    }}
    {name: "clone-file: a file inside the clone with either slash, and none beside it", run: {||
      assert equal (clone-file "C:/Users/dev/widgets" 'C:\Users\dev\widgets\tools\mise.toml') "tools/mise.toml"
      assert equal (clone-file 'C:\Users\dev\widgets\' "C:/Users/dev/widgets/mise.toml") "mise.toml"
      assert equal (clone-file "C:/Users/dev/widgets" 'C:\Users\dev\widgets-old\mise.toml') null
      assert equal (clone-file "C:/Users/dev/widgets" 'C:\Users\dev\.config\mise\config.toml') null
      assert equal (clone-file "C:/Users/dev/widgets" null) null
      assert equal (clone-file "C:/Users/dev/widgets" 'C:\Users\dev\widgets\') null
      assert equal (clone-file "c:/users/dev/Widgets" 'C:\Users\dev\widgets\Tools\mise.toml' --ignore-case) "Tools/mise.toml"
      assert equal (clone-file "c:/users/dev/Widgets" 'C:\Users\dev\widgets\mise.toml') null
    }}
    {name: "pin-entries: only the clone's own files, no skill, no pin with no bump, and a github pin once", run: {||
      let outdated = {
        node: (outdated-row "22" "24")
        bun: (outdated-row "1.4.4" "1.5.0" 'C:\Users\dev\widgets\tools\mise.toml')
        deno: (outdated-row "2.9.8" "2.9.9" 'C:\Users\dev\.config\mise\config.toml')
        uv: (outdated-row "0.13.5" null)
        "skill:review": (outdated-row "1" "2")
        rclone: ((outdated-row "1.75.2" "1.76.1") | update current null)
        ziglint: (outdated-row "0.11.1" "0.12.0")
      }
      let current = {
        ziglint: (current-row "0.11.1"), roc: (current-row "0.1.0"), uv: (current-row "0.13.5")
        sibling: (current-row "1.0" 'C:\Users\dev\widgets-old\mise.toml')
      }
      let entries = pin-entries "C:/Users/dev/widgets" {outdated: $outdated, current: $current}
      assert equal $entries.outdated [
        {tool: node, requested: "22", bump: "24", file: mise.toml}
        {tool: bun, requested: "1.4.4", bump: "1.5.0", file: tools/mise.toml}
        {tool: rclone, requested: "1.75.2", bump: "1.76.1", file: mise.toml}
        {tool: ziglint, requested: "0.11.1", bump: "0.12.0", file: mise.toml}
      ]
      assert equal $entries.github [{tool: roc, requested: "0.1.0", bump: null, file: mise.toml}]
      let cased = pin-entries "c:/users/dev/Widgets" {outdated: {node: (outdated-row "22" "24")}, current: {}}
      assert equal ($cased.outdated | length) (if $nu.os-info.name == "windows" { 1 } else { 0 })
    }}
    {name: "backend-repo: only a github backend that names one repo", run: {||
      assert equal (backend-repo "github:roc-lang/roc") "roc-lang/roc"
      assert equal (backend-repo "aqua:roc-lang/roc") null
      assert equal (backend-repo "github:roc-lang/roc/extra") null
      assert equal (backend-repo null) null
    }}
    {name: "detect-pins: pins behind by bump and by release are one finding keyed by the ISO week", run: {||
      let now = 2027-01-01T09:00:00+00:00
      let released = [
        {tool: roc, requested: "0.1.0", file: mise.toml, tag: "v0.2.0", problem: null}
        {tool: equal, requested: "1.0.0", file: mise.toml, tag: "v1.0.0", problem: null}
        {tool: lower, requested: "2.0.0", file: mise.toml, tag: "1.9.0", problem: null}
        {tool: odd, requested: "1.0.0", file: mise.toml, tag: "nightly", problem: null}
        {tool: lone, requested: "1.0.0", file: mise.toml, tag: null, problem: null}
        {tool: broken, requested: "1.0.0", file: mise.toml, tag: null, problem: "gh release list failed: HTTP 502"}
      ]
      let outdated = [{tool: node, requested: "22", bump: "24", file: tools/mise.toml}]
      let found = detect-pins $REPO {outdated: $outdated, released: $released, now: $now}
      assert equal $found.0 {
        repo: $REPO, kind: pins, key: "2026-W53", line: "octo-dev/widgets: 2 pins behind: node 22 -> 24, roc 0.1.0 -> 0.2.0"
        values: {
          files: [mise.toml tools/mise.toml], major: true
          pins: [{tool: node, requested: "22", bump: "24"} {tool: roc, requested: "0.1.0", bump: "0.2.0"}]
        }
      }
      assert equal ($found | skip 1 | get key) ["release:odd:nightly" "release:lone:none" "release:broken:none"]
      assert equal ($found | skip 1 | get values) [null null null]
      assert equal ($found | last | get line) "octo-dev/widgets: pin broken 1.0.0 was not compared with a release: gh release list failed: HTTP 502"
      assert equal (upkeep-issue pins $found.0).title "[factory:pins] 2 pins behind, week 2026-W53"
      let minor = detect-pins $REPO {outdated: [{tool: deno, requested: "v2.9.8", bump: "2.9.9", file: mise.toml}], released: [], now: $now}
      assert equal $minor.0.values.major false
      assert equal (detect-pins $REPO {outdated: [], released: ($released | skip 1 | first 2), now: $now}) []
      let odd = [{tool: "no de", requested: "1", bump: "2", file: mise.toml} {tool: bun, requested: "1.4.4", bump: "1.5.0 rc", file: mise.toml}]
      let mixed = detect-pins $REPO {outdated: ($outdated ++ $odd), released: [], now: $now}
      assert equal ($mixed | get key) ["2026-W53" "unfit:no de" "unfit:bun"]
      assert equal $mixed.1.line 'octo-dev/widgets: pin no de was not filed: its tool "no de" does not fit its pattern'
      assert equal $mixed.2.line 'octo-dev/widgets: pin bun was not filed: its bump "1.5.0 rc" does not fit its pattern'
      assert equal ($mixed.0.values.pins | get tool) [node]
      assert equal (detect-pins $REPO {outdated: ($odd | first 1), released: [], now: $now} | get key) ["unfit:no de"]
    }}
    {name: "detect-routing: nothing fires on the Snapshot's own facts and pages", run: {||
      assert equal (routing-keys) []
      assert equal (routing-keys {pages: (fixture-pages)}) []
    }}
    {name: "detect-routing: T1, an alias that resolves to another id, each new id a finding of its own", run: {||
      let moved = {|id| (routing-facts).models | each {|model| if $model.id == "opus" { $model | update resolved $id } else { $model } } }
      assert equal (routing-keys {models: (do $moved claude-opus-9-8)}) ["T1:opus=claude-opus-9-8"]
      assert equal (routing-keys {models: (do $moved claude-opus-9-9)}) ["T1:opus=claude-opus-9-9"]
      assert equal (routing-keys {models: ((routing-facts).models | where id != sonnet)}) ["T1:sonnet=none"]
      let finding = detect-routing (shipped-snapshot) (routing-facts {models: (do $moved claude-opus-9-8)})
      assert equal $finding [{repo: "-", kind: routing, key: "T1:opus=claude-opus-9-8", line: "routing: review due (T1:opus=claude-opus-9-8)", values: null}]
    }}
    {name: "detect-routing: T2 and T3 read the Snapshot's own rows, never the rows beside them", run: {||
      let pages = fixture-pages
      let opus = opus-labels
      let changed = {|page, from, to| $pages | upsert $page {status: 200, body: ($pages | get $page | get body | str replace $from $to)} }
      let effort = do $changed models '| `high` | `medium` |' '| `xhigh` | `medium` |'
      assert equal (routing-keys {pages: $effort}) ["T2:fable.api=xhigh"]
      let priced = do $changed pricing $"| Claude ($opus.own) | $4 / MTok" $"| Claude ($opus.own) | $5 / MTok"
      assert equal (routing-keys {pages: $priced}) ["T3:opus.input=5"]
      let beside = do $changed pricing $"| Claude ($opus.beside) | $4 / MTok | $5 / MTok" $"| Claude ($opus.beside) | $6 / MTok | $7 / MTok"
      assert equal (routing-keys {pages: $beside}) []
      let haiku = do $changed pricing '$0.05 / MTok | $2.50 / MTok' '$0.05 / MTok | $3 / MTok'
      assert equal (routing-keys {pages: $haiku}) ["T3:haiku_long.output=3"]
      let bullet = do $changed model_config '* `xhigh`: Opus 4.7' '* `xhigh`: Opus 4.7 and Haiku 5.5'
      let moved = $bullet | upsert model_config {status: 200, body: ($bullet.model_config.body | str replace ', and Haiku 5.5' '')}
      assert equal (routing-keys {pages: $moved}) ["T2:haiku.claude_code=xhigh"]
    }}
    {name: "detect-routing: a model-config bullet takes a range that starts below or at the Snapshot's version, compared as numbers, never one above it; the exact label wins, then the highest range", run: {||
      let snapshot = {
        aliases: {fable: claude-fable-5-2, opus: claude-opus-5-6, sonnet: claude-sonnet-5-6, haiku: claude-haiku-5-5}
        default_effort: {fable: {claude_code: medium}, opus: {claude_code: medium}, sonnet: {claude_code: medium}, haiku: {claude_code: medium}}
        pages: {model_config: "https://example.com/model-config.md"}
      }
      let page = {|medium, high| $"5. The model's default effort:\n\n   * `medium`: Fable 5.2, ($medium), Sonnet 5.5 and later, and Haiku 5.5\n   * `high`: ($high)\n" }
      let keys = {|medium, high| page-findings $snapshot {model_config: {status: 200, body: (do $page $medium $high)}} 2027-01-10T09:00:00+00:00 | get key }
      let shape = ["shape:https://example.com/model-config.md:2027-01"]
      assert equal (do $keys "Opus 5.6" "other models") []
      assert equal (do $keys "Opus 5.5 and later" "other models") []
      assert equal (do $keys "Opus 5 and later" "other models") []
      assert equal (do $keys "Opus 5.6 and later" "other models") []
      assert equal (do $keys "Opus 5.7 and later" "other models") $shape
      assert equal (do $keys "Opus 5.10 and later" "other models") $shape
      assert equal (do $keys "Opus 5.66" "other models") $shape
      assert equal (do $keys "Opus 5.7 and later" "Opus 5.5 and later") ["T2:opus.claude_code=high"]
      assert equal (do $keys "Opus 5.5 and later" "Opus 5.6") ["T2:opus.claude_code=high"]
      assert equal (do $keys "Opus 5 and later" "Opus 5.5 and later") ["T2:opus.claude_code=high"]
      assert equal (do $keys "Opus 5.5 and later" "Opus 5 and later") []
      let anchors = label-anchors "Opus 5.6" "Opus 5 and later, Opus 5.5 and later, Opus 5.7 and later, Opus 5.10 and later, Opus 5.5 and later"
      assert equal $anchors ['Opus 5\.6(?![.0-9])' 'Opus 5\.5 and later' 'Opus 5 and later']
    }}
    {name: "detect-routing: T2 reads the overview's Opus and Sonnet columns, each by its own place", run: {||
      let pages = fixture-pages
      let snapshot = shipped-snapshot
      let row = '| `high` | `medium` | `medium` | `medium` |'
      assert str contains $pages.models.body $row
      let effort = {|changed| routing-keys {pages: ($pages | upsert models {status: 200, body: ($pages.models.body | str replace $row $changed)})} }
      assert equal (do $effort '| `high` | `xhigh` | `medium` | `medium` |') ["T2:opus.api=xhigh"]
      assert equal (do $effort '| `high` | `medium` | `low` | `medium` |') ["T2:sonnet.api=low"]
      let moved = $snapshot | upsert default_effort.opus.api max | upsert default_effort.sonnet.api max
      let read = detect-routing $moved (routing-facts {pages: $pages}) | get key
      assert equal $read [$"T2:opus.api=($snapshot.default_effort.opus.api)" $"T2:sonnet.api=($snapshot.default_effort.sonnet.api)"]
      let header = $pages.models.body | str replace $"| Claude (model-label $snapshot.aliases.opus) |" '| Claude Opus 9.9 |'
      assert equal (routing-keys {pages: ($pages | upsert models {status: 200, body: $header})}) [$"shape:($snapshot.pages.models):2027-01"]
      let opus = model-label $snapshot.aliases.opus
      let sonnet = model-label $snapshot.aliases.sonnet
      let cells = $"| Claude ($opus) | Claude ($sonnet) |"
      assert str contains $pages.models.body $cells
      let swapped = $pages.models.body | str replace $cells $"| Claude ($sonnet) | Claude ($opus) |"
      assert equal (routing-keys {pages: ($pages | upsert models {status: 200, body: $swapped})}) [$"shape:($snapshot.pages.models):2027-01"]
    }}
    {name: "detect-routing: a page that no longer matches or does not answer 200 changed shape, and one with no answer says nothing", run: {||
      let pages = fixture-pages
      let url = (shipped-snapshot).pages.pricing
      let shape = $"shape:($url):2027-01"
      let own = (opus-labels).own
      let dashed = $pages | upsert pricing {status: 200, body: ($pages.pricing.body | str replace $"| Claude ($own) |" $"| Claude ($own | str replace '.' '-') |")}
      assert equal (routing-keys {pages: $dashed}) [$shape]
      let reworded = $pages | upsert pricing {status: 200, body: ($pages.pricing.body | str replace --all "MTok" "million tokens")}
      assert equal (routing-keys {pages: $reworded}) [$shape]
      let missing = detect-routing (shipped-snapshot) (routing-facts {pages: ($pages | update pricing {status: 404, body: $pages.pricing.body})})
      assert equal $missing [{repo: "-", kind: routing, key: $shape, line: $"routing: source page changed shape, check by hand \(($url)\)", values: null}]
      assert equal (routing-keys {pages: ($pages | update pricing null)}) []
      let renamed = $pages | upsert models {status: 200, body: ($pages.models.body | str replace '| Feature | Claude Fable 5.2 |' '| Feature | Claude Fable 5.3 |')}
      assert equal (routing-keys {pages: $renamed}) [$"shape:((shipped-snapshot).pages.models):2027-01"]
    }}
    {name: "detect-routing: T4, a usage series that appeared or went, and none without a reading", run: {||
      assert equal (routing-keys {series: [$USAGE_KEYS.weekly "local|claude|default|daily"]}) [
        "T4:local|claude|default|daily:appeared" $"T4:($USAGE_KEYS.fable):gone"
      ]
      assert equal (routing-keys {series: []}) []
    }}
    {name: "detect-routing: T5, a flag in both of the newest two routing-fit files", run: {||
      let fit = [{week: "2027-W01", flags: ["implement.routine:escalations" "lead:upward"]} {week: "2027-W02", flags: ["lead:upward" "fable:allowance"]}]
      assert equal (routing-keys {fit: $fit}) ["T5:lead:upward:2027-W02"]
      assert equal (routing-keys {fit: ($fit | last 1)}) []
    }}
    {name: "detect-routing: T6, a tool version other than the plumbing proof's, and none without a proof", run: {||
      let versions = {orca: "1.4.999", claude: (shipped-snapshot).claude}
      assert equal (routing-keys {versions: $versions}) [$"T6:1.4.999/($versions.claude)"]
      assert equal (routing-keys {versions: $versions, proof: null}) []
    }}
    {name: "detect-routing: T7, ninety days since the Snapshot was checked", run: {||
      let checked = (shipped-snapshot).checked | into datetime
      assert equal (routing-keys {now: ($checked + 90day)}) [$"T7:($checked | format date '%Y-%m-%d')"]
      assert equal (routing-keys {now: ($checked + 89day)}) []
    }}
    {name: "model-label: the label the pages give an id, and an id of another form raises", run: {||
      assert equal (model-label claude-opus-5-5) "Opus 5.5"
      assert equal (model-label claude-fable-5-2) "Fable 5.2"
      assert equal (model-label claude-opus-5) "Opus 5"
      assert equal (model-label claude-haiku-4-5-20251001) "Haiku 4.5"
      for id in [opus claude-opus-5-5-preview claude-opus-5-5x] {
        let raised = try { model-label $id; "" } catch {|problem| $problem.msg }
        assert str contains $raised "is not a Claude model id" $id
      }
    }}
    {name: "detect-routing: a re-pinned Snapshot reads its new model's rows, and Opus 5 is not Opus 5.5", run: {||
      let pages = fixture-pages | upsert model_config null | upsert models null
      let opus = opus-labels
      let repinned = shipped-snapshot | upsert aliases.opus $opus.beside_id
      let keys = {|body| detect-routing $repinned (routing-facts {models: (repinned-models $opus.beside_id), pages: ($pages | upsert pricing {status: 200, body: $body})}) | get key }
      let body = $pages.pricing.body
      assert equal (do $keys $body) []
      assert equal (do $keys ($body | str replace $"| Claude ($opus.beside) | $4 / MTok" $"| Claude ($opus.beside) | $5 / MTok")) ["T3:opus.input=5"]
      assert equal (do $keys ($body | str replace $"| Claude ($opus.own) | $4 / MTok" $"| Claude ($opus.own) | $5 / MTok")) []
      let bullet = fixture-pages | get model_config.body
      let older = shipped-snapshot | upsert aliases.opus claude-opus-5
      let older_facts = routing-facts {models: (repinned-models claude-opus-5), pages: {model_config: {status: 200, body: $bullet}}}
      assert equal (detect-routing $older $older_facts | get key) [$"shape:((shipped-snapshot).pages.model_config):2027-01"]
    }}
    {name: "is-pages-due: no time, a time that does not parse, one 30 days old, or one before the Snapshot's check", run: {||
      let facts = {now: 2027-01-31T09:00:00+00:00, checked: 2026-12-22T00:00:00+00:00}
      assert equal [(is-pages-due null $facts) (is-pages-due "soon" $facts)] [true true]
      assert equal (is-pages-due "2027-01-01T09:00:00+00:00" $facts) true
      assert equal (is-pages-due "2027-01-01T09:00:01+00:00" $facts) false
      assert equal (is-pages-due "2027-01-20T09:00:00+00:00" ($facts | update checked 2027-01-21T00:00:00+00:00)) true
      assert equal (is-pages-due "2027-01-20T09:00:00+00:00" ($facts | update checked null)) false
    }}
    {name: "page-answer: a page with its status, and no answer for none, a server error or a rate limit", run: {||
      assert equal (page-answer {status: 200, body: "text"}) {status: 200, body: "text"}
      assert equal (page-answer {status: 200, body: ("text" | encode utf-8)}) {status: 200, body: "text"}
      assert equal (page-answer {status: 404, body: "gone"}) {status: 404, body: "gone"}
      assert equal [(page-answer {status: 503, body: ""}) (page-answer {status: 500, body: ""}) (page-answer {status: 429, body: ""}) (page-answer null)] [null null null null]
    }}
    {name: "silent-pages: a page with no answer is timed from its first silence and gives a line after 60 days", run: {||
      let now = 2027-03-01T09:00:00+00:00
      let pages = {models: null, pricing: {status: 200, body: ""}}
      let urls = {models: "https://example.test/models.md"}
      let first = silent-pages {} {pages: $pages, urls: $urls, now: $now}
      assert equal $first {silent: {models: "2027-03-01T09:00:00+00:00"}, found: []}
      let later = silent-pages {models: "2026-12-31T09:00:00+00:00", pricing: "2026-12-01T09:00:00+00:00"} {pages: $pages, urls: $urls, now: $now}
      assert equal $later.silent {models: "2026-12-31T09:00:00+00:00"}
      assert equal $later.found [{repo: "-", kind: routing, key: "silent:https://example.test/models.md:2027-03", line: "routing: source page gave no answer for 60 days, check by hand (https://example.test/models.md)", values: null}]
      let short = silent-pages {models: "2027-01-01T09:00:01+00:00"} {pages: $pages, urls: $urls, now: $now}
      assert equal $short.found []
    }}
    {name: "worktree-records: the rows Orca lists, and a list cut short raises", run: {||
      let rows = [{id: "repo-0::C:/Users/dev/widgets", repoId: repo-0, branch: "refs/heads/main", isMainWorktree: true}]
      assert equal (worktree-records {worktrees: $rows, truncated: false}) [{id: "repo-0::C:/Users/dev/widgets", repo_id: repo-0, branch: main, is_main: true}]
      let cut = try { worktree-records {worktrees: $rows, truncated: true}; "" } catch {|problem| $problem.msg }
      assert equal $cut "Orca output changed: worktree list truncated"
    }}
    {name: "branch-records and stale-branches: no open PR, no worktree, no commit for 30 days, never the default", run: {||
      let now = 2027-01-10T09:00:00+00:00
      let node = {|name, age, prs| {name: $name, target: {committedDate: ($now - $age | format date "%Y-%m-%dT%H:%M:%SZ")}, associatedPullRequests: {totalCount: $prs}} }
      let pages = [
        {data: {repository: {defaultBranchRef: {name: main}, refs: {nodes: [(do $node main 60day 0) (do $node old 31day 0) (do $node reviewed 60day 1)]}}}}
        {data: {repository: {defaultBranchRef: {name: main}, refs: {nodes: [(do $node held 60day 0) (do $node fresh 29day 0) {name: tagged, target: {}, associatedPullRequests: {totalCount: 0}}]}}}}
      ]
      let branches = branch-records $pages
      assert equal [$branches.default_branch ($branches.refs | length)] [main 6]
      assert equal (stale-branches $branches {worktree_branches: [held], now: $now}) [old]
    }}
    {name: "leftover-worktrees: a worktree a closed job made that is still there", run: {||
      let jobs = [
        {has_job: true, closed: true, dispatches: [{created: "yes", worktree: 'id:repo-0::C:\Users\dev\wt-1'} {created: "no", worktree: "id:repo-0::C:/Users/dev/wt-2"}]}
        {has_job: true, closed: false, dispatches: [{created: "yes", worktree: "id:repo-0::C:/Users/dev/wt-3"}]}
      ]
      let worktrees = ["wt-1" "wt-2" "wt-3"] | each {|name| {id: $"repo-0::C:/Users/dev/($name)", repo_id: repo-0, branch: $name, is_main: false} }
      assert equal (leftover-worktrees $worktrees $jobs) ["repo-0::C:/Users/dev/wt-1"]
      let main = {id: "repo-0::C:/Users/dev/widgets", repo_id: repo-0, branch: main, is_main: true}
      assert equal (unclaimed-worktrees ($worktrees | append $main) ($jobs | skip 1) | get id) ["repo-0::C:/Users/dev/wt-1" "repo-0::C:/Users/dev/wt-2"]
    }}
  ]
}

def detect-cases []: nothing -> list<any> {
  let short = $SHA | str substring 0..11
  [
    {name: "detect --check: a red head in a repo that files issues is due, and changes nothing", run: {||
      let run = run-detect [detect "--check" "--kind" ci-red] (red-options)
      assert equal $run.exit_code 0 $run.stderr
      assert equal $run.printed [{due: true, open: 1, reported: 0, failed: 0}]
      assert equal $run.changes []
      assert equal [$run.detector.consecutive_errors $run.detector.findings] [0 []]
      assert ($run.detector.last_run != null)
      assert ($run.calls | any {|call| $call starts-with $"gh run list -R ($REPO) --branch main --commit ($SHA) --status completed --limit 20 --json databaseId,conclusion,status,workflowName,updatedAt,url,headSha" })
      assert ($run.calls | any {|call| $call starts-with "gh issue list -R octo-dev/widgets --state all --author octo-dev --search factory in:title sort:created-desc --limit 100 --json number,title,state" })
      assert not ($run.calls | any {|call| $call =~ $"octo-dev/cogs|octo-dev/unlisted" })
    }}
    {name: "detect --check: a red run under 30 minutes old is not yet due", run: {||
      let run = run-detect [detect "--check" "--kind" ci-red] (red-options 10min)
      assert equal [$run.exit_code $run.printed.0.due] [1 false]
    }}
    {name: "detect --check: a repo that reports keeps its line with the time first seen", run: {||
      let options = {heads: {$REPORT_REPO: {}}, runs: {$REPORT_REPO: [(run-row 7 CI failure 1hr {url: "https://github.com/octo-dev/gadgets/actions/runs/7"})]}, jobs: {$REPORT_REPO: {"7": [(job test failure)]}}}
      let first = run-detect [detect "--check" "--kind" ci-red] $options
      assert equal [$first.exit_code $first.printed.0.reported] [1 1]
      assert equal ($first.detector.findings | reject at) [{repo: $REPORT_REPO, kind: ci-red, key: $short, line: $"($REPORT_REPO): main red at ($short), failed jobs: test"}]
      assert not ($first.calls | any {|call| $call starts-with $"gh issue list -R ($REPORT_REPO)" })
      let seen = $first.detector | update findings.0.at "2026-01-05T09:00:00+00:00"
      let again = run-detect [detect "--check" "--kind" ci-red] ($options | insert detector $seen)
      assert equal ($again.detector.findings | get at) ["2026-01-05T09:00:00+00:00"]
      let mended = run-detect [detect "--check" "--kind" ci-red] {detector: $seen}
      assert equal $mended.detector.findings []
    }}
    {name: "detect --check: an excluded repo that files issues only reports", run: {||
      let options = {heads: {$EXCLUDED_REPO: {}}, runs: {$EXCLUDED_REPO: [(run-row 7 CI failure 1hr {url: "https://github.com/octo-dev/sprockets/actions/runs/7"})]}, jobs: {$EXCLUDED_REPO: {"7": [(job test failure)]}}}
      let run = run-detect [detect "--check" "--kind" ci-red] $options
      assert equal [$run.exit_code $run.printed.0.reported ($run.detector.findings | get repo)] [1 1 [$EXCLUDED_REPO]]
    }}
    {name: "detect --check: a head no check ran on is reported as a note", run: {||
      let options = {heads: {$REPO: {checked: false}}, runs: {$REPO: [(run-row 7 CI success 1day)]}}
      let run = run-detect [detect "--check" "--kind" ci-red] $options
      assert equal $run.exit_code 1
      assert equal ($run.detector.findings | get line) [$"($REPO): the head ($short) ran no check"]
      assert not ($run.calls | any {|call| $call starts-with $"gh run list -R ($REPO) --branch main --commit" })
    }}
    {name: "detect --check: under the owner's hold it records the run, keeps its lines, reads nothing and exits 1", run: {||
      let kept = [{repo: $REPO, kind: ci-red, key: k1, line: "kept", at: "2026-01-05T09:00:00+00:00"}]
      let detector = {findings: $kept, consecutive_errors: 2, last_error: "HTTP 502"}
      let run = run-detect [detect "--check" "--kind" ci-red] ((red-options) | merge {hold: true, detector: $detector})
      assert equal [$run.exit_code $run.printed $run.calls] [1 [{due: false, reason: held}] []]
      assert equal ($run.detector.last_run != null) true
      assert equal ($run.detector | select findings consecutive_errors last_error) $detector
    }}
    {name: "detect: a repo that cannot be read is counted and keeps its lines, and the others go on", run: {||
      let kept = {repo: $REPORT_REPO, kind: ci-red, key: k1, line: "kept", at: "2026-01-05T09:00:00+00:00"}
      let refused = {call: $"gh api graphql -f query=query { repository\(owner: \"octo-dev\", name: \"gadgets\"\)", replies: [(reply "" 1 "HTTP 502\n")]}
      let options = (red-options) | merge {answers: [$refused], detector: {consecutive_errors: 2, findings: [$kept]}}
      let check = run-detect [detect "--check" "--kind" ci-red] $options
      assert equal [$check.exit_code $check.printed.0.due $check.printed.0.failed] [0 true 1]
      assert equal [$check.detector.consecutive_errors $check.detector.findings] [3 [$kept]]
      assert str contains $check.detector.last_error "octo-dev/gadgets: gh api graphql failed: HTTP 502"
      let applied = run-detect [detect "--apply" "--kind" ci-red] $options
      assert equal [$applied.exit_code ($applied.changes | length)] [1 1]
      let clean = run-detect [detect "--check" "--kind" ci-red] {detector: $check.detector}
      assert equal [$clean.exit_code $clean.detector.consecutive_errors] [1 0]
    }}
    {name: "detect --apply: opens the issue from its template, labelled only by auto_admit", run: {||
      let run = run-detect [detect "--apply" "--kind" ci-red] (red-options)
      assert equal $run.exit_code 0 $run.stderr
      assert equal $run.changes [$"gh issue create -R ($REPO) --title [factory:ci-red] main red at ($short) --body-file ($run.state)/bodies/upkeep-ci-red.md"]
      assert equal $run.printed [{repo: $REPO, kind: ci-red, key: $short, done: opened, url: "https://github.com/octo-dev/widgets/issues/40", labelled: false}]
      assert ($run.calls | any {|call| $call =~ 'bodies/upkeep-ci-red-[0-9]{8}-[0-9]{6}-[A-Za-z0-9]{6}\.md$' })
      let template = (upkeep-issue ci-red (ci-finding)).body
      let attribution = if $nu.os-info.name == "windows" { "\n🤖 Assisted-by: claude-code:test-model\n" } else { "" }
      assert equal $run.bodies [{name: "upkeep-ci-red.md", text: $"($template)($attribution)"}]
      let admitted = run-detect [detect "--apply" "--kind" ci-red] ((red-options) | insert rows {$REPO: {maintenance: issues, auto_admit: [ci-red]}})
      assert equal $admitted.changes [$"gh issue create -R ($REPO) --title [factory:ci-red] main red at ($short) --body-file ($admitted.state)/bodies/upkeep-ci-red.md --label pallas"]
    }}
    {name: "detect --apply: with an app set up, the app opens the issue, and one it filed counts", run: {||
      let run = run-detect [detect "--apply" "--kind" ci-red] ((red-options) | insert state_text $APP_FILE)
      assert equal $run.exit_code 0 $run.stderr
      assert equal (calls-as-app $run.folder | each { unstamped }) ($run.changes | each {|call| $"token-for-($REPO): ($call)" })
      assert equal ($run.changes | length) 1
      let filed = {
        call: $"gh issue list -R ($REPO) --state all --app octo-bot "
        replies: [(reply ([(issue-row $"[factory:ci-red] main red at ($short)" CLOSED)] | to json))]
      }
      let again = run-detect [detect "--apply" "--kind" ci-red] ((red-options) | merge {state_text: $APP_FILE, answers: [$filed]})
      assert equal [$again.exit_code $again.changes] [0 []]
      let plain = run-detect [detect "--apply" "--kind" ci-red] (red-options)
      assert equal (calls-as-app $plain.folder) []
    }}
    {name: "detect --apply: an issue already filed for the head, even closed, opens nothing", run: {||
      let closed = {$REPO: [(issue-row $"[factory:ci-red] main red at ($short)" CLOSED)]}
      let run = run-detect [detect "--apply" "--kind" ci-red] ((red-options) | insert issues $closed)
      assert equal [$run.exit_code $run.changes $run.printed] [0 [] [{repo: $REPO, kind: ci-red, key: $short, done: skipped}]]
    }}
    {name: "detect --apply: a job name that does not fit its pattern is reported, not filed", run: {||
      let options = (red-options) | update jobs {$REPO: {"7": [(job "test`; rm" failure)]}}
      let run = run-detect [detect "--apply" "--kind" ci-red] $options
      assert equal [$run.exit_code $run.changes] [0 []]
      assert str contains $run.printed.0.line "(no issue: the job "
    }}
    {name: "detect --apply: on Windows an identity that is not one harness:model line, or fails, opens nothing", run: {||
      if $nu.os-info.name != "windows" { return }
      let scripts = [
        "#!/bin/sh\n"
        "#!/bin/sh\nprintf 'claude-code:a\\nclaude-code:b\\n'\n"
        "#!/bin/sh\nprintf 'I am Claude\\n'\n"
        "#!/bin/sh\nprintf 'claude-code:test-model\\n'\nexit 1\n"
      ]
      for script in $scripts {
        let run = run-detect [detect "--apply" "--kind" ci-red] ((red-options) | insert identity_script $script)
        assert equal [$run.exit_code $run.changes] [1 []] $script
        assert str contains $run.detector.last_error "printed no one identity of the form harness:model, so nothing is written on GitHub"
      }
      let ended = run-detect [detect "--apply" "--kind" ci-red] ((red-options) | insert identity_script "#!/bin/sh\nprintf 'claude-code:claude-opus-5-5[1m]\\n'\n")
      assert equal [$ended.exit_code ($ended.bodies.0.text | lines | last)] [0 "🤖 Assisted-by: claude-code:claude-opus-5-5[1m]"]
    }}
    {name: "detect --apply --dry-run: says what it would run, with the gh it was given, and writes nothing", run: {||
      let run = run-detect [detect "--apply" "--kind" ci-red "--dry-run"] (red-options)
      assert equal [$run.exit_code $run.changes $run.detector $run.bodies] [0 [] null []]
      let gh = stand-in-path $run.folder gh | to json --raw
      assert str contains ($run.stderr | str replace --all '\\' '/') ($"Would run: [($gh)" | str replace --all '\\' '/')
      assert equal $run.printed.0.dry_run true
    }}
    {name: "detect: a --check that finds an issue due leaves the count of failed --apply runs to reach three", run: {||
      let refused = {call: "gh issue create", replies: [(reply "" 1 "HTTP 502\n")]}
      mut detector: any = {}
      for round in 1..3 {
        let check = run-detect [detect "--check" "--kind" ci-red] ((red-options) | insert detector $detector)
        assert equal [$check.exit_code $check.detector.consecutive_errors] [0 ($round - 1)]
        let applied = run-detect [detect "--apply" "--kind" ci-red] ((red-options) | merge {detector: $check.detector, answers: [$refused]})
        assert equal [$applied.exit_code $applied.detector.consecutive_errors] [1 $round]
        $detector = $applied.detector
      }
      let health = detector-health ci-red {detector: $detector, automation: {created_at: null, last_run_at: null}, now: (date now)}
      assert equal $health [$"upkeep ci-red failed 3 times in a row: ($REPO) ($SHA | str substring 0..11): gh issue create failed: HTTP 502"]
      let mended = run-detect [detect "--apply" "--kind" ci-red] ((red-options) | insert detector $detector)
      assert equal [$mended.exit_code $mended.detector.consecutive_errors] [0 0]
    }}
    {name: "detect --apply: an opened issue is recorded and skips its key on the next run", run: {||
      let first = run-detect [detect "--apply" "--kind" ci-red] (red-options)
      let short = $SHA | str substring 0..11
      assert equal $first.detector.opened [{repo: $REPO, kind: ci-red, key: $short, url: "https://github.com/octo-dev/widgets/issues/40"}]
      let again = run-detect [detect "--apply" "--kind" ci-red] ((red-options) | insert detector $first.detector)
      assert equal [$again.exit_code $again.changes ($again.printed | get done) ($again.detector.opened | length)] [0 [] [skipped] 1]
    }}
    {name: "detect --apply: a label GitHub refuses fails that issue and records no opening", run: {||
      let refused = {call: "gh issue create", replies: [(reply "" 1 "could not add label: 'factory' not found\n")]}
      let options = (red-options) | merge {rows: {$REPO: {maintenance: issues, auto_admit: [ci-red]}}, answers: [$refused]}
      let run = run-detect [detect "--apply" "--kind" ci-red] $options
      assert equal [$run.exit_code ($run.printed | get done) $run.detector.opened $run.detector.consecutive_errors] [1 [failed] [] 1]
      assert ($run.calls | any {|call| $call ends-with "--label pallas" })
      assert str contains $run.detector.last_error "could not add label"
    }}
    {name: "detect --kind security: on a public repo an alert is reported and nothing public names it", run: {||
      let options = {heads: {$REPO: {alerts: true, open_alerts: 1, private: false}}, alerts: {$REPO: [(alert-row 3 high)]}}
      let run = run-detect [detect "--apply" "--kind" security] $options
      assert equal [$run.exit_code $run.changes ($run.printed | get done)] [0 [] [reported]]
      assert not ($run.calls | any {|call| $call starts-with "gh issue" })
      assert equal ($run.detector.findings | get line) ["octo-dev/widgets: Dependabot alert 3, high, on lodash"]
    }}
    {name: "detect --kind security: reads the alerts only where some are open, and files each", run: {||
      let options = {
        heads: {$REPO: {alerts: true, open_alerts: 2}, $REPORT_REPO: {alerts: true, open_alerts: 0}}
        alerts: {$REPO: [(alert-row 3 high) (alert-row 4 medium)]}
      }
      let check = run-detect [detect "--check" "--kind" security] $options
      assert equal [$check.exit_code $check.printed.0.open] [0 1]
      assert ($check.calls | any {|call| $call == $"gh api --paginate --slurp repos/($REPO)/dependabot/alerts?state=open&severity=high,critical&per_page=100" })
      assert not ($check.calls | any {|call| $call starts-with $"gh api --paginate --slurp repos/($REPORT_REPO)" })
      let applied = run-detect [detect "--apply" "--kind" security] $options
      assert equal $applied.changes [$"gh issue create -R ($REPO) --title [factory:security] alert 3: lodash --body-file ($applied.state)/bodies/upkeep-security.md"]
      assert ($"($applied.state)/upkeep/security.json" | path exists)
    }}
    {name: "detect: a state file that does not parse is left as it is", run: {||
      let run = run-detect [detect "--check" "--kind" ci-red] ((red-options) | insert detector "{")
      assert equal [$run.exit_code $run.detector] [1 "{"]
      assert str contains $run.stderr "does not parse"
    }}
    {name: "detect: a kind it does not know, or neither or both of --check and --apply, is misuse", run: {||
      assert equal (run-detect [detect "--check" "--kind" dust]).exit_code 2
      assert equal (run-detect [detect]).exit_code 2
      assert equal (run-detect [detect "--kind" ci-red]).exit_code 2
      assert equal (run-detect [detect "--check" "--apply" "--kind" ci-red]).exit_code 2
    }}
  ]
}

# A pin behind in the test repo's tracked mise.toml.
def behind-options []: nothing -> record { {outdated: {$REPO: {node: (outdated-row "22" "24")}}} }

def weekly-cases []: nothing -> list<any> {
  let week = date now | format date "%G-W%V"
  let clone = clone-of $REPO
  [
    {name: "detect --kind pins: a pin behind in a repo that files issues is due, and --apply opens its issue", run: {||
      let check = run-detect [detect "--check" "--kind" pins] (behind-options)
      assert equal $check.exit_code 0 $check.stderr
      assert equal $check.printed [{due: true, open: 1, reported: 0, failed: 0}]
      assert ($check.calls | any {|call| $call == $"mise outdated --bump --json --no-global -C ($clone)" })
      assert ($check.calls | any {|call| $call == $"git -C ($clone) ls-files --error-unmatch mise.toml" })
      assert not ($check.calls | any {|call| $call =~ "octo-dev/cogs|C:/Users/dev/cogs|mise trust" })
      let applied = run-detect [detect "--apply" "--kind" pins] (behind-options)
      assert equal $applied.changes [$"gh issue create -R ($REPO) --title [factory:pins] 1 pins behind, week ($week) --body-file ($applied.state)/bodies/upkeep-pins.md"]
      assert equal ($applied.bodies.0.text | lines | first 5) ["Bump these pins in `mise.toml` and change nothing else." "" "Major: yes" "" "`node 22 -> 24`"]
    }}
    {name: "detect --kind pins: a clone that is not at the default head is skipped with a line", run: {||
      let moved = {call: $"git -C ($clone) rev-parse HEAD", replies: [(reply $"($OTHER_SHA)\n")]}
      let run = run-detect [detect "--check" "--kind" pins] ((behind-options) | insert answers [$moved])
      assert equal [$run.exit_code $run.printed.0.due $run.printed.0.failed] [1 false 0]
      assert equal ($run.detector.findings | get line) [$"pins: skipped, ($clone) is not at main"]
      assert not ($run.calls | any {|call| $call starts-with $"mise outdated --bump --json --no-global -C ($clone)" })
    }}
    {name: "detect --kind pins: a clean clone on the default branch only ahead of its head is read; a dirty or diverged one is skipped", run: {||
      let moved = {call: $"git -C ($clone) rev-parse HEAD", replies: [(reply $"($OTHER_SHA)\n")]}
      let on_main = {call: $"git -C ($clone) symbolic-ref --quiet --short HEAD", replies: [(reply "main\n")]}
      let clean = {call: $"git -C ($clone) status --porcelain --untracked-files=no", replies: [(reply "")]}
      let ahead = {call: $"git -C ($clone) merge-base --is-ancestor ($SHA) HEAD", replies: [(reply "")]}
      let read = run-detect [detect "--check" "--kind" pins] ((behind-options) | insert answers [$moved $on_main $clean $ahead])
      assert equal [$read.exit_code $read.printed.0.due] [0 true] $read.stderr
      assert ($read.calls | any {|call| $call == $"git -C ($clone) merge-base --is-ancestor ($SHA) HEAD" })
      let dirty = {call: $"git -C ($clone) status --porcelain --untracked-files=no", replies: [(reply " M mise.toml\n")]}
      let diverged = {call: $"git -C ($clone) merge-base --is-ancestor ($SHA) HEAD", replies: [(reply "" 1)]}
      let elsewhere = {call: $"git -C ($clone) symbolic-ref --quiet --short HEAD", replies: [(reply "topic\n")]}
      for answers in [[$moved $on_main $dirty $ahead] [$moved $on_main $clean $diverged] [$moved $elsewhere $clean $ahead]] {
        let skipped = run-detect [detect "--check" "--kind" pins] ((behind-options) | insert answers $answers)
        assert equal [$skipped.exit_code $skipped.printed.0.due] [1 false]
        assert equal ($skipped.detector.findings | get line) [$"pins: skipped, ($clone) is not at main"]
      }
    }}
    {name: "detect --kind pins: a mise config this machine does not trust is a line, never a failure or a trust", run: {||
      let refused = {call: $"mise outdated --bump --json --no-global -C ($clone)", replies: [(reply "" 1 ('mise ERROR Config files in C:\Users\dev\widgets\mise.toml are not trusted.' + "\n"))]}
      let run = run-detect [detect "--check" "--kind" pins] {answers: [$refused]}
      assert equal [$run.exit_code $run.printed.0.failed $run.detector.consecutive_errors] [1 0 0]
      assert equal ($run.detector.findings | get line) [$"($REPO): mise config not trusted on this machine"]
      assert not ($run.calls | any {|call| $call =~ "trust" and not ($call starts-with "mise outdated") })
      let failed = {call: $"mise outdated --bump --json --no-global -C ($clone)", replies: [(reply "" 1 "mise ERROR network down\n")]}
      let broken = run-detect [detect "--check" "--kind" pins] {answers: [$failed]}
      assert equal [$broken.exit_code $broken.printed.0.failed $broken.detector.consecutive_errors] [1 1 1]
      assert str contains $broken.detector.last_error "mise outdated failed: mise ERROR network down"
    }}
    {name: "detect --kind pins: a pin in a file git does not track is left out", run: {||
      let untracked = {call: $"git -C ($clone) ls-files --error-unmatch mise.toml", replies: [(reply "" 1 "error: pathspec did not match\n")]}
      let run = run-detect [detect "--check" "--kind" pins] ((behind-options) | insert answers [$untracked])
      assert equal [$run.exit_code $run.printed.0.due] [1 false]
    }}
    {name: "detect --kind pins: github pins are compared with their repo's release, read once per repo", run: {||
      let options = {
        current: {$REPO: {ffmpeg: (current-row "b6.1.1"), ffprobe: (current-row "b6.1.1"), roc: (current-row "0.1.0")}}
        backends: {ffmpeg: "github:eugeneware/ffmpeg-static", ffprobe: "github:eugeneware/ffmpeg-static", roc: "github:roc-lang/roc"}
        releases: {"eugeneware/ffmpeg-static": "b6.1.1", "roc-lang/roc": "v0.2.0"}
      }
      let run = run-detect [detect "--apply" "--kind" pins] $options
      assert equal $run.exit_code 0 $run.stderr
      assert equal ($run.calls | where {|call| $call starts-with "gh release list -R eugeneware/ffmpeg-static" } | length) 1
      assert ($run.calls | any {|call| $call == "gh release list -R roc-lang/roc --limit 1 --exclude-drafts --exclude-pre-releases --json tagName" })
      assert ($run.calls | any {|call| $call == $"mise tool roc --json -C ($clone)" })
      assert equal ($run.bodies.0.text | lines | where {|line| $line starts-with "`" }) ["`roc 0.1.0 -> 0.2.0`"]
      assert equal ($run.bodies.0.text | lines | get 2) "Major: no"
    }}
    {name: "detect: without --kind the weekly set runs pins, routing and the two counts", run: {||
      let run = run-detect [detect "--check"]
      assert equal [$run.exit_code $run.printed] [1 [{due: false, open: 0, reported: 0, failed: 0}]] $run.stderr
      assert ($run.detector.last_run != null)
      assert ($run.routing.last_run != null)
      assert equal $run.detector.counts [
        {repo: $REPO, stale_branches: 0, leftover_worktrees: 0}
        {repo: $REPORT_REPO, stale_branches: 0, leftover_worktrees: 0}
        {repo: $EXCLUDED_REPO, stale_branches: 0, leftover_worktrees: 0}
      ]
      assert ($run.calls | any {|call| $call == "orca worktree list --limit 500 --json" })
      assert not ($run.calls | any {|call| $call starts-with "orca bot item list" })
      assert ($run.calls | any {|call| $call starts-with "orca agent models" })
      let due = run-detect [detect "--check"] (behind-options)
      assert equal [$due.exit_code $due.printed.0.open] [0 1]
    }}
    {name: "detect: the counts take stale branches, and read closed items only while a worktree besides the main one is there", run: {||
      let old = (date now) - 40day | format date "%Y-%m-%dT%H:%M:%SZ"
      let nodes = [main forgotten job] | each {|name| {name: $name, target: {committedDate: $old}, associatedPullRequests: {totalCount: 0}} }
      let worktrees = [
        {id: $"repo-0::($clone)", repoId: repo-0, branch: "refs/heads/main", isMainWorktree: true}
        {id: "repo-0::C:/Users/dev/widgets-job", repoId: repo-0, branch: "refs/heads/job", isMainWorktree: false}
      ]
      let run = run-detect [detect "--check" "--kind" pins] {branches: {$REPO: $nodes}, worktrees: $worktrees}
      assert equal ($run.detector.counts | where repo == $REPO) [{repo: $REPO, stale_branches: 1, leftover_worktrees: 0}]
      assert equal ($run.calls | where {|call| $call starts-with "orca bot item list --bot Pallas --status done,canceled" } | length) 1
      assert ($run.calls | any {|call| $call starts-with "orca bot item list --bot Pallas --limit 100" })
      assert ($run.calls | any {|call| $call starts-with "gh api graphql --paginate --slurp -f owner=octo-dev -f name=widgets -f query=" })
      let cut = {call: "orca worktree list", replies: [(accepted {worktrees: [], truncated: true})]}
      let failed = run-detect [detect "--check" "--kind" pins] {answers: [$cut]}
      assert equal [$failed.exit_code $failed.printed.0.failed $failed.detector.counts?] [1 1 null]
      assert str contains $failed.detector.last_error "worktree list truncated"
    }}
    {name: "detect --kind routing: a trigger is a line on the Orca side, never an issue", run: {||
      let shipped = shipped-snapshot
      let run = run-detect [detect "--apply" "--kind" routing] {snapshot: {aliases: {opus: claude-opus-9-9}}}
      assert equal $run.exit_code 0 $run.stderr
      let key = $"T1:opus=($shipped.aliases.opus)"
      assert equal $run.printed [{repo: "-", kind: routing, key: $key, done: reported, line: $"routing: review due \(($key)\)"}]
      assert equal ($run.routing.findings | get key) [$key]
      assert not ($run.calls | any {|call| $call starts-with "gh " })
      let proof = {"routing-proof.json": {orca: "1.4.300", claude: $shipped.claude, at: "2026-12-01", unproven: []}}
      let stale = run-detect [detect "--check" "--kind" routing] {state_files: $proof}
      assert equal [$stale.exit_code $stale.printed.0.reported] [1 1]
      assert equal ($stale.routing.findings | get key) [$"T6:($shipped.orca)/($shipped.claude)"]
    }}
    {name: "detect --kind routing: pages that give no answer give no line and leave fetched_at unset", run: {||
      let run = run-detect [detect "--check" "--kind" routing] {routing: null}
      assert equal [$run.exit_code $run.printed.0.reported $run.printed.0.failed] [1 0 0] $run.stderr
      assert equal ($run.routing.fetched_at? | default null) null
      let kept = [
        {repo: "-", kind: routing, key: "T3:opus.input=5", line: "routing: review due (T3:opus.input=5)", at: "2026-12-01T09:00:00+00:00"}
        {repo: "-", kind: routing, key: "silent:http://127.0.0.1:9/overview.md:2026-12", line: "silent", at: "2026-12-01T09:00:00+00:00"}
      ]
      let fresh = date now | format date "%Y-%m-%dT%H:%M:%S%:z"
      let again = run-detect [detect "--check" "--kind" routing] {routing: {fetched_at: $fresh, findings: $kept}}
      assert equal $again.routing.findings $kept
      assert equal $again.routing.fetched_at $fresh
    }}
    {name: "detect --kind routing: a Snapshot checked after the pages were read has them read again, and each silent page is timed", run: {||
      let yesterday = (date now) - 1day | format date "%Y-%m-%dT%H:%M:%S%:z"
      let run = run-detect [detect "--check" "--kind" routing] {routing: {fetched_at: $yesterday}}
      assert equal [$run.exit_code $run.printed.0.failed] [1 0] $run.stderr
      assert equal ($run.routing.silent | columns | sort) [model_config models pricing]
      assert equal $run.routing.fetched_at $yesterday
      let fresh = run-detect [detect "--check" "--kind" routing]
      assert equal ($fresh.routing.silent? | default null) null
    }}
    {name: "detect: a pins state file that does not parse fails pins and leaves routing be, held or not", run: {||
      let run = run-detect [detect "--check"] {detector: "{"}
      assert equal [$run.exit_code $run.printed.0.failed $run.detector] [1 1 "{"]
      assert str contains $run.stderr "does not parse"
      assert ($run.routing.last_run != null)
      let held = run-detect [detect "--check"] {detector: "{", hold: true}
      assert equal [$held.exit_code $held.printed $held.detector] [1 [{due: false, reason: held}] "{"]
      assert ($held.routing.last_run != null)
    }}
    {name: "detect: a run whose state cannot be written is a failure", run: {||
      let run = run-detect [detect "--check" "--kind" pins] {detector: {opened: "none"}}
      assert equal [$run.exit_code $run.printed.0.failed] [1 1] $run.stderr
      assert equal $run.detector {opened: "none"}
    }}
    {name: "detect: closed items are not read while every worktree besides a main one belongs to an open job", run: {||
      let comment = {|id, text| {id: $id, at: 1767600000000, kind: commented, actor: {kind: bot, botId: bot-1, chatId: chat-job}, data: {text: $text, answers: null, ask: null}} }
      let page = {
        item: {number: 9, owner: {botId: bot-1}, title: "Mend it", status: in_progress, doneMeans: "", description: "", chat: {id: chat-job}, question: null, wait: null, links: []}
        events: [
          {id: e0, at: 1767600000000, kind: made, actor: {kind: bot, botId: bot-1, chatId: chat-job}, data: {cause: null}}
          (do $comment e1 "FACTORY job repo=octo-dev/widgets issue=none login=octo-dev previous=none kind=change")
          (do $comment e2 "FACTORY dispatch k=1 role=implement row=standard dispatch=ctx_1 task=task_1 worktree=id:repo-0::C:/Users/dev/widgets-job created=yes state=ready lenses=none")
        ]
      }
      let worktrees = [
        {id: $"repo-0::($clone)", repoId: repo-0, branch: "refs/heads/main", isMainWorktree: true}
        {id: "repo-0::C:/Users/dev/widgets-job", repoId: repo-0, branch: "refs/heads/job", isMainWorktree: false}
      ]
      let answers = [
        {call: "orca bot item list --bot Pallas --limit 100", replies: [(accepted {items: [{number: 9}]})]}
        {call: "orca bot item show 9", replies: [(accepted $page)]}
      ]
      let run = run-detect [detect "--check" "--kind" pins] {worktrees: $worktrees, answers: $answers}
      assert equal [$run.exit_code $run.printed.0.failed] [1 0] $run.stderr
      assert ($run.calls | any {|call| $call starts-with "orca bot item show 9" })
      assert not ($run.calls | any {|call| $call starts-with "orca bot item list --bot Pallas --status done,canceled" })
    }}
    {name: "detect --kind pins: a github pin in an untracked file, and a pin in a file with a local change, are left out", run: {||
      let options = {
        current: {$REPO: {roc: (current-row "0.1.0" 'C:\Users\dev\widgets\tools\mise.toml')}}
        backends: {roc: "github:roc-lang/roc"}, releases: {"roc-lang/roc": "v0.2.0"}
      }
      let untracked = {call: $"git -C ($clone) ls-files --error-unmatch tools/mise.toml", replies: [(reply "" 1 "error: pathspec did not match\n")]}
      let run = run-detect [detect "--check" "--kind" pins] ($options | insert answers [$untracked])
      assert equal [$run.exit_code $run.printed.0.due] [1 false]
      assert not ($run.calls | any {|call| $call starts-with "mise tool roc" or $call starts-with "gh release list" })
      let tracked = run-detect [detect "--check" "--kind" pins] $options
      assert equal [$tracked.exit_code $tracked.printed.0.due] [0 true]
      let changed = {call: $"git -C ($clone) status --porcelain -- mise.toml", replies: [(reply " M mise.toml\n")]}
      let edited = run-detect [detect "--check" "--kind" pins] ((behind-options) | insert answers [$changed])
      assert equal [$edited.exit_code $edited.printed.0.due] [1 false]
      assert ($edited.calls | any {|call| $call == $"git -C ($clone) status --porcelain -- mise.toml" })
    }}
    {name: "detect: the weekly set under the owner's hold records both runs and reads nothing", run: {||
      let run = run-detect [detect "--check"] {hold: true}
      assert equal [$run.exit_code $run.printed $run.calls] [1 [{due: false, reason: held}] []]
      assert ([$run.detector.last_run $run.routing.last_run] | all {|time| $time != null })
    }}
  ]
}

const TUESDAY = 2026-01-06T08:30:00+00:00
const MONDAY = 2026-01-12T08:30:00+00:00

# A job's state as `parse-state` gives the fields the digest reads, open and quiet unless
# `changes` says otherwise.
def job-state [item: int, changes: record = {}]: nothing -> record {
  {
    item: $item, repo: $REPO, closed: false, closed_at: null, closed_how: null, created_at: 2026-01-05T09:00:00+00:00
    question: null, asks: [], followups: [], dispatches: [], pr: null
  } | merge $changes
}

# An ask of a job's state, raised at `at`, with the owner's answer or none.
def ask-of [id: string, at: datetime, changes: record = {}]: nothing -> record {
  {id: $id, at: $at, code: merge, answer: null} | merge $changes
}

# What `digest-lines` takes on a quiet Tuesday, changed by `changes`.
def digest-facts [changes: record = {}]: nothing -> record {
  {
    now: $TUESDAY, jobs: [], health: [], findings: [], heads: [{repo: $REPO, head: (head {check_state: SUCCESS})}]
    counts: null, usage: {weekly_hold: false, weekly: 40}, tags: [], path_tags: [docs ui deps ci security]
    lens_extra: {}, fable_point: 2.5
  } | merge $changes
}

# What `digest.json` holds after a digest posted at `at` that showed no hold and no red CI.
def last-digest [at: datetime, changes: record = {}]: nothing -> record {
  {digest_at: (time-text $at), weekly_hold: false, red: []} | merge $changes
}

# When the last digest was posted, in the week of `TUESDAY`.
const LAST_DIGEST = "2026-01-05T08:30:00+00:00"

# A digest's options for the test repo's head red: its checks failed, and so did a job of its run.
def red-head-options [jobs: list<any> = [{name: test, conclusion: failure}]]: nothing -> record {
  {heads: {$REPO: {state: FAILURE}}, runs: {$REPO: [(run-row 7 CI failure 1hr)]}, jobs: {$REPO: {"7": $jobs}}}
}

# Runs `upkeep.nu digest` as `run-detect` does, at `--now` `TUESDAY` unless the arguments give a
# time, after a digest posted at `LAST_DIGEST` unless `state_files` gives another `digest.json`,
# and with `digest-answers` unless `answers` is given.
def run-digest [arguments: list<string>, options: record]: nothing -> record {
  let timed = if "--now" in $arguments { $arguments } else { $arguments ++ ["--now" (time-text $TUESDAY)] }
  let files = {"upkeep/digest.json": {digest_at: $LAST_DIGEST}} | merge ($options.state_files? | default {})
  run-detect $timed ($options | upsert state_files $files | upsert answers ($options.answers? | default (digest-answers)))
}

# What `orca bot item show` prints for an item of the bot's job chat, made at `made` and with
# one bot comment for each of `texts`, a minute apart, and Orca's `links`. `closed_at` closes it as done.
def item-show [number: int, item: record = {}]: nothing -> record {
  let made = $item.made? | default 2026-01-05T09:00:00+00:00
  let milliseconds = {|time| ($time | into int) // 1_000_000 }
  let actor = {kind: bot, botId: bot-1, chatId: chat-job}
  let comments = $item.texts? | default [] | enumerate | each {|entry|
    {
      id: $"e($entry.index + 1)", at: (do $milliseconds ($made + (($entry.index + 1) * 1min))), kind: commented, actor: $actor
      data: {text: $entry.item, answers: null, ask: null}
    }
  }
  let closed_at = $item.closed_at? | default null
  accepted {
    item: {
      number: $number, owner: {botId: bot-1}, title: ($item.title? | default "Mend it")
      status: (if $closed_at != null { "done" } else { "in_progress" }), doneMeans: "", description: "", chat: {id: chat-job}
      question: null, wait: null, links: ($item.links? | default []), createdAt: (do $milliseconds $made)
      closedAt: (if $closed_at != null { do $milliseconds $closed_at })
    }
    events: ([{id: e0, at: (do $milliseconds $made), kind: made, actor: $actor, data: {cause: null}}] ++ $comments)
  }
}

# The answers of a bot whose open items are `open`, each a number with its `item-show` record,
# then the `Factory digest` item, and whose closed items are `closed`, alike.
def digest-answers [open: record = {}, closed: record = {}]: nothing -> list<any> {
  let milliseconds = {|time| ($time | into int) // 1_000_000 }
  let shows = ($open | merge $closed | items {|number, item| {call: $"orca bot item show ($number)", replies: [(item-show ($number | into int) $item)]} })
  let closed_rows = $closed | items {|number, item|
    {number: ($number | into int), closedAt: (do $milliseconds $item.closed_at), updatedAt: (do $milliseconds $item.closed_at)}
  }
  [
    {call: "orca bot item list --bot Pallas --status done,canceled", replies: [(accepted {items: $closed_rows})]}
    {call: "orca bot item list --bot Pallas --limit 100", replies: [(accepted {items: (($open | columns | each {|number| {number: ($number | into int), title: "Mend it"} }) ++ [{number: 4, title: "Factory digest"}])})]}
    {call: "orca bot item show 4", replies: [(item-show 4 {title: "Factory digest"})]}
    ...$shows
    {call: "orca bot item comment 4 ", replies: [(accepted {comment: {id: e900}})]}
  ]
}

def digest-cases []: nothing -> list<any> {
  let merged_job = job-state 7 {
    closed: true, closed_at: ($TUESDAY - 2hr), closed_how: merged, pr: {url: "https://github.com/octo-dev/widgets/pull/31"}
  }
  let waiting_job = job-state 8 {question: e5, asks: [(ask-of e5 ($TUESDAY - 3hr))]}
  [
    {name: "digest-lines: a day with a merge and a waiting ask names both and is a change", run: {||
      let digest = digest-lines (digest-facts {jobs: [$merged_job $waiting_job]}) (last-digest ($TUESDAY - 1day))
      assert equal $digest.lines [
        "Merged: https://github.com/octo-dev/widgets/pull/31." "In flight: item 8 (octo-dev/widgets)."
        "Waiting on you: item 8, merge, for 3 hours."
      ]
      assert equal $digest.changes ["a job closed" "an ask raised"]
      assert equal $digest.keep {weekly_hold: false, red: []}
    }}
    {name: "digest-lines: a quiet day changes nothing, and an answered ask waits for no one", run: {||
      let answered = $waiting_job | update question null | update asks [(ask-of e5 ($TUESDAY - 3hr) {answer: {text: Yes}})]
      let digest = digest-lines (digest-facts {jobs: [$merged_job $answered]}) (last-digest ($TUESDAY - 1hr))
      assert equal $digest.lines ["In flight: item 8 (octo-dev/widgets)."]
      assert equal $digest.changes []
      assert equal (digest-lines (digest-facts) (last-digest ($TUESDAY - 1day))).lines ["In flight: none."]
    }}
    {name: "digest-lines: a job closed another way is a change and no merge line", run: {||
      let answered = $merged_job | update closed_how answered | update pr null
      let digest = digest-lines (digest-facts {jobs: [$answered]}) (last-digest ($TUESDAY - 1day))
      assert equal [$digest.lines $digest.changes] [["In flight: none."] ["a job closed"]]
    }}
    {name: "digest-lines: a health file not raised for over a day is a line, and a change only once", run: {||
      let health = [{code: orphaned, at: (time-text ($TUESDAY - 25hr)), asked: false} {code: health, at: (time-text ($TUESDAY - 2hr)), asked: false}]
      let digest = digest-lines (digest-facts {health: $health}) (last-digest ($TUESDAY - 2hr))
      assert equal $digest.lines ["In flight: none." "Factory health: 1 waiting, not raised for over a day."]
      assert equal $digest.changes ["a health file not raised for a day"]
      let later = digest-lines (digest-facts {health: $health}) (last-digest ($TUESDAY - 30min))
      assert equal [$later.changes ($later.lines | last)] [[] "Factory health: 1 waiting, not raised for over a day."]
      let asked = $health | update asked true
      assert equal (digest-lines (digest-facts {health: $asked}) (last-digest ($TUESDAY - 2hr))).lines ["In flight: none."]
      let fresh = [{code: orphaned, at: (time-text ($TUESDAY - 23hr)), asked: false}]
      assert equal (digest-lines (digest-facts {health: $fresh}) (last-digest ($TUESDAY - 2hr))).changes []
    }}
    {name: "digest-lines: new findings by repo, then the routing ones; an old finding is no line", run: {||
      let findings = [
        {repo: "-", kind: routing, key: "T7:2026-01-01", line: "routing: review due (T7:2026-01-01)", at: (time-text ($TUESDAY - 1hr))}
        {repo: $REPO, kind: pins, key: "release:roc:none", line: "octo-dev/widgets: pin roc has no release", at: (time-text ($TUESDAY - 1hr))}
        {repo: $REPORT_REPO, kind: ci-red, key: "unchecked:0123", line: "octo-dev/gadgets: ran no check", at: (time-text ($TUESDAY - 1hr))}
        {repo: $REPO, kind: security, key: "3", line: "octo-dev/widgets: alert 3", at: (time-text ($TUESDAY - 3day))}
      ]
      let digest = digest-lines (digest-facts {findings: $findings}) (last-digest ($TUESDAY - 1day))
      assert equal ($digest.lines | skip 1) [
        "octo-dev/gadgets: ran no check" "octo-dev/widgets: pin roc has no release" "routing: review due (T7:2026-01-01)"
      ]
      assert equal $digest.changes ["a new finding"]
    }}
    {name: "digest-lines: red CI is a line, and turning red or green is a change; an unread head keeps its color", run: {||
      let red = digest-facts {heads: [
        {repo: $REPO, head: (head {check_state: FAILURE}), red: true} {repo: $REPORT_REPO, head: (head {check_state: ERROR}), red: true}
        {repo: $EXCLUDED_REPO, head: (head {check_state: FAILURE}), red: false}
      ]}
      let digest = digest-lines $red (last-digest ($TUESDAY - 1day))
      assert equal ($digest.lines | skip 1) ["CI red: octo-dev/widgets at 0123456789ab." "CI red: octo-dev/gadgets at 0123456789ab."]
      assert equal [$digest.changes $digest.keep.red] [["CI turned red or green"] [$REPORT_REPO $REPO]]
      let still = digest-lines $red (last-digest ($TUESDAY - 1day) {red: [$REPO $REPORT_REPO]})
      assert equal $still.changes []
      let green = digest-lines (digest-facts) (last-digest ($TUESDAY - 1day) {red: [$REPO]})
      assert equal [$green.changes $green.keep.red] [["CI turned red or green"] []]
      let unread = digest-lines (digest-facts {heads: [{repo: $REPO, head: null}]}) (last-digest ($TUESDAY - 1day) {red: [$REPO]})
      assert equal [$unread.changes $unread.keep.red ($unread.lines | last)] [[] [$REPO] "CI not read: octo-dev/widgets."]
    }}
    {name: "digest-lines: the two counts are a line for a repo with any", run: {||
      let counts = [
        {repo: $REPO, stale_branches: 2, leftover_worktrees: 0} {repo: $REPORT_REPO, stale_branches: 0, leftover_worktrees: 0}
        {repo: $EXCLUDED_REPO, stale_branches: null, leftover_worktrees: 1}
      ]
      assert equal ((digest-lines (digest-facts {counts: $counts}) (last-digest ($TUESDAY - 1day))).lines | skip 1) [
        "octo-dev/widgets: 2 stale branches, 0 leftover worktrees." "octo-dev/sprockets: unread stale branches, 1 leftover worktrees."
      ]
    }}
    {name: "digest-lines: the weekly hold adds its line, and its start and its end are each a change", run: {||
      let held = digest-facts {usage: {weekly_hold: true, weekly: 98}}
      let started = digest-lines $held (last-digest ($TUESDAY - 1day))
      assert equal [($started.lines | last) $started.changes $started.keep.weekly_hold] [
        "Weekly limit at 98%: no new job starts until it drops." ["the weekly hold began or ended"] true
      ]
      assert equal (digest-lines $held (last-digest ($TUESDAY - 1day) {weekly_hold: true})).changes []
      let ended = digest-lines (digest-facts) (last-digest ($TUESDAY - 1day) {weekly_hold: true})
      assert equal [$ended.lines $ended.changes] [["In flight: none."] ["the weekly hold began or ended"]]
    }}
    {name: "digest-lines: the first digest of a week adds the week's flow, the lenses, and one matched and one unmatched tag", run: {||
      let window = $MONDAY - 7day
      let merged = job-state 7 {
        closed: true, closed_at: ($MONDAY - 1day), closed_how: merged, created_at: ($MONDAY - 3day)
        asks: [(ask-of e9 ($MONDAY - 3day + 5hr) {answer: {text: Yes}})]
        followups: [{kind: fix, to: implement, at: ($MONDAY - 2day)}]
        dispatches: [{role: review, lenses: "docs,verify", dropped: ui, at: ($MONDAY - 2day)}]
      }
      let inside = job-state 5 {closed: true, closed_at: ($window + 1min), closed_how: answered}
      let outside = job-state 6 {
        closed: true, closed_at: ($window - 1min), closed_how: merged, asks: [(ask-of e2 ($window - 1min))]
        followups: [{kind: fix, to: implement, at: ($window - 2min)}]
        dispatches: [{role: review, lenses: security, dropped: none, at: ($window - 1min)}]
      }
      let reviews = [
        {repo: $REPO, at: ($MONDAY - 2day), matched: [docs], extra: [schema]}
        {repo: $REPORT_REPO, at: ($window - 1min), matched: [ui], extra: [cli]}
      ]
      let facts = digest-facts {
        now: $MONDAY, jobs: [$merged $inside $outside (job-state 8 {asks: [(ask-of e3 ($window + 1min) {code: dod})]})], tags: $reviews
        path_tags: [docs ui], lens_extra: {$REPO: [schema api], $REPORT_REPO: [cli]}
      }
      let digest = digest-lines $facts (last-digest ($MONDAY - 3day))
      assert equal $digest.lines [
        "Merged: item 7." "In flight: item 8 (octo-dev/widgets)."
        "This week: 2 jobs closed, 1 merged, median 5.0 hours to the merge ask, 1 fix rounds, 2 asks raised."
        "Lenses run: docs 1, verify 1; dropped: ui 1."
        "No review this week named: ui, octo-dev/widgets api."
      ]
      assert ("the first digest of the week" in $digest.changes)
      let again = digest-lines $facts (last-digest ($MONDAY - 1hr))
      assert equal [$again.changes ($again.lines | length)] [[] 1]
    }}
    {name: "digest-lines: a week with no review lists no tag, and no lens line when no lens ran or dropped", run: {||
      let bare = job-state 7 {dispatches: [{role: review, lenses: none, dropped: none, at: ($MONDAY - 1day)}]}
      let facts = digest-facts {now: $MONDAY, fable_point: null, jobs: [$bare], tags: [{repo: $REPO, at: ($MONDAY - 9day), matched: [], extra: []}]}
      assert equal ((digest-lines $facts (last-digest ($MONDAY - 3day))).lines | skip 1) [
        "This week: 0 jobs closed, 0 merged, no merge ask, 0 fix rounds, 0 asks raised."
      ]
      assert equal ((digest-lines (digest-facts) (last-digest ($TUESDAY - 1day))).lines | length) 1
    }}
    {name: "week-start and is-week-first: the ISO week starts on Monday at midnight in the time's own offset", run: {||
      assert equal (week-start $MONDAY) 2026-01-12T00:00:00+00:00
      assert equal (week-start 2026-01-11T23:00:00+00:00) 2026-01-05T00:00:00+00:00
      assert equal (week-start 2026-01-12T01:00:00+05:00) 2026-01-12T00:00:00+05:00
      assert (is-week-first null $TUESDAY)
      assert (is-week-first (2026-01-05T00:00:00+00:00 - 1sec) $TUESDAY)
      assert not (is-week-first 2026-01-05T00:00:00+00:00 $TUESDAY)
      let wednesday = digest-lines (digest-facts {now: 2026-01-14T08:30:00+00:00}) (last-digest 2026-01-09T08:30:00+00:00)
      assert equal $wednesday.changes ["the first digest of the week"]
      assert (($wednesday.lines | get 1) starts-with "This week: ")
    }}
    {name: "digest-lines: a weekly reading gone stale with no reset time keeps the hold the last digest showed", run: {||
      let stale = digest-facts {usage: {weekly_hold: false, weekly: 98, is_known: false}}
      let kept = digest-lines $stale (last-digest ($TUESDAY - 1day) {weekly_hold: true})
      assert equal [$kept.changes $kept.keep.weekly_hold ($kept.lines | last)] [
        [] true "Weekly limit at 98%: no new job starts until it drops."
      ]
      let unheld = digest-lines $stale (last-digest ($TUESDAY - 1day))
      assert equal [$unheld.changes $unheld.keep.weekly_hold $unheld.lines] [[] false ["In flight: none."]]
    }}
    {name: "item-record and parse-state: an item's creation and close times, and the newer of two FACTORY closed comments", run: {||
      let page = item-show 7 {closed_at: ($TUESDAY - 1hr), texts: [
        "FACTORY job repo=octo-dev/widgets issue=none login=octo-dev previous=none kind=change"
        "FACTORY closed how=abandoned" "FACTORY closed how=merged"
      ]} | get stdout | from json | get result
      let item = item-record [$page]
      assert equal [$item.created_at $item.closed_at] [2026-01-05T09:00:00+00:00 ($TUESDAY - 1hr)]
      let state = parse-state $item
      assert equal [$state.created_at $state.closed_at $state.closed_how] [2026-01-05T09:00:00+00:00 ($TUESDAY - 1hr) merged]
      let open = item-record [(item-show 8 | get stdout | from json | get result)]
      assert equal [$open.closed_at (parse-state $open).closed_how] [null null]
    }}
    {name: "policy-for: a repo's policy holds no rates", run: {||
      let policy = policy-for ($env.SHIPPED_POLICY | merge {rates: {fable_point: 2.5}, repos: {$REPO: {}}}) $REPO {login: "octo-dev", path: null, os: "windows"}
      assert ("rates" not-in ($policy | columns))
    }}
    {name: "digest: posts one comment on the Factory digest item, listed after a job, naming only a merged job", run: {||
      let closed = {"7": {closed_at: ($TUESDAY - 1hr), texts: [
        "FACTORY job repo=octo-dev/widgets issue=none login=octo-dev previous=none kind=change"
        "FACTORY pr url=https://github.com/octo-dev/widgets/pull/31 number=31 branch=fix base=main"
        "FACTORY closed how=merged"
      ]}, "8": {closed_at: ($TUESDAY - 2hr), texts: [
        "FACTORY job repo=octo-dev/widgets issue=none login=octo-dev previous=none kind=change"
        "FACTORY pr url=https://github.com/octo-dev/widgets/pull/32 number=32 branch=other base=main"
        "FACTORY closed how=abandoned"
      ]}}
      let open = {"9": {texts: ["FACTORY job repo=octo-dev/widgets issue=none login=octo-dev previous=none kind=change"]}}
      let run = run-digest [digest] {answers: (digest-answers $open $closed)}
      assert equal [$run.exit_code $run.printed] [0 [{posted: true, item: 4, lines: 2}]] $run.stderr
      let comments = $run.calls | where {|call| $call starts-with "orca bot item comment" }
      assert equal $comments [$"orca bot item comment 4 --text-file ($run.state)/bodies/digest.md --json"]
      assert equal (open --raw $"($run.state)/bodies/digest.md") "Merged: https://github.com/octo-dev/widgets/pull/31.\nIn flight: item 9 (octo-dev/widgets)."
      let kept = open $"($run.state)/upkeep/digest.json"
      assert equal [$kept.consecutive_errors $kept.weekly_hold $kept.red $kept.digest_at] [0 false [] (time-text $TUESDAY)]
    }}
    {name: "digest: a text that is too long for the item is cut, and says so", run: {||
      let url = $"https://github.com/octo-dev/widgets/pull/31#("" | fill --width 8100 --character a)"
      let closed = {"7": {closed_at: ($TUESDAY - 1hr), texts: [
        "FACTORY job repo=octo-dev/widgets issue=none login=octo-dev previous=none kind=change"
        $"FACTORY pr url=($url) number=31 branch=fix base=main"
        "FACTORY closed how=merged"
      ]}}
      let run = run-digest [digest] {answers: (digest-answers {} $closed)}
      assert equal [$run.exit_code ($run.printed | get posted)] [0 [true]] $run.stderr
      let text = open --raw $"($run.state)/bodies/digest.md"
      assert (($text | str length) <= 8000) $"($text | str length)"
      assert ($text ends-with "\n\n**Cut here: this is too long for the item.**") ($text | str substring (-200)..)
    }}
    {name: "digest: a text that is too long for one comment goes out as several, each line whole", run: {||
      let url = {|number, mark| $"https://github.com/octo-dev/widgets/pull/($number)#('' | fill --width 5000 --character $mark)" }
      let job = {|number, mark| {closed_at: ($TUESDAY - 1hr), texts: [
        "FACTORY job repo=octo-dev/widgets issue=none login=octo-dev previous=none kind=change"
        $"FACTORY pr url=(do $url $number $mark) number=($number) branch=fix base=main"
        "FACTORY closed how=merged"
      ]} }
      let run = run-digest [digest] {answers: (digest-answers {} {"7": (do $job 31 a), "8": (do $job 32 b)})}
      assert equal [$run.exit_code ($run.printed | get posted)] [0 [true]] $run.stderr
      let files = [$"($run.state)/bodies/digest.md" $"($run.state)/bodies/digest-2.md"]
      assert equal ($run.calls | where $it starts-with "orca bot item comment 4 ") ($files | each {|file| $"orca bot item comment 4 --text-file ($file) --json" })
      assert equal ($files | each {|file| open --raw $file }) [$"Merged: (do $url 31 a)." $"Merged: (do $url 32 b).\nIn flight: none."]

      let dry = run-digest [digest "--dry-run"] {answers: (digest-answers {} {"7": (do $job 31 a), "8": (do $job 32 b)})}
      let announced = $dry.stderr | lines | where $it starts-with "Would run: " | where $it =~ '"comment","4"'
      assert equal ($announced | each {|line| $line | parse --regex 'bodies/(?<name>[a-z0-9-]+\.md)"' | get name.0 }) [digest.md digest-2.md] $dry.stderr
      assert not ($"($dry.state)/bodies/digest.md" | path exists)
    }}
    {name: "digest: a consult is in flight or closed like any job, and merges nothing", run: {||
      let consult = "FACTORY job repo=octo-dev/widgets issue=none login=octo-dev previous=none kind=consult"
      let closed = {"7": {closed_at: ($MONDAY - 1day), texts: [$consult "FACTORY closed how=answered"]}}
      let last = {"upkeep/digest.json": {digest_at: (time-text ($MONDAY - 3day))}}
      let run = run-digest [digest "--dry-run" "--now" (time-text $MONDAY)] {
        answers: (digest-answers {"9": {texts: [$consult]}} $closed), state_files: $last
      }
      assert equal ($run.printed.0.lines | first 2) [
        "In flight: item 9 (octo-dev/widgets)." "This week: 1 jobs closed, 0 merged, no merge ask, 0 fix rounds, 0 asks raised."
      ] $run.stderr
    }}
    {name: "digest: without --now, digest_at is taken after the reads", run: {||
      let run = run-detect [digest] {answers: (digest-answers)}
      assert equal $run.exit_code 0 $run.stderr
      let kept = open $"($run.state)/upkeep/digest.json"
      assert (($kept.digest_at | into datetime) >= ($kept.last_run | into datetime))
      assert ((date now) - ($kept.digest_at | into datetime) < 5min)
    }}
    {name: "digest: a digest last posted over a week ago reads every job closed since then", run: {||
      let closed = {"7": {closed_at: ($TUESDAY - 9day), texts: [
        "FACTORY job repo=octo-dev/widgets issue=none login=octo-dev previous=none kind=change"
        "FACTORY pr url=https://github.com/octo-dev/widgets/pull/31 number=31 branch=fix base=main"
        "FACTORY closed how=merged"
      ]}}
      let last = {"upkeep/digest.json": {digest_at: (time-text ($TUESDAY - 10day))}}
      let run = run-digest [digest "--dry-run"] {answers: (digest-answers {} $closed), state_files: $last}
      assert equal ($run.printed.0.lines | first 3) [
        "Merged: https://github.com/octo-dev/widgets/pull/31." "In flight: none."
        "This week: 0 jobs closed, 0 merged, no merge ask, 0 fix rounds, 0 asks raised."
      ] $run.stderr
    }}
    {name: "digest: the first digest of a week counts the jobs closed in the 7 days before it, also before the last digest", run: {||
      let closed = {"7": {closed_at: ($MONDAY - 5day), texts: [
        "FACTORY job repo=octo-dev/widgets issue=none login=octo-dev previous=none kind=change" "FACTORY closed how=merged"
      ]}}
      let last = {"upkeep/digest.json": {digest_at: (time-text ($MONDAY - 3day))}}
      let run = run-digest [digest "--dry-run" "--now" (time-text $MONDAY)] {answers: (digest-answers {} $closed), state_files: $last}
      assert equal ($run.printed.0.lines | first 2) [
        "In flight: none." "This week: 1 jobs closed, 1 merged, no merge ask, 0 fix rounds, 0 asks raised."
      ] $run.stderr
    }}
    {name: "digest: with no Factory digest item, a recorded failure and no comment", run: {||
      let answers = [{call: "orca bot item list --bot Pallas --limit 100", replies: [(accepted {items: []})]}]
      let last = {digest_at: "2026-01-05T08:30:00+00:00", consecutive_errors: 1}
      let run = run-digest [digest] {answers: $answers, state_files: {"upkeep/digest.json": $last}}
      assert equal [$run.exit_code $run.printed] [1 [{posted: false, reason: "no open item is titled Factory digest"}]]
      assert not ($run.calls | any {|call| $call starts-with "orca bot item comment" })
      let kept = open $"($run.state)/upkeep/digest.json"
      assert equal [$kept.digest_at $kept.consecutive_errors $kept.last_error] ["2026-01-05T08:30:00+00:00" 2 "digest: no open item is titled Factory digest"]
    }}
    {name: "digest: a comment Orca refuses posts nothing and moves no digest_at", run: {||
      let refused = [{call: "orca bot item comment 4 ", replies: [(declined not_allowed)]}]
      let run = run-digest [digest] {answers: ($refused ++ (digest-answers))}
      assert equal [$run.exit_code $run.printed.0.posted] [1 false]
      let kept = open $"($run.state)/upkeep/digest.json"
      assert equal [$kept.digest_at $kept.consecutive_errors] [$LAST_DIGEST 1]
      assert ($kept.last_error | str contains "not_allowed")
    }}
    {name: "digest: a health file not raised for over a day is the Factory health line", run: {||
      let health = {"health/orphaned-9.json": {code: orphaned, item: 9, at: (time-text ($TUESDAY - 25hr)), asked: false}}
      let run = run-digest [digest "--dry-run"] {state_files: $health}
      assert equal $run.printed.0.lines ["In flight: none." "Factory health: 1 waiting, not raised for over a day."] $run.stderr
    }}
    {name: "digest: a health or tags file that does not parse, and an unread head, are failures beside a whole digest", run: {||
      let files = {"health/broken.json": "{", "tags/broken.json": "["}
      let unread = [{call: 'gh api graphql -f query=query { repository(owner: "octo-dev", name: "widgets")', replies: [(reply "" 1 "HTTP 502\n")]}]
      let run = run-digest [digest] {answers: ($unread ++ (digest-answers)), state_files: $files}
      assert equal [$run.exit_code $run.printed] [0 [{posted: true, item: 4, lines: 2}]] $run.stderr
      assert equal (open --raw $"($run.state)/bodies/digest.md") "In flight: none.\nCI not read: octo-dev/widgets."
      for part in ["health/broken.json does not parse" "tags/broken.json does not parse" "octo-dev/widgets: the default head could not be read"] {
        assert str contains $run.stderr $part
      }
      let kept = open $"($run.state)/upkeep/digest.json"
      assert equal [$kept.consecutive_errors $kept.digest_at] [1 (time-text $TUESDAY)]
    }}
    {name: "digest --dry-run: prints the lines and posts and writes nothing", run: {||
      let run = run-digest [digest "--dry-run"] {}
      assert equal [$run.exit_code $run.printed] [0 [{posted: false, item: 4, lines: ["In flight: none."], dry_run: true}]]
      assert not ($run.calls | any {|call| $call starts-with "orca bot item comment" })
      assert ($run.stderr | str contains '"bot","item","comment","4","--text-file"')
      assert equal (open $"($run.state)/upkeep/digest.json") {digest_at: $LAST_DIGEST}
      assert not ($"($run.state)/bodies/digest.md" | path exists)
    }}
    {name: "digest --check: due on a change and again until a digest is posted, not due on a quiet day, held under the owner's hold", run: {||
      let quiet = run-digest [digest "--check"] {}
      assert equal [$quiet.exit_code $quiet.printed.0.due $quiet.printed.0.changes] [1 false []] $quiet.stderr
      assert equal (open $"($quiet.state)/upkeep/digest.json").last_run (time-text $TUESDAY)
      let counted = {"upkeep/digest.json": {digest_at: $LAST_DIGEST, consecutive_errors: 2}}
      let red = run-digest [digest "--check"] ((red-head-options) | insert state_files $counted)
      assert equal [$red.exit_code $red.printed.0.changes] [0 ["CI turned red or green"]]
      let after = open $"($red.state)/upkeep/digest.json"
      assert equal [$after.consecutive_errors $after.red] [2 []]
      let again = run-digest [digest "--check"] ((red-head-options) | insert state_files {"upkeep/digest.json": $after})
      assert equal [$again.exit_code $again.printed.0.changes] [0 ["CI turned red or green"]]
      let calm = run-digest [digest "--check"] {state_files: $counted}
      assert equal [$calm.exit_code (open $"($calm.state)/upkeep/digest.json").consecutive_errors] [1 0]
      let held = run-digest [digest "--check"] {hold: true}
      assert equal [$held.exit_code $held.printed $held.calls] [1 [{due: false, reason: held}] []]
      assert equal (open $"($held.state)/upkeep/digest.json").last_run (time-text $TUESDAY)
      let posting = run-digest [digest] {hold: true}
      assert equal [$posting.exit_code $posting.printed $posting.calls] [1 [{posted: false, reason: held}] []]
    }}
    {name: "digest: a head whose checks failed only through cancelled or skipped jobs is not red, as for the ci-red detector", run: {||
      let quiet = [{name: test, conclusion: cancelled} {name: lint, conclusion: skipped}]
      let dry = run-digest [digest "--dry-run"] (red-head-options $quiet)
      assert equal $dry.exit_code 0 $dry.stderr
      assert not ($dry.printed.0.lines | any {|line| $line starts-with "CI red" }) ($dry.printed.0.lines | str join (char nl))
      assert ($dry.calls | any {|call| $call starts-with $"gh run view 7 -R ($REPO)" })
      let check = run-digest [digest "--check"] (red-head-options $quiet)
      assert equal [$check.exit_code $check.printed.0.due] [1 false]
      let red = run-digest [digest "--dry-run"] (red-head-options)
      assert ("CI red: octo-dev/widgets at 0123456789ab." in $red.printed.0.lines) $red.stderr
      let green = run-digest [digest "--dry-run"] {}
      assert not ($green.calls | any {|call| $call starts-with "gh run " })
    }}
    {name: "digest: a failed check outside GitHub Actions is red whatever the runs say; a failed Actions check is left to the runs", run: {||
      let status = {__typename: StatusContext, context: "ci/external", state: FAILURE}
      let other_app = {__typename: CheckRun, name: "lint-bot", conclusion: FAILURE, checkSuite: {app: {slug: "lint-bot"}}}
      let actions = {__typename: CheckRun, name: test, conclusion: FAILURE, checkSuite: {app: {slug: "github-actions"}}}
      let quiet = [{name: test, conclusion: cancelled}]
      for contexts in [[$status] [$other_app]] {
        let run = run-digest [digest "--dry-run"] (red-head-options $quiet | update heads {|options| {$REPO: {state: FAILURE, contexts: $contexts}} })
        assert ("CI red: octo-dev/widgets at 0123456789ab." in $run.printed.0.lines) ($run.printed.0.lines | str join (char nl))
        assert not ($run.calls | any {|call| $call starts-with "gh run " })
      }
      let passed = {__typename: StatusContext, context: "ci/external", state: SUCCESS}
      let left = run-digest [digest "--dry-run"] (red-head-options $quiet | update heads {|options| {$REPO: {state: FAILURE, contexts: [$actions $passed]}} })
      assert not ($left.printed.0.lines | any {|line| $line starts-with "CI red" }) ($left.printed.0.lines | str join (char nl))
    }}
    {name: "digest: a head whose runs cannot be read is not read, and keeps the color the last digest showed", run: {||
      let failing = {call: $"gh run list -R ($REPO) ", replies: [(reply "" 1 "HTTP 502")]}
      let options = red-head-options | insert answers ([$failing] ++ (digest-answers)) | insert state_files {"upkeep/digest.json": {digest_at: $LAST_DIGEST, red: [$REPO]}}
      let run = run-digest [digest "--dry-run"] $options
      assert ("CI not read: octo-dev/widgets." in $run.printed.0.lines) ($run.printed.0.lines | str join (char nl))
      assert not ($run.printed.0.lines | any {|line| $line starts-with "CI red" })
      assert ($run.stderr has "digest: octo-dev/widgets: the default head could not be read") $run.stderr
    }}
    {name: "digest: once a digest has shown red CI or the weekly hold, the next check is not due for it", run: {||
      let usage = usage-file {weekly: [[($TUESDAY - 10min) 98 ($TUESDAY + 1day)]], fable: []}
      for options in [(red-head-options) {usage: $usage}] {
        let posted = run-digest [digest] $options
        assert equal [$posted.exit_code $posted.printed.0.posted] [0 true] $posted.stderr
        let kept = open $"($posted.state)/upkeep/digest.json"
        let check = run-digest [digest "--check"] ($options | insert state_files {"upkeep/digest.json": $kept})
        assert equal [$check.exit_code $check.printed.0.due] [1 false] ($options | to nuon)
      }
    }}
    {name: "digest --check: the weekly hold beginning is a change", run: {||
      let usage = usage-file {weekly: [[($TUESDAY - 10min) 98 ($TUESDAY + 1day)]], fable: []}
      let run = run-digest [digest "--check"] {usage: $usage}
      assert equal [$run.exit_code $run.printed.0.changes] [0 ["the weekly hold began or ended"]]
    }}
    {name: "digest: a weekly reading with no reset time gone stale keeps the hold the last digest showed", run: {||
      let usage = usage-file {weekly: [[($TUESDAY - 3hr) 98 null]], fable: []}
      let held = {"upkeep/digest.json": {digest_at: $LAST_DIGEST, weekly_hold: true}}
      let check = run-digest [digest "--check"] {usage: $usage, state_files: $held}
      assert equal [$check.exit_code $check.printed.0.due] [1 false]
      let shown = run-digest [digest "--dry-run"] {usage: $usage, state_files: $held}
      assert equal ($shown.printed.0.lines | last) "Weekly limit at 98%: no new job starts until it drops."
    }}
    {name: "digest: the first digest of a week with no fable_point reads no rate, and with one shows no Fable line", run: {||
      let monday = [digest "--dry-run" "--now" (time-text $MONDAY)]
      let run = run-digest $monday {}
      assert ("Routing-fit: Fable flag: no rate." in $run.printed.0.lines) $run.stderr
      let rated = run-digest $monday {rates: {fable_point: 3.5}}
      assert not ($rated.printed.0.lines | any {|line| $line =~ "Fable flag" })
      let check = run-digest [digest "--check" "--now" (time-text $MONDAY)] {}
      assert equal [$check.exit_code $check.printed.0.changes] [0 ["the first digest of the week"]]
      assert not ($"($check.state)/routing-fit" | path exists)
    }}
    {name: "digest: the counts of the pins file and a repo's lens_extra reach the digest", run: {||
      let lens = {schema: {paths: ["schema/**"], doc: "docs/schema.md"}}
      let rows = {$REPO: {maintenance: issues, lens_extra: $lens}, $REPORT_REPO: {}, $EXCLUDED_REPO: {landing: excluded, maintenance: issues}}
      let files = {
        "upkeep/pins.json": {counts: [{repo: $REPO, stale_branches: 2, leftover_worktrees: 1}]}
        "tags/12.json": {repo: $REPO, reviews: [{at: (time-text ($MONDAY - 1day)), matched: [docs], extra: []}]}
      }
      let run = run-digest [digest "--dry-run" "--now" (time-text $MONDAY)] {rows: $rows, state_files: $files}
      let lines = $run.printed.0.lines
      assert ("octo-dev/widgets: 2 stale branches, 1 leftover worktrees." in $lines) $run.stderr
      assert equal ($lines | last) "No review this week named: ui, deps, ci, security, octo-dev/widgets schema."
    }}
    {name: "digest: a detector file that does not parse is a failure that leaves the digest whole", run: {||
      let run = run-digest [digest] {state_files: {"upkeep/pins.json": [1 2]}}
      assert equal [$run.exit_code $run.printed.0.posted] [0 true] $run.stderr
      let kept = open $"($run.state)/upkeep/digest.json"
      assert equal [$kept.consecutive_errors $kept.digest_at] [1 (time-text $TUESDAY)]
      assert ($kept.last_error | str contains "pins.json")
    }}
    {name: "digest: --now that is not a time, or later than the clock without --dry-run, is misuse", run: {||
      let soon = run-detect [digest "--now" "soon"] {}
      assert equal [$soon.exit_code $soon.calls] [2 []]
      let later = time-text ((date now) + 1day)
      for arguments in [[digest "--now" $later] [digest "--check" "--now" $later]] {
        let run = run-detect $arguments {}
        assert equal [$run.exit_code $run.calls ($"($run.state)/upkeep/digest.json" | path exists)] [2 [] false]
        assert str contains $run.stdout "later than the clock"
      }
      let tried = run-detect [digest "--dry-run" "--now" $later] {answers: (digest-answers)}
      assert equal [$tried.exit_code $tried.printed.0.dry_run] [0 true] $tried.stderr
    }}
    {name: "digest: the first digest of a week removes the kept reports of items closed over 90 days ago, and no others", run: {||
      let long_ago = $TUESDAY - 91day
      let unreadable = {call: "orca bot item show 14", replies: [(reply "" 1 "orca: no such item\n")]}
      let another = {call: "orca bot item show 18", replies: [(item-show 11 {closed_at: $long_ago})]}
      let options = {
        answers: ([$unreadable $another] ++ (digest-answers {"13": {}} {
          "11": {closed_at: $long_ago}, "12": {closed_at: ($TUESDAY - 89day)}, "15": {closed_at: $long_ago}, "17": {closed_at: $long_ago}
        }))
        state_files: {"upkeep/digest.json": {}}, state_text: {"reports/16": "A file."}
        kept_reports: {
          "11": $long_ago, "12": $long_ago, "13": $long_ago, "14": $long_ago, "015": $long_ago, "15-old": $long_ago, "17": ($TUESDAY - 89day), "18": $long_ago
        }
      }
      let kept = {|run| ls $"($run.state)/reports" | get name | path basename | sort }
      let all = ["015" "11" "12" "13" "14" "15-old" "16" "17" "18"]
      let run = run-digest [digest] $options
      assert equal [$run.exit_code $run.printed.0.posted] [0 true] $run.stderr
      assert equal (do $kept $run) ($all | where $it != "11")
      assert str contains $run.stderr "The reports of item 14 were kept: "
      assert not ("orca bot item show 17 --json" in $run.calls) ($run.calls | str join "\n")
      let tried = run-digest [digest "--dry-run"] $options
      assert equal (do $kept $tried) $all
      assert equal ($tried.stderr | lines | where {|line| $line starts-with "Would remove" }) [$"Would remove ($tried.state)/reports/11."]
      let checked = run-digest [digest "--check"] $options
      assert equal (do $kept $checked) $all
      let later = run-digest [digest] ($options | reject state_files)
      assert equal [$later.exit_code (do $kept $later)] [0 $all] $later.stderr
    }}
  ]
}

# Prices of the routing-fit cases, in dollars per million tokens, made up for the tests.
const FIT_PRICES = {
  opus: {input: 5, cache_write_5m: 6, cache_write_1h: 10, cache_read: 0.5, output: 25}
  sonnet: {input: 3, cache_write_5m: 4, cache_write_1h: 6, cache_read: 0.3, output: 15}
  fable: {input: 10, cache_write_5m: 12, cache_write_1h: 20, cache_read: 1, output: 50}
  haiku: {input: 1, cache_write_5m: 1, cache_write_1h: 2, cache_read: 0.1, output: 5}
  haiku_long: {input: 2, cache_write_5m: 2, cache_write_1h: 4, cache_read: 0.2, output: 10}
}
const FIT_ALIASES = {opus: claude-opus-test, sonnet: claude-sonnet-test, fable: claude-fable-test, haiku: claude-haiku-test}
const FIT_SNAPSHOT = {prices: $FIT_PRICES, rates: {fable_weight: 3}, aliases: $FIT_ALIASES}

def session-id [index: int]: nothing -> string {
  $"00000000-0000-4000-8000-($index | into string | fill --alignment right --character '0' --width 12)"
}

# A response as `read-transcripts` gives it, on Opus in session 1 unless `changes` says otherwise.
def response [changes: record = {}]: nothing -> record {
  {session: (session-id 1), kind: main, model: opus, effort: medium, id: null, request: null, timestamp: null, usage: {}} | merge $changes
}

# A `sum-tokens` sum of a session's main responses: a million output tokens on Sonnet unless
# `changes` says otherwise.
def token-sum [session: string, changes: record = {}]: nothing -> record {
  {
    session: $session, model: sonnet, effort: high, kind: main, long: false, responses: 1, input: 0, cache_write: 0
    cache_write_5m: 0, cache_write_1h: 0, cache_read: 0, output: 1000000
  } | merge $changes
}

# A `FACTORY dispatch` of the routing-fit cases: an implement start on the routine row, on
# Sonnet at high effort, changed by `changes`.
def fit-dispatch [dispatch: string, changes: record = {}]: nothing -> record {
  {dispatch: $dispatch, role: implement, row: routine, model: sonnet, effort: high, fallback: none} | merge $changes
}

# A job closed `item` hours before `MONDAY`, with one implement start on the routine row and
# its report on session `item`, changed by `changes`.
def fit-job [item: int, changes: record = {}]: nothing -> record {
  job-state $item {
    closed: true, closed_at: ($MONDAY - ($item * 1hr)), closed_how: merged, classified_row: routine
    escalations: [], verdicts: [], escalated: false, changes: 0, unconfirmed: []
    dispatches: [(fit-dispatch $"ctx_($item)")]
    reports: [{role: implement, dispatch: $"ctx_($item)", session: (session-id $item)}]
  } | merge $changes
}

# What `routing-fit` takes on `MONDAY`, changed by `changes`.
def fit-facts [changes: record = {}]: nothing -> record {
  {
    now: $MONDAY, week: "2026-W03", tokens: [], all_tokens: [], ends: {}, usage: (usage-record null $MONDAY), snapshot: $FIT_SNAPSHOT
    fable_point: 2.0, earlier: [], from: null, file: null
  } | merge $changes
}

def fit-flags [jobs: list<any>, changes: record = {}]: nothing -> list<string> { (routing-fit $jobs (fit-facts $changes)).flags }

# The cells of a row of the routing-fit table.
def table-cells [fit: record, row: string]: nothing -> list<string> {
  $fit.table | where {|line| $line starts-with $"| ($row) |" } | first | str trim --char '|' | split row " | " | str trim
}

# The `session-ends` entry of a session whose main file ran first on `first` and last on
# `last`, each [model effort].
def ends-of [first: list<string>, last: list<string>]: nothing -> record {
  {first: {model: $first.0, effort: $first.1}, last: {model: $last.0, effort: $last.1}}
}

# A job closed before `MONDAY` whose plan and investigate starts report sessions 11 and 12.
def looking-job []: nothing -> record {
  fit-job 11 {
    dispatches: [(fit-dispatch ctx_11 {role: plan, row: job}) (fit-dispatch inv_11 {role: investigate, row: any})]
    reports: [{role: plan, dispatch: ctx_11, session: (session-id 11)} {role: investigate, dispatch: inv_11, session: (session-id 12)}]
  }
}

# A state's start, follow-up and report of the usage cases, each placed `hour` hours into the
# job's work: hours are the order of its comments too.
def usage-start [hour: int, dispatch: string, changes: record = {}]: nothing -> record {
  fit-dispatch $dispatch | merge {k: $hour, retry_of: none, order: $hour, at: (usage-time $hour)} | merge $changes
}

def usage-followup [hour: int, k: int, kind: string]: nothing -> record { {k: $k, kind: $kind, order: $hour, at: (usage-time $hour)} }

def usage-report [hour: int, dispatch: string, session: int, changes: record = {}]: nothing -> record {
  {role: implement, dispatch: $dispatch, session: (session-id $session), order: $hour, at: (usage-time $hour)} | merge $changes
}

def usage-time [hour: any]: nothing -> datetime { $MONDAY - 2day + ($hour * 1hr) }

# A response on Opus `hour` hours into the job's work, of so many output tokens.
def usage-response [session: int, hour: any, output: int]: nothing -> record {
  response {session: (session-id $session), timestamp: (time-text (usage-time $hour)), usage: {output_tokens: $output}}
}

# What `job-steps` tells of a job, as `<session number> <part> <kind> <hour it ended>`.
def steps-of [job: record]: nothing -> list<string> {
  job-steps $job | each {|step|
    let ended = if $step.until == null { "open" } else { ($step.until - (usage-time 0)) / 1hr | into int }
    $"($step.session | split row '-' | last | into int) ($step.part) ($step.kind) ($ended)"
  }
}

# A job that is built, reviewed, fixed and reviewed again: the build on session `item` with its
# reports at the hours 2 and 6, the review on session `item + 50` at 4 and 8.
def usage-job [item: int, changes: record = {}]: nothing -> record {
  let review = $item + 50
  fit-job $item {
    dispatches: [(usage-start 1 ctx_1) (usage-start 3 rev_1 {role: review, row: deep})]
    followups: [(usage-followup 5 1 fix) (usage-followup 7 3 rereview)]
    reports: [
      (usage-report 2 ctx_1 $item) (usage-report 4 rev_1 $review {role: review, verdict: changes})
      (usage-report 6 ctx_1 $item) (usage-report 8 rev_1 $review {role: review, verdict: pass})
    ]
  } | merge $changes
}

def usage-cases []: nothing -> list<any> {
  let snapshot = $FIT_SNAPSHOT
  [
    {name: "job-steps: each report closes a step of the kind that opened it, and a review again has the builder's", run: {||
      assert equal (steps-of (usage-job 1)) ["1 build first 2" "1 build fix 6" "51 review first 4" "51 review fix 8"]
      let kinds = [polish checks conflict owner dod]
      let rounds = $kinds | each {|kind| usage-job 1 {followups: [(usage-followup 5 1 $kind) (usage-followup 7 3 rereview)]} | steps-of $in }
      assert equal $rounds ($kinds | each {|kind| ["1 build first 2" $"1 build ($kind) 6" "51 review first 4" $"51 review ($kind) 8"] })
      assert equal (steps-of (usage-job 1 {followups: [(usage-followup 7 3 rereview)]}) | last) "51 review rereview 8"
    }}
    {name: "job-steps: asking for a report again opens no step, a second follow-up joins the open one, and work with no report stays open", run: {||
      let again = usage-job 1 {followups: [(usage-followup 5 1 header)]}
      assert equal (steps-of $again) ["1 build first 2" "1 build first 6" "51 review first 4" "51 review first 8"]
      let job = usage-job 1 {
        followups: [(usage-followup 3 1 fix) (usage-followup 5 1 owner) (usage-followup 9 1 conflict) (usage-followup 10 1 nudge)]
      }
      assert equal (steps-of $job | where $it =~ build) ["1 build first 2" "1 build fix 6" "1 build conflict open"]
    }}
    {name: "job-steps: a later start has the kind of what called for it, and a rethink is one of its own", run: {||
      let later = {|start, changes|
        let job = usage-job 1 {followups: []}
        steps-of ($job | merge {
          dispatches: ($job.dispatches | append (usage-start 10 ctx_2 $start))
          reports: ($job.reports | append (usage-report 12 ctx_2 3 {role: ($start.role? | default implement)}))
        } | merge $changes) | last
      }
      let review = {|verdict| {
        reports: [(usage-report 2 ctx_1 1) (usage-report 4 rev_1 51 {role: review, verdict: $verdict}) (usage-report 12 ctx_2 3)]
      } }
      assert equal (do $later {} (do $review changes)) "3 build fix 12"
      assert equal (do $later {} (do $review pass)) "3 build polish 12"
      assert equal (do $later {} (do $review block)) "3 build restart 12"
      assert equal (do $later {} (do $review pass | insert notes [{order: 9}])) "3 build owner 12"
      assert equal (do $later {role: plan, row: rethink} {}) "3 plan rethink 12"
      assert equal (do $later {role: plan, row: job} {}) "3 plan first 12"
      assert equal (do $later {role: review, row: deep} {followups: [(usage-followup 5 1 conflict)]}) "3 review conflict 12"
      assert equal (do $later {role: plan, row: job} {
        reports: [(usage-report 2 ctx_1 1 {role: plan}) (usage-report 12 ctx_2 3 {role: plan})], notes: [{order: 9}]
      }) "3 plan owner 12"
      assert equal (do $later {role: investigate, row: any} {
        reports: [(usage-report 2 ctx_1 1 {role: investigate}) (usage-report 12 ctx_2 3 {role: investigate})]
      }) "3 investigate restart 12"
      assert equal (do $later {retry_of: ctx_1} {followups: [(usage-followup 5 1 checks)]}) "3 build checks 12"
    }}
    {name: "job-steps: the implementer that carries out a rethink and the review of its work are of the rethink's kind", run: {||
      let job = usage-job 1
      let rethought = $job | merge {
        dispatches: ($job.dispatches ++ [(usage-start 9 plan_1 {role: plan, row: rethink}) (usage-start 12 ctx_2)])
        followups: ($job.followups | append (usage-followup 14 3 rereview))
        reports: ($job.reports ++ [
          (usage-report 10 plan_1 3 {role: plan}) (usage-report 13 ctx_2 4) (usage-report 15 rev_1 51 {role: review, verdict: pass})
        ])
      }
      let expected = [
        "1 build first 2" "1 build fix 6" "51 review first 4" "51 review fix 8" "51 review rethink 15" "3 plan rethink 10" "4 build rethink 13"
      ]
      assert equal (steps-of $rethought) $expected
      assert equal (steps-of ($rethought | insert notes [{order: 11}])) $expected
    }}
    {name: "job-steps, usage-lines: a consult is its planner's work, with no build and no review", run: {||
      let consult = usage-job 1 {
        kind: consult, dispatches: [(usage-start 1 ctx_1 {role: plan, row: job})], followups: [(usage-followup 5 1 owner)]
        reports: [(usage-report 2 ctx_1 1 {role: plan}) (usage-report 6 ctx_1 1 {role: plan})]
      }
      assert equal (steps-of $consult) ["1 plan first 2" "1 plan owner 6"]
      let rows = [(usage-response 1 1.5 300) (usage-response 1 5.5 100)]
      assert equal (usage-lines [$consult] {rows: $rows, lead_rows: [], snapshot: $snapshot} | first) "Usage by role: plan 100%."
    }}
    {name: "job-steps: an investigation is a part of its own", run: {||
      let job = usage-job 1 {
        dispatches: [(usage-start 1 inv_1 {role: investigate, row: any}) (usage-start 3 ctx_1)], followups: []
        reports: [(usage-report 2 inv_1 1 {role: investigate}) (usage-report 4 ctx_1 2)]
      }
      assert equal (steps-of $job) ["1 investigate first 2" "2 build first 4"]
    }}
    {name: "job-steps: a report that names no session closes a step of the one its worker's other reports name", run: {||
      let job = usage-job 1
      let unnamed = {|places| $job | update reports {|all| $places | reduce --fold $all.reports {|place, reports|
        $reports | enumerate | each {|entry| if $entry.index == $place { $entry.item | update session none } else { $entry.item } }
      } } }
      let first_unnamed = do $unnamed [0]
      assert equal (steps-of $first_unnamed) (steps-of $job)
      assert equal (steps-of (do $unnamed [2])) (steps-of $job)
      assert equal (steps-of (do $unnamed [0 2])) ["51 review first 4" "51 review fix 8"]
      let rows = [(usage-response 1 1.5 900) (usage-response 1 5.5 50) (usage-response 51 3.5 50)]
      assert equal (usage-lines [$first_unnamed] {rows: $rows, lead_rows: [], snapshot: $snapshot} | last) "Rework: 5% of the jobs' usage (fix 5%)."
      assert equal (job-steps (usage-job 1 {dispatches: [], followups: [], reports: []})) []
    }}
    {name: "usage-lines: the tokens are split by the time of each report, and the shares add up", run: {||
      let rows = [
        (usage-response 1 1.5 300) (usage-response 1 2 100) (usage-response 1 5.5 150) (usage-response 1 6.5 50)
        (usage-response 51 3.5 200) (usage-response 51 7.5 200)
      ]
      assert equal (usage-lines [(usage-job 1)] {rows: $rows, lead_rows: [], snapshot: $snapshot}) [
        "Usage by role: build 60%, review 40%." "Rework: 40% of the jobs' usage (fix 40%)."
      ]
      let lead_rows = [(usage-response 9 1 1000)]
      assert equal (usage-lines [(usage-job 1)] {rows: $rows, lead_rows: $lead_rows, snapshot: $snapshot}) [
        "Usage by role: lead chats 50%, build 30%, review 20%." "Rework: 40% of the jobs' usage (fix 40%)."
      ]
      let untimed = $rows | update timestamp null
      assert equal (usage-lines [(usage-job 1)] {rows: $untimed, lead_rows: [], snapshot: $snapshot} | last) "Rework: 0% of the jobs' usage."
    }}
    {name: "usage-lines: a share that rounds to 0 is left out, and rethinks are told apart from the rework", run: {||
      let job = usage-job 1
      let rethought = $job | merge {
        dispatches: ($job.dispatches | append (usage-start 9 plan_1 {role: plan, row: rethink}))
        followups: ($job.followups | append (usage-followup 11 1 conflict))
        reports: ($job.reports ++ [(usage-report 10 plan_1 3 {role: plan}) (usage-report 12 ctx_1 1)])
      }
      let rows = [
        (usage-response 1 1.5 7000) (usage-response 1 5.5 1000) (usage-response 1 11.5 30) (usage-response 51 3.5 1470) (usage-response 3 9.5 500)
      ]
      assert equal (usage-lines [$rethought] {rows: $rows, lead_rows: [], snapshot: $snapshot}) [
        "Usage by role: build 80%, review 15%, plan 5%." "Rework: 10% of the jobs' usage (fix 10%); rethinks 5%."
      ]
    }}
    {name: "usage-lines: rework that rounds to 0 is under 1%, and none is 0%", run: {||
      let rework = {|fix| usage-lines [(usage-job 1)] {
        rows: [(usage-response 1 1.5 9900) (usage-response 1 5.5 $fix) (usage-response 51 3.5 60)], lead_rows: [], snapshot: $snapshot
      } | last }
      assert equal (do $rework 40) "Rework: under 1% of the jobs' usage."
      assert equal (do $rework 0) "Rework: 0% of the jobs' usage."
    }}
    {name: "usage-lines: the first line says how many jobs were read when a start, a session or a price is missing", run: {||
      let read_job = usage-job 1
      let rows = [(usage-response 1 1.5 300) (usage-response 51 3.5 100)]
      let first_line = {|other, more_rows| usage-lines [$read_job $other] {rows: ($rows ++ $more_rows), lead_rows: [], snapshot: $snapshot} | first }
      let build = usage-response 2 1.5 300
      let review = usage-response 52 3.5 100
      let lost = usage-job 2 | update dispatches {|job| $job.dispatches | append (usage-start 9 ctx_2) }
      assert equal (do $first_line (usage-job 2) [$build $review]) "Usage by role: build 75%, review 25%."
      assert equal (do $first_line $lost [$build $review]) "Usage by role (1 of 2 jobs read): build 75%, review 25%."
      assert equal (do $first_line (usage-job 2) []) "Usage by role (1 of 2 jobs read): build 75%, review 25%."
      assert equal (do $first_line (usage-job 2) [$build ($review | update model mystery)]) "Usage by role (1 of 2 jobs read): build 86%, review 14%."
    }}
    {name: "usage-lines: Fable counts as often as the cost proxy counts it, and a model with no price not at all", run: {||
      let rows = [
        (usage-response 1 1.5 900) (usage-response 51 3.5 100 | update model claude-fable-test) (usage-response 51 3.6 9000 | update model mystery)
      ]
      assert equal (usage-lines [(usage-job 1)] {rows: $rows, lead_rows: [], snapshot: $snapshot} | first) "Usage by role (0 of 1 jobs read): build 60%, review 40%."
    }}
    {name: "usage-lines: the three largest jobs are named with their asks, once two jobs closed", run: {||
      let ask = ask-of e5 $MONDAY
      let jobs = [(usage-job 1) (usage-job 2 {asks: [$ask]}) (usage-job 3 {asks: [$ask $ask]}) (usage-job 4)]
      let rows = [(usage-response 1 1 100) (usage-response 2 1 400) (usage-response 3 1 300) (usage-response 4 1 200)]
      let largest = {|jobs, rows| usage-lines $jobs {rows: $rows, lead_rows: [], snapshot: $snapshot} | get -o 2 }
      assert equal (do $largest $jobs $rows) "Largest: item 2 40% (1 ask), item 3 30% (2 asks), item 4 20% (0 asks)."
      assert equal (do $largest ($jobs | first 2) ($rows | first 1)) "Largest: item 1 100% (0 asks)."
      assert equal (do $largest ($jobs | first 1) ($rows | first 1)) null
    }}
    {name: "usage-lines: no job, or no tokens of one, adds no line; the week's lines hold them after its first", run: {||
      let lead_rows = [(usage-response 9 1 1000)]
      assert equal (usage-lines [] {rows: [], lead_rows: $lead_rows, snapshot: $snapshot}) []
      assert equal (usage-lines [(usage-job 1)] {rows: [], lead_rows: $lead_rows, snapshot: $snapshot}) []
      assert equal (usage-lines [(usage-job 1)] {rows: [(usage-response 1 1 0)], lead_rows: $lead_rows, snapshot: $snapshot}) []
      let facts = digest-facts {now: $MONDAY, usage_lines: ["Usage by role: build 100%."], fit: {lines: ["Routing-fit 2026-W03: 0 flags."]}}
      let lines = (digest-lines $facts {digest_at: null}).lines
      let place = $lines | enumerate | where {|entry| $entry.item starts-with "This week:" } | first | get index
      assert equal ($lines | skip ($place + 1) | first 2) ["Usage by role: build 100%." "Routing-fit 2026-W03: 0 flags."]
    }}
    {name: "project-folder: every character but a letter or a digit becomes a dash", run: {||
      assert str contains (project-folder "/home/dev_1/.orca/bots/pallas") "-home-dev-1--orca-bots-pallas"
    }}
    {name: "digest: the first digest of a week tells where the usage went, with the lead's chats inside the 7 days", run: {||
      let texts = [
        "FACTORY job repo=octo-dev/widgets issue=none login=octo-dev previous=none kind=change"
        "FACTORY dispatch k=1 role=implement row=routine model=opus effort=high dispatch=ctx_1 task=task_1 worktree=id:tree-1 created=yes state=ready lenses=none dropped=none need_ran=no fallback=none stopped=none retry_of=none"
        $"FACTORY report k=1 role=implement f=0 outcome=done class=ok risk=none assumptions=1 lenses=none session=(session-id 1) path=C:/work/report.md dispatch=ctx_1"
        "FACTORY closed how=merged"
      ]
      let link = {kind: dispatch, ref: ctx_1, latest: null, state: null, active: null, report: null}
      let line = {|id, at, output|
        {
          type: assistant, timestamp: (time-text $at), requestId: $"req-($id)", effort: high
          message: {id: $"msg-($id)", model: claude-opus-test, usage: {input_tokens: 0, output_tokens: $output}}
        }
      }
      let options = {
        answers: (digest-answers {} {"7": {closed_at: ($MONDAY - 1day), texts: $texts, links: [$link]}})
        snapshot: {prices: $FIT_PRICES, rates: {fable_weight: 3}, aliases: $FIT_ALIASES}, state_files: {"upkeep/digest.json": {}}
        transcripts: {(session-id 1): [(do $line 1 ($MONDAY - 1day) 3000)], (session-id 2): [(do $line 2 ($MONDAY - 1day) 9000)]}
        lead_transcripts: {(session-id 3): [(do $line 3 ($MONDAY - 1day) 1000) (do $line 4 ($MONDAY - 9day) 5000)]}
      }
      let lines = {|run| $run.printed.0.lines | where {|line| $line =~ '^(Usage|Rework|Largest)' } }
      let shown = run-digest [digest "--dry-run" "--now" (time-text $MONDAY)] $options
      assert equal (do $lines $shown) ["Usage by role: build 75%, lead chats 25%." "Rework: 0% of the jobs' usage."] $shown.stderr
      let alone = run-digest [digest "--dry-run" "--now" (time-text $MONDAY)] ($options | reject lead_transcripts)
      assert equal (do $lines $alone | first) "Usage by role: build 100%." $alone.stderr
      let later = run-digest [digest "--dry-run"] ($options | update state_files {"upkeep/digest.json": {digest_at: $LAST_DIGEST}})
      assert equal (do $lines $later) [] $later.stderr
    }}
    {name: "digest: usage that cannot be told leaves the digest and the routing-fit whole", run: {||
      let run = run-digest [digest] {
        answers: (digest-answers), state_files: {"upkeep/digest.json": {}}, without: [$.factory.bot_folder]
      }
      assert equal [$run.exit_code $run.printed.0.posted] [0 true] $run.stderr
      let failures = $run.stderr | lines | where {|line| $line starts-with "digest: " }
      assert equal ($failures | length) 1 $run.stderr
      assert str contains $failures.0 "digest: usage: "
      assert str contains (open $"($run.state)/upkeep/digest.json").last_error "digest: usage: "
      assert (glob $"($run.state)/routing-fit/*.md" | is-not-empty)
    }}
  ]
}

def fit-cases []: nothing -> list<any> {
  [
    {name: "sum-tokens: a response held twice counts once, the copy with the most output, and the four sums add up", run: {||
      let usage = {input_tokens: 10, cache_creation_input_tokens: 100, cache_read_input_tokens: 1000, output_tokens: 5}
      let rows = [
        (response {id: m1, request: r1, usage: $usage}) (response {kind: nested, id: m1, request: r1, usage: $usage})
        (response {id: m2, request: r1, usage: {input_tokens: 1, output_tokens: 2}}) (response {id: m1, request: r2, usage: {input_tokens: 3}})
        (response {usage: {output_tokens: 7}}) (response {usage: {output_tokens: 7}})
        (response {request: r9, usage: {output_tokens: 1}}) (response {request: r9, usage: {output_tokens: 1}})
        (response {id: m5, request: r5, usage: {output_tokens: 3}}) (response {id: m5, request: r5, usage: {output_tokens: 9}})
        (response {id: m5, request: r5, usage: {output_tokens: 4}})
      ]
      assert equal (sum-tokens $rows) [{
        session: (session-id 1), model: opus, effort: medium, kind: main, long: false, responses: 7, input: 14, cache_write: 100
        cache_write_5m: 100, cache_write_1h: 0, cache_read: 1000, output: 31
      }]
      assert equal (sum-tokens []) []
    }}
    {name: "sum-tokens: the two cache writes stay apart, and nested responses are their own sum", run: {||
      let rows = [
        (response {id: m1, usage: {cache_creation_input_tokens: 100, cache_creation: {ephemeral_5m_input_tokens: 30, ephemeral_1h_input_tokens: 70}}})
        (response {id: m2, usage: {cache_creation_input_tokens: 50}}) (response {id: m3, kind: nested, usage: {output_tokens: 4}})
      ]
      assert equal (sum-tokens $rows | select kind cache_write cache_write_5m cache_write_1h output) [
        {kind: main, cache_write: 150, cache_write_5m: 80, cache_write_1h: 70, output: 0}
        {kind: nested, cache_write: 0, cache_write_5m: 0, cache_write_1h: 0, output: 4}
      ]
    }}
    {name: "sum-tokens: a Haiku prompt over 100,000 tokens is summed apart, and no other model's is", run: {||
      let rows = [
        (response {id: h1, model: claude-haiku-test, usage: {input_tokens: 60000, cache_read_input_tokens: 40001}})
        (response {id: h2, model: claude-haiku-test, usage: {input_tokens: 100000}}) (response {id: o1, usage: {input_tokens: 200000}})
      ]
      assert equal (sum-tokens $rows | select model long input cache_read) [
        {model: claude-haiku-test, long: true, input: 60000, cache_read: 40001}
        {model: claude-haiku-test, long: false, input: 100000, cache_read: 0}
        {model: opus, long: false, input: 200000, cache_read: 0}
      ]
    }}
    {name: "session-ends: the first and last response of each main file, and never a compaction or a nested one", run: {||
      let rows = [
        (response {id: a, model: one, effort: low}) (response {id: null, request: q, model: compacted, effort: max})
        (response {id: b, model: two, effort: high}) (response {id: c, kind: nested, model: three, effort: low})
        (response {id: null, request: q2, model: compacted, effort: max}) (response {session: (session-id 2), id: d, model: four, effort: medium})
      ]
      assert equal (session-ends $rows) {
        (session-id 1): (ends-of [one low] [two high]), (session-id 2): (ends-of [four medium] [four medium])
      }
      assert equal (session-ends []) {}
    }}
    {name: "job-starts: one start for each dispatch, with every session its reports name once", run: {||
      let job = fit-job 1 {
        dispatches: [(fit-dispatch ctx_1) (fit-dispatch rev_1 {role: review, row: deep, model: opus, effort: medium}) (fit-dispatch ctx_2 {model: null})]
        reports: [
          {role: implement, dispatch: ctx_1, session: none} {role: review, dispatch: rev_1, session: (session-id 4)}
          {role: review, dispatch: rev_1, session: (session-id 5)} {role: review, dispatch: rev_1, session: (session-id 4)}
        ]
        unconfirmed: [{role: implement, dispatch: ctx_1, session: (session-id 6)}]
      }
      assert equal (job-starts $job) [
        {row: implement.routine, role: implement, model: sonnet, effort: high, sessions: [(session-id 6)]}
        {row: review.deep, role: review, model: opus, effort: medium, sessions: [(session-id 4) (session-id 5)]}
        {row: implement.routine, role: implement, model: null, effort: high, sessions: []}
      ]
    }}
    {name: "sum-dollars: list price by family, Haiku's long row, Fable weighted only when asked, and no price", run: {||
      let million = {input: 1000000, cache_write_5m: 1000000, cache_write_1h: 1000000, cache_read: 1000000, output: 1000000, long: false}
      let dollars = {|changes| sum-dollars ($million | merge $changes) $FIT_SNAPSHOT | math round --precision 6 }
      assert equal [(do $dollars {model: claude-opus-test}) (do $dollars {model: fable}) (do $dollars {model: haiku, long: true})] [46.5 93.0 18.2]
      assert equal (sum-dollars ($million | merge {model: fable}) $FIT_SNAPSHOT --weighted | math round --precision 6) 279.0
      assert equal (sum-dollars ($million | merge {model: opus}) $FIT_SNAPSHOT --weighted | math round --precision 6) 46.5
      assert equal (sum-dollars ($million | merge {model: mystery}) $FIT_SNAPSHOT) null
    }}
    {name: "routing-fit: a row under ten jobs is flagged on two weak jobs in five, and from ten on 30%", run: {||
      let weak = {|count, items| 1..$count | each {|item| fit-job $item {changes: (if $item in $items { 2 } else { 0 })} } }
      assert equal (fit-flags (do $weak 4 [2])) []
      let flagged = 1..4 | each {|item| fit-job $item {escalated: ($item == 1), changes: (if $item == 3 { 2 } else { 0 })} }
      assert equal (fit-flags $flagged) ["implement.routine:escalations"]
      assert equal (fit-flags (do $weak 10 [4 5])) []
      assert equal (fit-flags (do $weak 10 [1 5 9])) ["implement.routine:escalations"]
      assert equal (fit-flags (do $weak 6 [1 6])) []
      assert equal (fit-flags (do $weak 6 [2 6])) ["implement.routine:escalations"]
      let fit = routing-fit $flagged (fit-facts {file: "C:/state/routing-fit/2026-W03.md"})
      assert equal ($fit.lines | first 2) [
        "Routing-fit 2026-W03: 1 flags; the table is C:/state/routing-fit/2026-W03.md."
        "Routing-fit: implement.routine: jobs escalated or had a second changes verdict; propose one row up, or merging with the row above."
      ]
      assert equal (table-cells $fit implement.routine | get 1 2 5) ["4" "4" "1"]
    }}
    {name: "routing-fit: two effort or two model failures in ten jobs flag the row, one or two further apart do not", run: {||
      let failed = {|items, fail|
        1..11 | each {|item|
          let fails = if $item in $items { [{k: 2, fail: $fail}] } else { [] }
          if $item mod 2 == 0 { fit-job $item {followups: ($fails | each {|entry| $entry | merge {kind: fix, to: implement, at: $MONDAY} })} } else { fit-job $item {escalations: $fails} }
        }
      }
      assert equal (fit-flags (do $failed [3 4] effort)) ["implement.routine:effort"]
      assert equal (fit-flags (do $failed [1 11] effort)) []
      assert equal (fit-flags (do $failed [2 9] model)) ["implement.routine:model"]
      assert equal (fit-flags (do $failed [5] model)) []
      assert equal (fit-flags (do $failed [3 5] none)) []
      let fit = routing-fit (do $failed [3 4] effort) (fit-facts)
      assert equal (table-cells $fit implement.routine | get 4 15) ["1" "2/0/0"]
      assert equal (table-cells (routing-fit (do $failed [2 9] model) (fit-facts)) implement.routine | last) "0/2/0"
      assert equal (table-cells (routing-fit (do $failed [2] stop) (fit-facts)) implement.routine | last) "0/0/1"
    }}
    {name: "routing-fit: two refuted reviews in ten flag the review row; the lead's flag counts escalations and upward reclassifies", run: {||
      let reviewed = {|item, is_refuted|
        fit-job $item {
          dispatches: [(fit-dispatch $"ctx_($item)") (fit-dispatch $"rev_($item)" {role: review, row: deep, model: opus, effort: medium})]
          reports: [{role: implement, dispatch: $"ctx_($item)", session: (session-id $item)} {role: review, dispatch: $"rev_($item)", session: none, must: 1}]
          asks: (if $is_refuted { [(ask-of e9 ($MONDAY - 2day) {answer: {text: "Land anyway"}})] } else { [(ask-of e9 ($MONDAY - 2day) {answer: {text: Yes}})] })
          verdicts: [{verdict: (if $is_refuted { "changes" } else { "pass" }), dispatch: $"rev_($item)"}]
        }
      }
      let refuted = [(do $reviewed 1 true) (do $reviewed 2 true) (do $reviewed 3 false)]
      assert equal (fit-flags $refuted) ["review.deep:refuted"]
      assert equal (table-cells (routing-fit $refuted (fit-facts)) review.deep | get 6) "1/2"
      assert equal (fit-flags [(do $reviewed 1 true) (do $reviewed 2 false)]) []
      let leads = [(fit-job 1 {escalated: true}) (fit-job 2 {classified_row: complex}) (fit-job 3)]
      let fit = routing-fit $leads (fit-facts)
      assert equal $fit.flags ["lead:reclassified"]
      assert equal ($fit.lines | get 1) "Routing-fit: lead: two in ten jobs escalated or reclassified upward; propose fixing the classify text, then the lead's model."
      assert equal (fit-flags [(fit-job 1 {escalated: true}) (fit-job 2 {classified_row: trivial})]) []
      let first_row = fit-job 2 {classified_row: complex, dispatches: [(fit-dispatch ctx_2 {row: complex}) (fit-dispatch ctx_3)]}
      assert equal (fit-flags [(fit-job 1 {escalated: true}) $first_row]) []
    }}
    {name: "routing-fit: a start with no session shows as unknown; starts count dispatches, and the shares read the row's sessions", run: {||
      let two_reports = fit-job 1 {reports: [{role: implement, dispatch: ctx_1, session: (session-id 1)} {role: implement, dispatch: ctx_1, session: (session-id 7)}]}
      let jobs = [$two_reports (fit-job 2 {reports: []}) (fit-job 3 {reports: [{role: implement, dispatch: ctx_3, session: none}]})]
      let tokens = [
        (token-sum (session-id 1) {model: opus}) (token-sum (session-id 7) {kind: nested}) (token-sum (session-id 9) {model: fable})
      ]
      let fit = routing-fit $jobs (fit-facts {tokens: $tokens})
      assert equal (table-cells $fit implement.routine) [
        implement.routine "3" "3" "0" "0" "0" "-" "0 (+2 unknown)" "0 (+2 unknown)" "0 (+2 unknown)"
        "2000000 (+2 unknown)" "$40.00" "50%" "50%" "0" "0/0/0"
      ]
      assert equal $fit.flags []
      let unpriced = routing-fit $jobs (fit-facts {tokens: ($tokens | append (token-sum (session-id 1) {model: mystery}))})
      assert equal (table-cells $unpriced implement.routine | get 11) "no price"
    }}
    {name: "routing-fit: a start ran off its row when its first main response, or a review's last, is on another model or effort", run: {||
      let review = fit-dispatch rev_1 {role: review, row: deep, model: opus, effort: medium}
      let jobs = [(fit-job 1 {
        dispatches: [(fit-dispatch ctx_1) $review]
        reports: [
          {role: implement, dispatch: ctx_1, session: (session-id 1)} {role: review, dispatch: rev_1, session: (session-id 2)}
          {role: review, dispatch: rev_1, session: (session-id 3)}
        ]
      })]
      let off = {|ends| (routing-fit $jobs (fit-facts {ends: $ends})).flags }
      let on_row = ends-of [claude-sonnet-test high] [claude-opus-test low]
      let review_on = ends-of [claude-opus-test medium] [opus medium]
      assert equal (do $off {(session-id 1): $on_row, (session-id 2): $review_on, (session-id 3): $review_on}) []
      assert equal (do $off {(session-id 1): (ends-of [claude-opus-test high] [claude-sonnet-test high])}) ["implement.routine:off-row"]
      assert equal (do $off {(session-id 1): (ends-of [claude-sonnet-test low] [claude-sonnet-test high])}) ["implement.routine:off-row"]
      assert equal (do $off {(session-id 3): (ends-of [claude-opus-test medium] [claude-sonnet-test medium])}) ["review.deep:off-row"]
      assert equal (do $off {(session-id 3): (ends-of [claude-opus-test medium] [claude-opus-test high])}) ["review.deep:off-row"]
      let both = {(session-id 2): (ends-of [claude-haiku-test medium] [opus medium]), (session-id 3): (ends-of [claude-haiku-test medium] [opus medium])}
      let fit = routing-fit $jobs (fit-facts {ends: $both})
      assert equal [$fit.flags (table-cells $fit review.deep | get 2 14)] [["review.deep:off-row"] ["1" "1"]]
      assert equal ($fit.lines | get 1) "Routing-fit: review.deep: a worker ran off its row; a plumbing fault, not a routing one."
      let unknown = $jobs | update 0.dispatches [(fit-dispatch ctx_1 {model: null}) ($review | update effort null)]
      let all_off = {(session-id 1): (ends-of [x y] [x y]), (session-id 2): (ends-of [x y] [x y])}
      assert equal (routing-fit $unknown (fit-facts {ends: $all_off})).flags []
    }}
    {name: "routing-fit: the Fable gate flags a row when it fired on three starts, more than one in four", run: {||
      let gated = {|fallbacks|
        $fallbacks | enumerate | each {|entry|
          let model = if $entry.item == "gate" { "opus" } else { "fable" }
          let dispatch = fit-dispatch $"ctx_($entry.index + 1)" {row: complex, model: $model, fallback: $entry.item}
          fit-job ($entry.index + 1) {dispatches: [$dispatch], reports: [], classified_row: complex}
        }
      }
      assert equal (fit-flags (do $gated [gate gate gate none none none none none])) ["implement.complex:gate"]
      assert equal (fit-flags (do $gated [gate gate gate none none none none none none none none none])) []
      assert equal (fit-flags (do $gated [gate gate none])) []
      assert equal (fit-flags (do $gated [gate gate limit limit])) []
    }}
    {name: "routing-fit: Fable dollars over 25 points' worth flag the allowance; with no fable_point no flag, and no rate says so", run: {||
      let jobs = [(fit-job 1 {dispatches: [(fit-dispatch ctx_1 {row: complex, model: fable})], classified_row: complex})]
      let tokens = [(token-sum (session-id 1) {model: fable}) (token-sum (session-id 8) {model: fable})]
      assert equal (fit-flags $jobs {tokens: $tokens, fable_point: 1.9}) ["fable:allowance"]
      assert equal (fit-flags $jobs {tokens: $tokens, fable_point: 2.0}) []
      let unrated = routing-fit $jobs (fit-facts {tokens: $tokens, fable_point: null})
      assert equal [$unrated.flags $unrated.lines $unrated.footer] [
        [] ["Routing-fit 2026-W03: 0 flags." "Routing-fit: Fable flag: no rate."] {fable_rate: null, other_rate: null}
      ]
      assert ("Fable flag: no rate." in $unrated.table)
      assert ($unrated.table | any {|line| $line =~ 'fableWeekly point: no rate; .*: no rate\.$' })
      let rated = routing-fit $jobs (fit-facts {tokens: $tokens, fable_point: 1.9})
      assert ("Fable flag: 50.00 dollars at list price, over a quarter of the weekly Fable allowance." in $rated.table) ($rated.table | str join "\n")
      assert equal ($rated.lines | last) "Routing-fit: fable: the factory's Fable dollars passed a quarter of the weekly Fable allowance."
      assert ("Fable flag: 50.00 dollars at list price, not over a quarter of the weekly Fable allowance." in (routing-fit $jobs (fit-facts {tokens: $tokens})).table)
      let unpriced = routing-fit $jobs (fit-facts {tokens: $tokens, fable_point: 0.1, snapshot: ($FIT_SNAPSHOT | reject prices.fable)})
      assert equal [$unpriced.flags ("Fable flag: no price." in $unpriced.table)] [[] true]
    }}
    {name: "routing-fit: the footer prices every session's responses per point used, and shows the last four", run: {||
      let usage = usage-record (usage-file {weekly: [[($MONDAY - 6day) 10 null] [($MONDAY - 1day) 30 null]], fable: [[($MONDAY - 6day) 2 null] [($MONDAY - 1day) 6 null]]}) $MONDAY
      let all_tokens = [(token-sum (session-id 5) {model: fable}) (token-sum (session-id 6) {model: opus})]
      let earlier = [
        {week: "2025-W52", footer: {fable_rate: 1, other_rate: 1}} {week: "2026-W01", footer: {fable_rate: 9, other_rate: 1}}
        {week: "2026-W02", footer: {fable_rate: 12.5, other_rate: null}}
      ]
      let fit = routing-fit [] (fit-facts {usage: $usage, all_tokens: $all_tokens, earlier: ($earlier | prepend {week: "2025-W51", footer: {}})})
      assert equal [$fit.footer.fable_rate ($fit.footer.other_rate | math round --precision 6)] [12.5 1.388889]
      assert ("The last four footers (Fable, other): 2025-W52 1/1, 2026-W01 9/1, 2026-W02 12.5/-, 2026-W03 12.5/1.389." in $fit.table) ($fit.table | str join "\n")
      assert equal [$fit.flags $fit.lines] [[] ["Routing-fit 2026-W03: 0 flags."]]
      let unread = routing-fit [] (fit-facts {all_tokens: $all_tokens})
      assert equal $unread.footer {fable_rate: null, other_rate: null}
      assert ($unread.table | any {|line| $line =~ 'fableWeekly point: no reading; .*: no reading\.$' })
      let first_reading = routing-fit [] (fit-facts {usage: $usage, all_tokens: $all_tokens, fable_point: null})
      let footer = $first_reading.table | where {|line| $line starts-with "Footer" } | first
      assert equal $footer "Footer, account-wide, at list price: Fable dollars per fableWeekly point: no rate (4 points used, $50.00); other models' dollars per point of weekly minus half of fableWeekly: no rate (18 points used, $25.00)."
      assert equal $first_reading.footer {fable_rate: null, other_rate: null}
      let mystery = [(token-sum (session-id 7) {model: mystery}) (token-sum (session-id 8) {model: mystery})]
      let unpriced = routing-fit [] (fit-facts {usage: $usage, all_tokens: ($all_tokens ++ $mystery)})
      assert equal [$unpriced.footer.fable_rate ($unpriced.footer.other_rate | math round --precision 6)] [12.5 1.388889]
      assert ($unpriced.table | any {|line| $line =~ 'fableWeekly: 1\.389 \(2 unpriced sums left out\)\.$' }) ($unpriced.table | str join "\n")
      let first_unpriced = routing-fit [] (fit-facts {usage: $usage, all_tokens: ($all_tokens | append $mystery.0), fable_point: null})
      assert ($first_unpriced.table | any {|line| $line =~ 'fableWeekly: no rate \(18 points used, \$25\.00, 1 unpriced sum left out\)\.$' }) ($first_unpriced.table | str join "\n")
    }}
    {name: "routing-fit: ten strong jobs on a costly row propose a paired trial; a review row never is too strong", run: {||
      let review = fit-dispatch rev {role: review, row: light, model: opus, effort: medium}
      let strong = 1..10 | each {|item|
        fit-job $item {
          verdicts: (if $item == 4 { [] } else { [{verdict: pass, dispatch: $"rev_($item)"}] })
          dispatches: [(fit-dispatch $"ctx_($item)") ($review | update dispatch $"rev_($item)")]
        }
      }
      let fit = routing-fit $strong (fit-facts)
      assert equal $fit.flags ["implement.routine:strong"]
      assert ($fit.lines.1 =~ "propose a paired trial one notch down")
      assert equal (fit-flags ($strong | update 0 {|job| $job | update escalated true })) []
      assert equal (fit-flags ($strong | update 0 {|job| $job | update verdicts [] })) []
      assert equal (fit-flags ($strong | where {|job| $job.item != 4 })) []
      let pricier = $strong | append (looking-job)
      let dear = [(token-sum (session-id 2) {output: 1}) (token-sum (session-id 11) {model: opus}) (token-sum (session-id 12) {model: opus})]
      assert equal (fit-flags $pricier {tokens: $dear}) []
      assert equal (fit-flags $pricier {tokens: ($dear | first 2)}) ["implement.routine:strong"]
      assert equal (fit-flags $strong {tokens: [(token-sum (session-id 2) {model: mystery})]}) []
    }}
    {name: "routing-fit: four-week flags read jobs outside the week, but none before `from`, over 28 days old or after now", run: {||
      let earlier = [(fit-job 1 {closed_at: ($MONDAY - 20day), escalated: true}) (fit-job 2 {closed_at: ($MONDAY - 27day), escalated: true})]
      let month = routing-fit $earlier (fit-facts)
      assert equal $month.flags ["implement.routine:escalations" "lead:reclassified"]
      assert ($month.table | all {|line| not ($line starts-with "| implement.") })
      assert equal (fit-flags ($earlier | update 1 {|job| $job | update closed_at ($MONDAY - 29day) })) []
      assert equal (fit-flags $earlier {from: ($MONDAY - 21day)}) []
      assert equal (fit-flags $earlier {from: ($MONDAY - 27day)}) ["implement.routine:escalations" "lead:reclassified"]
      assert equal (fit-flags ($earlier | update 1 {|job| $job | update closed_at ($MONDAY - 29day) }) {from: ($MONDAY - 60day)}) []
      let later = routing-fit [(fit-job 1 {closed_at: ($MONDAY + 1hr)}) (fit-job 2 {closed: false}) (fit-job 3 {closed_at: null})] (fit-facts)
      assert ($later.table.2 =~ "; 0 jobs closed") $later.table.2
    }}
    {name: "routing-fit: the start line prices each start at about 50k input tokens, and says the rows hold it", run: {||
      let fit = routing-fit [(fit-job 1) (fit-job 2 {dispatches: [(fit-dispatch ctx_2 {row: complex, model: fable})]})] (fit-facts)
      assert ("Starting: 2 starts × about 50k input tokens, 1.65 dollars at the proxy's prices, already inside the rows' cost proxy." in $fit.table) ($fit.table | str join "\n")
      let unpriced = routing-fit [(fit-job 1 {dispatches: [(fit-dispatch ctx_1 {model: mystery})]})] (fit-facts)
      assert ("Starting: 1 starts × about 50k input tokens, no price, already inside the rows' cost proxy." in $unpriced.table) ($unpriced.table | str join "\n")
    }}
    {name: "digest-lines: the routing-fit's lines follow the week's flow, and a merge ask reads in minutes under an hour", run: {||
      let asked = {|wait|
        job-state 7 {
          closed: true, closed_at: ($MONDAY - 1day), closed_how: merged, created_at: ($MONDAY - 2day)
          asks: [(ask-of e9 ($MONDAY - 2day + $wait) {answer: {text: Yes}})]
        }
      }
      let facts = digest-facts {now: $MONDAY, jobs: [(do $asked 6min)], fit: {lines: ["Routing-fit 2026-W03: 0 flags." "Routing-fit: Fable flag: no rate."]}}
      assert equal ((digest-lines $facts (last-digest ($MONDAY - 3day))).lines | skip 1) [
        "In flight: none." "This week: 1 jobs closed, 1 merged, median 6 minutes to the merge ask, 0 fix rounds, 1 asks raised."
        "Routing-fit 2026-W03: 0 flags." "Routing-fit: Fable flag: no rate."
      ]
      let flow = {|wait| (digest-lines (digest-facts {now: $MONDAY, jobs: [(do $asked $wait)]}) (last-digest ($MONDAY - 3day))).lines.2 }
      assert ((do $flow 59min) =~ "median 59 minutes") (do $flow 59min)
      assert ((do $flow (59min + 40sec)) =~ "median 1.0 hours") (do $flow (59min + 40sec))
    }}
    {name: "detector-health: the digest is a line once two weekdays pass with no run", run: {||
      let facts = {|ran, now|
        let detector = if $ran == null { {} } else { {last_run: (time-text $ran)} }
        {detector: $detector, automation: {created_at: 2026-01-05T09:00:00+00:00, last_run_at: null}, now: $now}
      }
      let friday = 2026-01-16T09:00:00+00:00
      assert equal (detector-health digest (do $facts $friday 2026-01-20T08:00:00+00:00)) []
      assert equal (detector-health digest (do $facts $friday 2026-01-21T08:00:00+00:00)) ["upkeep digest has not run since 2026-01-16"]
      assert equal (detector-health digest (do $facts null 2026-01-07T09:00:00+00:00)) []
      assert equal (detector-health digest (do $facts null 2026-01-08T09:00:00+00:00)) ["upkeep digest has never run"]
      assert equal (detector-health digest {detector: {}, automation: {created_at: null, last_run_at: null}, now: $friday}) []
      assert equal (weekdays-between 2026-01-12T23:00:00-05:00 2026-01-14T01:00:00+00:00) 1
      assert equal (weekdays-between 2026-01-12T23:00:00-05:00 2026-01-13T08:00:00+00:00) 0
    }}
    {name: "digest: the first digest of a week reads the factory's sessions and every session of the week, and saves the week's files", run: {||
      let session = session-id 1
      let texts = [
        "FACTORY job repo=octo-dev/widgets issue=none login=octo-dev previous=none kind=change"
        "FACTORY dispatch k=1 role=implement row=routine model=sonnet effort=high dispatch=ctx_1 task=task_1 worktree=id:tree-1 created=yes state=ready lenses=none dropped=none need_ran=no fallback=none stopped=none retry_of=none"
        $"FACTORY report k=1 role=implement f=0 outcome=done class=ok risk=none assumptions=1 lenses=none session=($session) path=C:/work/report.md dispatch=ctx_1"
        "FACTORY closed how=merged"
      ]
      let link = {kind: dispatch, ref: ctx_1, latest: null, state: null, active: null, report: null}
      let old_texts = [($texts | first) "FACTORY closed how=merged"]
      let answers = digest-answers {} {"7": {closed_at: ($MONDAY - 1day), texts: $texts, links: [$link]}, "9": {closed_at: ($MONDAY - 20day), texts: $old_texts}}
      let line = {|id, fields|
        {
          type: assistant, timestamp: (time-text $fields.at), requestId: $"req-($id)", effort: ($fields.effort? | default high)
          message: {id: $"msg-($id)", model: $fields.model, usage: {input_tokens: 0, output_tokens: $fields.output}}
        }
      }
      let transcripts = {
        $session: [(do $line 1 {model: claude-sonnet-test, output: 1000000, at: ($MONDAY - 1day)})]
        (session-id 2): [
          (do $line 2 {model: claude-opus-test, output: 2000000, at: ($MONDAY - 2day)}) (do $line 3 {model: claude-opus-test, output: 5000000, at: ($MONDAY - 9day)})
        ]
      }
      let usage = usage-file {weekly: [[($MONDAY - 6day) 10 null] [($MONDAY - 1day) 30 null]], fable: []}
      let options = {
        answers: $answers, transcripts: $transcripts, usage: $usage, rates: {fable_point: 2.0}
        snapshot: {prices: $FIT_PRICES, rates: {fable_weight: 3}, aliases: $FIT_ALIASES}
        state_files: {
          "routing-fit/2026-W02.json": {flags: [], footer: {fable_rate: 1.5, other_rate: 0.25}}
          "routing-fit/2026-W03.json": {flags: [], footer: {fable_rate: 7, other_rate: 7}}
          "upkeep/digest.json": {}
        }
      }
      let monday = ["--now" (time-text $MONDAY)]
      let shown = run-digest [digest "--dry-run" ...$monday] $options
      assert ("Routing-fit 2026-W03: 0 flags." in $shown.printed.0.lines) $shown.stderr
      assert str contains $shown.stderr "# Routing-fit 2026-W03"
      assert ("orca bot item show 9 --json" in $shown.calls) ($shown.calls | str join "\n")
      assert equal ($shown.printed.0.lines | where {|line| $line starts-with "Merged" }) ["Merged: item 7."]
      assert equal (open --raw $"($shown.state)/routing-fit/2026-W03.json" | from json | get footer.other_rate) 7
      let run = run-digest [digest ...$monday] $options
      assert equal $run.exit_code 0 $run.stderr
      assert equal (open --raw $"($run.state)/routing-fit/2026-W03.json" | from json) {flags: [], footer: {fable_rate: null, other_rate: 3.25}}
      let table = open --raw $"($run.state)/routing-fit/2026-W03.md" | lines
      assert ($table | any {|row| $row starts-with "| implement.routine |" and $row =~ '\| 1000000 \| \$15\.00 \| 0% \| 0% \| 0 \|' }) ($table | str join "\n")
      assert ("The last four footers (Fable, other): 2026-W02 1.5/0.25, 2026-W03 -/3.25." in $table)
      let body = $run.bodies | where {|file| $file.name == "digest.md" } | get 0.text
      assert str contains $body $"Routing-fit 2026-W03: 0 flags; the table is ($run.state)/routing-fit/2026-W03.md."
      let off_row = $options | update transcripts {|all| $all.transcripts | update $session [(do $line 1 {model: claude-sonnet-test, output: 1, at: ($MONDAY - 1day), effort: low})] }
      let shown_off = run-digest [digest "--dry-run" ...$monday] $off_row
      assert ("Routing-fit: implement.routine: a worker ran off its row; a plumbing fault, not a routing one." in $shown_off.printed.0.lines) ($shown_off.printed.0.lines | str join "\n")
      let later = run-digest [digest "--dry-run" ...$monday] ($options | insert state_text {"routing-fit/from": $"(time-text ($MONDAY - 12hr))\n"})
      assert str contains $later.stderr "; 0 jobs closed."
      let after_monday = $options | update state_files {|all| $all.state_files | update "upkeep/digest.json" {digest_at: $LAST_DIGEST} }
      let tuesday = run-digest [digest] $after_monday
      assert equal [$tuesday.exit_code (glob $"($tuesday.state)/routing-fit/*" | length)] [0 2] $tuesday.stderr
      let shown_tuesday = run-digest [digest "--dry-run"] $after_monday
      assert not ($shown_tuesday.printed.0.lines | any {|line| $line starts-with "Routing-fit" }) $shown_tuesday.stderr
    }}
    {name: "digest: a routing-fit that cannot be read or saved is a failure beside a digest that still posts", run: {||
      let monday = [digest "--now" (time-text $MONDAY)]
      let unsaved = run-digest $monday {state_files: {"routing-fit": {}}}
      assert equal [$unsaved.exit_code $unsaved.printed.0.posted] [0 true] $unsaved.stderr
      let recorded = open --raw $"($unsaved.state)/upkeep/digest.json" | from json
      assert ($recorded.last_error starts-with "digest: routing-fit: ") $recorded.last_error
      let texts = [
        "FACTORY job repo=octo-dev/widgets issue=none login=octo-dev previous=none kind=change"
        "FACTORY dispatch k=1 role=implement row=routine model=opus effort=high dispatch=ctx_1 task=task_1 worktree=id:tree-1 created=yes state=ready lenses=none dropped=none need_ran=no fallback=none stopped=none retry_of=none"
      ]
      let answers = digest-answers {} {"7": {closed_at: ($MONDAY - 1day), texts: $texts}}
      let unread = run-digest [digest "--dry-run" ...($monday | skip 1)] {snapshot: {prices: {opus: "free"}}, answers: $answers}
      assert equal $unread.exit_code 0 $unread.stderr
      assert not ($unread.printed.0.lines | any {|line| $line starts-with "Routing-fit" })
      assert str contains $unread.stderr "digest: routing-fit: "
      let undated = run-digest [digest "--dry-run" ...($monday | skip 1)] {state_text: {"routing-fit/from": "soon"}}
      assert str contains $undated.stderr "digest: routing-fit: "
    }}
  ]
}

def main [] {
  let folder = mktemp --tmpdir --directory | path expand
  let policy_file = $folder | path join policy.toml
  shipped-policy-text | save $policy_file
  $env.SHIPPED_POLICY = load-policy $policy_file
  $env.CASE_FOLDERS = $folder
  $env.REAL_GIT_EXEC_PATH = ^git --exec-path | str trim

  let cases = [(helper-cases) (routing-cases) (detect-cases) (weekly-cases) (digest-cases) (usage-cases) (fit-cases)] | flatten
  let failures = $cases | par-each --keep-order {|case|
    try { do $case.run; null } catch {|problem| {name: $case.name, problem: ($problem.rendered? | default $problem.msg)} }
  } | compact
  rm --recursive $folder

  for failure in $failures { print $"FAILED ($failure.name)\n($failure.problem)" }
  print $"($cases | length) cases, ($failures | length) failed"
  if ($failures | is-not-empty) { exit 1 }
}
