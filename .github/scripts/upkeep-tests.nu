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

# The repository query's answer for a head.
def heads-answer [changes: record = {}]: nothing -> string {
  let head = {sha: $SHA, checked: true, alerts: false, open_alerts: 0, private: true} | merge $changes
  {
    data: {repository: {
      isPrivate: $head.private, hasVulnerabilityAlertsEnabled: $head.alerts
      defaultBranchRef: {name: main, target: {
        oid: $head.sha, committedDate: "2026-01-05T09:00:00Z"
        statusCheckRollup: (if $head.checked { {state: FAILURE} })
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

# The Snapshot block of a routing.md that a test writes, with `checked` today and the aliases
# and series the stand-in gives, changed by `changes`.
def snapshot-text [changes: record = {}]: nothing -> string {
  let snapshot = {
    checked: (date now | format date "%Y-%m-%d" | into datetime)
    orca: "1.4.316", claude: "2.1.351 (Claude Code)", ids: [claude-haiku-5-5]
    series: [$USAGE_KEYS.weekly $USAGE_KEYS.fable]
    aliases: {opus: claude-opus-5-5, fable: claude-fable-5-2, sonnet: claude-sonnet-5-5, haiku: claude-haiku-5-5}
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

# Runs `upkeep.nu detect` against the stand-in, in a folder of its own, from a copy of the
# script beside a routing.md of the test's.
#
# `options`, all optional: `heads`, by repo, the changes to its head (`heads-answer`), every
# listed repo green and with no alert otherwise; `runs` and `jobs`, by repo, its rows of `gh
# run list` and by run id the jobs of `gh run view`; `alerts`, by repo, the alert rows;
# `issues`, by repo, the factory's issues; `outdated` and `current`, by repo, what mise
# prints for its clone; `backends`, by tool, its `mise tool` backend; `releases`, by GitHub
# repo, its newest tag; `branches`, by repo, its ref nodes; `worktrees`, Orca's worktree
# rows; `snapshot`, changes to the routing.md Snapshot; `state_files`, by path under the
# state folder, records written there as JSON; `rows`, the policy's repo rows in
# place of the usual ones; `answers`, more replies as [{call, replies}], read first;
# `detector`, the state file's record or text for the kind run (`pins` without a kind), and
# `routing`, the `routing` detector's record, by default one whose pages were read today;
# `hold`, whether a hold file is there; `identity`, what the identity script prints, by
# default `claude-code:test-model`, or `identity_script`, the whole script.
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
    {call: "orca agent models", replies: [(reply (fixture agent-models.json | to json))]}
    {call: "orca --version", replies: [(reply "1.4.316\n")]}
    {call: "claude --version", replies: [(reply "2.1.351 (Claude Code)\n")]}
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
  usage-file {weekly: [], fable: []} | save-usage $"($folder)/usage.json"
  let rows = $options.rows? | default {
    $REPO: {maintenance: issues}, $REPORT_REPO: {}, $EXCLUDED_REPO: {landing: excluded, maintenance: issues}
    $OFF_REPO: {maintenance: off}
  }
  $env.SHIPPED_POLICY | merge {repos: $rows} | to toml | save $"($folder)/policy.toml"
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
  let run = with-env (path-first $folder) {
    cd $folder
    run-ext $nu.current-exe [
      "--no-config-file" $"($folder)/upkeep.nu" ...$arguments "--policy" $"($folder)/policy.toml" "--identity" $"($folder)/identity.sh"
      "--orca" (stand-in-path $folder orca) "--gh" (stand-in-path $folder gh) "--git" (stand-in-path $folder git)
      "--mise" (stand-in-path $folder mise) "--claude" (stand-in-path $folder claude) "--usage" $"($folder)/usage.json"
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
  let versions = {orca: "1.4.316", claude: "2.1.351 (Claude Code)"}
  {
    models: (model-records (fixture agent-models.json | get result)), series: [$USAGE_KEYS.weekly $USAGE_KEYS.fable]
    fit: [], versions: $versions, proof: ($versions | insert unproven []), pages: null, now: 2027-01-10T09:00:00+00:00
  } | merge $changes
}

# Claude's models as Orca lists them with `opus` resolving to another id.
def repinned-models [opus: string = "claude-opus-5-6"]: nothing -> list<any> {
  (routing-facts).models | each {|model| if $model.id == "opus" { $model | update resolved $opus } else { $model } }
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
      assert equal (routing-keys {models: (do $moved claude-opus-5-6)}) ["T1:opus=claude-opus-5-6"]
      assert equal (routing-keys {models: (do $moved claude-opus-5-7)}) ["T1:opus=claude-opus-5-7"]
      assert equal (routing-keys {models: ((routing-facts).models | where id != sonnet)}) ["T1:sonnet=none"]
      let finding = detect-routing (shipped-snapshot) (routing-facts {models: (do $moved claude-opus-5-6)})
      assert equal $finding [{repo: "-", kind: routing, key: "T1:opus=claude-opus-5-6", line: "routing: review due (T1:opus=claude-opus-5-6)", values: null}]
    }}
    {name: "detect-routing: T2 and T3 read the Snapshot's own rows, never the 5.6 rows beside them", run: {||
      let pages = fixture-pages
      let changed = {|page, from, to| $pages | upsert $page {status: 200, body: ($pages | get $page | get body | str replace $from $to)} }
      let effort = do $changed models '| `high` | `medium` |' '| `xhigh` | `medium` |'
      assert equal (routing-keys {pages: $effort}) ["T2:fable.api=xhigh"]
      let priced = do $changed pricing '| Claude Opus 5.5 | $4 / MTok' '| Claude Opus 5.5 | $5 / MTok'
      assert equal (routing-keys {pages: $priced}) ["T3:opus.input=5"]
      let newer = do $changed pricing '| Claude Opus 5.6 | $4 / MTok | $5 / MTok' '| Claude Opus 5.6 | $6 / MTok | $7 / MTok'
      assert equal (routing-keys {pages: $newer}) []
      let haiku = do $changed pricing '$0.05 / MTok | $2.50 / MTok' '$0.05 / MTok | $3 / MTok'
      assert equal (routing-keys {pages: $haiku}) ["T3:haiku_long.output=3"]
      let bullet = do $changed model_config '* `xhigh`: Opus 4.7' '* `xhigh`: Opus 4.7 and Haiku 5.5'
      let moved = $bullet | upsert model_config {status: 200, body: ($bullet.model_config.body | str replace ', and Haiku 5.5' '')}
      assert equal (routing-keys {pages: $moved}) ["T2:haiku.claude_code=xhigh"]
    }}
    {name: "detect-routing: a page that no longer matches or does not answer 200 changed shape, and one with no answer says nothing", run: {||
      let pages = fixture-pages
      let url = (shipped-snapshot).pages.pricing
      let shape = $"shape:($url):2027-01"
      let dashed = $pages | upsert pricing {status: 200, body: ($pages.pricing.body | str replace '| Claude Opus 5.5 |' '| Claude Opus 5-5 |')}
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
      let versions = {orca: "1.4.320", claude: "2.1.351 (Claude Code)"}
      assert equal (routing-keys {versions: $versions}) ["T6:1.4.320/2.1.351 (Claude Code)"]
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
      let repinned = shipped-snapshot | upsert aliases.opus claude-opus-5-6
      let keys = {|body| detect-routing $repinned (routing-facts {models: (repinned-models), pages: ($pages | upsert pricing {status: 200, body: $body})}) | get key }
      let body = $pages.pricing.body
      assert equal (do $keys $body) []
      assert equal (do $keys ($body | str replace '| Claude Opus 5.6 | $4 / MTok' '| Claude Opus 5.6 | $5 / MTok')) ["T3:opus.input=5"]
      assert equal (do $keys ($body | str replace '| Claude Opus 5.5 | $4 / MTok' '| Claude Opus 5.5 | $5 / MTok')) []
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
      assert equal $admitted.changes [$"gh issue create -R ($REPO) --title [factory:ci-red] main red at ($short) --body-file ($admitted.state)/bodies/upkeep-ci-red.md --label factory"]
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
        assert str contains $run.detector.last_error "printed no one identity of the form harness:model, so no issue is opened"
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
      assert ($run.calls | any {|call| $call ends-with "--label factory" })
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
      assert equal ($run.calls | where {|call| $call starts-with "orca bot item list --bot Munt Machine --status done,canceled" } | length) 1
      assert ($run.calls | any {|call| $call starts-with "orca bot item list --bot Munt Machine --limit 100" })
      assert ($run.calls | any {|call| $call starts-with "gh api graphql --paginate --slurp -f owner=octo-dev -f name=widgets -f query=" })
      let cut = {call: "orca worktree list", replies: [(accepted {worktrees: [], truncated: true})]}
      let failed = run-detect [detect "--check" "--kind" pins] {answers: [$cut]}
      assert equal [$failed.exit_code $failed.printed.0.failed $failed.detector.counts?] [1 1 null]
      assert str contains $failed.detector.last_error "worktree list truncated"
    }}
    {name: "detect --kind routing: a trigger is a line on the Orca side, never an issue", run: {||
      let run = run-detect [detect "--apply" "--kind" routing] {snapshot: {aliases: {opus: claude-opus-5-4}}}
      assert equal $run.exit_code 0 $run.stderr
      assert equal $run.printed [{repo: "-", kind: routing, key: "T1:opus=claude-opus-5-5", done: reported, line: "routing: review due (T1:opus=claude-opus-5-5)"}]
      assert equal ($run.routing.findings | get key) ["T1:opus=claude-opus-5-5"]
      assert not ($run.calls | any {|call| $call starts-with "gh " })
      let proof = {"routing-proof.json": {orca: "1.4.300", claude: "2.1.351 (Claude Code)", at: "2026-12-01", unproven: []}}
      let stale = run-detect [detect "--check" "--kind" routing] {state_files: $proof}
      assert equal [$stale.exit_code $stale.printed.0.reported] [1 1]
      assert equal ($stale.routing.findings | get key) ["T6:1.4.316/2.1.351 (Claude Code)"]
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
        {call: "orca bot item list --bot Munt Machine --limit 100", replies: [(accepted {items: [{number: 9}]})]}
        {call: "orca bot item show 9", replies: [(accepted $page)]}
      ]
      let run = run-detect [detect "--check" "--kind" pins] {worktrees: $worktrees, answers: $answers}
      assert equal [$run.exit_code $run.printed.0.failed] [1 0] $run.stderr
      assert ($run.calls | any {|call| $call starts-with "orca bot item show 9" })
      assert not ($run.calls | any {|call| $call starts-with "orca bot item list --bot Munt Machine --status done,canceled" })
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

def main [] {
  let folder = mktemp --tmpdir --directory | path expand
  let policy_file = $folder | path join policy.toml
  shipped-policy-text | save $policy_file
  $env.SHIPPED_POLICY = load-policy $policy_file
  $env.CASE_FOLDERS = $folder
  $env.REAL_GIT_EXEC_PATH = ^git --exec-path | str trim

  let cases = [(helper-cases) (routing-cases) (detect-cases) (weekly-cases)] | flatten
  let failures = $cases | par-each --keep-order {|case|
    try { do $case.run; null } catch {|problem| {name: $case.name, problem: ($problem.rendered? | default $problem.msg)} }
  } | compact
  rm --recursive $folder

  for failure in $failures { print $"FAILED ($failure.name)\n($failure.problem)" }
  print $"($cases | length) cases, ($failures | length) failed"
  if ($failures | is-not-empty) { exit 1 }
}
