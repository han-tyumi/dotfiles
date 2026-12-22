#!/usr/bin/env nu

# Tests of upkeep: its helpers in `lib.nu`, and `upkeep.nu detect` run against a stand-in
# for `orca` and `gh`, each in a folder of its own. No test runs `orca` or `gh`.
#
# Usage: nu --no-config-file .github/scripts/upkeep-tests.nu

use std/assert
use ../../dot_config/orca-factory/lib.nu *
use stand-in.nu *

const UPKEEP = path self ../../dot_config/orca-factory/upkeep.nu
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

# Runs `upkeep.nu detect` against the stand-in, in a folder of its own.
#
# `options`, all optional: `heads`, by repo, the changes to its head (`heads-answer`), every
# listed repo green and with no alert otherwise; `runs` and `jobs`, by repo, its rows of `gh
# run list` and by run id the jobs of `gh run view`; `alerts`, by repo, the alert rows;
# `issues`, by repo, the factory's issues; `rows`, the policy's repo rows in place of the
# usual ones; `answers`, more replies as [{call, replies}], read first; `detector`, the
# state file's record or text; `hold`, whether a hold file is there; `identity`, what the
# identity script prints, by default `claude-code:test-model`, or `identity_script`, the
# whole script.
#
# The result holds the exit code, both outputs, the `printed` lines as records, the `calls`
# as command lines, the `changes` among them, the `detector` state after the run, the text of
# each `bodies` file, and the `folder` and `state` paths.
def run-detect [arguments: list<string>, options: record = {}]: nothing -> record {
  let folder = mktemp --tmpdir-path $env.CASE_FOLDERS --directory | str replace --all '\' '/'
  let state = $"($folder)/state"
  let kind = $arguments | skip until {|argument| $argument == "--kind" } | get -o 1 | default ci-red
  let repos = [$REPO $REPORT_REPO $EXCLUDED_REPO $OFF_REPO "octo-dev/unlisted"]
  let heads = $options.heads? | default {}
  let per_repo = $repos | each {|repo|
    let runs = $options.runs? | default {} | get -o $repo | default []
    let jobs = $options.jobs? | default {} | get -o $repo | default {}
    let place = $repo | parse "{owner}/{name}" | first
    [
      {
        call: $"gh api graphql -f query=query { repository\(owner: \"($place.owner)\", name: \"($place.name)\"\)"
        replies: [(reply (heads-answer ($heads | get -o $repo | default {})))]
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
    ]
  } | flatten
  let defaults = [
    {call: "orca repo list", replies: [(repo-list $repos)]}
    {call: "gh api user", replies: [(reply "octo-dev\n")]}
    ...$per_repo
  ]
  write-stand-in $folder (($options.answers? | default []) ++ $defaults) --names [orca gh]
  let rows = $options.rows? | default {
    $REPO: {maintenance: issues}, $REPORT_REPO: {}, $EXCLUDED_REPO: {landing: excluded, maintenance: issues}
    $OFF_REPO: {maintenance: off}
  }
  $env.SHIPPED_POLICY | merge {repos: $rows} | to toml | save $"($folder)/policy.toml"
  let identity_script = $options.identity_script? | default $"#!/bin/sh\nprintf '%s' '($options.identity? | default 'claude-code:test-model')'\n"
  $identity_script | save $"($folder)/identity.sh"
  if "detector" in $options or ($options.hold? | default false) { mkdir $"($state)/upkeep" }
  if "detector" in $options {
    let text = if ($options.detector | describe) == "string" { $options.detector } else { $options.detector | to json }
    $text | save $"($state)/upkeep/($kind).json"
  }
  if ($options.hold? | default false) { "Held.\n" | save $"($state)/hold" }
  let run = with-env (path-first $folder) {
    cd $folder
    run-ext $nu.current-exe [
      "--no-config-file" $UPKEEP ...$arguments "--policy" $"($folder)/policy.toml" "--identity" $"($folder)/identity.sh"
      "--orca" (stand-in-path $folder orca) "--gh" (stand-in-path $folder gh) "--state" $state
    ]
  }
  let calls = calls-in $folder | each { str join " " | str replace --all '\' '/' }
  let detector_file = $"($state)/upkeep/($kind).json"
  $run | merge {
    printed: ($run.stdout | lines | each {|line| try { $line | from json } catch { $line } })
    calls: $calls
    changes: (changes-of $calls)
    detector: (if ($detector_file | path exists) { try { open --raw $detector_file | from json } catch { open --raw $detector_file } })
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
    {name: "detect: the weekly set and its kinds are not built, and a kind it does not know is misuse", run: {||
      for case in [[[detect "--check"] "upkeep.nu detect"] [[detect "--apply" "--kind" pins] "upkeep.nu detect --kind pins"] [[detect "--check" "--kind" routing] "upkeep.nu detect --kind routing"]] {
        let run = run-detect $case.0
        assert equal [$run.exit_code $run.printed $run.calls] [13 [{refused: "not built", part: $case.1}] []]
      }
      assert equal (run-detect [detect "--check" "--kind" dust]).exit_code 2
      assert equal (run-detect [detect "--kind" ci-red]).exit_code 2
      assert equal (run-detect [detect "--check" "--apply" "--kind" ci-red]).exit_code 2
    }}
  ]
}

def main [] {
  let folder = mktemp --tmpdir --directory | path expand
  let policy_file = $folder | path join policy.toml
  shipped-policy-text | save $policy_file
  $env.SHIPPED_POLICY = load-policy $policy_file
  $env.CASE_FOLDERS = $folder

  let cases = [(helper-cases) (detect-cases)] | flatten
  let failures = $cases | par-each --keep-order {|case|
    try { do $case.run; null } catch {|problem| {name: $case.name, problem: ($problem.rendered? | default $problem.msg)} }
  } | compact
  rm --recursive $folder

  for failure in $failures { print $"FAILED ($failure.name)\n($failure.problem)" }
  print $"($cases | length) cases, ($failures | length) failed"
  if ($failures | is-not-empty) { exit 1 }
}
