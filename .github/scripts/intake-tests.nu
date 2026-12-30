#!/usr/bin/env nu

# Tests of intake: its helpers in `lib.nu`, and `intake.nu check` and `claim` run against a
# stand-in for `orca` and `gh`, each in a folder of its own. No test runs `orca` or `gh`.
#
# Usage: nu --no-config-file .github/scripts/intake-tests.nu

use std/assert
use ../../dot_config/orca-factory/lib.nu *
use stand-in.nu *

const INTAKE = path self ../../dot_config/orca-factory/intake.nu
const REPO = "octo-dev/widgets"
const NO_INTAKE_REPO = "octo-dev/gadgets"
const EXCLUDED_REPO = "octo-dev/sprockets"
const JOB_COMMENT = "FACTORY job repo=octo-dev/widgets issue=none login=octo-dev previous=none kind=change"
const RECEIPT_NEXT = "Next: run orca bot item add for this job now."

def issue-url [number: int, repo: string = $REPO]: nothing -> string { $"https://github.com/($repo)/issues/($number)" }

# An issue as the search lists it.
def issue [number: int, title: string = "Mend the parser", repo: string = $REPO]: nothing -> record {
  {url: (issue-url $number $repo), number: $number, repository: {nameWithOwner: $repo}, title: $title}
}

# An issue as `select-issues` takes it.
def selectable [number: int, title: string = "Mend the parser", repo: string = $REPO]: nothing -> record {
  {url: (issue-url $number $repo), number: $number, repo: $repo, title: $title}
}

def time-text [time: datetime]: nothing -> string { $time | format date "%Y-%m-%dT%H:%M:%S%:z" }

def today []: nothing -> string { date now | format date "%Y-%m-%d" }

# A claim of the intake state, claimed this long ago.
def claim-of [age: duration, changes: record = {}]: nothing -> record {
  {claimed_at: (time-text ((date now) - $age)), requeues: 0, dropped: false} | merge $changes
}

# What `orca bot item show` prints for an open job item in this status.
def job-page [number: int, status: string]: nothing -> record {
  accepted {
    item: {
      number: $number, owner: {botId: bot-1}, title: "widgets: a job", status: ($status | str replace "-" "_")
      doneMeans: null, description: null, chat: {id: chat-job}, question: null, wait: null, links: []
    }
    events: [
      {id: e0, at: 1767603600000, kind: made, actor: {kind: bot, botId: bot-1, chatId: chat-job}, data: {cause: null}}
      {
        id: e1, at: 1767603600000, kind: commented, actor: {kind: bot, botId: bot-1, chatId: chat-job}
        data: {text: $JOB_COMMENT, answers: null, ask: null}
      }
    ]
  }
}

# Orca's repo list with each of these repos.
def repo-list [repos: list<string>]: nothing -> record {
  accepted {repos: ($repos | enumerate | each {|entry|
    {id: $"repo-($entry.index)", path: $"C:/Users/dev/($entry.item | path basename)", gitRemoteIdentity: {canonicalKey: $"github.com/($entry.item)"}}
  })}
}

# The calls that change something: a label, or mail.
def changes-of [calls: list<string>]: nothing -> list<string> {
  $calls | where {|call| ($call starts-with "gh issue edit") or ($call starts-with "orca orchestration send") }
}

