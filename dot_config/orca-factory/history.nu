# What happened on a job, step by step, in words for its owner: the text at the top of an ask
# that says the work is ready, and the one comment that the factory keeps on its pull request.
#
# Both are made anew each time from what the job's item records and from its workers' reports,
# so nothing else holds the state of either.

use lib.nu *

# The first line of the comment on GitHub, by which the factory finds it again.
export const HISTORY_MARK = "<!-- factory:history -->"

# How many findings of one review an ask shows, from the fullest form to the shortest: the
# first form whose text is not longer than this is taken.
const FINDINGS_IN_ASK = [3 1 0]
const ASK_LENGTH = 3500

# How much of a finding, and of anything else that someone wrote, is shown.
const WORDS_LENGTH = 120

# Follow-ups that only ask for a report again. What comes back belongs to the work before.
const HOUSEKEEPING = [header nudge]

# Asks by their code: what the owner was asked, for others to read. An ask of any other code
# has words of the lead's own.
const PUBLIC_ASKS = {
  budget: "Asked the owner for one more round"
  block: "Asked the owner what to do: a review blocked the work"
  changes: "Asked the owner what to do: a review still asked for changes"
  checks: "Asked the owner what to do: the checks still failed"
  conflict: "Asked the owner what to do: the branch kept conflicting"
  dod: "Asked the owner what to do: the definition of done was not met"
  no-change: "Asked the owner whether to close the issue: nothing needs changing"
  unchanged: "Told the owner that nothing needs changing"
  consult: "Gave the owner the answer"
}

# The answers that anyone may read: the buttons of the factory's own asks. Every other answer is
# told as an answer only.
const PUBLIC_ANSWERS = [
  "Allow one more round" Approve "Build it" Cancel "Close the issue" "Do not merge" Done "I will look" "I will merge it" "Keep it open" "Land anyway" Resume Retry Stop "Try again"
]

# A brief's title once it is done, while it is under way and, where the first would claim too
# much, when it did not get done. `rework` and `again` are a new implementer's: after a step
# back, and for any other reason.
const TITLES = {
  plan: ["Checked the request" "Checking the request"]
  look: ["Looked for ideas" "Looking for ideas"]
  consult: ["Answered the question" "Answering the question" "Worked on the question"]
  rethink: ["Stepped back to look for a cause" "Stepping back to look for a cause"]
  investigate: ["Looked for the cause" "Looking for the cause"]
  build: ["Built it" "Building it" "Started building it"]
  rework: ["Reworked it" "Reworking it" "Started reworking it"]
  again: ["Took it up again" "Taking it up again"]
  owner: ["Worked on your words" "Working on your words"]
  fix: ["Worked on the findings" "Working on the findings"]
  polish: ["Worked on the smaller findings" "Working on the smaller findings"]
  checks: ["Worked on the failing checks" "Working on the failing checks"]
  dod: ["Completed the pull request" "Completing the pull request" "Worked on completing the pull request"]
}

def counted [count: int, noun: string]: nothing -> string {
  $"($count) ($noun)(if $count != 1 { 's' })"
}

# What a worker was asked to do, oldest first: each start and each follow-up as {order, at,
# kind, worker, until}, where `until` is the order of the same worker's next one, or null.
def briefs-of [state: record]: nothing -> list<any> {
  let started = $state.dispatches | each {|worker| {order: $worker.order, at: $worker.at, kind: start, worker: $worker} }
  let sent = $state.followups | where kind not-in $HOUSEKEEPING | each {|followup|
    let worker = $state.dispatches | where k == $followup.k | last
    if $worker != null { {order: $followup.order, at: $followup.at, kind: $followup.kind, worker: $worker} }
  } | compact
  let briefs = $started ++ $sent | sort-by order
  $briefs | each {|brief|
    let next = $briefs | where {|other| $other.worker.dispatch == $brief.worker.dispatch and $other.order > $brief.order } | get -o 0
    $brief | insert until $next.order?
  }
}

# The last report that a brief led to, or null.
def report-to [brief: record, reports: list<any>]: nothing -> any {
  $reports | where {|report|
    $report.dispatch? == $brief.worker.dispatch and $report.order > $brief.order and ($brief.until == null or $report.order < $brief.until)
  } | last
}

# The key in TITLES of an implementer's brief. `before` is what the job had by then: {reports,
# notes, has_builder}. A new implementer's start does not say what it is for, so it is told only
# where nothing else can be meant.
def work-kind [brief: record, before: record]: nothing -> string {
  if $brief.kind != "start" { return $brief.kind }
  if not $before.has_builder { return "build" }
  if ($before.reports | where role == implement) == [] { return "again" }
  let newest = $before.reports | last
  if ($before.notes | any {|note| $note.order > $newest.order }) { return "owner" }
  if $newest.role == "plan" { return "rework" }
  if $newest.role == "review" and $newest.verdict? == "changes" { "fix" } else { "again" }
}

