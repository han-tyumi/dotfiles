#!/usr/bin/env nu

# Tests of what the factory tells of a job: the steps, the text at the top of an ask and the
# comment on the pull request. They run on states built here; when and where a job writes them
# is in `factory-tests.nu`.
#
# Usage: nu --no-config-file .github/scripts/history-tests.nu [--only <regex on case names>]

use std/assert
use ../../dot_config/orca-factory/history.nu *

const REPO = "octo-dev/widgets"
const STATE = {
  repo: $REPO, source: "https://github.com/octo-dev/widgets/issues/5", kind: change, created_at: "2026-01-05T09:00:00Z"
  closed: false, closed_how: null, closed_at: null, last_order: 90
  pr: null, dispatches: [], followups: [], reports: [], notes: [], asks: [], waits: []
}
const PASS = {role: review, outcome: done, verdict: pass, must: 0, should: 0, nit: 0}

# The time a step has whose order is this.
def time-of [order: int]: nothing -> string { ("2026-01-05T09:00:00Z" | into datetime) + ($order * 1min) | format date "%+" }

def dispatch [order: int, k: int, role: string, changes: record = {}]: nothing -> record {
  {order: $order, at: (time-of $order), k: $k, role: $role, row: standard, model: sonnet, dispatch: $"d($k)", link_state: completed, foreign: false} | merge $changes
}

def report [order: int, k: int, fields: record, text: string = ""]: nothing -> record {
  {order: $order, at: (time-of $order), dispatch: $"d($k)", role: implement, outcome: done, risk: low, text: $text} | merge $fields
}

# The report of an investigator who could not go on for this reason.
def blocked-report [reason: string]: nothing -> string {
  [
    "FACTORY-REPORT v1" "Role: investigate  Item: 12  Start: 3" "Outcome: blocked" "Class: ok" "Risk: none" "Assumptions: 0"
    "Fix: none" "Recommend: none" $"Next: ($reason)" ""
  ] | str join "\n"
}

def followup [order: int, k: int, kind: string]: nothing -> record {
  {order: $order, at: (time-of $order), k: $k, kind: $kind}
}

def ask [order: int, code: any, answer: any = null, question: string = "Which way?\n   - Approve (recommended)\n   - Stop"]: nothing -> record {
  {
    order: $order, at: (time-of $order), code: $code, prompt: "Which way?", question: $question
    answer: (if $answer != null { {order: ($order + 1), at: (time-of ($order + 1)), text: $answer} })
  }
}

# A job that was built, reviewed with findings, mended and passed, and is ready.
def mended [findings: string = "- must: It drops the last row.\n- nit: A typo."]: nothing -> record {
  $STATE | merge {
    pr: {number: 7, base: main, order: 3, at: (time-of 3)}
    dispatches: [(dispatch 1 1 implement) (dispatch 5 2 review {model: opus})]
    followups: [(followup 7 1 fix) (followup 9 2 rereview)]
    reports: [
      (report 4 1 {})
      (report 6 2 ($PASS | merge {verdict: changes, must: 1, nit: 1}) $"## Findings\n\n($findings)\n")
      (report 8 1 {} "## Left open\n\n- The typo: it is a name.\n")
      (report 10 2 $PASS "## Findings\n\nnone\n")
    ]
    asks: [(ask 11 merge)]
  }
}

def steps-of [state: record]: nothing -> list<any> { history-steps $state $state.reports }

def comment-of [state: record, mark: string = ""]: nothing -> string {
  history-comment $state $state.reports $mark
}