# Runs an `intake.nu` subcommand against the stand-in, in a folder of its own.
#
# `options`, all optional: `issues`, what the search lists (each made by `issue`); `jobs`,
# the statuses of the bot's open job items; `links`, by issue URL, the items that link it,
# open or closed, each its status or {status, closed_at}; `views`, by issue URL, what `gh issue view` gives
# ({state, labels}, label names); `answers`, more replies as [{call, replies}], read first;
# `intake`, the intake state file's record or text; `hold`, whether a hold file is there;
# `usage`, a usage readings file; `files`, texts by path under the state folder, with
# `ages`, how long ago some of them last changed.
#
# The result holds the exit code, both outputs, the `printed` lines as records, the `calls`
# as command lines, the `changes` among them, the `intake` state after the run, and the
# `folder` and `state` paths.
def run-intake [arguments: list<string>, options: record = {}]: nothing -> record {
  let folder = mktemp --tmpdir-path $env.CASE_FOLDERS --directory | str replace --all '\' '/'
  let state = $"($folder)/state"
  let issues = $options.issues? | default [(issue 5)]
  let jobs = $options.jobs? | default []
  let job_numbers = $jobs | enumerate | each {|entry| 101 + $entry.index }
  let links = $options.links? | default {}
  let views = $options.views? | default {}
  let claimed = if ($options.intake? | describe) =~ '^record' { $options.intake.claims? | default {} | columns } else { [] }
  let linked = $issues | get url | append ($links | columns) | append ($views | columns) | append $claimed | uniq | each {|url|
    let statuses = $links | get -o $url | default []
    let rows = $statuses | enumerate | each {|entry|
      let link = if ($entry.item | describe) == "string" { {status: $entry.item} } else { $entry.item }
      let closed_at = if $link.closed_at? != null { ($link.closed_at | into int) // 1_000_000 }
      {number: (201 + $entry.index), status: ($link.status | str replace "-" "_"), closedAt: $closed_at}
    }
    let open_rows = $rows | where {|row| $row.status not-in [done canceled] }
    [
      {call: $"orca bot item list --bot Pallas --link ($url) --all", replies: [(accepted {items: $rows})]}
      {call: $"orca bot item list --bot Pallas --link ($url)", replies: [(accepted {items: $open_rows})]}
    ]
  } | flatten
  let viewed = $issues | get url | append ($views | columns) | uniq | where {|url| (issue-place $url) != null } | each {|url|
    let place = issue-place $url
    let view = $views | get -o $url | default {state: OPEN, labels: [pallas]}
    {
      call: $"gh issue view ($place.number) -R ($place.repo) --json labels,state"
      replies: [(reply ({state: $view.state, labels: ($view.labels | each {|name| {name: $name} })} | to json))]
    }
  }
  let defaults = [
    ...$linked
    ...$viewed
    ...($jobs | enumerate | each {|entry| {call: $"orca bot item show (101 + $entry.index) --json", replies: [(job-page (101 + $entry.index) $entry.item)]} })
    {call: "orca bot item list --bot Pallas --limit 100", replies: [(accepted {items: ($job_numbers | each {|number| {number: $number} })})]}
    {call: "orca repo list", replies: [(repo-list [$REPO $NO_INTAKE_REPO $EXCLUDED_REPO "octo-dev/unlisted"])]}
    {call: "gh api user", replies: [(reply "octo-dev\n")]}
    {call: "gh search issues", replies: [(reply ($issues | to json))]}
    {call: "gh issue edit", replies: [(reply "")]}
    {call: "orca orchestration send", replies: [(accepted {messageId: msg_1, next: $RECEIPT_NEXT})]}
  ]
  write-stand-in $folder (($options.answers? | default []) ++ $defaults) --names [orca gh]
  let rows = {repos: {$REPO: {}, $NO_INTAKE_REPO: {intake: false}, $EXCLUDED_REPO: {landing: excluded}}}
  $env.SHIPPED_POLICY | merge $rows | to toml | save $"($folder)/policy.toml"
  if $options.usage? != null { $options.usage | save-usage $"($folder)/usage.json" }
  if "intake" in $options or ($options.hold? | default false) or $options.files? != null { mkdir $state }
  if "intake" in $options {
    let text = if ($options.intake | describe) == "string" { $options.intake } else { $options.intake | to json }
    $text | save $"($state)/intake.json"
  }
  if ($options.hold? | default false) { "Held.\n" | save $"($state)/hold" }
  for file in ($options.files? | default {} | transpose name text) {
    let path = $"($state)/($file.name)"
    mkdir ($path | path dirname)
    if $file.text == null { mkdir $path } else { $file.text | save $path }
  }

  # A folder's time changes as files are written in it, so the ages come last, deepest first.
  for file in ($options.ages? | default {} | transpose name age | sort-by --reverse name) {
    touch --modified --timestamp ((date now) - $file.age) $"($state)/($file.name)"
  }
  let run = with-env (as-bot-stand-in $folder | merge (path-first $folder)) {
    run-ext $nu.current-exe [
      "--no-config-file" $INTAKE ...$arguments "--policy" $"($folder)/policy.toml" "--usage" $"($folder)/usage.json"
      "--orca" (stand-in-path $folder orca) "--gh" (stand-in-path $folder gh) "--state" $state
    ]
  }
  let calls = calls-in $folder | each { str join " " | str replace --all '\' '/' }
  let intake_file = $"($state)/intake.json"
  $run | merge {
    printed: ($run.stdout | lines | each {|line| try { $line | from json } catch { $line } })
    calls: $calls
    changes: (changes-of $calls)
    intake: (if ($intake_file | path exists) { try { open --raw $intake_file | from json } catch { null } })
    folder: $folder
    state: $state
  }
}

def stand-in-cases []: nothing -> list<any> {
  [
    {name: "the stand-in: it gets an argument as it was given", run: {||
      let folder = mktemp --tmpdir-path $env.CASE_FOLDERS --directory
      write-stand-in $folder [{call: "gh issue", replies: [(reply one)]}] --names [gh]
      let arguments = [issue 'a "b" & c | d' "%PATH% ^ (z)"]
      assert equal (run-ext (stand-in-path $folder gh) $arguments) (reply one)
      assert equal (calls-in $folder) [[gh ...$arguments]]
    }}
  ]
}

def helper-cases []: nothing -> list<any> {
  let now = 2026-01-05T12:00:00+00:00
  let facts = {state: OPEN, labels: [pallas-claimed], items: [], intake_label: pallas, claimed_label: pallas-claimed, now: $now}
  let claim = {claimed_at: ($now - 3hr), requeues: 0, dropped: false}
  [
    {name: "select-issues: only the listed repos, whatever their case", run: {||
      let issues = [(selectable 1) (selectable 2 "Mend it" "Octo-Dev/Gadgets") (selectable 3 "Mend it" "octo-dev/other")]
      assert equal (select-issues $issues [$REPO "octo-dev/gadgets"] | get number) [1 2]
      assert equal (select-issues $issues ["OCTO-DEV/WIDGETS"] | get number) [1]
      assert equal (select-issues $issues []) []
    }}
    {name: "select-issues: the owner's issues first, then security, ci-red and pins, each in the search's order", run: {||
      let issues = [
        (selectable 1 "[factory:pins] Bump node") (selectable 2 "[factory:ci-red] main is red") (selectable 3 "Mend the parser")
        (selectable 4 "[factory:security] Patch a library") (selectable 5 "[factory:other] Something") (selectable 6 "[factory:ci-red] main again")
        (selectable 7 "Add a flag")
      ]
      assert equal (select-issues $issues [$REPO] | get number) [3 5 7 4 2 6 1]
    }}
    {name: "free-slots: a waiting job holds a slot and a job that waits on the owner does not", run: {||
      let jobs = {|statuses| $statuses | each {|status| {status: $status} } }
      assert equal (free-slots 2 (do $jobs [planned in-progress])) 0
      assert equal (free-slots 2 (do $jobs [waiting])) 1
      assert equal (free-slots 2 (do $jobs [needs-you needs-you])) 2
      assert equal (free-slots 1 (do $jobs [planned waiting in-progress])) 0
      assert equal (free-slots 2 []) 2
    }}
    {name: "requeue-action: a claim with no item for over 2 hours is put back twice, then dropped", run: {||
      assert equal (requeue-action $claim $facts) requeue
      assert equal (requeue-action ($claim | update requeues 1) $facts) requeue
      assert equal (requeue-action ($claim | update requeues 2) $facts) drop
      assert equal (requeue-action ($claim | update claimed_at ($now - 2hr)) $facts) keep
      assert equal (requeue-action ($claim | update claimed_at ($now - 2hr - 1sec)) $facts) requeue
    }}
    {name: "requeue-action: an item that links the issue keeps the claim, until every one is closed", run: {||
      assert equal (requeue-action $claim ($facts | update items [{closed: false}])) keep
      assert equal (requeue-action $claim ($facts | update items [{closed: true} {closed: false}])) keep
      assert equal (requeue-action $claim ($facts | update items [{closed: true}])) remove
      assert equal (requeue-action ($claim | update requeues 2) ($facts | update items [{closed: true}])) remove
    }}
    {name: "requeue-action: a closed issue is forgotten, and a dropped claim once it loses the claimed label", run: {||
      assert equal (requeue-action $claim ($facts | update state CLOSED)) remove
      assert equal (requeue-action $claim ($facts | update state closed)) remove
      let dropped = $claim | update dropped true
      assert equal (requeue-action $dropped $facts) keep
      assert equal (requeue-action $dropped ($facts | update labels [pallas])) remove
      assert equal (requeue-action $dropped ($facts | update labels [])) remove
    }}
    {name: "requeue-action: an issue put back waits for a new claim and is not put back again", run: {||
      assert equal (requeue-action ($claim | update requeues 1) ($facts | update labels [pallas])) keep
    }}
    {name: "requeue-action: an issue with neither label is forgotten 2 hours after its claim", run: {||
      assert equal (requeue-action $claim ($facts | update labels [])) remove
      assert equal (requeue-action ($claim | update claimed_at ($now - 1hr)) ($facts | update labels [])) keep
    }}
    {name: "requeue-action: an item closed before the claim is an earlier run's and does not count", run: {||
      let earlier = {closed: true, closed_at: ($claim.claimed_at - 1day)}
      let later = {closed: true, closed_at: ($claim.claimed_at + 1hr)}
      assert equal (requeue-action $claim ($facts | update items [$earlier])) requeue
      assert equal (requeue-action ($claim | update claimed_at ($now - 1hr)) ($facts | update items [$earlier])) keep
      assert equal (requeue-action $claim ($facts | update items [$earlier $later])) remove
      assert equal (requeue-action $claim ($facts | update items [$earlier {closed: false, closed_at: null}])) keep
    }}
    {name: "requeue-action: a dropped claim whose issue the owner labelled again is forgotten", run: {||
      let dropped = $claim | update dropped true
      assert equal (requeue-action $dropped ($facts | update labels [pallas-claimed pallas])) remove
      assert equal (requeue-action $dropped $facts) keep
    }}
  ]
}

def check-cases []: nothing -> list<any> {
  [
    {name: "intake.nu: no subcommand prints the usage and exits 2", run: {||
      let run = run-ext $nu.current-exe ["--no-config-file" $INTAKE]
      assert equal [$run.exit_code $run.stdout] [2 ""]
      assert ($run.stderr starts-with "Usage: intake.nu ")
    }}
    {name: "check: an issue waits and a slot is free, so the run goes ahead, and the check is recorded", run: {||
      let run = run-intake [check]
      assert equal $run.exit_code 0 $run.stderr
      assert equal $run.printed [{due: true, waiting: 1, free: 2, left_today: 10}]
      assert equal $run.changes []
      assert equal $run.intake.consecutive_errors 0
      assert (($run.intake.last_check | into datetime) > ((date now) - 1min))
      assert equal $run.intake.last_ok $run.intake.last_check
    }}
    {name: "check: no free slot, no issue, or today's cap reached skips the run", run: {||
      let busy = run-intake [check] {jobs: [planned waiting]}
      assert equal [$busy.exit_code $busy.printed.0.due $busy.printed.0.free] [1 false 0]
      let asking = run-intake [check] {jobs: [needs-you needs-you in-progress]}
      assert equal [$asking.exit_code $asking.printed.0.free] [0 1]
      let none = run-intake [check] {issues: []}
      assert equal [$none.exit_code $none.printed.0.waiting] [1 0]
      let capped = run-intake [check] {intake: {day: {date: (today), count: 10}}}
      assert equal [$capped.exit_code $capped.printed.0.left_today] [1 0]
      let yesterday = run-intake [check] {intake: {day: {date: "2026-01-04", count: 10}}}
      assert equal [$yesterday.exit_code $yesterday.printed.0.left_today] [0 10]
      for run in [$busy $none $capped] { assert equal $run.intake.consecutive_errors 0 }
    }}
    {name: "check: only the issues of listed repos that take intake count", run: {||
      let elsewhere = [(issue 6 "Mend it" $NO_INTAKE_REPO) (issue 7 "Mend it" $EXCLUDED_REPO) (issue 8 "Mend it" "octo-dev/missing")]
      let run = run-intake [check] {issues: $elsewhere}
      assert equal [$run.exit_code $run.printed.0.waiting] [1 0]
      assert equal (run-intake [check] {issues: ($elsewhere | append (issue 5))}).printed.0.waiting 1
    }}
    {name: "check: only this machine's own claims are put back", run: {||
      let own = issue-url 5
      let run = run-intake [check] {
        issues: [], views: {$own: {state: OPEN, labels: [pallas-claimed]}}, intake: {claims: {$own: (claim-of 3hr)}}
      }
      assert equal $run.changes [
        "gh issue edit 5 -R octo-dev/widgets --add-label pallas"
        "gh issue edit 5 -R octo-dev/widgets --remove-label pallas-claimed"
      ]
      assert equal ($run.intake.claims | get $own | get requeues) 1
      assert equal ($run.calls | where {|call| $call starts-with "gh issue view" }) ["gh issue view 5 -R octo-dev/widgets --json labels,state"]
      let young = run-intake [check] {issues: [], views: {$own: {state: OPEN, labels: [pallas-claimed]}}, intake: {claims: {$own: (claim-of 1hr)}}}
      assert equal $young.changes []
      assert equal ($young.intake.claims | get $own | get requeues) 0
    }}
    {name: "check: a claim put back twice is dropped and its label left as it is", run: {||
      let own = issue-url 5
      let run = run-intake [check] {
        issues: [], views: {$own: {state: OPEN, labels: [pallas-claimed]}}, intake: {claims: {$own: (claim-of 3hr {requeues: 2})}}
      }
      assert equal $run.changes []
      assert equal ($run.intake.claims | get $own) (claim-of 3hr {requeues: 2, dropped: true} | update claimed_at ($run.intake.claims | get $own | get claimed_at))
    }}
    {name: "check: a claim whose only linking item is closed, or whose issue is closed, is removed and not put back", run: {||
      let own = issue-url 5
      let closed_item = run-intake [check] {
        issues: [], links: {$own: [done]}, views: {$own: {state: OPEN, labels: [pallas-claimed]}}, intake: {claims: {$own: (claim-of 3hr)}}
      }
      assert equal [$closed_item.changes ($closed_item.intake.claims)] [[] {}]
      let closed_issue = run-intake [check] {
        issues: [], views: {$own: {state: CLOSED, labels: [pallas-claimed]}}, intake: {claims: {$own: (claim-of 3hr)}}
      }
      assert equal [$closed_issue.changes ($closed_issue.intake.claims)] [[] {}]
      let started = run-intake [check] {
        issues: [], links: {$own: [in-progress]}, views: {$own: {state: OPEN, labels: [pallas-claimed]}}, intake: {claims: {$own: (claim-of 3hr)}}
      }
      assert equal [$started.changes ($started.intake.claims | columns)] [[] [$own]]
    }}
    {name: "check: under the owner's hold it records the check, runs nothing and skips", run: {||
      let run = run-intake [check] {hold: true, intake: {claims: {(issue-url 5): (claim-of 3hr)}, consecutive_errors: 2}}
      assert equal [$run.exit_code $run.printed $run.calls] [1 [{due: false, reason: held}] []]
      assert (($run.intake.last_check | into datetime) > ((date now) - 1min))
      assert equal [$run.intake.last_ok $run.intake.consecutive_errors] [null 2]
    }}
    {name: "check and claim: under the weekly hold nothing is claimed and no hold file is written", run: {||
      let weekly = usage-file {weekly: [[((date now) - 10min) 98 ((date now) + 1day)]]}
      let checked = run-intake [check] {usage: $weekly}
      assert equal [$checked.exit_code $checked.printed $checked.calls] [1 [{due: false, reason: "weekly limit at 98%"}] []]
      let claimed = run-intake [claim "--send"] {usage: $weekly}
      assert equal [$claimed.exit_code $claimed.printed $claimed.calls] [0 [{claimed: 0, reason: "weekly limit at 98%"}] []]
      for run in [$checked $claimed] { assert not ($"($run.state)/hold" | path exists) }
      let under = run-intake [check] {usage: (usage-file {weekly: [[((date now) - 10min) 96 ((date now) + 1day)]]})}
      assert equal $under.exit_code 0
    }}
    {name: "check: an error is recorded and counted, and exits 2", run: {||
      let earlier = {last_ok: "2026-01-05T09:00:00+00:00", consecutive_errors: 2}
      let run = run-intake [check] {answers: [{call: "gh search issues", replies: [(reply "" 1 "HTTP 502\n")]}], intake: $earlier}
      assert equal [$run.exit_code $run.stdout] [2 ""]
      assert equal ($run.stderr | str trim) "gh search issues failed: HTTP 502"
      assert equal [$run.intake.consecutive_errors $run.intake.last_error $run.intake.last_ok] [3 "gh search issues failed: HTTP 502" $earlier.last_ok]
      let next = run-intake [check] {intake: $run.intake}
      assert equal [$next.exit_code $next.intake.consecutive_errors] [0 0]
    }}
    {name: "check: a state file that does not parse is an error and is kept as it is", run: {||
      let run = run-intake [check] {intake: "{"}
      assert equal $run.exit_code 2
      assert str contains $run.stderr "does not parse"
      assert equal (open --raw $"($run.state)/intake.json") "{"
    }}
    {name: "check: a dry run puts nothing back and writes nothing", run: {||
      let own = issue-url 5
      let state = {claims: {$own: (claim-of 3hr)}}
      let run = run-intake [check "--dry-run"] {issues: [], views: {$own: {state: OPEN, labels: [pallas-claimed]}}, intake: $state}
      assert equal $run.changes []
      assert equal $run.intake $state
      assert str contains $run.stderr "Would run: "
    }}
    {name: "check: a claim that cannot be read is skipped and counted, and the others go on", run: {||
      let unread = issue-url 5
      let other = issue-url 6
      let run = run-intake [check] {
        issues: []
        answers: [{call: "gh issue view 5 ", replies: [(reply "" 1 "HTTP 502\n")]}]
        views: {$other: {state: OPEN, labels: [pallas-claimed]}}
        intake: {claims: {$unread: (claim-of 3hr), $other: (claim-of 3hr)}, consecutive_errors: 1, failing: check}
      }
      assert equal $run.exit_code 1 $run.stderr
      assert equal $run.changes [
        "gh issue edit 6 -R octo-dev/widgets --add-label pallas"
        "gh issue edit 6 -R octo-dev/widgets --remove-label pallas-claimed"
      ]
      assert equal [($run.intake.claims | get $unread | get requeues) ($run.intake.claims | get $other | get requeues)] [0 1]
      assert equal [$run.intake.consecutive_errors $run.intake.failing] [2 check]
      assert str contains $run.intake.last_error $"($unread): gh issue view 5 -R octo-dev/widgets failed: HTTP 502"
      assert equal $run.intake.last_ok null
    }}
    {name: "check: a claim whose job has not made its item yet holds a slot for 2 hours", run: {||
      let own = issue-url 9
      let views = {$own: {state: OPEN, labels: [pallas-claimed]}}
      let pending = run-intake [check] {jobs: [in-progress], views: $views, intake: {claims: {$own: (claim-of 1hr)}}}
      assert equal [$pending.exit_code $pending.printed.0.free] [1 0]
      let lists = $pending.calls | where {|call| $call starts-with "orca bot item list" and $call has "--limit 100" }
      assert not ($lists | last | str contains "--link") "the open jobs are read before the claims"
      let started = run-intake [check] {jobs: [in-progress], views: $views, links: {$own: [in-progress]}, intake: {claims: {$own: (claim-of 1hr)}}}
      assert equal $started.printed.0.free 1
      let earlier_run = {status: done, closed_at: ((date now) - 1day)}
      let rerun = run-intake [check] {jobs: [in-progress], views: $views, links: {$own: [$earlier_run]}, intake: {claims: {$own: (claim-of 1hr)}}}
      assert equal $rerun.printed.0.free 0
      let old = run-intake [check] {jobs: [in-progress], views: {$own: {state: OPEN, labels: [pallas]}}, intake: {claims: {$own: (claim-of 3hr)}}}
      assert equal $old.printed.0.free 1
      let dropped = run-intake [check] {jobs: [in-progress], views: $views, intake: {claims: {$own: (claim-of 1hr {dropped: true})}}}
      assert equal $dropped.printed.0.free 1
    }}
    {name: "check: an issue run again keeps its claim while the earlier run's item is closed", run: {||
      let own = issue-url 5
      let earlier_run = {status: done, closed_at: ((date now) - 1day)}
      let run = run-intake [check] {
        issues: [], links: {$own: [$earlier_run]}, views: {$own: {state: OPEN, labels: [pallas-claimed]}}, intake: {claims: {$own: (claim-of 1hr)}}
      }
      assert equal [$run.changes ($run.intake.claims | columns)] [[] [$own]]
    }}
    {name: "check: a dropped claim is forgotten once the owner labels the issue again", run: {||
      let own = issue-url 5
      let run = run-intake [check] {
        issues: [], views: {$own: {state: OPEN, labels: [pallas-claimed pallas]}}, intake: {claims: {$own: (claim-of 9hr {requeues: 2, dropped: true})}}
      }
      assert equal [$run.changes $run.intake.claims] [[] {}]
    }}
    {name: "check: a link in the search that is no plain issue link is left out", run: {||
      let pull = {url: "https://github.com/octo-dev/widgets/pull/5", number: 5, repository: {nameWithOwner: $REPO}, title: "A pull request"}
      let run = run-intake [check] {issues: [$pull (issue 6 "Mend it" "Octo-Dev/Widgets")]}
      assert equal [$run.exit_code $run.printed.0.waiting] [0 1]
    }}
  ]
}

def claim-cases []: nothing -> list<any> {
  [
    {name: "claim --send: each issue gets its label moved, a body and a new chat, in order, up to the free slots", run: {||
      let issues = [(issue 7 "[factory:pins] Bump node") (issue 5) (issue 6 "Add a flag")]
      let run = run-intake [claim "--send"] {issues: $issues, jobs: [in-progress]}
      assert equal $run.exit_code 0 $run.stderr
      let body_file = $"($run.state)/handoffs/octo-dev-widgets-5.md"
      assert equal $run.printed [{repo: $REPO, number: 5, body_file: $body_file, sent: true}]
      assert equal $run.changes [
        "gh issue edit 5 -R octo-dev/widgets --add-label pallas-claimed"
        "gh issue edit 5 -R octo-dev/widgets --remove-label pallas"
        $"orca orchestration send --to bot:Pallas --chat new --type handoff --subject Job: octo-dev/widgets#5 --body-file ($body_file) --json"
      ]
      assert equal (open --raw $body_file) (handoff-body {repo: $REPO, issue: (issue-url 5)})
      assert equal (handoff-record (open --raw $body_file)) {repo: $REPO, source: (issue-url 5), request_file: null, previous: null}
      assert equal ($run.intake.claims | columns) [(issue-url 5)]
      assert equal ($run.intake.claims | get (issue-url 5) | reject claimed_at) {requeues: 0, dropped: false}
      assert equal $run.intake.day {date: (today), count: 1}
      for text in [$run.stdout $run.stderr] { assert not ($text | str contains "Next:") }
    }}
    {name: "claim: without --send the issue is claimed and nothing is sent", run: {||
      let run = run-intake [claim] {issues: [(issue 5) (issue 6)]}
      assert equal ($run.printed | get sent) [false false]
      assert equal ($run.changes | where {|call| $call starts-with "orca" }) []
      assert equal $run.intake.day.count 2
    }}
    {name: "claim: today's cap limits the claims", run: {||
      let run = run-intake [claim "--send"] {issues: [(issue 5) (issue 6)], intake: {day: {date: (today), count: 9}}}
      assert equal ($run.printed | get number) [5]
      assert equal $run.intake.day.count 10
      let capped = run-intake [claim "--send"] {issues: [(issue 5)], intake: {day: {date: (today), count: 10}}}
      assert equal [$capped.printed $capped.changes] [[{claimed: 0, reason: "today's cap is reached"}] []]
      let full = run-intake [claim "--send"] {issues: [(issue 5)], jobs: [planned planned]}
      assert equal [$full.printed $full.changes] [[{claimed: 0, reason: "no free slot"}] []]
    }}
    {name: "claim: an issue an open item already links has its label moved, takes no slot and gets no chat", run: {||
      let run = run-intake [claim "--send"] {issues: [(issue 5) (issue 6)], links: {(issue-url 5): [in-progress]}, jobs: [planned]}
      assert equal ($run.printed | get number) [6]
      assert equal ($run.changes | where {|call| $call starts-with "gh issue edit" }) [
        "gh issue edit 5 -R octo-dev/widgets --add-label pallas-claimed"
        "gh issue edit 5 -R octo-dev/widgets --remove-label pallas"
        "gh issue edit 6 -R octo-dev/widgets --add-label pallas-claimed"
        "gh issue edit 6 -R octo-dev/widgets --remove-label pallas"
      ]
      assert equal ($run.intake.claims | columns) [(issue-url 6)]
    }}
    {name: "claim: an issue that is closed, unlabelled or claimed when read again is skipped", run: {||
      let views = {
        (issue-url 5): {state: CLOSED, labels: [pallas]}, (issue-url 6): {state: OPEN, labels: []}
        (issue-url 7): {state: OPEN, labels: [pallas pallas-claimed]}
      }
      let claims = {(issue-url 7): (claim-of 1hr)}
      let run = run-intake [claim "--send"] {issues: [(issue 5) (issue 6) (issue 7)], views: $views, intake: {claims: $claims}, jobs: []}
      assert equal [$run.exit_code $run.printed $run.changes] [0 [{claimed: 0, reason: "no issue waits"}] []]
    }}
    {name: "claim: a label that cannot be moved is recorded and that issue skipped", run: {||
      let refused = {call: "gh issue edit 5 ", replies: [(reply "" 1 "label not found\n")]}
      let run = run-intake [claim "--send"] {issues: [(issue 5) (issue 6)], answers: [$refused]}
      assert equal $run.exit_code 1
      assert equal ($run.printed | get number) [6]
      assert equal ($run.intake.claims | columns) [(issue-url 6)]
      assert str contains $run.intake.last_error "gh issue edit 5 -R octo-dev/widgets --add-label pallas-claimed failed: label not found"
      assert not ($"($run.state)/handoffs/octo-dev-widgets-5.md" | path exists)
      assert equal ($run.changes | where {|call| $call starts-with "gh issue edit 5 " }) [
        "gh issue edit 5 -R octo-dev/widgets --add-label pallas-claimed"
      ]
    }}
    {name: "claim --send: a send Orca refuses keeps the claim, says so and exits 1", run: {||
      let refused = {call: "orca orchestration send", replies: [(declined chat_busy)]}
      let run = run-intake [claim "--send"] {answers: [$refused]}
      assert equal $run.exit_code 1
      assert equal $run.printed [{repo: $REPO, number: 5, body_file: $"($run.state)/handoffs/octo-dev-widgets-5.md", sent: false, refused: chat_busy}]
      assert equal ($run.intake.claims | columns) [(issue-url 5)]
      assert equal ($run.stderr | str trim) "chat_busy: Orca says chat_busy"
    }}
    {name: "claim: a claim put back keeps its count, and a dropped one starts again", run: {||
      let requeued = run-intake [claim] {intake: {claims: {(issue-url 5): (claim-of 5hr {requeues: 1})}}}
      assert equal ($requeued.intake.claims | get (issue-url 5) | get requeues) 1
      let relabelled = run-intake [claim] {intake: {claims: {(issue-url 5): (claim-of 5hr {requeues: 2, dropped: true})}}}
      assert equal ($relabelled.intake.claims | get (issue-url 5) | reject claimed_at) {requeues: 0, dropped: false}
    }}
    {name: "claim: under the owner's hold it claims nothing and calls nothing", run: {||
      let run = run-intake [claim "--send"] {hold: true}
      assert equal [$run.exit_code $run.printed $run.calls] [0 [{claimed: 0, reason: held}] []]
    }}
    {name: "claim: a dry run moves no label, sends nothing and writes nothing", run: {||
      let run = run-intake [claim "--send" "--dry-run"]
      assert equal [$run.exit_code $run.changes $run.intake] [0 [] null]
      assert equal $run.printed [{repo: $REPO, number: 5, body_file: $"($run.state)/handoffs/octo-dev-widgets-5.md", sent: false, dry_run: true}]
      assert (($run.stderr | lines | where {|line| $line starts-with "Would run: " } | length) == 3) $run.stderr
      assert not ($"($run.state)/handoffs" | path exists)
    }}
    {name: "claim: what the chats left under the state folder goes once it has not changed for 14 days", run: {||
      let files = {
        "draft/old-folder": null, "draft/old-folder/request.md": "Old.\n", "draft/new-folder": null, "draft/new-folder/request.md": "New.\n"
        "handoffs/old.md": "Old.\n", "handoffs/new.md": "New.\n", "bodies/old.md": "Old.\n", "events-off/octo-dev-widgets.json": "{}"
        "health/old.json": "{}", "notes/kept-folder": null, "notes/kept-folder/old.md": "Old.\n", "notes/kept-folder/new.md": "New.\n"
      }
      let ages = {
        "draft/old-folder/request.md": 15day, "draft/old-folder": 15day, "draft/new-folder": 15day, "handoffs/old.md": 15day
        "handoffs/new.md": 13day, "bodies/old.md": 20day, "events-off/octo-dev-widgets.json": 15day, "health/old.json": 30day
        "notes/kept-folder/old.md": 20day, "notes/kept-folder": 20day
      }
      let run = run-intake [claim] {issues: [], files: $files, ages: $ages}
      assert equal $run.exit_code 0 $run.stderr
      for gone in ["draft/old-folder" "handoffs/old.md" "bodies/old.md" "events-off/octo-dev-widgets.json"] {
        assert not ($"($run.state)/($gone)" | path exists) $gone
      }
      for kept in ["draft/new-folder/request.md" "handoffs/new.md" "health/old.json" "notes/kept-folder/old.md"] {
        assert ($"($run.state)/($kept)" | path exists) $kept
      }
      let dry = run-intake [claim "--dry-run"] {issues: [], files: $files, ages: $ages}
      assert ($"($dry.state)/handoffs/old.md" | path exists)
    }}
    {name: "claim: the notes of an item that is still open are kept however old", run: {||
      let files = {"notes/101-1.md": "Open.\n", "notes/99-1.md": "Closed.\n", "notes/stray.md": "Stray.\n"}
      let ages = {"notes/101-1.md": 20day, "notes/99-1.md": 20day, "notes/stray.md": 20day}
      let run = run-intake [claim] {issues: [], jobs: [in-progress], files: $files, ages: $ages}
      assert equal $run.exit_code 0 $run.stderr
      assert ($"($run.state)/notes/101-1.md" | path exists)
      assert not ($"($run.state)/notes/99-1.md" | path exists)
      assert not ($"($run.state)/notes/stray.md" | path exists)
    }}
    {name: "claim: the claim is recorded before the label moves, and a move that fails puts the record back", run: {||
      let kept = {call: "gh issue edit 5 ", replies: [(reply "")], keep: "state/intake.json"}
      let run = run-intake [claim "--send"] {answers: [$kept]}
      let at_move = glob $"($run.folder)/kept/*.json" | first | open --raw $in | from json
      assert equal ($at_move.claims | columns) [(issue-url 5)]
      assert equal $at_move.day.count 1
      let earlier = claim-of 9hr {requeues: 2, dropped: true}
      let refused = {call: "gh issue edit 5 ", replies: [(reply "" 1 "label not found\n")]}
      let failed = run-intake [claim "--send"] {answers: [$refused], intake: {claims: {(issue-url 5): $earlier}, day: {date: (today), count: 3}}}
      assert equal $failed.exit_code 1
      assert equal [($failed.intake.claims | get (issue-url 5)) $failed.intake.day] [$earlier {date: (today), count: 3}]
    }}
    {name: "claim: a label that does not come off puts the record back, and the issue is taken the next time", run: {||
      let refused = {call: "gh issue edit 5 ", replies: [(reply "") (reply "" 1 "no network\n")]}
      let run = run-intake [claim "--send"] {answers: [$refused]}
      assert equal [$run.exit_code $run.intake.claims] [1 {}]
      assert str contains $run.intake.last_error "gh issue edit 5 -R octo-dev/widgets --remove-label pallas failed: no network"
      let half_moved = {(issue-url 5): {state: OPEN, labels: [pallas pallas-claimed]}}
      assert equal ((run-intake [claim "--send"] {views: $half_moved, intake: $run.intake}).printed | get number) [5]
    }}
    {name: "claim: an issue carrying both labels is taken while no live claim names it", run: {||
      let both = {(issue-url 5): {state: OPEN, labels: [pallas-claimed pallas]}}
      let fresh = run-intake [claim "--send"] {views: $both}
      assert equal ($fresh.printed | get number) [5]
      assert equal ($fresh.changes | first 2) [
        "gh issue edit 5 -R octo-dev/widgets --add-label pallas-claimed"
        "gh issue edit 5 -R octo-dev/widgets --remove-label pallas"
      ]
      let after_drop = run-intake [claim "--send"] {views: $both, intake: {claims: {(issue-url 5): (claim-of 9hr {requeues: 2, dropped: true})}}}
      assert equal ($after_drop.intake.claims | get (issue-url 5) | reject claimed_at) {requeues: 0, dropped: false}
      let live = run-intake [claim "--send"] {views: $both, intake: {claims: {(issue-url 5): (claim-of 1hr)}}, jobs: []}
      assert equal [$live.printed $live.changes] [[{claimed: 0, reason: "no issue waits"}] []]
    }}
    {name: "claim: with an app set up, its issues wait too, and it moves the label", run: {||
      let answers = [
        {call: "gh search issues --author @me", replies: [(reply ([(issue 6)] | to json))]}
        {call: "gh search issues --app octo-bot", replies: [(reply ([(issue 5)] | to json))]}
      ]
      let run = run-intake [claim "--send"] {files: $APP_FILE, issues: [(issue 5) (issue 6)], answers: $answers}
      assert equal ($run.printed | get number | sort) [5 6] $run.stderr
      assert equal (calls-as-app $run.folder | sort) ([5 6] | each {|number|
        ["--add-label pallas-claimed" "--remove-label pallas"] | each {|change|
          $"token-for-octo-dev/widgets: gh issue edit ($number) -R octo-dev/widgets ($change)"
        }
      } | flatten)
      let plain = run-intake [claim "--send"]
      assert equal ($plain.calls | where $it starts-with "gh search issues" | length) 1
      assert equal (calls-as-app $plain.folder) []
    }}
    {name: "claim: a failure counts as check's does, and only a claim that fails in nothing ends the count", run: {||
      let refused = {call: "gh issue edit 5 ", replies: [(reply "" 1 "label not found\n")]}
      let first = run-intake [claim] {answers: [$refused], intake: {consecutive_errors: 3, failing: claim}}
      assert equal [$first.intake.consecutive_errors $first.intake.failing] [4 claim]
      let checked = run-intake [check] {intake: $first.intake}
      assert equal [$checked.exit_code $checked.intake.consecutive_errors] [0 4]
      let searched = run-intake [claim] {answers: [{call: "gh search issues", replies: [(reply "" 1 "HTTP 502\n")]}], intake: $checked.intake}
      assert equal [$searched.exit_code $searched.intake.consecutive_errors $searched.intake.last_error] [1 5 "gh search issues failed: HTTP 502"]
      let mended = run-intake [claim] {intake: $searched.intake}
      assert equal [$mended.exit_code $mended.intake.consecutive_errors $mended.intake.failing] [0 0 null]
      let check_failing = run-intake [claim] {intake: {consecutive_errors: 2, failing: check}}
      assert equal $check_failing.intake.consecutive_errors 2
    }}
    {name: "claim: a lock another claim holds stops this one, and a lock over 10 minutes old is broken", run: {||
      let held = run-intake [claim "--send"] {files: {"intake.lock": "{}"}}
      assert equal [$held.exit_code $held.printed $held.calls] [0 [{claimed: 0, reason: "another claim is running"}] []]
      assert equal (open --raw $"($held.state)/intake.lock") "{}"
      let stale = run-intake [claim "--send"] {files: {"intake.lock": "{}"}, ages: {"intake.lock": 11min}}
      assert equal ($stale.printed | get number) [5]
      assert not ($"($stale.state)/intake.lock" | path exists)
      let plain = run-intake [claim "--send"]
      assert not ($"($plain.state)/intake.lock" | path exists)
      let failed = run-intake [claim] {answers: [{call: "gh search issues", replies: [(reply "" 1 "HTTP 502\n")]}]}
      assert equal $failed.exit_code 1
      assert not ($"($failed.state)/intake.lock" | path exists)
    }}
  ]
}

def main [] {
  let folder = mktemp --tmpdir --directory | path expand
  let policy_file = $folder | path join policy.toml
  shipped-policy-text | save $policy_file

  # The cases count free slots, so the limit on jobs is theirs and not the shipped one.
  $env.SHIPPED_POLICY = load-policy $policy_file | update factory.max_jobs 2
  $env.CASE_FOLDERS = $folder

  let cases = [(stand-in-cases) (helper-cases) (check-cases) (claim-cases)] | flatten
  let failures = $cases | par-each --keep-order {|case|
    try { do $case.run; null } catch {|problem| {name: $case.name, problem: ($problem.rendered? | default $problem.msg)} }
  } | compact
  rm --recursive $folder

  for failure in $failures { print $"FAILED ($failure.name)\n($failure.problem)" }
  print $"($cases | length) cases, ($failures | length) failed"
  if ($failures | is-not-empty) { exit 1 }
}