# The kind of job that a worker found its own to be, when it handed it back for that, or null.
def other-kind [report: any]: nothing -> any {
  $report.class? | default "" | parse --regex '^RECLASSIFY (?<row>trivial|routine|standard|complex)$' | get -o 0.row
}

def finding-total [report: record]: nothing -> int {
  [$report.must? $report.should? $report.nit?] | each { default 0 } | math sum
}

# How many findings of each kind a review has, or null when it has none.
def finding-words [report: record]: nothing -> any {
  let counts = [
    (if ($report.must? | default 0) > 0 { $"($report.must) must-fix" })
    (if ($report.should? | default 0) > 0 { $"($report.should) should-fix" })
    (if ($report.nit? | default 0) > 0 { counted $report.nit nit })
  ] | compact
  if $counts != [] { $counts | str join ", " }
}

# How a report ended, in words that anyone may read, or null when its title says it. No word of
# the worker's own is among them.
def outcome-words [report: record]: nothing -> any {
  let other_kind = other-kind $report
  if $other_kind != null { return $"handed it back as a ($other_kind) job" }
  if $report.outcome? != "done" {
    return (if $report.outcome? == "blocked" { "could not go on" } else { "did not finish" })
  }
  match $report.role {
    "review" => {
      let found = finding-words $report
      let verdict = match $report.verdict? { "pass" => "passed", "changes" => "asked for changes", _ => "blocked it" }
      $"($verdict), ($found | default 'nothing found')"
    }
    "plan" => (if $report.added? != null {
      if $report.added == 0 { "found nothing new" } else { $"found (counted $report.added idea)" }
    } else if ($report.slices? | default 1) > 1 {
      $"needs ($report.slices) pull requests"
    } else if $report.recommend? not-in [null none] {
      $"go ahead, as a ($report.recommend) job"
    } else if $report.recommend? == "none" and $report.slices? == 0 { "nothing to change" })
    "investigate" => (if $report.fix? == "yes" { "found something to fix" } else if $report.fix? == "no" { "nothing to fix" })
  }
}

# Whether a brief only asked a question: it came while the job was a consult.
def is-question [state: record, brief: record]: nothing -> bool {
  $state.asked_kind? == "consult" and ($state.kind_order? == null or $brief.order < $state.kind_order)
}

# The steps of the workers. `reports` are the state's reports, each with its `text`, which is
# empty when the file is gone.
def work-steps [state: record, reports: list<any>]: nothing -> list<any> {
  let briefs = briefs-of $state
  mut reviews = 0
  mut steps = []
  for brief in $briefs {
    let worker = $brief.worker
    let report = report-to $brief $reports
    let is_newest = $brief.order == ($briefs | last).order

    # Orca calls a worker completed until it takes up a follow-up, and a report is recorded a
    # while after its worker sent it, so only a worker that nothing can reach has ended.
    let is_running = $report == null and $is_newest and not $state.closed and not (is-out-of-reach $worker)
    let is_done = $report.outcome? == "done" and (other-kind $report) == null
    let is_question = is-question $state $brief

    let kind = if $worker.role == "implement" {
      work-kind $brief {
        reports: ($reports | where order < $brief.order)
        notes: ($state.notes | where order < $brief.order)
        has_builder: ($state.dispatches | any {|other| $other.role == "implement" and $other.order < $brief.order })
      }
    } else if $worker.role == "review" or $brief.kind != "start" { $brief.kind } else if $worker.row? == "rethink" { "rethink" } else if $is_question { "consult" } else if $state.kind? == $SCOUT { "look" } else { $worker.role }

    let names = if $worker.role == "review" {
      # A reviewer that ended without a report made no review, so the next one has its number.
      let is_same_review = $brief.kind == "dod"
      let number = if $is_same_review { [$reviews 1] | math max } else { $reviews + 1 }
      if $report != null or $is_running { $reviews = $number }
      if $is_same_review {
        [$"Completed review ($number)" $"Completing review ($number)" $"Worked on completing review ($number)"]
      } else { [$"Review ($number)" $"Review ($number)"] }
    } else if $kind == "conflict" {
      let base = $state.pr.base? | default "the main branch"
      [$"Brought it up to date with ($base)" $"Bringing it up to date with ($base)" $"Tried to bring it up to date with ($base)"]
    } else { $TITLES | get -o $kind | default $TITLES.again }
    let title = if $is_running { $names.1 } else if $is_done { $names.0 } else { $names.2? | default $names.0 }

    # A done answer tells the owner nothing to go ahead with yet, so its title says enough.
    let outcome = if $is_question and $is_done { null } else if $report != null { outcome-words $report } else if $is_running { "under way" } else { "no result" }
    let is_review = $report.role? == "review"
    $steps = $steps | append {
      order: $brief.order
      at: $brief.at
      by: $worker
      title: $title
      public_title: (if $kind == "owner" and $worker.role != "review" { $title | str replace "your words" "the owner's words" })
      outcome: $outcome
      reason: (if $report != null and $report.outcome? != "done" { try { (parse-report $report.text []).next } })
      findings: (if $is_review { findings-of $report.text | each {|finding| $"($finding.mark): ($finding.words)" } } else { [] })
      total: (if $is_review { finding-total $report } else { 0 })
      left: (if $report.role? == "implement" { left-open $report.text } else { [] })
    }
  }
  $steps
}