def cases []: nothing -> list<any> {
  [
    {name: "history-steps: each step of the workers, in order, with what came of it", run: {||
      let steps = steps-of (mended)
      assert equal ($steps.title) [
        "Started, from issue #5" "Built it" "Opened pull request #7" "Review 1" "Worked on the findings" "Review 2" "Ready for you"
      ]
      assert equal ($steps.outcome) [null null null "asked for changes, 1 must-fix, 1 nit" null "passed, nothing found" null]
      assert equal ($steps | get 3.findings) ["must: It drops the last row." "nit: A typo."]
      assert equal ($steps | get 4.left) ["The typo: it is a name."]
    }}
    {name: "history-steps: a look for ideas is told as one, with how many it found", run: {||
      let looked = $STATE | merge {kind: scout, dispatches: [(dispatch 1 1 plan)]}
      for case in [[count outcome]; [2 "found 2 ideas"] [1 "found 1 idea"] [0 "found nothing new"]] {
        let fields = {role: plan, recommend: none, slices: 0, ideas: 2, added: $case.count}
        let step = steps-of ($looked | update reports [(report 2 1 $fields)]) | last
        assert equal [$step.title $step.outcome] ["Looked for ideas" $case.outcome]
      }
      let running = steps-of ($looked | update dispatches [(dispatch 1 1 plan {link_state: working})]) | last
      assert equal $running.title "Looking for ideas"
    }}
    {name: "history-steps: a consult's briefs are told as answers, until it is built", run: {||
      let consult = $STATE | merge {source: null, kind: consult, asked_kind: consult, kind_order: null}
      let nothing = {recommend: none, slices: 0}
      for worker in [[role found]; [plan {role: plan, recommend: standard, slices: 1}] [investigate {role: investigate, recommend: routine, fix: yes}]] {
        let state = $consult | update dispatches [(dispatch 1 1 $worker.role)]
        let told = {|changes| steps-of ($state | merge $changes) | last | select title outcome }
        assert equal (do $told {reports: [(report 2 1 $worker.found)]}) {title: "Answered the question", outcome: null}
        assert equal (do $told {reports: [(report 2 1 ($worker.found | merge $nothing))]}) {title: "Answered the question", outcome: null}
        assert equal (do $told {reports: [(report 2 1 ($worker.found | update role $worker.role | insert outcome blocked))]}) {
          title: "Worked on the question", outcome: "could not go on"
        }
        assert equal (do $told {dispatches: [(dispatch 1 1 $worker.role {link_state: working})]}) {title: "Answering the question", outcome: "under way"}
        let again = do $told {reports: [(report 2 1 $worker.found) (report 6 1 $worker.found)], followups: [(followup 5 1 owner)]}
        assert equal $again.outcome null
      }
    }}
    {name: "history-steps: a consult that was built, for the owner and for everyone", run: {||
      let state = $STATE | merge {
        source: null, kind: change, asked_kind: consult, kind_order: 5
        dispatches: [(dispatch 1 1 plan) (dispatch 6 2 implement) (dispatch 8 3 plan)]
        reports: [
          (report 2 1 {role: plan, recommend: standard, slices: 1}) (report 7 2 {})
          (report 9 3 {role: plan, recommend: standard, slices: 1})
        ]
        asks: [(ask 3 consult "Build it")]
      }
      let steps = steps-of $state
      assert equal ($steps | select title public_title outcome | skip 1) [
        [title public_title outcome];
        ["Answered the question" null null]
        ["Asked you: Which way?" "Gave the owner the answer" null]
        ["You answered: Build it" "The owner answered: Build it" null]
        ["Built it" null null]
        ["Checked the request" null "go ahead, as a standard job"]
      ]
      let ended = steps-of ($state | update asks [(ask 3 consult Done)])
      assert equal ($ended | where title == "You answered: Done").public_title ["The owner answered: Done"]
      let thanked = {asks: [(ask 3 consult Thanks)], closed: true, closed_how: answered, closed_at: (time-of 99)}
      assert equal (steps-of ($STATE | merge $thanked) | last 2 | select title public_title) [
        [title public_title]; ["You answered: Thanks" "The owner answered"] [Answered null]
      ]
      let typed = steps-of ($state | update asks [(ask 3 consult "And the lexer?")])
      assert equal ($typed | where title == "You answered: And the lexer?").public_title ["The owner answered"]
    }}
    {name: "history-steps: an issue of another repo is not named", run: {||
      let state = $STATE | update source "https://github.com/octo-dev/secret/issues/5"
      assert equal (steps-of $state).title [Started]
    }}
    {name: "history-steps: a worker that is under way, and one that ended with nothing", run: {||
      let running = steps-of ($STATE | update dispatches [(dispatch 1 1 implement {link_state: working})]) | last
      assert equal [$running.title $running.outcome] ["Building it" "under way"]
      for changes in [{link_state: stopped} {link_state: failed} {link_state: missing} {link_state: working, foreign: true}] {
        let ended = steps-of ($STATE | update dispatches [(dispatch 1 1 implement $changes)]) | last
        assert equal [$ended.title $ended.outcome] ["Started building it" "no result"]
      }
      let closed = steps-of ($STATE | merge {dispatches: [(dispatch 1 1 implement)], closed: true, closed_at: (time-of 9)}) | get 1
      assert equal [$closed.title $closed.outcome] ["Started building it" "no result"]
    }}
    {name: "history-steps: a worker just sent a follow-up is under way, though Orca still calls it completed", run: {||
      let state = $STATE | merge {dispatches: [(dispatch 1 1 implement)], followups: [(followup 3 1 owner)], reports: [(report 2 1 {})]}
      assert equal (steps-of $state | last | select title outcome) {title: "Working on your words", outcome: "under way"}
      let replaced = $STATE | update dispatches [(dispatch 1 1 implement) (dispatch 3 2 implement)]
      assert equal (steps-of $replaced | skip 1 | get outcome) ["no result" "under way"]
    }}
    {name: "history-steps: a new implementer's work goes by what came before it", run: {||
      let note = {order: 4, at: (time-of 4), refs: null}
      let findings = report 3 2 ($PASS | merge {verdict: changes, must: 1})
      for case in [
        [before notes title];
        [[] [] "Took it up again"]
        [[] [$note] "Took it up again"]
        [[(report 2 9 {role: plan})] [] "Took it up again"]
        [[(report 2 1 {})] [] "Took it up again"]
        [[(report 2 1 {}) $findings] [] "Worked on the findings"]
        [[(report 2 1 {}) $findings] [$note] "Worked on your words"]
        [[(report 2 1 {}) $findings] [($note | update order 1)] "Worked on the findings"]
        [[(report 2 1 {}) (report 3 2 ($PASS | merge {verdict: block, must: 1}))] [] "Took it up again"]
        [[(report 2 1 {}) (report 3 2 ($PASS | merge {nit: 1}))] [] "Took it up again"]
        [[(report 2 1 {}) (report 3 2 ($PASS | merge {nit: 1}))] [$note] "Worked on your words"]
        [[(report 2 1 {}) (report 3 2 {role: plan})] [] "Started reworking it"]
      ] {
        let state = $STATE | merge {
          dispatches: [(dispatch 1 1 implement) (dispatch 5 3 implement {link_state: stopped})], reports: $case.before, notes: $case.notes
        }
        let step = steps-of $state | last
        assert equal $step.title $case.title ($case.before | to json --raw)
        assert equal $step.public_title (if $case.title has "your" { "Worked on the owner's words" }) $case.title
      }
      let reworked = $STATE | merge {
        dispatches: [(dispatch 1 1 implement) (dispatch 5 3 implement)], reports: [(report 2 1 {}) (report 3 2 {role: plan}) (report 6 3 {})]
      }
      assert equal (steps-of $reworked | last).title "Reworked it"
    }}
    {name: "history-steps: work that did not get done is not told as done", run: {||
      for case in [
        [kind role title];
        [start implement "Started building it"] [conflict implement "Tried to bring it up to date with main"]
        [dod implement "Worked on completing the pull request"] [dod review "Worked on completing review 1"]
      ] {
        let state = $STATE | merge {
          pr: {number: 7, base: main}, reports: [(report 9 1 {role: $case.role, outcome: blocked})]
          dispatches: [(dispatch 1 1 $case.role)], followups: (if $case.kind != "start" { [(followup 5 1 $case.kind)] } else { [] })
        }
        assert equal (steps-of $state | last | select title outcome) {title: $case.title, outcome: "could not go on"}
      }
    }}
    {name: "history-steps: a worker that hands a job back as another kind did not do it", run: {||
      let step = {|class| steps-of ($STATE | merge {dispatches: [(dispatch 1 1 implement)], reports: [(report 2 1 {class: $class})]}) | last }
      assert equal (do $step "RECLASSIFY complex" | select title outcome) {title: "Started building it", outcome: "handed it back as a complex job"}
      assert equal (do $step ok | select title outcome) {title: "Built it", outcome: null}
    }}
    {name: "history-steps: a plan says how it goes on", run: {||
      for case in [
        [fields outcome];
        [{recommend: standard, slices: 1} "go ahead, as a standard job"] [{recommend: standard, slices: 3} "needs 3 pull requests"] [{recommend: none, slices: 1} null]
        [{recommend: none, slices: 0} "nothing to change"]
      ] {
        let state = $STATE | merge {dispatches: [(dispatch 1 1 plan)], reports: [(report 2 1 ({role: plan} | merge $case.fields))]}
        assert equal (steps-of $state | last).outcome $case.outcome
      }
    }}
    {name: "history-steps: a reviewer that ended without a report leaves its number to the next", run: {||
      let state = $STATE | merge {
        dispatches: [(dispatch 1 1 review {link_state: failed}) (dispatch 2 2 review) (dispatch 4 3 review {link_state: working})], reports: [(report 3 2 $PASS)]
      }
      assert equal (steps-of $state | skip 1 | select title outcome) [
        [title outcome]; ["Review 1" "no result"] ["Review 1" "passed, nothing found"] ["Review 2" "under way"]
      ]
    }}
    {name: "history-steps: checks that no runner had taken", run: {||
      let waits = [{order: 1, at: (time-of 1), shape: reminder} {order: 2, at: (time-of 2), shape: rerun}]
      assert equal (steps-of ($STATE | update waits $waits)).title ["Started, from issue #5" "Started the checks again that no runner had taken"]
    }}
    {name: "history-steps: a nudge is no step, and what it brought belongs to the work before", run: {||
      let state = $STATE | merge {dispatches: [(dispatch 1 1 review)], followups: [(followup 2 1 nudge)], reports: [(report 3 1 $PASS)]}
      let steps = steps-of $state
      assert equal ($steps | select title outcome | last) {title: "Review 1", outcome: "passed, nothing found"}
      assert equal ($steps | length) 2
    }}
    {name: "history-steps: a report that did not end well gives its reason to the owner only", run: {||
      let state = $STATE | merge {dispatches: [(dispatch 1 3 investigate)], reports: [(report 2 3 {role: investigate, outcome: blocked} (blocked-report "The key is missing."))]}
      let step = steps-of $state | last
      assert equal [$step.outcome $step.reason] ["could not go on" "The key is missing."]
      assert ((what-happened $state $state.reports UTC) has "could not go on. The key is missing.")
      assert not ((comment-of $state) has "The key is missing")
      let gone = steps-of ($state | update reports { update text "" }) | last
      assert equal [$gone.outcome $gone.reason] ["could not go on" null]
    }}
    {name: "history-steps: the end of a job", run: {||
      for case in [[how title]; [merged Merged] [answered Answered] [abandoned Stopped]] {
        let step = steps-of ($STATE | merge {closed: true, closed_how: $case.how, closed_at: (time-of 99)}) | last
        assert equal $step.title $case.title
      }
    }}
    {name: "history-steps: what became of the issue, and that the owner's own words chose it", run: {||
      let tell = {|answer, issue|
        let end = {order: 12, at: (time-of 12), how: answered, issue: $issue}
        let state = $STATE | merge {asks: [(ask 10 no-change $answer)], issue_end: $end, last_order: 12, closed: true, closed_how: answered, closed_at: (time-of 13)}
        let steps = steps-of $state
        assert equal ($steps | last).title "Answered"
        $steps | drop 1 | last | select title public_title
      }
      for case in [[issue outcome]; [closed "the issue was closed"] [kept "the issue was kept open"] [open "the issue could not be closed"]] {
        assert equal (do $tell "yes, do that" $case.issue) {
          title: $"You answered in your own words: ($case.outcome)", public_title: $"The owner answered in their own words: ($case.outcome)"
        }
        assert equal (do $tell Approve $case.issue) {title: ($case.outcome | str capitalize), public_title: null}
      }
    }}
    {name: "history-steps: an approval that the asks do not tell of", run: {||
      let ready = mended
      let tell = {|merged|
        let state = $ready | merge {merged: ({order: 14, at: (time-of 14)} | merge $merged), closed: true, closed_how: merged, closed_at: (time-of 15)}
        steps-of $state | skip ((steps-of $ready) | length) | select title public_title
      }
      let end = {title: "Merged", public_title: null}
      assert equal (do $tell {approved: github}) [{title: "You approved it on GitHub", public_title: "The owner approved it on GitHub"} $end]
      assert equal (do $tell {approved: ask, carried: "abc1234def"}) [
        {title: "Merged on your approval of abc1234, carried over a conflict update", public_title: "Merged on the owner's approval of abc1234, carried over a conflict update"}
        $end
      ]
      assert equal (do $tell {approved: github, carried: "abc1234def"} | first).title "Merged on your approval on GitHub of abc1234, carried over a conflict update"
      assert equal (do $tell {approved: ask}) [$end]
      assert equal (steps-of ($ready | insert merged null)) (steps-of $ready)
    }}
    {name: "history-steps: the owner's own words stay out of the public title", run: {||
      let asks = [(ask 1 merge Approve) (ask 3 merge "Use the blue one.") (ask 5 budget Stop) (ask 7 null "Blue.") (ask 9 merge-refused) (ask 10 no-change "Close the issue") (ask 12 unchanged "Build it anyway.")]
      let steps = steps-of ($STATE | update asks $asks) | skip 1
      assert equal ($steps.title) [
        "Ready for you" "You approved it" "Ready for you" "You answered: Use the blue one." "Asked you: Which way?" "You answered: Stop"
        "Asked you: Which way?" "You answered: Blue." "GitHub refused the merge"
        "Asked you: Which way?" "You answered: Close the issue"
        "Asked you: Which way?" "You answered: Build it anyway."
      ]
      assert equal ($steps.public_title) [
        "Ready for the owner" "The owner approved it" "Ready for the owner" "The owner answered" "Asked the owner for one more round"
        "The owner answered: Stop" "Asked the owner a question" "The owner answered" null
        "Asked the owner whether to close the issue: nothing needs changing" "The owner answered: Close the issue"
        "Told the owner that nothing needs changing" "The owner answered"
      ]
    }}
    {name: "history-steps: a line of the ask's own text that is pasted as the answer is no button", run: {||
      let question = "What happened\n   - must: See octo-dev/vault.\n\nMerge it?\n   - Approve (recommended)\n   - Do not merge"
      let answer = "must: See octo-dev/vault."
      let note = {order: 3, at: (time-of 3), refs: null}
      let steps = steps-of ($STATE | merge {asks: [(ask 1 merge $answer $question)], notes: [$note]}) | skip 1
      assert equal ($steps.title) ["Ready for you" $"You answered: ($answer)"]
      assert equal ($steps.public_title | last) "The owner answered"
      let refused = steps-of ($STATE | merge {asks: [(ask 1 merge "Do not merge" $question)], notes: [$note]}) | skip 1
      assert equal ($refused.public_title) ["Ready for the owner" "The owner answered: Do not merge" "The owner added to the request"]
    }}
    {name: "history-steps: a question of several lines is told on one", run: {||
      let asked = ask 1 null "Blue.\n\nNot red." | update prompt "Which colour?\n\nThere are two."
      assert equal (steps-of ($STATE | update asks [$asked])).title [
        "Started, from issue #5" "Asked you: Which colour? There are two." "You answered: Blue. Not red."
      ]
    }}
    {name: "history-steps: words added are a step, unless they are the answer before them", run: {||
      let note = {|order, refs| {order: $order, at: (time-of $order), refs: $refs} }
      let state = $STATE | merge {asks: [(ask 1 merge "Use the blue one.")], notes: [(do $note 3 null) (do $note 4 "c31")]}
      assert equal (steps-of $state).title ["Started, from issue #5" "Ready for you" "You answered: Use the blue one." "You wrote on the pull request"]
      let added = {|answer, orders| steps-of ($STATE | merge {asks: [(ask 1 merge $answer)], notes: ($orders | each {|order| do $note $order null })}) | where title == "You added to the request" | get order }
      assert equal (do $added Approve [3]) [3]
      assert equal (do $added "Use the blue one." [3 4]) [4]
      let alone = $STATE | update notes [(do $note 3 null)]
      assert equal (steps-of $alone).title ["Started, from issue #5" "You added to the request"]
    }}
    {name: "what-happened: the day where it changes, the model and the findings", run: {||
      let state = mended
      assert equal (what-happened $state $state.reports UTC) ([
        "**What happened**" ""
        "- Jan 5, 9:00 AM: Started, from issue #5"
        "- 9:01 AM: Built it (Sonnet)"
        "- 9:03 AM: Opened pull request #7"
        "- 9:05 AM: Review 1 (Opus): asked for changes, 1 must-fix, 1 nit"
        "  - must: It drops the last row."
        "  - nit: A typo."
        "- 9:07 AM: Worked on the findings (Sonnet): 1 thing left open with a reason"
        "- 9:09 AM: Review 2 (Opus): passed, nothing found"
        "- 9:11 AM: Ready for you"
      ] | str join "\n")
    }}
    {name: "what-happened: a worker without a model or of an unknown role is told all the same", run: {||
      let state = $STATE | update dispatches [(dispatch 1 1 implement {model: null}) (dispatch 3 2 scout)]
      let lines = what-happened $state [] UTC | lines | skip 3
      assert equal $lines ["- 9:01 AM: Started building it: no result" "- 9:03 AM: Taking it up again (Sonnet): under way"]
      assert ((comment-of $state) has "**Started building it**: no result")
    }}
    {name: "what-happened: a long job is told with fewer findings, and says how many more", run: {||
      let findings = 1..5 | each {|n| $"- nit: ($n) (1..30 | each { 'word' } | str join ' ')" } | str join "\n"
      let one = mended $findings
      let few = what-happened $one $one.reports UTC
      assert equal ($few | lines | where $it starts-with "  - nit" | length) 3
      assert ($few has "  - and 2 more")
      let rounds = 0..11 | each {|n| {followup: (followup (20 + 2 * $n) 2 rereview), report: (report (21 + 2 * $n) 2 ($PASS | merge {verdict: changes, nit: 5}) $"## Findings\n\n($findings)\n")} }
      let long = $one | update followups { append $rounds.followup } | update reports { append $rounds.report }
      let shorter = what-happened $long $long.reports UTC
      assert (($shorter | str length) <= 3500) ($shorter | str length | into string)
      assert ($shorter has "- Jan 5, 9:00 AM: Started")
    }}
    {name: "history-comment: the whole comment", run: {||
      assert equal (comment-of (mended) "🤖 Assisted-by: claude-code:test-model") ([
        $HISTORY_MARK "### What happened" ""
        "- Jan 5, 09:00 · **Started, from issue #5**"
        "- Jan 5, 09:01 · **Built it** (Sonnet)"
        "- Jan 5, 09:03 · **Opened pull request #7**"
        "- Jan 5, 09:05 · **Review 1** (Opus): asked for changes, 1 must-fix, 1 nit"
        "- Jan 5, 09:07 · **Worked on the findings** (Sonnet): 1 thing left open with a reason"
        "- Jan 5, 09:09 · **Review 2** (Opus): passed, nothing found"
        "- Jan 5, 09:11 · **Ready for the owner**"
        "" "Times are UTC. This comment is updated as the job goes on, and posted again when the work is ready. It only counts the findings, which the owner reads in Orca."
        "" "🤖 Assisted-by: claude-code:test-model"
      ] | str join "\n")
    }}
    {name: "history-comment: nothing that a worker, the owner or an ask wrote is in it", run: {||
      let secret = "octo-dev/vault"
      let state = mended $"- must: ($secret) is named.\n- nit: ($secret)." | merge {
        source: $"https://github.com/($secret)/issues/5"
        notes: [{order: 20, at: (time-of 20), path: $"C:/($secret).md"}]
      } | update asks { append [
        (ask 12 null $secret $"Is it ($secret)?") (ask 14 merge $"See ($secret).") ((ask 16 changes $secret $"($secret)?") | update prompt $secret)
      ] } | update dispatches { append (dispatch 30 3 investigate) } | update reports { append [
        (report 31 3 {role: investigate, outcome: blocked} (blocked-report $secret))
        (report 32 1 {} $"## Left open\n\n- ($secret): a reason.\n")
      ] }
      let told = what-happened $state $state.reports UTC
      assert ($told has $secret) $told
      let text = comment-of $state
      assert not ($text has "vault") $text
      assert ($text has "**Looked for the cause** (Sonnet): could not go on") $text
    }}
    {name: "is-history: only a comment that begins with the mark", run: {||
      assert (is-history $"\r\n($HISTORY_MARK)\r\n### What happened")
      for body in [null "" "### What happened" $"> ($HISTORY_MARK)"] { assert not (is-history $body) }
    }}
  ]
}

# `only` runs the cases whose name matches this regular expression.
def main [--only: string = ""] {
  let chosen = cases | where name =~ $only
  let failures = $chosen | par-each --keep-order {|case|
    try { do $case.run; null } catch {|problem| {name: $case.name, problem: ($problem.rendered? | default $problem.msg)} }
  } | compact
  for failure in $failures { print $"FAILED ($failure.name)\n($failure.problem)" }
  print $"($chosen | length) cases, ($failures | length) failed"
  if ($failures | is-not-empty) { exit 1 }
}