# A text on one line, and no longer than an ask shows it.
def short-line []: any -> string { default "" | str trim | str replace --all --regex '\s+' ' ' | shortened $WORDS_LENGTH }

# What the owner was asked and what they answered.
def ask-steps [state: record]: nothing -> list<any> {
  $state.asks | where about? == null | each {|ask|
    let asked = match $ask.code? {
      "merge" => {title: "Ready for you", public_title: "Ready for the owner"}
      "merge-refused" => {title: "GitHub refused the merge", public_title: null}
      _ => {
        title: $"Asked you: ($ask.prompt? | default 'see the item' | short-line)"
        public_title: ($PUBLIC_ASKS | get -o ($ask.code? | default "") | default "Asked the owner a question")
      }
    }
    let answer = $ask.answer?
    let answered = if $answer != null {
      let text = $answer.text? | default "" | str trim
      {
        order: $answer.order
        at: $answer.at
        title: (if $ask.code? == "merge" and $text == "Approve" { "You approved it" } else { $"You answered: ($text | short-line)" })
        public_title: (if $ask.code? == "merge" and $text == "Approve" {
          "The owner approved it"
        } else if $text in $PUBLIC_ANSWERS { $"The owner answered: ($text)" } else { "The owner answered" })
      }
    }
    [({order: $ask.order, at: $ask.at} | merge $asked) $answered] | compact
  } | flatten
}

# Words the owner added without an ask. An answer in their own words is saved as a note too, the
# first one after it, and that one is the answer's step already.
def note-steps [state: record]: nothing -> list<any> {
  let briefs = $state.dispatches ++ $state.followups | get order
  let of_answers = $state.asks | where answer? != null | where {|ask| is-own-words $ask } | each {|ask|
    let note = $state.notes | where order > $ask.answer.order and refs? == null | get -o 0
    if $note != null and not ($briefs | any {|order| $order > $ask.answer.order and $order < $note.order }) { $note.order }
  } | compact
  $state.notes | where order not-in $of_answers | each {|note|
    let words = if $note.refs? != null { "wrote on the pull request" } else { "added to the request" }
    {order: $note.order, at: $note.at, title: $"You ($words)", public_title: $"The owner ($words)"}
  }
}

# What became of the issue that the owner was asked to close. Words of the owner's own chose it
# without being told here.
def issue-steps [state: record]: nothing -> list<any> {
  let end = $state.issue_end?
  let outcome = match $end.issue? {
    "closed" => "the issue was closed"
    "kept" => "the issue was kept open"
    "open" => "the issue could not be closed"
    _ => { return [] }
  }
  let ask = $state.asks | where code? == "no-change" and order < $end.order | last
  let titles = if $ask.answer? != null and (is-own-words $ask) {
    {title: $"You answered in your own words: ($outcome)", public_title: $"The owner answered in their own words: ($outcome)"}
  } else { {title: ($outcome | str capitalize)} }
  [({order: $end.order, at: $end.at} | merge $titles)]
}

# How the merge was approved, where no answer to an ask at the merged head says it: by a review
# on GitHub, or by an approval of an earlier head that carried over an update.
def merge-steps [state: record]: nothing -> list<any> {
  let merged = $state.merged?
  let place = if $merged.approved? == "github" { " on GitHub" } else { "" }
  let titles = if $merged.carried? != null {
    let rest = $"approval($place) of ($merged.carried | str substring 0..6), carried over a conflict update"
    {title: $"Merged on your ($rest)", public_title: $"Merged on the owner's ($rest)"}
  } else if $merged.approved? == "github" {
    {title: "You approved it on GitHub", public_title: "The owner approved it on GitHub"}
  }
  if $titles == null { [] } else { [({order: $merged.order, at: $merged.at} | merge $titles)] }
}

# Everything that happened on a job, oldest first, each step {order, at, by, title,
# public_title, outcome, reason, findings, total, left}. `by` is the worker's dispatch, or null
# for what the script or the owner did. `public_title` is null when `title` may be read by
# anyone. `total` counts a review's findings, of which `findings` holds those that its report
# still tells.
export def history-steps [state: record, reports: list<any>]: nothing -> list<any> {
  let empty = {by: null, public_title: null, outcome: null, reason: null, findings: [], total: 0, left: []}
  let issue = $state.source? | default "" | parse --regex '^https://github\.com/(?<repo>[^/]+/[^/]+)/issues/(?<number>\d+)$' | get -o 0
  let is_own_issue = $issue != null and ($issue.repo | lowercase) == ($state.repo | lowercase)
  let started = {order: (-1), at: $state.created_at, title: $"Started(if $is_own_issue { $', from issue #($issue.number)' })"}
  let opened = if $state.pr? != null and $state.pr.order? != null {
    {order: $state.pr.order, at: $state.pr.at, title: $"Opened pull request #($state.pr.number)"}
  }
  let reruns = $state.waits | where shape? == rerun | each {|wait| {order: $wait.order, at: $wait.at, title: "Started the checks again that no runner had taken"} }
  let closed = if $state.closed {
    let title = match $state.closed_how? { "merged" => "Merged", "answered" => "Answered", _ => "Stopped" }
    {order: ($state.last_order + 1), at: $state.closed_at, title: $title}
  }
  [$started $opened $closed] ++ $reruns ++ (work-steps $state $reports) ++ (ask-steps $state) ++ (note-steps $state) ++ (issue-steps $state) ++ (merge-steps $state)
  | compact
  | where at != null
  | sort-by order
  | each {|step| $empty | merge $step }
}

# The model of a worker, or null when it is not recorded.
def model-word [worker: record]: nothing -> any { if $worker.model? != null { $worker.model | str capitalize } }

# How many things a worker left open on purpose, or null.
def left-words [step: record]: nothing -> any {
  if $step.left != [] { $"(counted ($step.left | length) thing) left open with a reason" }
}

# The lines under a step: its first `count` findings, and how many more there are.
def ask-findings [step: record, count: int]: nothing -> list<string> {
  let shown = $step.findings | first $count | each {|finding| $"  - ($finding | short-line)" }
  let more = ([$step.total ($step.findings | length)] | math max) - ($shown | length)
  if $shown == [] or $more <= 0 { $shown } else { $shown | append $"  - and ($more) more" }
}

# The history for the owner, for the top of an ask. Its times are of this computer's zone,
# with the day only where it changes.
export def what-happened [state: record, reports: list<any>, zone: string = "local"]: nothing -> string {
  let steps = history-steps $state $reports | insert local {|step| $step.at | into datetime | date to-timezone $zone }
  let texts = $FINDINGS_IN_ASK | each {|count|
    mut day = ""
    mut lines = ["**What happened**" ""]
    for step in $steps {
      let step_day = $step.local | format date "%b %-d"
      let time = $step.local | format date "%-I:%M %p"
      let when = if $step_day == $day { $time } else { $"($step_day), ($time)" }
      $day = $step_day
      let model = if $step.by != null { model-word $step.by }
      let crew = if $model != null { $" \(($model)\)" }
      let reason = if $step.reason != null { $". ($step.reason | short-line)" }
      let outcome = [$step.outcome (left-words $step)] | compact | str join ", "
      let result = if $outcome != "" { $": ($outcome)($reason)" }
      $lines = $lines | append $"- ($when): ($step.title)($crew)($result)" | append (ask-findings $step $count)
    }
    $lines | str join "\n"
  }
  $texts | where {|text| ($text | str length) <= $ASK_LENGTH } | get -o 0 | default ($texts | last)
}

# The history for GitHub: the body of the one comment on a job's pull request. Whoever can read
# the repo reads it, so it holds nothing that a worker or the owner wrote: a finding is only
# counted. `mark` is the line that ends the comment, or "".
export def history-comment [state: record, reports: list<any>, mark: string]: nothing -> string {
  let lines = history-steps $state $reports | each {|step|
    let time = $step.at | into datetime | date to-timezone UTC | format date "%b %-d, %H:%M"
    let model = if $step.by != null { model-word $step.by }
    let crew = if $model != null { $" \(($model)\)" }
    let outcome = [$step.outcome (left-words $step)] | compact | str join ", "
    $"- ($time) · **($step.public_title | default $step.title)**($crew)(if $outcome != '' { $': ($outcome)' })"
  }
  let end = "Times are UTC. This comment is updated as the job goes on, and posted again when the work is ready. It only counts the findings, which the owner reads in Orca."
  [$HISTORY_MARK "### What happened" "" ...$lines "" $end ...(if $mark == "" { [] } else { ["" $mark] })] | str join "\n"
}

# Whether a comment's raw text is the history.
export def is-history [body: any]: nothing -> bool {
  $body | default "" | str trim --left | str starts-with $HISTORY_MARK
}
