#!/usr/bin/env nu

# Runs the factory's jobs, one step for each call. Everything the script knows about a job
# is on the job's item, so a call needs no memory of the one before.
#
# A subcommand prints one JSON object on stdout (`backlog`: one object on each line; `repos`:
# the name of a repo on each line, where ` (not joined)` after one is no part of it, and a last
# line `and <n> more` counts those left out) and words for a person on stderr. With --dry-run it
# changes nothing, writes no file and prints the commands it would run on stderr.
#
# Exit codes:
#   0   done
#   1   something the script ran failed
#   2   wrong arguments
#   3   a cap is spent
#   4   no job may run in the repo: the policy excludes it, or it cannot join
#   5   the item holds no job
#   6   refused: a worker did not become ready or did not stop, a follow-up has no worker to
#       reach or nothing left to say, no missed line is left to ask about, a merge or a close
#       lacks its ground, `gh` is signed in as another account than the job's, the owner was
#       not shown a repo's open jobs, the owner's added words have no open job to go to, a
#       look for ideas already runs in the repo, an idea is not one that can be started or
#       dropped, or `health` runs outside the Home chat
#   7   Orca started no worker
#   8   the request is too long to hand on
#   9   the task holds a line that only the script may write
#   10  Orca's output lacks a field the script reads
#   11  the weekly limit holds new jobs
#   12  the item belongs to another chat
#   13  the part that was asked for is not built

use lib.nu *
use feedback.nu *
use history.nu *

# `land` and `close` take no other policy than this one.
const OWN_POLICY = path self policy.toml

# The doctor that the sweep runs once a day.
const DOCTOR = path self doctor.nu

# The detectors that the sweep runs: `ci-red` every run, `security` once a day.
const UPKEEP = path self upkeep.nu

# How long a run of the daily doctor counts.
const DOCTOR_GAP = 24hr

const RAISABLE_CAPS = [dispatches reviews waits reruns fix checks conflict consult]
const FOLLOWUPS = [fix polish checks conflict dod owner rereview header nudge]
const UNBUILT_ASKS = [epic]

# How long Orca gets before it is asked again: whether a worker began its turn, and what a
# reviewer sent with its report.
const START_WAIT = 10sec
const SENT_REPORT_WAIT = 5sec

# How long the script waits before it writes a comment again that Orca refused.
const COMMENT_WAIT = 2sec

# How long the script waits before it reads Orca's repos again, when one it added is not
# among them yet.
const LISTED_WAIT = 1sec

# How long it waits before it sets the push guard again, when git could not write the clone's
# settings.
const GUARD_WAIT = 200ms

# After how long an unfinished clone is what a run that was killed left behind.
const CLONE_ENDS_WITHIN = 1hr

# How long a job waits for its checks before it looks again.
const CHECKS_WAIT = 10min

# How long it waits after it ran checks again that no runner had taken. GitHub gives a job up
# after about 15 minutes without a runner, so a shorter wait would see nothing new.
const RERUN_WAIT = 30min

# How far GitHub's clock and this machine's may be apart.
const CLOCK_DIFFERENCE = 5min

# How much of a reviewer's finding a merge ask shows, in characters.
const FINDING_LENGTH = 200

# How many lines of each of its lists a merge ask shows.
const FINDINGS_SHOWN = 6
const IN_REVIEW = "more in the attached review"

# What ends a worker's answer on an item that was cut because Orca takes no longer comment,
# and the same for what a merge ask shows of its review.
const ANSWER_CUT = "**Cut here: the answer is too long for the item.** The attached report has the rest."
const REVIEW_CUT = "**Cut here: this is too long for the item.** The attached review has the rest."

# How much an ask shows of a line that the owner or a worker wrote, in characters, and of the
# protected paths that a pull request touches, in bytes.
const FACT_LENGTH = 600
const PROTECTED_LENGTH = 1500

# How many issues of a repo `backlog` shows: of each repo, and of the one `--repo` names.
const BACKLOG_OF_EACH = 5
const BACKLOG_OF_ONE = 15

# How many ideas of each repo `backlog` shows. Of the one `--repo` names it shows all.
const IDEAS_OF_EACH = 3

# How many open issues, and how many open pull requests, `backlog` reads of a repo at most. A
# read that reaches it was cut: gh lists the newest first, so the lowest numbers are missing.
const BACKLOG_READ = 1000

# How many of the owner's repos that have not joined `repos --all` shows, and how many of the
# owner's repos it reads at most.
const UNJOINED_SHOWN = 30
const OWN_REPOS_READ = 1000

# What a report path may hold, once its backslashes are forward slashes: letters, digits,
# `/`, `:`, `.`, `_`, `-` and spaces.
const REPORT_PATH = '^[\p{L}\p{N}/:._ -]+$'

# The name `job` gives the file of a job's handoff, without `.md`.
const HANDOFF_NAME = '^\d{8}-\d{6}-[0-9a-f]{4}$'

# A repo's name on GitHub, of which neither part is made of dots only.
const REPO_NAME = '^(?!\.+/)[A-Za-z0-9._-]+/(?!\.+$)[A-Za-z0-9._-]+$'

# The forms the address of a repo on GitHub may take as the origin of a clone: those that
# `as-bot setup` takes too.
const GITHUB_ORIGIN = '^(https://([^/@:]+@)?github\.com/|git@github\.com:|ssh://git@github\.com/)(?<repo>[^/]+/[^/]+?)(\.git)?/?$'

# The exit code with which `as-bot` says that the app is not installed on a repo.
const APP_NOT_INSTALLED = 3

# What a person is told of a repo that the policy excludes, by the reason `policy-for` gives.
const EXCLUDED_WORDS = {
  "no row": "they run only in repos with a row of their own or their owner's in the policy"
  "invalid policy": "its row in the policy or its owner's is not valid"
  "not owned": "its owner is not one the factory works for"
  "excluded": "the policy keeps it out"
  "wrong os": "the policy keeps it off this system"
  "factory source": "the factory itself is made from this clone, and its own row in the policy does not open it"
}

# How long a run waits for another one that is changing the ideas of a repo, and when a lock
# counts as left behind. A change takes no longer than reading and writing one small file.
const IDEAS_LOCK_TRIES = 10
const IDEAS_LOCK_WAIT = 200ms
const IDEAS_LOCK_BREAKS_AFTER = 1min

def slashed []: string -> string { str replace --all '\' '/' }

def one-line []: string -> string { str trim | str replace --all --regex '\s*\n\s*' ' ' }

# Ends the script with an object on stdout and one line on stderr.
def stop [exit_code: int, printed: record, words: string] {
  print ($printed | to json --raw)
  print --stderr ($words | one-line)
  exit $exit_code
}

def misuse [words: string] { stop 2 {refused: $words} $words }

def refuse-unbuilt [part: string] {
  stop 13 {refused: "not built", part: $part} $"Not built yet: ($part)."
}

# Refuses the first flag that was given and is not built. `given` holds, for each such
# flag, whether it was.
def refuse-unbuilt-flags [command: string, given: record] {
  let flag = $given | items {|flag, is_given| {flag: $flag, is_given: $is_given} } | where is_given | get -o 0.flag
  if $flag != null { refuse-unbuilt $"factory.nu ($command) --($flag)" }
}

def require-flags [flags: record] {
  for flag in ($flags | columns) {
    if ($flags | get $flag) == null { misuse $"--($flag) is required." }
  }
}

# Runs a subcommand's work. An error ends the script with the error's text and the exit
# code that fits it.
def run-command [work: closure] {
  try { do $work } catch {|problem|
    let unbuilt = $problem.msg | parse --regex '^Not built yet: (?<part>.*)\.$' | get -o 0.part
    if $unbuilt != null { refuse-unbuilt $unbuilt }
    print --stderr ($problem.msg | one-line)
    exit (if ($problem.msg starts-with "Orca output changed: ") { 10 } else { 1 })
  }
}

# What every step of a subcommand needs: the two commands, the folder for state, the policy
# file, whether this is a dry run, and the chat that runs the script.
def open-context [flags: record]: nothing -> record {
  {
    orca: $flags.orca
    gh: $flags.gh
    state: ($flags.state? | default "~/.local/state/orca-factory" | path expand | slashed)
    policy: ($flags.policy? | default $OWN_POLICY)
    dry_run: $flags.dry_run
    chat: $env.ORCA_AGENT_SESSION_ID?
  }
}

def show [context: record, result: record] {
  print ($result | merge (if $context.dry_run { {dry_run: true} } else { {} }) | to json --raw)
}

def announce [command: list<string>, --folder: string] {
  let place = if $folder != null { $" in ($folder)" } else { "" }
  print --stderr $"Would run($place): ($command | to json --raw)"
}

def save-text [context: record, file: string, text: string] {
  if $context.dry_run { return }
  mkdir ($file | path dirname)
  $text | save --force --raw $file
}

# Saves the text of a comment on an item, cut where it is longer than Orca takes.
def save-comment [context: record, file: string, text: string] {
  save-text $context $file ($text | fitted $COMMENT_LIMIT $COMMENT_CUT)
}

# A name that two calls in one second do not share.
def file-stamp []: nothing -> string {
  $"(date now | format date '%Y%m%d-%H%M%S')-(random uuid | str substring 0..3)"
}

# Runs an `orca` command that changes something, as {ok, result, error, exit_code}. Nothing
# of what Orca printed goes further than this record.
def change-orca [context: record, arguments: list<string>]: nothing -> record {
  if $context.dry_run {
    announce [$context.orca ...$arguments]
    return {ok: true, result: {}, error: null, exit_code: 0}
  }
  let run = run-ext $context.orca $arguments
  let envelope = try { orca-envelope $run } catch {|problem|
    if ($problem.msg starts-with "Orca output changed: ") { error make {msg: $problem.msg} }
    {ok: false, result: null, error: {code: orca_failed, message: $problem.msg}}
  }
  $envelope | insert exit_code $run.exit_code
}

def orca-words [change: record]: nothing -> string {
  if $change.ok { $"orca exited ($change.exit_code)" } else { $"orca: ($change.error.code): ($change.error.message)" }
}

# Runs an `orca bot item` command. A refusal is an error.
def change-item [context: record, arguments: list<string>]: nothing -> any {
  let change = change-orca $context [bot item ...$arguments "--json"]
  if not $change.ok { error make {msg: (orca-words $change)} }
  $change.result
}

# Writes one `FACTORY` comment. A field without a value reads `none`, and a value's spaces
# are URL-encoded.
def record-fact [context: record, item: int, kind: string, fields: record] {
  let pairs = $fields | items {|key, value|
    let text = $value | default none | into string | str replace --all '%' '%25' | str replace --all ' ' '%20'
    $"($key)=($text)"
  }
  change-item $context [comment $"($item)" "--text" ([FACTORY $kind ...$pairs] | str join " ")] | ignore
}

# Writes the comment of something that is done already and must not be done twice. `done` says
# what that is, for the error when no try succeeds.
def record-done [context: record, item: int, kind: string, fields: record, done: string] {
  for attempt in 1..3 {
    if $attempt > 1 { sleep $COMMENT_WAIT }
    try { return (record-fact $context $item $kind $fields) } catch {|problem|
      if $attempt == 3 {
        error make {msg: $"($done), but it could not be recorded: ($problem.msg)"}
      }
    }
  }
}

# The state of an item that the calling chat owns.
def read-own-item [context: record, item: int]: nothing -> record {
  if ($context.chat | is-empty) { error make {msg: "ORCA_AGENT_SESSION_ID is not set."} }
  let state = parse-state (read-item $context.orca $item)
  if $state.chat_id != $context.chat {
    let words = $"item ($item) belongs to another chat"
    stop 12 {refused: $words} $words
  }
  $state | insert kept_reports $"($context.state)/reports/($item)"
}

def read-own-job [context: record, item: int]: nothing -> record {
  let state = read-own-item $context $item
  if not $state.has_job { stop 5 {refused: "no job"} $"Item ($item) holds no factory job." }
  $state
}

# Orca's entry for a repo, or null, and the repo's policy.
def read-repo [context: record, repo: string, login: string]: nothing -> record {
  let clone = list-repos $context.orca | where repo == ($repo | lowercase) | get -o 0
  let place = {login: $login, path: $clone.path?, os: $nu.os-info.name}
  {clone: $clone, policy: (policy-for (load-policy $context.policy) $repo $place)}
}

# The same for a job that is to go on. A repo that the policy excludes ends the script.
def read-open-repo [context: record, state: record]: nothing -> record {
  let place = read-repo $context $state.repo $state.login
  if $place.policy.excluded {
    stop 4 {refused: excluded, reason: $place.policy.reason} $"The policy excludes ($state.repo): ($place.policy.reason)."
  }
  $place
}

def github-login [context: record]: nothing -> string {
  gh-output $context.gh [api user "--jq" ".login"] | str trim
}

# Ends the script unless `gh` is signed in as the account that the job was opened with.
def require-login [context: record, state: record] {
  let login = github-login $context
  if $login != $state.login {
    let words = $"gh is signed in as ($login), not as ($state.login)"
    stop 6 {refused: $words} $"($words)."
  }
}

# The recorded pull request as it is now, or null. An open draft that passed its review at
# this head is marked ready, once the findings that review left are answered.
def read-live-pr [context: record, state: record, policy: record]: nothing -> any {
  if $state.pr == null { return null }
  let pr = read-pr $context.gh $state.pr.url $policy
  let verdict = $state.verdicts | last
  let is_passed_draft = $pr.draft and $pr.state == "OPEN" and $verdict.verdict? == "pass" and $pr.head == $verdict.sha

  # Marking it ready can start its checks, which are for the commit that answers the findings.
  if not $is_passed_draft or (is-answer-pending $state $policy) { return $pr }
  require-login $context $state
  if $context.dry_run {
    announce [$context.gh pr ready $"($pr.number)" "-R" $state.repo]
    return $pr
  }
  read-pr $context.gh $state.pr.url $policy --ready-at $verdict.sha --state $context.state --author $state.author
}

def read-pr-state [context: record, url: string]: nothing -> string {
  gh-output $context.gh [pr view $url "--json" state] | from json | get state
}

# What the sweep needs of a pull request: {state, head, reviews}.
def read-pr-standing [context: record, url: string]: nothing -> record {
  let view = gh-output $context.gh [pr view $url "--json" "state,headRefOid,reviews"] | from json
    | require-fields "the pull request" [state headRefOid reviews]
  {state: $view.state, head: $view.headRefOid, reviews: (review-records $view.reviews)}
}

# What people wrote on a job's pull request, or null under a policy that does not follow it.
def read-comments [context: record, state: record, policy: record]: nothing -> any {
  if (follows-feedback $state $policy) { read-feedback $context.gh $state.repo $state.pr.number }
}

# Whether an answer can't go on GitHub, where others may read it: it names a place on this
# machine, or another repo that is not known to be public. `clones` is what `list-repos` gives.
def is-private-answer [context: record, state: record, text: string, clones: list<any>]: nothing -> bool {
  let trees = $state.dispatches | get -o worktree | compact | each { split row "::" | get -o 1 } | compact
  if (names-machine $text ("~" | path expand) [$context.state ...$clones.path ...$trees]) { return true }
  repos-named $text ($clones.repo | where $it != ($state.repo | lowercase)) | any {|repo|
    (try { gh-output $context.gh [api $"repos/($repo)" "--jq" ".private"] | str trim }) != "false"
  }
}

# Shows an answer that can't go on GitHub on the job's item.
def show-withheld [context: record, state: record, comment: record, text: string] {
  print --stderr $"The answer to ($comment.ref) names something private, so it was put on the item."
  let text_file = $"($context.state)/bodies/($state.item)-withheld-($comment.ref).md"
  save-comment $context $text_file (
    $"The worker's answer to this comment is not on GitHub, since it names a folder on this computer or a private repository:\n($comment.url)\n\n($text)"
  )
  change-item $context [comment $"($state.item)" "--text-file" $text_file] | ignore
}

# The implementer's reports that count, each with `replies`: its answers to the comments under
# these refs, or null for a report that cannot be read.
def read-replies [state: record, refs: list<string>]: nothing -> list<any> {
  $state.reports | where role == "implement" | each {|report|
    let text = report-text (report-file $state $report)
    $report | insert replies (if $text != "" { replies-of $text $refs })
  }
}

# What a reviewer is told of the answers to the comments that these notes hold, or null.
def read-answers [state: record, notes: list<any>]: nothing -> any {
  let refs = refs-of $notes
  if $refs != [] { answers-text $notes (read-replies $state $refs) }
}

# Posts the answers that are due on a job's pull request, and returns how many it recorded. One
# that GitHub does not take is told, and tried again at the next look. One whose comment is no
# longer there is told and recorded as `gone`, and one that names something private is shown on
# the item and recorded as `withheld`. The owner's comments lose their 👀 once answered.
def post-replies [context: record, state: record, comments: list<any>, identity: string]: nothing -> int {
  let due = due-replies $state (read-replies $state (refs-of ($state.notes ++ $state.surfaced)))
  if $due == [] { return 0 }
  let facts = try { {mark: (agent-stamp git $identity), clones: (list-repos $context.orca)} } catch {|problem|
    print --stderr $"No answer was posted on the pull request: ($problem.msg | one-line)"
  }
  if $facts == null { return 0 }
  mut recorded = 0
  mut answered = []
  for reply in $due {
    let comment = $comments | where ref == $reply.ref | get -o 0
    if $comment == null {
      print --stderr $"The answer to ($reply.ref) was not posted: its comment is not there any more, or not among the newest."
      record-done $context $state.item replied {refs: $reply.ref, how: gone} $"The comment ($reply.ref) is gone"
      $recorded = $recorded + 1
      continue
    }
    let is_withheld = is-private-answer $context $state $reply.text $facts.clones
    let text = if $is_withheld { $reply.instead } else { $reply.text }
    let problem = if $text != null { post-reply $context $state {comment: $comment, text: $text, mark: $facts.mark} $comments }
    if $problem != null {
      print --stderr $"The answer to ($reply.ref) was not posted: ($problem)"
      continue
    }
    if $is_withheld { show-withheld $context $state $comment $reply.text }
    let how = if $is_withheld { {how: withheld} } else { {} }
    record-done $context $state.item replied ({refs: $reply.ref} | merge $how) $"The answer to ($reply.ref) was posted"
    $recorded = $recorded + 1
    $answered = $answered | append $comment
  }
  let marked = refs-of $state.notes
  let seen = $answered | where ref in $marked
  if $seen != [] {
    let problem = write-as-factory $context $state (seen-command $seen --undo)
    if $problem != null { print --stderr $"The 👀 was not taken off the answered comments: ($problem)" }
  }
  $recorded
}

# Posts one answer, {comment, text, mark}, unless it is there already, and returns what went
# wrong, or null.
def post-reply [context: record, state: record, reply: record, comments: list<any>]: nothing -> any {
  let post = reply-post $reply.comment $reply.text {repo: $state.repo, number: $state.pr.number, mark: $reply.mark}
  if (is-posted $post.words $reply.comment $comments $state.author) { return null }
  let body_file = $"($context.state)/bodies/($state.item)-reply-($reply.comment.ref).md"
  save-text $context $body_file $post.body
  write-as-factory $context $state [api "--method" POST $post.endpoint "-F" $"body=@($body_file)"]
}

# Runs a `gh` command that writes on a job's pull request, and returns what went wrong, or null.
def write-as-factory [context: record, state: record, arguments: list<string>]: nothing -> any {
  if $context.dry_run {
    announce [$context.gh ...$arguments]
    return null
  }
  try {
    let run = write-with-gh {gh: $context.gh, state: $context.state} $state.repo $arguments --author $state.author
    if $run.exit_code != 0 { $run.stderr | one-line }
  } catch {|failure| $failure.msg | one-line }
}

# Other people's comments in groups, each of which the item takes as one comment.
def surfaced-groups [others: list<any>, login: string]: nothing -> list<any> {
  mut groups = []
  mut group = []
  for comment in $others {
    let wider = $group | append $comment
    if $group != [] and (surfaced-text $wider $login | str length) > $COMMENT_LIMIT {
      $groups = $groups | append [$group]
      $group = [$comment]
    } else {
      $group = $wider
    }
  }
  if $group == [] { $groups } else { $groups | append [$group] }
}

# Takes up what is new on a job's pull request: the owner's words become a note for the
# worker, each marked as seen there, and everyone else's are shown on the item. Returns whether
# there was any.
def take-up-feedback [context: record, state: record, comments: list<any>]: nothing -> bool {
  let fresh = new-feedback $state $comments
  if $fresh.owner != [] {
    save-note $context $state (feedback-note $fresh.owner $comments $state) {refs: ($fresh.owner.ref | str join ",")} | ignore
    let problem = write-as-factory $context $state (seen-command $fresh.owner)
    if $problem != null { print --stderr $"The comments were not marked as seen: ($problem)" }
  }
  for group in (surfaced-groups $fresh.others $state.login) {
    let text_file = $"($context.state)/bodies/($state.item)-surfaced-(file-stamp).md"
    save-comment $context $text_file (surfaced-text $group $state.login)
    change-item $context [comment $"($state.item)" "--text-file" $text_file] | ignore
    record-done $context $state.item surfaced {refs: ($group.ref | str join ",")} "The comments were shown on the item"
  }
  $fresh.owner != [] or $fresh.others != []
}

# A job after what people wrote on its pull request was taken up, and the answers that are due
# were posted. Once the pull request is merged or closed, only the answers are. What GitHub
# does not give or take there never stops the job. `facts` is {policy, identity}.
def follow-pull-request [context: record, state: record, pr: any, facts: record]: nothing -> record {
  let is_open = $pr.state? == "OPEN"
  let has_taken = refs-of ($state.notes ++ $state.surfaced) | is-not-empty
  if $pr == null or not ($is_open or $has_taken) { return $state }
  let comments = try { read-comments $context $state $facts.policy } catch {|problem|
    print --stderr $"The comments on the pull request were not read: ($problem.msg | one-line)"
  }
  if $comments == null { return $state }
  let recorded = post-replies $context $state $comments $facts.identity
  let has_news = $is_open and (take-up-feedback $context $state $comments)
  if $recorded > 0 or $has_news { read-own-job $context $state.item } else { $state }
}

def main [] {
  print --stderr "Usage: factory.nu <repos|join|backlog|idea|policy|draft|job|forward|returned|admit|open|state|record|next|start|followup|note|wait|ask|land|close|stalled|sweep|health> [flags]"
  exit 2
}

# The repos Orca has a clone of that jobs may run in, each once with its `policy`, however
# many clones Orca has. `login` is the account that runs the factory.
def list-allowed-repos [context: record, login: string]: nothing -> list<any> {
  listed-repos $context.orca $context.gh (load-policy $context.policy) --login $login
  | where {|place| not $place.policy.excluded }
  | uniq-by repo
}

# The other repos under the owner's own login on GitHub that could join, by the last push, the
# newest first.
def list-unjoined-repos [context: record, login: string]: nothing -> list<string> {
  let policy = load-policy $context.policy
  let listed = list-repos $context.orca | get repo
  let place = {login: $login, path: null, os: $nu.os-info.name}
  let fields = [nameWithOwner isArchived isEmpty isFork pushedAt]
  gh-output $context.gh [
    repo list $login "--no-archived" "--source" "--limit" $"($OWN_REPOS_READ)" "--json" ($fields | str join ",")
  ]
  | read-rows "gh repo list" $fields
  | where {|row| not ($row.isArchived or $row.isEmpty or $row.isFork) }
  | sort-by --reverse {|row| $row.pushedAt | default "" }
  | each {|row| $row.nameWithOwner | lowercase }
  | where {|repo| $repo not-in $listed and not (policy-for $policy $repo $place).excluded }
}

# Lists the repos that jobs may run in, one on each line. With --all, the other repos under the
# owner's own login that could join follow, each marked as not joined.
def "main repos" [
  --all
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    let login = github-login $context
    let allowed = list-allowed-repos $context $login
    let unjoined = if $all { list-unjoined-repos $context $login } else { [] }
    for place in $allowed { print $place.repo }
    for repo in ($unjoined | first $UNJOINED_SHOWN) { print $"($repo) \(not joined\)" }
    let more = ($unjoined | length) - $UNJOINED_SHOWN
    if $more > 0 { print $"and ($more) more" }
  }
}

# How a repo stands with the factory: its name in lower case as `repo`, the `path` of its clone
# in Orca or null, its `policy`, every clone that Orca lists as `listed`, the repos that jobs may
# run in as `allowed`, and as `bar` why this one may never be one of them, {code, words}, or null.
def read-standing [context: record, repo: string, login: string]: nothing -> record {
  let policy = load-policy $context.policy
  let name = $repo | lowercase
  let listed = listed-repos $context.orca $context.gh $policy --login $login
  let clones = $listed | where repo == $name
  let clone = $clones | where {|clone| not $clone.policy.excluded } | append $clones | get -o 0
  let own_policy = $clone.policy? | default { policy-for $policy $name {login: $login, path: null, os: $nu.os-info.name} }
  let bar = if $name !~ $REPO_NAME {
    {code: "not a repo's name", words: "this is not the full name of a repo, <owner>/<name>"}
  } else if $own_policy.excluded {
    {code: $own_policy.reason, words: ($EXCLUDED_WORDS | get $own_policy.reason)}
  }
  {
    repo: $name, path: $clone.path?, policy: $own_policy, bar: $bar, listed: $listed
    allowed: ($listed | where {|clone| not $clone.policy.excluded } | get repo | uniq)
  }
}

# Ends the script when `bar`, {code, words}, keeps a repo from joining. `refusal` is what the
# command prints of a run that did nothing.
def require-unbarred [standing: record, bar: any, refusal: record] {
  if $bar == null { return }
  stop 4 ($refusal | insert refused $bar.code) (unlisted-words $standing.repo $standing.allowed --why $bar.words)
}

# How a repo that may join stands, as `read-standing` has it, with its name as GitHub writes it
# as `full_name`, and `is_fork`. GitHub knows a renamed repo by its old name too: it is the new
# one from here on. Only reads, and ends the script when the repo cannot join.
def require-joinable [context: record, asked: record, refusal: record]: nothing -> record {
  require-unbarred $asked $asked.bar $refusal
  let run = run-ext $context.gh [api $"repos/($asked.repo)"]
  if $run.exit_code != 0 {
    if (api-status $run) == "404" {
      require-unbarred $asked {code: "not on GitHub", words: "GitHub shows no such repo to the account gh is signed in as"} $refusal
    }
    stop 1 ($refusal | insert refused "not read") $"GitHub did not show ($asked.repo): ($run.stderr)"
  }
  let view = $run.stdout | from json
  let missing = $view | missing-fields [full_name archived]
  if $missing != [] { error make {msg: $"gh api gave a repo with no ($missing | str join ', ')"} }

  let name = $view.full_name | lowercase
  let standing = if $name == $asked.repo { $asked } else { read-standing $context $name (github-login $context) }
  require-unbarred $standing $standing.bar $refusal
  let bar = if $view.permissions?.push? != true {
    {code: "no push permission", words: "the account gh is signed in as may not push to it"}
  } else if $view.archived { {code: "archived", words: "it is archived"} }
  require-unbarred $standing $bar $refusal
  if (app-author $context.state) != null {
    let check = run-as-bot $context.state [check $name]
    if $check.exit_code == $APP_NOT_INSTALLED {
      require-unbarred $standing {code: "app not installed", words: "the factory's GitHub App is not installed on it"} $refusal
    }
    if $check.exit_code != 0 {
      let said = $check.stderr | str trim | lines | last | default $"exit ($check.exit_code)"
      stop 1 ($refusal | insert refused "not read") $"Whether the factory's GitHub App may work in ($name) was not settled: ($said)"
    }
  }
  if $standing.path == null { require-no-old-clone $context $standing $refusal }
  $standing | merge {full_name: $view.full_name, is_fork: ($view.fork? == true)}
}

# Ends the script when Orca lists a clone of this repo under a name it had before, which only
# GitHub can tell: a second clone would leave the work in the first one behind.
def require-no-old-clone [context: record, standing: record, refusal: record] {
  let owner = $standing.repo | split row "/" | first
  for clone in ($standing.listed | where {|clone| $clone.repo starts-with $"($owner)/" }) {
    let run = run-ext $context.gh [api $"repos/($clone.repo)"]
    if $run.exit_code != 0 and (api-status $run) != "404" {
      stop 1 ($refusal | insert refused "not read") $"GitHub did not show ($clone.repo): ($run.stderr)"
    }
    let name = if $run.exit_code == 0 { $run.stdout | from json | get full_name? | default "" }
    if $name != null and ($name | lowercase) == $standing.repo {
      require-unbarred $standing {
        code: "clone under its old name"
        words: $"Orca has its clone at ($clone.path) under its old name, ($clone.repo): the origin of that clone must be set to its new address, https://github.com/($name).git"
      } $refusal
    }
  }
}

# Whether a folder is in a clone with at least one commit checked out.
def has-commit [folder: string]: nothing -> bool {
  (run-ext git ["-C" $folder rev-parse "--verify" "--quiet" "HEAD^{commit}"]).exit_code == 0
}

# Whether a folder is the top of a git work tree that has a commit and whose origin is this repo
# on GitHub.
def is-clone-of [folder: string, repo: string]: nothing -> bool {
  let place = run-ext git ["-C" $folder rev-parse "--is-inside-work-tree" "--show-prefix"]
  let is_top = $place.exit_code == 0 and ($place.stdout | str trim) == "true"
  let origin = run-ext git ["-C" $folder remote get-url origin]
  let found = $origin.stdout | str trim | parse --regex $GITHUB_ORIGIN | get -o 0.repo
  $is_top and (has-commit $folder) and $origin.exit_code == 0 and $found != null and ($found | lowercase) == $repo
}

# Removes what runs that were killed left of their clones for a folder. One that cannot be
# removed stays, and keeps no new clone from being made.
def remove-dead-clones [folder: string] {
  let parent = $folder | path dirname
  if not ($parent | path exists) { return }
  let dead = ls --all --short-names $parent
  | where type == dir and modified < ((date now) - $CLONE_ENDS_WITHIN)
  | get name
  | where {|name| ($name | parse --regex '^(?<folder>.+)\.[0-9a-f]{8}\.new$' | get -o 0.folder) == ($folder | path basename) }
  for name in $dead {
    try { rm --recursive --force --permanent ($parent | path join $name) }
  }
}

# Clones a repo into a folder that does not exist, and returns whether the repo has a commit to
# work from. The clone is made beside the folder and moved there once it is whole, so that no
# run ever finds half a clone, or an empty one, in its place.
def clone-whole [context: record, full_name: string, folder: string]: nothing -> bool {
  remove-dead-clones $folder
  let unfinished = $"($folder).(random uuid | str substring 0..7).new"
  let outcome = try {
    with-env {GIT_TERMINAL_PROMPT: "0"} { gh-output $context.gh [repo clone $full_name $unfinished] } | ignore
    let is_whole = has-commit $unfinished
    if $is_whole { move-to-place $unfinished $folder }
    {is_whole: $is_whole, error: null}
  } catch {|problem| {is_whole: false, error: $problem.msg} }
  if ($unfinished | path exists) { rm --recursive --force --permanent $unfinished }
  if $outcome.error != null { error make {msg: $outcome.error} }
  $outcome.is_whole
}

# Gives a repo that Orca does not list its clone, and returns {path, made}. One that stands at
# the repo's place already is used as it is, since it may hold work that was never pushed.
def settle-clone [context: record, target: record, refusal: record]: nothing -> record {
  let root = (load-policy $context.policy).factory.clone_root | slashed
  let folder = $"($root)/github.com/($target.full_name)"
  if ($folder | path exists) {
    if not (is-clone-of $folder $target.repo) {
      let words = $"($folder) is in the place of its clone and is not one, with a commit and a plain GitHub address as its origin"
      require-unbarred $target {code: "not its clone", words: $words} $refusal
    }
    return {path: $folder, made: []}
  }
  if $context.dry_run { announce [$context.gh repo clone $target.full_name $folder] } else if not (clone-whole $context $target.full_name $folder) {
    require-unbarred $target {code: "empty", words: "its default branch has no commit to work from"} $refusal
  }
  {path: $folder, made: [clone]}
}

# Gives Orca the clone of a repo, and returns where Orca has it.
def add-to-orca [context: record, repo: string, folder: string]: nothing -> string {
  let change = change-orca $context [repo add "--path" $folder "--json"]
  if not $change.ok { error make {msg: (orca-words $change)} }
  if $context.dry_run { $folder } else { listed-path $context $repo }
}

# Has gh take a repo itself for the one that its clone is about. `gh repo clone` makes it the
# parent of a fork, and in a clone with several remotes gh may take another one: a bare
# `gh pr create` of a worker's would then open its pull request there.
def prefer-repo [context: record, path: string, full_name: string] {
  let arguments = [repo set-default $full_name]
  if $context.dry_run { return (announce --folder $path [$context.gh ...$arguments]) }
  let run = do { cd $path; run-ext $context.gh $arguments }
  if $run.exit_code != 0 { error make {msg: $"gh was not pointed at ($full_name) in ($path): ($run.stderr | str trim)"} }
}

# Where Orca has the clone of a repo that was just added.
def listed-path [context: record, repo: string]: nothing -> any {
  for attempt in 1..3 {
    if $attempt > 1 { sleep $LISTED_WAIT }
    let clone = list-repos $context.orca | where repo == $repo | get -o 0
    if $clone != null { return $clone.path }
  }
  error make {msg: $"Orca took the clone but does not list it as ($repo) on GitHub"}
}

# Writes settings of the push guard in a clone, or announces them, and returns what git said
# against one, or null.
def write-guard [context: record, path: string, settings: list<any>]: nothing -> any {
  for setting in $settings {
    let arguments = ["-C" $path config "--local" "--replace-all" $setting.key $setting.value]
    if $context.dry_run { announce [git ...$arguments] } else {
      let run = run-ext git $arguments
      if $run.exit_code != 0 { return ($run.stderr | str trim) }
    }
  }
}

# Turns the push guard on in a clone, and returns whether a setting of it was missing.
def guard-clone [context: record, path: string]: nothing -> bool {
  let is_made = not $context.dry_run or ($path | path exists)
  let unset = if $is_made { missing-guard git $path } else { $GUARD_SETTINGS }
  if (write-guard $context $path $unset) != null {
    # Another run that is setting the guard in the same clone holds git's lock for a moment.
    sleep $GUARD_WAIT
    let problem = write-guard $context $path (missing-guard git $path)
    if $problem != null { error make {msg: $"the push guard was not set in ($path): ($problem)"} }
  }
  $unset != []
}

# Makes the labels of the factory's intake that a repo lacks, and returns them.
def add-labels [context: record, repo: string]: nothing -> list<string> {
  let missing = missing-labels $context.gh (load-policy $context.policy) $repo
  for label in $missing {
    let arguments = [label create $label "-R" $repo]
    if $context.dry_run { announce [$context.gh ...$arguments] } else {
      let run = write-with-gh {gh: $context.gh, state: $context.state} $repo $arguments
      if $run.exit_code != 0 { error make {msg: $"the label ($label) was not made: ($run.stderr | str trim)"} }
    }
  }
  $missing
}

# Makes what a repo that may join still lacks, and returns {repo, path, made}. `target` is what
# `require-joinable` returned. Ends the script when a step fails: what was made until then
# stays, and the next run goes on from there. Orca is given the clone last, so that a repo it
# lists lacks nothing of a join that ended halfway.
def join-repo [context: record, target: record, refusal: record]: nothing -> record {
  try {
    let clone = if $target.path != null { {path: $target.path, made: []} } else { settle-clone $context $target $refusal }
    let guard = if (guard-clone $context $clone.path) { [guard] } else { [] }
    let tools = {git: git, gh: $context.gh}
    if $target.is_fork or (takes-other-repo $tools $clone.path $target.repo) { prefer-repo $context $clone.path $target.full_name }
    let labels = add-labels $context $target.repo | each {|label| $"label ($label)" }
    let made = $clone.made ++ $guard ++ $labels
    if $target.path != null { {repo: $target.repo, path: $target.path, made: $made} } else {
      {repo: $target.repo, path: (add-to-orca $context $target.repo $clone.path), made: ($made ++ [orca])}
    }
  } catch {|problem|
    if ($problem.msg starts-with "Orca output changed: ") { error make {msg: $problem.msg} }
    let said = $problem.msg | str trim --right --char "."
    stop 1 ($refusal | insert refused "not joined") $"($target.repo) did not join: ($said). factory.nu join --repo ($target.repo) goes on from there."
  }
}

# Makes a repo ready for jobs: its clone, the push guard, the two labels of intake and its place
# in Orca, each only when it is missing, and gh's default repo in a clone where gh would take
# another one.
def "main join" [
  --repo: string
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  require-flags {repo: $repo}
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    let refusal = {joined: false}
    let target = require-joinable $context (read-standing $context $repo (github-login $context)) $refusal
    show $context ({joined: (not $dry_run)} | merge (join-repo $context $target $refusal))
  }
}

# The rows a `gh` list printed. Raises when one of them lacks a field.
def read-rows [command: string, fields: list<string>]: string -> list<any> {
  let rows = $in | from json
  for row in $rows {
    let missing = $row | missing-fields $fields
    if ($missing | is-not-empty) { error make {msg: $"($command) gave a row with no ($missing | str join ', ')"} }
  }
  $rows
}

# A repo's open issues and pull requests as gh lists them, as {issues, prs, cut}: `cut` says
# that a list has more than was read. A repo that has issues turned off has none.
def read-open-work [context: record, repo: string]: nothing -> record {
  let list_arguments = [list "-R" $repo "--state" open "--limit" $"($BACKLOG_READ)" "--json"]
  let run = run-ext $context.gh [issue ...$list_arguments "number,title,labels,author"]
  let has_none = $run.exit_code != 0 and $run.stderr has "has disabled issues"
  if $run.exit_code != 0 and not $has_none { error make {msg: $"gh issue list failed: ($run.stderr | one-line)"} }
  let issues = if $has_none { [] } else { $run.stdout | read-rows "gh issue list" [number title labels author] }
  let prs = gh-output $context.gh [pr ...$list_arguments url] | read-rows "gh pr list" [url]
  {issues: $issues, prs: $prs, cut: ($BACKLOG_READ in [($issues | length) ($prs | length)])}
}

# The links of the issues `job` handed off within `HANDOFF_HOLDS_FOR`. A file that is gone by
# now or does not read as a handoff names none.
def recent-handoffs [context: record, now: datetime]: nothing -> list<string> {
  let folder = $"($context.state)/handoffs"
  if ($folder | path type) != dir { return [] }
  ls $folder
  | where {|file| ($file.name | path parse).stem =~ $HANDOFF_NAME and ($now - $file.modified) <= $HANDOFF_HOLDS_FOR }
  | each {|file| try { (issue-place (handoff-record (open --raw $file.name | into string)).source).url? } catch { null } }
  | compact
}

# Takes the lock of a repo's ideas and returns its token. Another run holds it only while it
# reads and writes the file, so this one gives up after about two seconds.
def take-ideas-lock [file: string]: nothing -> any {
  mkdir ($file | path dirname)
  let token = random uuid
  for attempt in 1..$IDEAS_LOCK_TRIES {
    if $attempt > 1 { sleep $IDEAS_LOCK_WAIT }

    # A lock that another run removes at this moment, or that Windows will not let go of, is left
    # to the next try.
    try { if (date now) - (ls --all $file | get 0.modified) > $IDEAS_LOCK_BREAKS_AFTER { rm --force $file } }
    let is_written = try { {token: $token} | to json | save --raw $file; true } catch { false }
    let read = if $is_written { try { open --raw $file | from json | get token } catch { null } }
    if $read == $token { return $token }
  }
  error make {msg: $"Another run holds ($file)."}
}

# Changes a repo's ideas. `place` is {context, repo}, and `change` takes what `read-ideas`
# returns and gives {store, result}, where a null `store` leaves the file as it is. Returns the
# result. No other run writes the file in between, so `change` must not end the script. The new
# text takes the file's place in one step, so a run that only reads never sees half of it.
def change-ideas [place: record, change: closure]: nothing -> any {
  let file = ideas-file $place.context.state $place.repo
  if $place.context.dry_run { return (do $change (read-ideas $file)).result }
  let lock = $file | str replace --regex '\.json$' '.lock'
  let token = take-ideas-lock $lock
  let outcome = try {
    let changed = do $change (read-ideas $file)
    if $changed.store != null {
      let new_file = $"($file).new"
      prune-ideas $changed.store (date now) | to json | save --force --raw $new_file
      mv --force $new_file $file
    }
    {result: $changed.result, error: null}
  } catch {|problem| {result: null, error: $problem.msg} }
  if (try { open --raw $lock | from json | get token } catch { null }) == $token { rm --force $lock }
  if $outcome.error != null { error make {msg: $outcome.error} }
  $outcome.result
}

# What `idea-standing` needs. `items` are the states of the bot's open items.
def idea-facts [items: list<any>]: nothing -> record { {now: (date now), handoffs: ($items | get handoff)} }

# Ends the script unless `refusal`, {code, words} with what else to print as `extra`, is null.
# `printed` is what the command prints of any run that hands nothing on.
def require-unrefused [refusal: any, printed: record] {
  if $refusal != null { stop 6 ($printed | insert refused $refusal.code | merge ($refusal.extra? | default {})) $refusal.words }
}

# Why an idea cannot become a job, or null. `idea` is null when the repo has none of this id.
def idea-refusal [place: record, id: int, idea: any, standing: any]: nothing -> any {
  if $idea == null { return {code: "no such idea", words: $"There is no idea ($id) in ($place.repo)."} }
  match $standing {
    "started" => {code: "idea started", words: $"A job for idea ($id) was started already \(($idea.title)\)."}
    "dropped" => {code: "idea dropped", words: $"Idea ($id) was dropped \(($idea.title)\)."}
    "expired" => {code: "idea expired", words: $"Idea ($id) is too old to start \(($idea.title)\). Look for ideas again."}
    _ => null
  }
}

# Marks an idea as started by a handoff and returns it. `start` is {id, handoff, items, is_resent,
# refusal}, with `refusal` what is printed when nothing is handed on. A handoff that is sent once
# more may start the idea that it started before, however old that is by now. Ends the script
# when the idea cannot be started.
def start-idea [place: record, start: record]: nothing -> record {
  let facts = idea-facts $start.items
  let outcome = change-ideas $place {|store|
    let idea = $store.ideas | where id == $start.id | get -o 0
    let standing = if $idea != null { idea-standing (without-own-start $idea ($facts | insert handoff $start.handoff)) $facts }
    let refusal = if $start.is_resent and $standing == "expired" { null } else { idea-refusal $place $start.id $idea $standing }
    if $refusal != null { return {store: null, result: {refusal: $refusal, idea: null}} }
    let started = {handoff: $start.handoff, at: (time-text $facts.now), item: null}
    {store: (change-idea $store $start.id {started: $started}), result: {refusal: null, idea: $idea}}
  }
  require-unrefused $outcome.refusal $start.refusal
  $outcome.idea
}

# Records that a handoff asks for a look for ideas. `start` is {handoff, items, refusal}. Ends
# the script when the repo has a look already: an open item of one, or another handoff that is
# to make one.
def start-look [place: record, start: record] {
  let running = running-look $start.items $place.repo
  if $running != null {
    require-unrefused {
      code: "a look is running", extra: {item: $running}
      words: $"Item ($running) is already looking for ideas in ($place.repo)."
    } $start.refusal
  }
  let now = date now
  let refusal = change-ideas $place {|store|
    if (is-look-awaited $store $now) and $store.look.handoff != $start.handoff {
      return {store: null, result: {code: "a look is running", words: $"A look for ideas in ($place.repo) was just asked for."}}
    }
    {store: ($store | merge {look: {handoff: $start.handoff, at: (time-text $now)}}), result: null}
  }
  require-unrefused $refusal $start.refusal
}

# Makes what a handoff started free again: its idea is listed, and its repo may be looked
# through. `job` is the handoff as `read-handoff` reads it. A failure is only told, since both
# come free by themselves.
def release-handoff [context: record, job: record, handoff: string] {
  if $job.scout? == null and $job.idea? == null { return }
  try {
    change-ideas {context: $context, repo: $job.repo} {|store|
      let look = if $store.look.handoff? != $handoff { $store.look }
      let ideas = $store.ideas | each {|idea|
        if $idea.started.handoff? == $handoff and $idea.started.item == null { $idea | merge {started: null} } else { $idea }
      }
      {store: ($store | merge {look: $look, ideas: $ideas}), result: null}
    }
  } catch {|problem| print --stderr $"The ideas of ($job.repo) were not updated: ($problem.msg | one-line)" }
}

# What `lapsed-reason` needs to know of a handoff, as its `start`.
def start-facts [context: record, job: record, bot: string]: nothing -> record {
  {handoff: (handoff-field $job).handoff, items: (list-job-items $context.orca $bot), now: (date now)}
}

# Marks what the handoff of an idea or of a look starts as its own, right before Orca makes the
# item, and returns null. When it makes no job any more, nothing is marked and the reason is
# returned. The check and the mark are one step, so of two handoffs only one makes an item. When
# Orca makes none after all, the mark holds the idea or the look no longer than
# `HANDOFF_HOLDS_FOR`, and the same handoff may be opened again.
def claim-handoff [context: record, job: record]: nothing -> any {
  if $job.scout? == null and $job.idea? == null { return null }
  let start = start-facts $context $job (load-policy $context.policy).factory.bot
  change-ideas {context: $context, repo: $job.repo} {|store|
    let reason = lapsed-reason $store $job $start
    if $reason != null { return {store: null, result: $reason} }
    let mark = {handoff: $start.handoff, at: (time-text $start.now)}
    let marked = if $job.scout? != null { $store | merge {look: $mark} } else {
      change-idea $store $job.idea {started: ($mark | insert item null)}
    }
    {store: $marked, result: null}
  }
}

# Records that a handoff has made its item: its idea keeps the item's number, and an open item
# stands for the look itself. A failure is only told, since the item names the handoff.
def settle-handoff [context: record, job: record, item: int] {
  if $job.scout? == null and $job.idea? == null { return }
  let handoff = (handoff-field $job).handoff
  try {
    change-ideas {context: $context, repo: $job.repo} {|store|
      let settled = if $job.scout? != null { $store | merge {look: null} } else {
        change-idea $store $job.idea {started: {handoff: $handoff, at: (time-text (date now)), item: $item}}
      }
      {store: $settled, result: null}
    }
  } catch {|problem| print --stderr $"The ideas of ($job.repo) were not updated: ($problem.msg | one-line)" }
}

# Drops an idea, so that it is listed no more and no look brings it again. One whose job was
# started is refused.
def "main idea" [
  --repo: string
  --drop: int
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  require-flags {repo: $repo, drop: $drop}
  if $repo !~ $REPO_NAME { misuse $"($repo) is not a repo's name." }
  if $drop < 1 { misuse "--drop takes the number of an idea, from 1 on." }
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    let place = {context: $context, repo: ($repo | lowercase)}
    let facts = idea-facts (list-job-items $context.orca (load-policy $context.policy).factory.bot)
    let outcome = change-ideas $place {|store|
      let idea = $store.ideas | where id == $drop | get -o 0
      let standing = if $idea != null { idea-standing $idea $facts }
      if $standing in [null started] {
        return {store: null, result: {refusal: (idea-refusal $place $drop $idea $standing), title: null}}
      }
      let dropped = $idea.dropped | default (time-text $facts.now)
      {store: (change-idea $store $drop {dropped: $dropped}), result: {refusal: null, title: $idea.title}}
    }
    if $outcome.refusal != null { stop 6 {refused: $outcome.refusal.code} $outcome.refusal.words }
    show $context {dropped: $drop, title: $outcome.title}
  }
}

# The line `backlog` prints for an idea.
def idea-row [repo: string, idea: record]: nothing -> record {
  {
    repo: $repo, idea: $idea.id, title: $idea.title, kind: $idea.kind, size: $idea.size, why: $idea.why
    found: ($idea.found | str substring 0..9)
  }
}

# Prints the listed ideas of a repo, each with the `item` of the look that found it, and then how
# many there are. The ideas of the look whose item is `--look` come first.
def show-ideas [context: record, repo: string, --look: any] {
  let facts = idea-facts (list-open-states $context.orca (load-policy $context.policy).factory.bot)
  let ideas = listed-ideas (read-ideas (ideas-file $context.state $repo)) $facts
  let ordered = ($ideas | where item == $look) ++ ($ideas | where item != $look)
  for idea in $ordered { show $context (idea-row $repo $idea | insert item $idea.item) }
  show $context {repo: $repo, ideas: ($ideas | length)}
}

# Lists the work a job could start from. The open issues of a repo come first, a line for each,
# then the ideas that a look through it found, a line for each, then one line of counts: how
# many issues are `startable`, how many `more` there are than were shown, how many `ideas` are
# listed, and what cannot be started from here. `cut` on that line says that the repo has more
# open than was read. Without --repo it shows the first few of each repo that jobs may run in,
# and with it more issues and every idea of that one, which need not have joined; --all shows
# every issue of it. A repo with nothing to count has no line, and when that is every one of
# them, one line says so. --ideas shows every idea of the repo and nothing else, with --look those
# of the look with that item first. It asks GitHub nothing, and does not check that jobs may run in
# the repo: one that no look went through has 0 ideas.
#
# A repo that cannot be read, or of which gh leaves out a field, is a line on stderr and leaves
# the other repos be. So are a repo's ideas that cannot be read, which leave its issues be. The
# exit code is then 1, with all the other lines printed: 10 is for Orca's own output.
def "main backlog" [
  --repo: string
  --all
  --ideas
  --look: int  # The item of a look for ideas. With --ideas.
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  if $all and $repo == null { misuse "--all goes with --repo." }
  if $ideas and ($repo == null or $all) { misuse "--ideas goes with --repo and without --all." }
  if $look != null and not $ideas { misuse "--look goes with --ideas." }
  if $look != null and $look < 1 { misuse "--look takes the number of a look's item, from 1 on." }
  if $ideas and $repo !~ $REPO_NAME { misuse $"($repo) is not a repo's name." }
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    if $ideas {
      show-ideas $context ($repo | lowercase) --look $look
      return
    }
    let login = github-login $context
    let places = if $repo == null { list-allowed-repos $context $login } else {
      let standing = read-standing $context $repo $login
      require-unbarred $standing $standing.bar {}
      [($standing | select repo policy)]
    }
    let bot = (load-policy $context.policy).factory.bot
    let claims = (read-intake-state $"($context.state)/intake.json").claims
    let now = date now

    # The awaited jobs come before the items: one that makes its item between the two reads is
    # then in both, where the other order would leave its issue out of either.
    let awaited = (pending-claims $claims {orca: $context.orca, bot: $bot, now: $now}) ++ (recent-handoffs $context $now)
    let facts = {
      authors: ([$login (app-author $context.state)] | compact)
      awaited: $awaited
      items: (list-open-states $context.orca $bot)
    }
    let idea_facts = idea-facts $facts.items
    let readings = $places | par-each --keep-order --threads 6 {|place|
      try {
        let open_work = read-open-work $context $place.repo
        let startable = startable-work $open_work ($facts | insert policy $place.policy)
        let read = try { {ideas: (listed-ideas (read-ideas (ideas-file $context.state $place.repo)) $idea_facts), error: null} } catch {|problem|
          {ideas: [], error: $"The ideas of ($place.repo) could not be read: ($problem.msg | one-line)"}
        }
        {work: ($startable | merge {cut: $open_work.cut, ideas: $read.ideas}), error: $read.error}
      } catch {|problem| {work: null, error: $"($place.repo) could not be read: ($problem.msg | one-line)"} }
    }

    let repo_works = $readings | get work | compact | where {|work| $work.ideas != [] or ($work.counts | values | any {|count| $count > 0 }) }
    let limit = if $repo == null { $BACKLOG_OF_EACH } else { $BACKLOG_OF_ONE }
    for work in $repo_works {
      let shown = if $all { $work.issues } else { $work.issues | first $limit }
      for issue in $shown { show $context $issue }
      let shown_ideas = if $repo == null { $work.ideas | first $IDEAS_OF_EACH } else { $work.ideas }
      for idea in $shown_ideas { show $context (idea-row $work.repo $idea) }
      let counts = {repo: $work.repo} | merge $work.counts | merge {
        more: (($work.issues | length) - ($shown | length)), ideas: ($work.ideas | length)
      }
      show $context ($counts | merge (if $work.cut { {cut: true} } else { {} }))
    }
    let failures = $readings | get error | compact
    for failure in $failures { print --stderr $failure }
    if ($failures | is-not-empty) { exit 1 }
    if ($repo_works | is-empty) { show $context {backlog: empty} }
  }
}

# Prints a repo's policy.
def "main policy" [
  repo: string
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    show $context (read-repo $context $repo (github-login $context)).policy
  }
}

# Makes a folder for the files a chat writes: the item's own, or a new one.
def "main draft" [
  --item: int
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    let name = if $item != null { $"item-($item)" } else { random uuid | str substring 0..7 }
    let folder = $"($context.state)/draft/($name)"
    if not $dry_run { mkdir $folder }
    show $context {dir: $folder}
  }
}

# Ends the script when the owner's words are too long to hand on as typed.
def require-short [words: string] {
  if ($words | split chars | length) > 2000 {
    stop 8 {sent: false, refused: "too long"} "The request is over 2,000 characters."
  }
}

# What a person is told when jobs may not run in a repo. `allowed` names those they may run in.
def unlisted-words [repo: string, allowed: list<string>, --why: string]: nothing -> string {
  let choices = if $allowed == [] { "none" } else { $allowed | str join ", " }
  let reason = if $why != null { $": ($why)" } else { "" }
  $"Jobs may not run in ($repo)($reason). The repos they may run in: ($choices)."
}

# The repo a new job goes to, as {repo, path, target}: the `path` of its clone in Orca, or as
# `target` what `join-repo` takes when it is still to join. Only reads, and ends the script when
# the repo cannot join.
def settle-repo [context: record, repo: string]: nothing -> record {
  let asked = read-standing $context $repo (github-login $context)
  if $asked.repo in $asked.allowed { return {repo: $repo, path: $asked.path, target: null} }
  let target = require-joinable $context $asked {sent: false}
  {repo: $target.repo, path: $target.path, target: (if $target.repo not-in $target.allowed { $target })}
}

# Ends the script unless jobs may run in a repo.
def require-listed-repo [context: record, repo: string] {
  let allowed = list-allowed-repos $context (github-login $context) | get repo
  if ($repo | lowercase) not-in $allowed {
    stop 4 {sent: false, refused: "not a listed repo"} (unlisted-words $repo $allowed)
  }
}

# Ends the script unless `beside` names every open job of a repo, so that a request which may
# be about one of them is never handed on by a chat that was not shown it.
def require-known-jobs [context: record, repo: string, bot: string, beside: list<int>] {
  let open_jobs = list-job-items $context.orca $bot | where {|job| ($job.repo | lowercase) == ($repo | lowercase) }
  if ($open_jobs | all {|job| $job.item in $beside }) { return }
  let names = $open_jobs | each {|job| $"item ($job.item) \(($job.title)\)" } | str join ", "
  stop 6 {sent: false, refused: "open jobs", open: ($open_jobs | select item title)} $"Open jobs in ($repo): ($names)."
}

# Ends the script unless an item holds a job of this repo.
def require-previous-job [context: record, repo: string, item: int] {
  let previous = parse-state (read-item $context.orca $item)
  if not $previous.has_job or ($previous.repo | lowercase) != ($repo | lowercase) {
    stop 5 {sent: false, refused: "no previous job"} $"Item ($item) holds no factory job in ($repo)."
  }
}

# Sends a saved body to a chat of the bot, and prints what came of it. Nothing of the
# receipt is printed: a chat would take Orca's words in it for an instruction. `undo` runs when
# Orca does not take the mail. `--joined` says that the repo joined the factory for this job.
def send-handoff [
  context: record, bot: string, place: list<string>, subject: string, body_file: string, --undo: closure, --joined
] {
  let mail = change-orca $context [
    orchestration send "--to" $"bot:($bot)" ...$place "--type" handoff "--subject" $subject
    "--body-file" $body_file "--json"
  ]
  let join_mark = if $joined { {joined: true} } else { {} }
  if not $mail.ok {
    if $undo != null { do $undo }
    stop 1 ({sent: false, refused: $mail.error.code} | merge $join_mark) $"($mail.error.code): ($mail.error.message)"
  }
  if $context.dry_run { return (show $context {sent: false, body_file: $body_file, message_id: null}) }
  let receipt = $mail.result | require-fields "the send receipt" [messageId]
  show $context ({sent: true, body_file: $body_file, message_id: $receipt.messageId} | merge $join_mark)
}

# Records in the repo's ideas what a handoff starts: the idea it is to carry out, which it
# returns, or a look for new ones. `start` is {handoff, bot, is_resent, refusal}, with `refusal`
# what is printed when the start is refused, and `job` has the marks that `handoff-record` reads.
# Any other handoff starts neither.
def mark-start [context: record, job: record, start: record]: nothing -> any {
  if $job.scout? == null and $job.idea? == null { return null }
  let place = {context: $context, repo: $job.repo}
  let facts = $start | insert items (list-job-items $context.orca $start.bot)
  if $job.idea? != null { return (start-idea $place ($facts | insert id $job.idea)) }
  start-look $place $facts
}

# Hands a typed request, an issue or an idea to a new chat of the bot, or with --resend a saved
# handoff once more. With --scout the request asks for a look for ideas, and its words say what
# to look at. An idea's request is written from what the look found. A repo that has not joined
# the factory yet joins first, except for --resend, and only once nothing else stands against
# the job. What goes wrong after that is printed with `joined`.
def "main job" [
  --repo: string
  --request-file: path
  --previous: int
  --beside: string
  --resend: path
  --issue: string
  --idea: int
  --scout
  --adopt: string
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  refuse-unbuilt-flags job {adopt: ($adopt != null)}
  if $resend != null and ($scout or [$repo $request_file $previous $beside $issue $idea] != [null null null null null null]) {
    misuse "--resend goes with none of --repo, --request-file, --issue, --idea, --scout, --previous and --beside."
  }
  if $idea != null and ($scout or [$issue $request_file $previous] != [null null null]) {
    misuse "--idea goes with none of --issue, --request-file, --scout and --previous."
  }
  if $scout and [$issue $previous] != [null null] { misuse "--scout goes with neither --issue nor --previous." }
  if $beside != null and ($scout or $idea != null) { misuse "--beside goes with neither --scout nor --idea, which may stand beside any job." }
  if $idea != null and $idea < 1 { misuse "--idea takes the number of an idea, from 1 on." }
  if $issue != null and $request_file != null { misuse "--issue goes without --request-file." }
  if $resend == null { require-flags ({repo: $repo} | merge (if $issue == null and $idea == null { {request-file: $request_file} } else { {} })) }
  let place = issue-place $issue
  if $issue != null and $place.repo? != ($repo | lowercase) { misuse $"This is no plain link to an issue in ($repo), like https://github.com/($repo)/issues/1." }
  let known_jobs = $beside | default "" | split row "," | str trim | compact --empty
  if ($known_jobs | any {|number| $number !~ '^\d+$' }) { misuse "--beside takes item numbers, comma-separated." }
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    if $resend != null {
      let body_file = $resend | path expand | slashed
      require-saved $context $body_file "The file to send again"
      require-job-handoff $body_file
      let job = read-handoff $context job $body_file
      if $job.request_file != null and not ($job.request_file | path exists) { error make {msg: $"The request ($job.request_file) is gone."} }
      require-listed-repo $context $job.repo
      let bot = (load-policy $context.policy).factory.bot
      let handoff = $body_file | path parse | get stem
      mark-start $context $job {handoff: $handoff, bot: $bot, is_resent: true, refusal: {sent: false}} | ignore
      let subject = job-subject $job.repo (issue-place $job.source).number?
      return (send-handoff $context $bot ["--chat" new] $subject $body_file --undo {|| release-handoff $context $job $handoff })
    }

    let request = if $request_file != null { open --raw $request_file | into string }
    if $request != null { require-short $request }
    let settled = settle-repo $context $repo
    let is_renamed = ($settled.repo | lowercase) != ($repo | lowercase)
    let place = if $place != null and $is_renamed { issue-place $"https://github.com/($settled.repo)/issues/($place.number)" } else { $place }
    let repo = $settled.repo
    let bot = (load-policy $context.policy).factory.bot
    if $request != null and not $scout and not (is-new-job $request) { require-known-jobs $context $repo $bot ($known_jobs | into int) }
    if $previous != null { require-previous-job $context $repo $previous }

    let handoff = file-stamp
    let name = $"($context.state)/handoffs/($handoff)"
    let body_file = $"($name).md"
    let marks = {repo: ($repo | lowercase), scout: (if $scout { true }), idea: $idea}
    let start = {handoff: $handoff, bot: $bot, is_resent: false, refusal: {sent: false}}

    # The start is tried without a change first, so that no repo joins, and no clone is given
    # the guard, for one that is refused.
    mark-start ($context | merge {dry_run: true}) $marks $start | ignore
    if $settled.target == null { guard-clone $context $settled.path } else { join-repo $context $settled.target {sent: false} } | ignore
    let has_joined = $settled.target != null and not $dry_run
    let join_mark = if $has_joined { {joined: true} } else { {} }
    try {
      # The mark comes before the files, so that a refused start leaves none. A run that ends
      # between the two leaves a mark whose handoff was never sent: like any mark without an
      # item, it counts for `HANDOFF_HOLDS_FOR` and no longer.
      let started = mark-start $context $marks ($start | merge {refusal: ({sent: false} | merge $join_mark)})
      let words = if $started != null { idea-request $started } else { $request }
      if $words != null { save-text $context $"($name)-request.md" $words }
      save-text $context $body_file (handoff-body {
        repo: $repo, issue: $place.url?, request_file: $"($name)-request.md", previous: $previous, scout: $scout, idea: $idea
      })
      let subject = job-subject ($place.repo? | default $repo) $place.number?
      send-handoff $context $bot ["--chat" new] $subject $body_file --joined=$has_joined --undo {|| release-handoff $context $marks $handoff }
    } catch {|problem|
      if $has_joined { print ($join_mark | to json --raw) }
      error make {msg: $problem.msg}
    }
  }
}

# Passes words the owner added to an open job on to the chat that runs it.
def "main forward" [
  --item: int
  --request-file: path
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  require-flags {item: $item, request-file: $request_file}
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    let words = open --raw $request_file | into string
    require-short $words
    let refuse = {|reason, sentence| stop 6 {sent: false, refused: $reason} $"The words were not passed on: ($sentence)." }
    if (is-new-job $words) { do $refuse "a new job" "they ask for a new job" }
    let job = parse-state (read-item $orca $item)
    if not $job.has_job { do $refuse "no job" $"item ($item) holds no factory job" }
    if $job.closed { do $refuse "closed" $"item ($item) is closed" }

    # Orca lands mail for an item whose chat is gone in the Home Chat, where nobody acts on it.
    let bot = (load-policy $context.policy).factory.bot
    if $job.chat_id not-in (list-chats $orca $bot) { do $refuse "no chat" $"the chat of item ($item) is closed" }

    let body_file = $"($context.state)/handoffs/followup-($item)-(file-stamp).md"
    save-text $context $body_file (forward-body $item $words)
    send-handoff $context $bot ["--item" $"($item)"] "Follow-up" $body_file
  }
}

# Refuses a file whose name is not one `job` gives a job's handoff.
def require-job-handoff [file: string] {
  let parts = $file | path parse
  if $parts.stem !~ $HANDOFF_NAME or $parts.extension != "md" {
    error make {msg: $"($file) is not the file of a job's handoff."}
  }
}

# The item that holds the job of a handoff `job` saved, or null. `facts` is {bot, job,
# body_file}: the bot, the handoff as `read-handoff` reads it, and its file. Only a job item
# open, or closed since the handoff was saved, counts. An issue's job records the issue. A
# typed request's records the handoff's name, which `open` writes; a job opened before `open`
# wrote it counts when it records none, no issue, the same repo, and was made after the
# handoff was saved.
def started-item [context: record, facts: record]: nothing -> any {
  let since = ls $facts.body_file | get 0.modified
  let job = $facts.job
  let name = $facts.body_file | path parse | get stem
  let is_own = if $job.request_file == null {
    {|state| $state.source == $job.source }
  } else {
    {|state|
      let is_unnamed = (
        $state.handoff == "none" and $state.source == $OWNER_REQUEST
        and ($state.repo | default "" | lowercase) == $job.repo
        and $state.created_at != null and $state.created_at >= $since
      )
      $state.handoff == $name or $is_unnamed
    }
  }
  list-job-items $context.orca $facts.bot --closed-since $since | where {|state| do $is_own $state } | get -o 0.item
}

# The open `Job did not start` item that asks about a handoff, or null: the one whose
# description is the handoff's body.
def asked-item [context: record, facts: record]: nothing -> any {
  let body = open --raw $facts.body_file | into string | str trim
  let rows = list-open-rows $context.orca $facts.bot | where {|row| $row.title == $FAILED_START_TITLE }
  for row in $rows {
    let item = read-item $context.orca $row.number
    if ($item.description | default "" | str trim) == $body { return $row.number }
  }
  null
}

# Takes a handoff of `job` that came back to Home unanswered. When an item holds its job, the
# job started, and its chat was lost later: that is the sweep's to find, so nothing is done.
# Otherwise a `Job did not start` item asks the owner whether to send it again, unless one
# asks about this handoff already. Runs in the Home chat only.
def "main returned" [
  --handoff: path
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  require-flags {handoff: $handoff}
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    let bot = (load-policy $context.policy).factory.bot
    if not (is-home $context $bot) {
      stop 6 {refused: "not the Home chat"} "returned runs in the Home chat only."
    }
    let body_file = $handoff | into string | slashed | path expand | slashed
    require-saved $context $body_file "The handoff"
    require-job-handoff $body_file
    let job = read-handoff $context returned $body_file
    let facts = {bot: $bot, job: $job, body_file: $body_file}
    let started = started-item $context $facts
    if $started != null { return (show $context {started: true, item: $started}) }
    release-handoff $context $job ($body_file | path parse | get stem)
    let asked = asked-item $context $facts
    if $asked != null { return (show $context {started: false, item: $asked, asked: false}) }
    let added = change-item $context [add "--title" $FAILED_START_TITLE "--description-file" $body_file "--status" planned]
    let item = if $dry_run { 0 } else {
      $added | require-fields "item add" [item] | get item | require-fields "an item" [number] | get number
    }
    change-item $context [
      set $"($item)" "--status" needs-you "--ask" "A job did not start. Send it again?"
      "--option" "Send again" "--option" "Drop it" "--recommended" "1"
    ] | ignore
    show $context {started: false, item: $item, asked: true}
  }
}

# Refuses a file that `job` did not save, as `what`.
def require-saved [context: record, file: string, what: string] {
  let folder = $"($context.state)/handoffs" | path expand | slashed
  if not ($file starts-with $"($folder)/") { error make {msg: $"($what) is not in ($folder)."} }
}

# Reads a handoff body for a subcommand, whose name an unbuilt form is refused with. The
# request file must be one that `job` saved, so that a body cannot name any other file.
def read-handoff [context: record, command: string, file: path]: nothing -> record {
  let job = try { handoff-record (open --raw $file | into string) } catch {|problem|
    error make {msg: ($problem.msg | str replace "factory.nu admit" $"factory.nu ($command)")}
  }
  if $job.request_file == null { return $job }
  let request_file = $job.request_file | path expand | slashed
  require-saved $context $request_file "The handoff's request file"
  $job | update request_file $request_file
}

# Why an issue may not become a job, or null. A closed one may become one only as the
# `follow_up` of an earlier job, whose merge can have closed that issue. Any other state is
# refused, such as the MERGED of a link that is really a pull request. The bot's open items
# are asked for only when the account that runs the factory or the factory's own app wrote the
# issue, and the issue's text is not read.
def issue-refusal [context: record, issue: record, login: string, bot: string, --follow-up]: nothing -> any {
  let authors = [$login (app-author $context.state)] | compact
  let view = gh-output $context.gh [issue view $"($issue.number)" "-R" $issue.repo "--json" "author,state"] | from json
  if $view.author.login? not-in $authors { return $"the issue is not by ($authors | each { shown-author } | str join ' or ')" }
  if $view.state? == null { error make {msg: $"gh issue view gave no state for ($issue.url)."} }
  if $view.state not-in (if $follow_up { [OPEN CLOSED] } else { [OPEN] }) {
    return "the issue is not open: reopen it, or type the request in words"
  }
  let item = list-linking-items $context.orca $bot $issue.url | get -o 0
  if $item != null { $"duplicate of item ($item)" }
}

# An issue's title, body and kind, and with `owner` for `counted` the comments its owner wrote.
def read-issue [context: record, issue: record, login: string, policy: record, counted: string]: nothing -> record {
  let arguments = if $counted == "owner" { request-read $issue.repo $issue.number $login true } else {
    [issue view $"($issue.number)" "-R" $issue.repo "--json" "title,labels,body"]
  }
  let view = gh-output $context.gh $arguments | from json
  $view | insert kind (job-kind $view.title ($view.labels | each { get name }) null $policy.auto_admit)
}

# Says whether a handoff's job may run, and prints its request, with `scout` when it asks for a
# look for ideas. An issue is one only when the account that runs the factory wrote it, it is
# open and no open item links it. An idea and a look are refused for a `lapsed-reason`.
def "main admit" [
  --handoff: path
  --usage: path
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  require-flags {handoff: $handoff}
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    let job = read-handoff $context admit $handoff
    let login = github-login $context
    let rows = (read-repo $context $job.repo $login).policy
    let refuse = {|reason| show $context {decision: refused, reason: $reason} }
    if $rows.excluded { return (do $refuse $rows.reason) }
    let now = date now
    let gate = usage-gate (read-usage $usage $now) $rows $now
    if $gate.weekly_hold { return (do $refuse $"weekly limit at ($gate.weekly)%") }

    if $job.scout? != null or $job.idea? != null {
      let store = read-ideas (ideas-file $context.state $job.repo)
      let reason = lapsed-reason $store $job (start-facts $context $job $rows.factory.bot)
      if $reason != null { return (do $refuse $reason) }
    }

    let place = issue-place $job.source
    let request = if $place == null {
      {request: (open --raw $job.request_file | into string | first-characters 1500)}
      | merge (if $job.scout? != null { {scout: true} } else { {} })
    } else {
      let refusal = issue-refusal $context $place $login $rows.factory.bot --follow-up=($job.previous != null)
      if $refusal != null { return (do $refuse $refusal) }
      let issue = read-issue $context $place $login $rows $rows.request_comments
      let counted = if $issue.comments? != null { cut-comments $issue.comments 1500 } else { {} }
      $issue | select title body kind | update body { default "" | first-characters 1500 }
      | merge (if $counted.comments_cut? == false { $counted | reject comments_cut } else { $counted })
    }
    show $context ({decision: ok, repo: $job.repo} | merge $request)
  }
}

# The name of a typed request's handoff, which `returned` finds its job by, as the field of
# the job's record: the name of the file `job` saved it in. An issue's job has none.
def handoff-field [job: record]: nothing -> record {
  if $job.request_file == null { return {} }
  {handoff: ($job.request_file | path basename | str replace --regex '-request\.md$' '')}
}

# Who writes the job's commits and pull request, as the field of its record: the factory's
# GitHub App when one is set up. Without the field it is the job's login.
def author-field [context: record]: nothing -> record {
  let author = app-author $context.state
  if $author == null { {} } else { {author: $author} }
}

# Makes the job's item from its handoff. An issue, an idea and a look are refused as `admit`
# refuses them.
def "main open" [
  --handoff: path
  --title: string
  --done-means-file: path
  --kind: string
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  require-flags {handoff: $handoff, title: $title, done-means-file: $done_means_file}
  if $kind not-in [null bug consult] { misuse "--kind is bug or consult." }
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    let job = read-handoff $context open $handoff
    let place = issue-place $job.source
    if $place != null and $kind != null { misuse "--kind is for a typed request: an issue's title and labels give its kind." }
    if $job.scout? != null and $kind != null { misuse "--kind is not for a look for ideas, which has its own." }
    let login = github-login $context
    let standing = read-repo $context $job.repo $login
    let rows = $standing.policy
    let refuse = {|reason| show $context {decision: refused, reason: $reason} }

    # The claim is tried without a change here and made last, so that nothing that goes wrong
    # in between leaves the handoff's mark.
    let refusal = if $place != null {
      issue-refusal $context $place $login $rows.factory.bot --follow-up=($job.previous != null)
    } else {
      claim-handoff ($context | merge {dry_run: true}) $job
    }
    if $refusal != null { return (do $refuse $refusal) }
    let issue = if $place != null { read-issue $context $place $login $rows none }
    let job_kind = if $job.scout? != null { $SCOUT } else { $issue.kind? | default (job-kind "" [] $kind []) }
    let row = if $issue != null { upkeep-row $job_kind ($issue.body | default "") $rows }

    # Every job comes through here, also one of an issue that intake took up without `job`.
    # A repo that was excluded since its handoff is given nothing.
    if $standing.clone != null and not $rows.excluded { guard-clone $context $standing.clone.path | ignore }
    let lapse = if $place == null { claim-handoff $context $job }
    if $lapse != null { return (do $refuse $lapse) }

    # The item names the issue and holds none of its text.
    let source = if $place != null { ["--link" $place.url] } else { ["--description-file" $job.request_file] }
    let added = change-item $context [
      add "--title" $title "--done-means-file" $done_means_file "--status" planned ...$source
    ]
    let item = if $dry_run { 0 } else {
      $added | require-fields "item add" [item] | get item | require-fields "an item" [number] | get number
    }
    try {
      record-fact $context $item job ({
        repo: $job.repo, issue: ($place.url? | default none), login: $login, previous: $job.previous, kind: $job_kind
      } | merge (if $row != null { {row: $row} } else { {} }) | merge (handoff-field $job) | merge (if $job.idea? != null { {idea: $job.idea} } else { {} }) | merge (author-field $context))
    } catch {|problem|
      let cancel = change-orca $context [
        bot item cancel $"($item)" "--reason" "The job could not be recorded." "--json"
      ]
      let outcome = if $cancel.ok { "It was canceled." } else { $"It was not canceled: (orca-words $cancel)" }
      error make {msg: $"Item ($item) could not be recorded as a job: ($problem.msg) ($outcome)"}
    }
    settle-handoff $context $job $item
    show $context {item: $item}
  }
}

# Prints the state of a job.
def "main state" [
  --item: int
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  require-flags {item: $item}
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    let job = parse-state (read-item $orca $item)

    # What a worker wrote to Orca is for `record` to compare, not for a chat to read.
    show $context ($job | update links ($job.links | each {|link| $link | reject report }))
  }
}

# The report at a path, checked against the brief it answers. An error's text is the reason
# it is rejected for: a path with a character `REPORT_PATH` does not allow holds no report.
def read-report [state: record, file: string]: nothing -> record {
  if $file == "none" or $file !~ $REPORT_PATH or ($file | path type) != "file" { error make {msg: no-report} }
  let text = open --raw $file | into string
  let report = parse-report $text []
  let dispatch = $state.dispatches | where role == $report.role and k == $report.k | last
  if $report.item != $state.item or $dispatch == null { error make {msg: header-line} }
  parse-report $text (expected-lenses $state $dispatch)
}

# What a worker sent to Orca with its report, or null. Without it the item is read again up
# to `looks` times, since the worker may have reported a moment ago.
def read-sent-report [context: record, state: record, dispatch: string, looks: int]: nothing -> any {
  mut links = $state.links
  for look in 0..$looks {
    if $look > 0 {
      sleep $SENT_REPORT_WAIT
      $links = (read-item $context.orca $state.item).links
    }
    let sent = $links | where kind == dispatch and ref == $dispatch | get -o 0.report
    if ($sent | is-not-empty) { return $sent }
  }
}

# Links the job's pull request to its item, unless the item has that link already.
def link-pr [context: record, state: record, pr: record] {
  let is_linked = $state.links | any {|link|
    $link.kind == "pr" and ($link.ref | lowercase) == $"($state.repo)#($pr.number)"
  }
  if not $is_linked { change-item $context [link $"($state.item)" $pr.url] | ignore }
}

# The pull request an implementer reports, as the fields of its comment, or null when it is
# not the one this job opened. One that is not recorded yet must be open, and made after the
# job's first implementer started.
def read-reported-pr [context: record, state: record, url: string]: nothing -> any {
  let place = $url | parse --regex '^https://github\.com/(?<repo>[^/\s]+/[^/\s]+)/pull/(?<number>\d+)$' | get -o 0
  if $place == null or ($place.repo | lowercase) != $state.repo { return null }
  if $state.pr != null and $state.pr.number != ($place.number | into int) { return null }
  let view = gh-output $context.gh [
    pr view $url "--json"
    "number,state,isDraft,createdAt,author,isCrossRepository,baseRefName,headRefName,headRefOid"
  ] | from json
  let started_at = $state.dispatches | where role == implement | first | get at
  let is_new = $view.state == "OPEN" and ($view.createdAt | into datetime) > $started_at - $CLOCK_DIFFERENCE
  let is_own = (
    $view.author.login == $state.author
    and not $view.isCrossRepository
    and $view.baseRefName == (read-heads $context.gh $state.repo).default_branch
    and ($state.pr != null or $is_new)
  )
  if $is_own { {url: $url, number: $view.number, branch: $view.headRefName, base: $view.baseRefName} }
}

# The ideas in the file that a scout wrote beside its report, as `merge-ideas` takes them. Raises
# the reason that the report is rejected for. The commit is the one that the scout's worktree
# stands on, or null when git cannot say.
def read-look [job: record, report: record, file: string]: nothing -> record {
  if $report.ideas? == null { error make {msg: "role-line"} }
  let folder = $file | path dirname
  let ideas_file = $"($folder)/(ideas-file-name $report.k)"
  let text = try { open --raw $ideas_file | into string } catch { "" }
  let ideas = parse-ideas $text $report.ideas
  let head = run-ext git ["-C" $folder rev-parse HEAD]
  let commit = $head.stdout | str trim
  {ideas: $ideas, item: $job.item, at: (time-text (date now)), commit: (if $commit =~ '^[0-9a-f]{40}$' { $commit })}
}

# Writes a worker's report on the job's item. The ideas of a scout go into the repo's ideas too.
def "main record" [
  --item: int
  --report: path
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  require-flags {item: $item, report: $report}
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    let job = read-own-job $context $item
    if $job.newest == null { misuse $"Item ($item) has no worker whose report this could be." }

    # A worker on Windows may give its path with backslashes; the factory keeps forward ones.
    let report_file = $report | into string | slashed
    let reject = {|reason|
      record-fact $context $item malformed {k: $job.newest.k, reason: $reason}
      show $context {recorded: false}
    }
    let read = try { {report: (read-report $job $report_file)} } catch {|problem| {reason: $problem.msg} }
    if $read.reason? != null {
      let reason = report-reason $read.reason
      if $reason != $read.reason { print --stderr $"The report cannot be read: ($read.reason | one-line)" }
      return (do $reject $reason)
    }

    let given = $read.report
    let file = $report_file | path expand | slashed
    let worker = $job.dispatches | where role == $given.role | last

    # Any worker can write any header into a file. What Orca holds under the dispatch that
    # would have written this one must not say otherwise, and for a review it must give
    # the same verdict and commit.
    let is_review = $given.role == "review"
    let sent = read-sent-report $context $job $worker.dispatch (if $is_review { 3 } else { 0 })
    if (is-contradicted $given $sent) or ($is_review and not (is-review-confirmed $given $sent)) {
      return (do $reject header-line)
    }

    # An earlier run may have ended between the pull request's comment and its link. The
    # report is recorded whether or not the link can be made now.
    if $job.pr != null {
      try { link-pr $context $job $job.pr } catch {|problem|
        print --stderr $"The pull request was not linked: ($problem.msg | one-line)"
      }
    }

    # Only the check of a request, a look for ideas and a consult can end with nothing to change.
    let is_look = is-look-done $job $given
    let may_need_nothing = $is_look or $job.kind == "consult" or (needs-no-change $job $given)
    if $given.role == "plan" and $given.outcome == "done" and $given.recommend == "none" and not $may_need_nothing {
      return (do $reject role-line)
    }

    let follow_up = $job.followups | where to == $given.role | last | get -o n | default 0
    let commit = $given.sha? | default $given.head?
    let is_recorded = $job.reports | any {|entry|
      (
        $entry.order > $worker.order and $entry.role == $given.role and $entry.k == $given.k
        and $entry.f == $follow_up and $entry.path == $file and ($entry.sha? | default $entry.head?) == $commit
      )
    }
    if $is_recorded { return (show $context {recorded: true}) }

    let look = if $is_look {
      try { {found: (read-look $job $given $file)} } catch {|problem| {reason: $problem.msg} }
    }
    if $look.reason? != null { return (do $reject $look.reason) }
    let look_fields = if $look == null { {} } else {
      let added = change-ideas {context: $context, repo: $job.repo} {|store|
        let merged = merge-ideas $store $look.found
        {store: $merged, result: (count-added $merged $item $worker.at)}
      }
      {ideas: $given.ideas, added: $added}
    }

    if $given.role == "implement" and $given.pr != "none" {
      let pr = read-reported-pr $context $job $given.pr
      if $pr == null { return (do $reject pr) }

      # A comment that says something else about the pull request is not the script's. This
      # one beside it shows the two in dispute.
      if $job.pr == null or ($job.pr | select -o ...($pr | columns)) != $pr { record-fact $context $item pr $pr }
      if $job.pr == null { link-pr $context $job $pr }
    }
    if $given.role != "implement" {
      let text = $"($given.role | str capitalize) report"
      change-item $context [comment $"($item)" "--text" $text "--file" $file] | ignore
    }

    let role_fields = match $given.role {
      "plan" => [recommend slices]
      "investigate" => [recommend fix]
      "implement" => [head]
      "review" => [verdict sha ran must should nit]
    }
    let fields = {
      k: $given.k
      f: $follow_up
      role: $given.role
      outcome: $given.outcome
      class: $given.class
      risk: $given.risk
      assumptions: $given.assumptions
      path: $file
      lenses: $given.lenses
      session: $given.session
      dispatch: $worker.dispatch
      model: $worker.model
      effort: $worker.effort
    } | merge ($given | select ...$role_fields) | merge $look_fields
    keep-report $context $job $fields
    record-fact $context $item report $fields
    show $context {recorded: true}
  }
}

# Prints the one thing to do next for a job.
def "main next" [
  --item: int
  --answered
  --build  # The owner's words on a consult's ask say to build the answer. With --seen.
  --seen: int  # The `seen` that this command printed with those words.
  --stalled
  --identity: path = "~/.local/bin/agent-identity"  # The script that prints the agent's identity.
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  require-flags {item: $item}
  if $build != ($seen != null) { misuse "--build and --seen go together." }
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    let found = read-own-job $context $item

    # `Build it` on a consult's answer turns the consult into a change, and so do words that say it.
    if $build and $found.closed { stop 6 {refused: closed} $"Item ($item) is closed, so nothing is built." }
    let said = read-words $found $seen
    let is_worded = $said != [] and (is-build-offered $found)
    if $build and not ($is_worded or $found.kind_changed) {
      stop 6 {refused: "no answer to build"} "The newest ask offers no answer to build, or something came after its answer."
    }
    let is_to_build = ($is_worded or (is-build-chosen $found)) and not $found.kind_changed and not $found.closed
    let job = if $is_to_build {
      let kind = if ($found.reports | last | get -o role) == "investigate" { "bug" } else { "change" }
      record-fact $context $item kind {kind: $kind}
      read-own-job $context $item
    } else {
      $found
    }

    let rows = (read-repo $context $job.repo $job.login).policy
    let previous_pr = if $job.previous != "none" {
      (parse-state (read-item $orca ($job.previous | into int))).pr.url?
    }
    let facts = {policy: $rows, work: (list-work $orca $rows.factory.bot), previous_pr: $previous_pr}

    # The owner's refusal ends the job without GitHub. The pull request is still read when
    # it can be, since one that was merged by hand closes the job as merged.
    let answer = $job.asks | last | get -o answer
    let is_refused = $answered and $answer.handled? == false and $answer.order in $job.refusals.order?
    let pr = if $is_refused {
      try { if $job.pr != null { read-pr $gh $job.pr.url $rows } }
    } else {
      read-live-pr $context $job $rows
    }
    let job = if $is_refused { $job } else {
      follow-pull-request $context $job $pr {policy: $rows, identity: ($identity | path expand | slashed)}
    }
    let action = next-action ($job | merge $facts) $pr $answered $stalled (date now)
    refresh-history $context $item $rows $identity
    if $action.action not-in [classify start] or ($job.description | is-empty) {
      return (show $context $action)
    }
    let request_file = $"($context.state)/draft/item-($item)/request.md"
    save-text $context $request_file $job.description
    show $context ($action | insert request_file $request_file)
  }
}

# Stops a worker, and returns why it did not stop, or null.
def stop-worker [context: record, dispatch: string]: nothing -> any {
  let change = change-orca $context [orchestration worker-stop "--dispatch" $dispatch "--json"]
  if not $change.ok or $change.exit_code != 0 {
    $"The worker ($dispatch) did not stop: (orca-words $change)"
  }
}

# Stops every worker of the job that may still run, and returns the ids. A worker that does
# not stop ends the script.
def stop-workers [context: record, state: record]: nothing -> list<string> {
  mut stopped = []
  for link in ($state.links | where kind == dispatch and state in $LIVE_LINK_STATES) {
    let id = $link.latest | default $link.ref
    let failure = stop-worker $context $id
    if $failure != null { stop 6 {refused: $failure} $failure }
    $stopped = $stopped | append $id
  }
  $stopped
}

# Whether a worker that Orca had not seen begin its turn is at work, or done, by now.
def is-worker-up [context: record, dispatch: string]: nothing -> bool {
  for attempt in 1..3 {
    if $attempt > 1 { sleep $START_WAIT }
    let seen = try { orca-json $context.orca [orchestration worker-show "--dispatch" $dispatch] | get -o state }
    if $seen in [ready succeeded] { return true }
  }
  false
}

# Ends the script unless a plan says that the step may go on.
def require-plan [plan: record] {
  match $plan.exit {
    0 => {}
    3 => { stop 3 {refused: budget, cap: $plan.cap} $"The cap ($plan.cap) is spent." }
    11 => { stop 11 {refused: $plan.reason} "The weekly limit holds new jobs." }
    13 => { refuse-unbuilt $plan.part }
    _ => { stop $plan.exit {refused: $plan.reason} $plan.reason }
  }
}

# The texts of notes. One that cannot be read ends the step, since what is sent without it
# would count as its delivery.
def read-notes [notes: list<any>]: nothing -> list<string> {
  mut texts = []
  for note in $notes {
    let text = try { open --raw $note.path | into string } catch {
      error make {msg: $"The owner's words in ($note.path | default 'a note without a path') cannot be read, so nothing was sent."}
    }
    $texts = $texts | append $text
  }
  $texts
}

# The task of a worker that answers a consult in the place of one that was lost over a message.
# The brief adds the question, the last answer's path and the owner's words.
def consult-task [state: record]: nothing -> string {
  [
    "Answer your owner's question"
    "Goal: answer the owner's request, with all that your owner added since. Change nothing; answer in your report."
    $"Done means: ($state.done_means)"
    $"Source: ($state.source)"
    "Pointers: none"
    "Allowed protected paths: none"
    "Limits: none"
  ] | str join "\n"
}

# Starts a worker for a job, or with --retry-of gives a stopped or failed worker's Task to
# another one.
def "main start" [
  --item: int
  --role: string
  --task-file: path
  --row: string
  --escalate
  --retry-of: string
  --fallback
  --done-means-file: path
  --usage: path
  --identity: path = "~/.local/bin/agent-identity"  # The script that prints the agent's identity.
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  if $retry_of != null and ($task_file != null or $row != null or $escalate) {
    misuse "--retry-of goes with none of --task-file, --row and --escalate."
  }
  refuse-unbuilt-flags start {
    "role plan --row epic": ($role == "plan" and $row == "epic")
  }
  require-flags ({item: $item, role: $role} | merge (if $retry_of == null { {task-file: $task_file} } else { {} }))
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    let job = read-own-job $context $item
    let place = read-open-repo $context $job
    if $place.clone == null { error make {msg: $"Orca has no clone of ($job.repo)."} }

    let refusal = if $retry_of != null { retry-refusal $job $role $retry_of }
    if $refusal != null { misuse $refusal }

    # A follow-up has a Task of its own, which no comment on the item names. A consult's holds
    # neither the question nor the last answer, so its next worker gets a brief instead.
    let is_anew = $retry_of != null and $job.kind == "consult" and $job.newest.followup? != null
    let row = if $is_anew { $job.newest.row } else { $row }
    let retry_of = if not $is_anew { $retry_of }
    let retried_task = if $retry_of != null {
      orca-json $orca [orchestration worker-show "--dispatch" $retry_of] | require-fields "a worker" [taskId] | get taskId
    }
    let flags = {role: $role, row: $row, escalate: $escalate, retry_of: $retry_of, fallback: $fallback}
    let now = date now
    let plan = start-plan $job $place.policy $flags {
      repo_id: $place.clone.id
      default_branch: (if $retry_of == null { (read-heads $gh $job.repo).default_branch })
      login: $job.login
      home: ("~" | path expand | slashed)
      briefs: $"($context.state)/briefs"
      pr: (read-live-pr $context $job $place.policy)
      task: (if $is_anew { consult-task $job } else if $task_file != null { open --raw $task_file | into string })
      request: $job.description
      notes: (if $retry_of == null {
        read-notes ($job.notes | where {|note|
          $note in $job.undelivered_notes or ($note.path | default "" | path exists)
        })
      })
      answers: (if $retry_of == null and $role == "review" { read-answers $job $job.notes })
      others: (if $retry_of == null and $role == "implement" { read-others $context $job $place.policy })
      done_means: (if $done_means_file != null { open --raw $done_means_file | into string })
      known_ideas: (if $retry_of == null and $job.kind == $SCOUT {
        known-titles (read-ideas (ideas-file $context.state $job.repo)) (idea-facts (list-job-items $orca $place.policy.factory.bot))
      })
      retried_task: $retried_task
      usage: (refresh-usage $orca (read-usage $usage $now) $now)
      now: $now
    }
    require-plan $plan

    let stopped = if $retry_of == null { stop-workers $context $job } else { [] }
    if $plan.brief != null { save-text $context $plan.brief_file $plan.brief }
    if $done_means_file != null {
      change-item $context [set $"($item)" "--done-means-file" $done_means_file] | ignore
    }
    let start = change-orca $context $plan.argv
    if $dry_run { return (show $context ($plan | select k model effort)) }

    # An error may still name a dispatch, and the item must then name it too.
    let dispatch = $start.result.dispatchId? | default $start.error.data?.dispatchId?
    if $dispatch == null { stop 7 {refused: "no worker"} (orca-words $start) }
    let receipt = $start.result | default {}
    let state_word = $receipt.state? | default $start.error.code?
    let launched = $receipt.launch?.effective?
    let tree = $receipt.effects? | default [] | where {|effect| $effect.kind? == "worktree" } | get -o 0
    let worker = {
      dispatch: $dispatch
      task: ($receipt.taskId? | default none)
      worktree: (if $tree != null { $"id:($tree.id)" } else { "none" })
      model: ($launched.model? | default $plan.model)
      effort: ($launched.effort? | default $plan.effort)
      k: $plan.k
      state: $state_word
    }
    try {
      if $plan.escalation != null { record-fact $context $item escalation $plan.escalation }
      record-fact $context $item dispatch {
        k: $plan.k
        max: $place.policy.factory.max_dispatches
        role: $role
        row: $plan.row
        model: $worker.model
        effort: $worker.effort
        dispatch: $dispatch
        task: $worker.task
        worktree: $worker.worktree
        created: (if ($tree.action? | default "") starts-with "created" { "yes" } else { "no" })
        state: $state_word
        lenses: none
        dropped: none
        need_ran: no
        fallback: $plan.fallback
        stopped: ($stopped | default --empty [none] | str join ",")
        retry_of: $retry_of
      }
    } catch {|problem|
      # A worker that the item does not name is one that no later step would see.
      let outcome = stop-worker $context $dispatch | default "It was stopped."
      error make {msg: $"The worker ($dispatch) could not be recorded: ($problem.msg) ($outcome)"}
    }

    let is_unseen = $state_word in [outcome_unknown starting]
    let is_up = $state_word == "ready" or ($is_unseen and (is-worker-up $context $dispatch))
    let shown = $worker | merge {
      launch: $receipt.launch?
      recovery: (if $is_unseen and not $is_up {
        $"orca orchestration worker-show --dispatch ($dispatch) --json"
      })
    }
    if not $is_up { stop 6 $shown $"The worker ($dispatch) is not ready: ($state_word)." }
    if $job.status != "in-progress" { change-item $context [set $"($item)" "--status" in-progress] | ignore }
    refresh-history $context $item $place.policy $identity
    show $context $shown
  }
}

# What others wrote on a job's pull request and the owner was shown, or null when it is not read.
def read-others [context: record, state: record, policy: record]: nothing -> any {
  if $state.surfaced == [] { return null }
  let refs = refs-of $state.surfaced
  try { read-comments $context $state $policy | default [] | where {|comment| $comment.ref in $refs } } catch { null }
}

# Sends a job's worker on with a message of the script's.
def "main followup" [
  --item: int
  --to: string
  --kind: string
  --identity: path = "~/.local/bin/agent-identity"  # The script that prints the agent's identity.
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  require-flags {item: $item, to: $to, kind: $kind}
  if $kind not-in $FOLLOWUPS { misuse $"There is no kind ($kind)." }
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    let job = read-own-job $context $item
    let place = read-open-repo $context $job
    let words_since_review = $job.notes | where refs? != null and order > ($job.review_brief.order? | default (-1))
    let plan = followup-plan $job $place.policy $to $kind {
      home: ("~" | path expand | slashed)
      bodies: $"($context.state)/bodies"
      pr: (if $kind in [checks conflict dod] and $job.pr != null { read-pr $gh $job.pr.url $place.policy })
      notes: (match $kind {
        "owner" => (read-notes $job.undelivered_notes)
        "rereview" => (read-notes $words_since_review)
      })
      answers: (if $kind == "rereview" { read-answers $job $words_since_review })
      others: (if $kind == "owner" { read-others $context $job $place.policy })
    }
    require-plan $plan

    save-text $context $plan.body_file $plan.body
    let mail = change-orca $context $plan.argv
    if not $mail.ok { error make {msg: (orca-words $mail)} }

    # Orca says how a finished worker was reached. One that never reported gets plain mail.
    let fact = $plan.comment | update receipt ($mail.result.delivery? | default mail)
    record-done $context $item followup $fact $"The follow-up ($fact.n) was sent"
    if $job.status != "in-progress" { change-item $context [set $"($item)" "--status" in-progress] | ignore }
    refresh-history $context $item $place.policy $identity
    show $context ($fact | select n kind to k receipt)
  }
}

# Saves words that the owner added to a job, for the next worker that can act on them.
def "main note" [
  --item: int
  --text-file: path
  --comment  # The words are a comment of the owner's on the item that answered no ask.
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  require-flags {item: $item, text-file: $text_file}
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    let job = read-own-job $context $item
    if $job.closed { stop 6 {refused: closed} $"Item ($item) is closed, so no worker gets these words." }
    let words = open --raw $text_file | into string
    if ($words | str trim) == "" { misuse "The text file is empty." }

    # The same words a second time, while no worker has the first, are one note. So is a comment
    # that a note saved after it holds already, as the note of an answer and the words after it does.
    # Any other words may have been said again since that note, by a way that the item does not show.
    let given = $words | str trim
    let said = if $comment { $job.other_words | where ($it.text | str trim) == $given | last }
    let place = if $said != null { {said: $said.order} } else { {} }
    let saved = $job.notes | where {|note|
      let text = try { open --raw $note.path | into string | str trim }
      let is_held = $said != null and $note.order > $said.order and $"\n\n($text)\n\n" has $"\n\n($given)\n\n"
      $is_held or ($text == $given and $note in $job.undelivered_notes)
    } | get -o 0
    if $saved != null { return (show $context ($saved | select n path)) }

    show $context (save-note $context $job $words $place)
  }
}

# Saves the owner's words as the job's next note, with these fields besides.
def save-note [context: record, state: record, words: string, fields: record]: nothing -> record {
  let n = ($state.notes | length) + 1
  let fact = {n: $n, path: $"($context.state)/notes/($state.item)-($n).md"}
  save-text $context $fact.path $words
  record-done $context $state.item note ($fact | merge $fields) $"Note ($n) was saved in ($fact.path)"
  $fact
}

def reminder-name [item: int]: nothing -> string { $"Checks item ($item)" }

# The ids of the reminders of a job's item, those that have fired included.
def list-reminders [context: record, state: record]: nothing -> list<string> {
  let listed = list-automations $context.orca
  $listed.automations ++ $listed.fired
  | where name == (reminder-name $state.item) and bot_id == $state.bot_id
  | get id
}

# Removes the reminders of a job's item, and returns what Orca refused to remove.
def remove-reminders [context: record, state: record]: nothing -> list<string> {
  mut refused = []
  for id in (list-reminders $context $state) {
    let removal = change-orca $context [automations remove $id "--json"]
    if not $removal.ok {
      $refused = $refused | append {id: $id, words: $"The reminder ($id) was not removed: (orca-words $removal)"}
    }
  }
  if $refused == [] { return [] }

  # A reminder that has fired removes itself, also between the list and the removal.
  let ids = $refused.id
  let left = try { list-reminders $context $state } catch { $ids }
  $refused | where id in $left | get words
}

# Removes the reminders of a job that ends, and returns notes on what may be left. One that is
# left wakes the chat of a closed item once, and does no more.
def clear-reminders [context: record, state: record]: nothing -> list<string> {
  try { remove-reminders $context $state } catch {|problem|
    [$"A reminder for item ($state.item) may be left, and will fire once at most: ($problem.msg)"]
  }
}

# Makes the reminder that wakes this chat for its job's checks and records it. Returns the
# fields of its comment, with `notes` on what Orca refused.
def make-reminder [context: record, state: record, bot: string, pr: record]: nothing -> record {
  let is_rerun = $pr.checks == "unstarted"
  let item = $state.item
  let notes = remove-reminders $context $state
  let by = (date now) + (if $is_rerun { $RERUN_WAIT } else { $CHECKS_WAIT }) | format date "%Y-%m-%dT%H:%M:%S%:z"
  let failure = try {
    let reminder = change-orca $context [
      automations create "--bot" $bot "--name" (reminder-name $item) "--once" "--by" $by
      "--item" $"($item)" "--prompt" $"Checks reminder for item ($item)." "--json"
    ]
    if not $reminder.ok or $reminder.exit_code != 0 { orca-words $reminder }
  } catch {|problem| $problem.msg }

  # Orca may keep a reminder that it could not link to the item.
  if $failure != null {
    let left = try { remove-reminders $context $state } catch {|problem|
      [$"Whether a reminder is left could not be read: ($problem.msg)"]
    }
    error make {msg: ([$failure ...$left] | str join " ")}
  }

  let fact = {n: (($state.waits | length) + 1), by: $by, shape: (if $is_rerun { "rerun" } else { "reminder" }), sha: $pr.head}
  record-done $context $item wait $fact "The reminder was made"
  $fact | insert notes $notes
}

# Runs the jobs again that no runner had taken, and returns notes on what GitHub refused. A
# refusal stops no wait: the next one tries again, up to the cap.
def rerun-unstarted [context: record, state: record, pr: record]: nothing -> list<string> {
  if $pr.unstarted_runs == [] { return [] }
  require-login $context $state
  $pr.unstarted_runs | each {|run|
    let arguments = [run rerun $run "--failed" "-R" $state.repo]
    if $context.dry_run { announce [$context.gh ...$arguments]; return null }
    let rerun = write-with-gh $context $state.repo $arguments --author $state.author
    if $rerun.exit_code != 0 { $"The checks of run ($run) were not started again: ($rerun.stderr | one-line)" }
  } | compact
}

# Sets a job's item Waiting for the checks of its pull request, with one reminder that wakes
# this chat. Checks that no runner took are started again first.
def "main wait" [
  --item: int
  --identity: path = "~/.local/bin/agent-identity"  # The script that prints the agent's identity.
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  require-flags {item: $item}
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    let job = read-own-job $context $item
    if $job.closed { misuse $"Item ($item) is closed." }
    if $job.pr == null { misuse "A wait needs a recorded pull request." }
    let rows = (read-repo $context $job.repo $job.login).policy
    let pr = read-pr $gh $job.pr.url $rows
    let cap = wait-cap $pr
    if not (is-under-cap $job $rows $cap) { require-plan {exit: 3, cap: $cap} }
    let refused = if $cap == "reruns" { rerun-unstarted $context $job $pr } else { [] }

    # Orca moves no item from Needs you to Waiting.
    if $job.status == "needs-you" { change-item $context [set $"($item)" "--status" in-progress] | ignore }
    change-item $context [set $"($item)" "--status" waiting "--note" "CI on the pull request"] | ignore
    let made = try { make-reminder $context $job $rows.factory.bot $pr } catch {|problem|
      # Nothing is sure to wake a chat whose item says Waiting now.
      let left = try {
        change-item $context [set $"($item)" "--status" in-progress] | ignore
      } catch {|refusal| $" The item is still Waiting: ($refusal.msg)" }
      error make {msg: $"($problem.msg)($left)"}
    }
    refresh-history $context $item $rows $identity
    show $context ($made | update notes {|entry| $refused ++ $entry.notes })
  }
}

# The question and the options of a standard ask, the recommended option first. `details` is
# {bot, cap, next, sha, lines}: what only some questions name.
def ask-form [state: record, code: string, details: record]: nothing -> record {
  let item = $state.item
  let pr = $"PR #($state.pr.number?)"
  match $code {
    "merge" => {question: (merge-question $state.pr.number $details.sha), options: [Approve "Do not merge"]}
    "merge-refused" => {
      question: $"GitHub refused to merge ($pr). Its reason is in the message above."
      options: ["Try again" "I will merge it" Stop]
    }
    "budget" => {
      question: $"Item ($item) used its budget \(($details.cap)\). Keep going?"
      options: ["Allow one more round" Stop]
    }
    "block" => {question: $"The reviewer blocked ($pr). What now?", options: ["I will look" Stop]}
    "changes" => {
      question: $"($pr) still has review findings after the fix rounds(if $state.rethought { ' and a fresh look at the cause' })."
      options: ["I will look" Stop]
    }
    "checks" => {question: $"CI still fails on ($pr).", options: ["I will look" Stop]}
    "conflict" => {question: $"($pr) keeps conflicting with ($state.pr.base?).", options: ["I will look" Stop]}
    "dod" => {
      question: (waiver-question $state.pr.number $details.sha $details.lines)
      options: ["I will look" "Land anyway" Stop]
    }
    "blocked" => {
      question: (if (is-oversized-plan $state ($state.reports | last)) {
        $"The plan needs ($state.reports | last | get slices) pull requests, and a job makes one. Which part first?"
      } else {
        $"The ($state.reports | last | get role) worker is blocked: ($details.next)"
      })
      options: ["I will look" Stop]
    }
    "no-change" => {
      question: $"Nothing needs changing for issue #((issue-place $state.source).number). Close it?"
      options: ["Close the issue" "Keep it open"]
    }
    "unchanged" => {
      question: $"The (role-word ($state.reports | last).role | lowercase) found nothing to change: ($details.next)"
      options: [Done]
    }
    "consult" => {
      let answered = $"The (role-word ($state.reports | last).role | lowercase) has answered."

      # An answer that proposes a change recommends building it.
      if (is-buildable-answer $state) {
        {question: $"($answered) What next?", options: ["Build it" Done]}
      } else {
        {question: $"($answered) What next?", options: [Done]}
      }
    }
    "malformed" => {question: $"A worker's report on item ($item) cannot be read.", options: ["I will look" Stop]}
    "start-failed" => {question: $"A worker did not start on item ($item). Retry?", options: [Retry Stop]}
    "lost-contact" => {question: $"A worker on item ($item) lost contact. Retry?", options: [Retry "I will look" Stop]}
    "script-error" => {
      question: $"The factory script failed on item ($item). The error is in the message above."
      options: [Resume "I will look" Stop]
    }
    "stalled" => {question: $"Item ($item) stalled. Resume or cancel?", options: [Resume Cancel]}
    "with-you" => {
      question: $"Item ($item) is with you. Tell ($details.bot) what to do next(if $state.pr != null { ', or merge or close the PR' }). Resume when ready?"
      options: [Resume Stop]
    }
    _ => { misuse $"There is no ask code ($code)." }
  }
}

# Where a job's report is kept once it is recorded: a worktree goes with its job, and its
# reports with it. The name ends with a mark of the file it is a copy of, since one round can
# bring two reports.
def kept-report [state: record, report: record]: nothing -> string {
  let commit = $report.sha? | default $report.head? | default none | first-characters 7
  let origin = $report.path | slashed | hash md5 | first-characters 6
  $"($state.kept_reports)/($report.k)-($report.role)-f($report.f)-($commit)-($origin).md"
}

# Keeps a copy of a report that is about to be recorded. The job goes on without one.
def keep-report [context: record, state: record, report: record] {
  if $context.dry_run { return }
  try {
    mkdir $state.kept_reports
    cp --force $report.path (kept-report $state $report)
  } catch {|problem| print --stderr $"The report was not kept: ($problem.msg | one-line)" }
}

# The file of one of a job's reports, or null when it is not there: the kept copy, else the one
# its worker wrote. What Orca holds of a report does not name its file, so the comment's path
# is trusted only inside the worktree of that worker.
def report-file [state: record, report: any]: nothing -> any {
  if $report == null { return null }
  let kept = kept-report $state $report
  if ($kept | path exists) { return $kept }
  let worker = $state.dispatches | where dispatch == $report.dispatch? | get -o 0
  let tree = $worker.worktree? | default none | split row "::" | get -o 1
  let is_own_file = $tree != null and ($report.path | path expand | slashed) starts-with $"($tree | slashed)/"
  if $is_own_file and ($report.path | path exists) { $report.path }
}

# The `Next` line of a report, or null when there is no file or it cannot be read.
def next-line [file: any]: nothing -> any {
  if $file == null { return null }
  try { (parse-report (open --raw $file | into string) []).next } catch { null }
}

# The text of a report, or an empty one when there is no file or it cannot be read.
def report-text [file: any]: nothing -> string {
  if $file == null { return "" }
  try { open --raw $file | into string } catch { "" }
}

# The first lines of a list for an ask, each shortened. The last line counts what is left out
# of `total`, in the words of `rest`.
def short-list [total: int, rest: string]: list<string> -> string {
  let shown = $in | first $FINDINGS_SHOWN | each {|line| $"- ($line | shortened $FINDING_LENGTH)" }
  let more = $total - ($shown | length)
  $shown | append (if $more > 0 { $"- and ($more) ($rest)" }) | str join "\n"
}

# The part of a merge ask that gives the findings still open in the review behind it, why the
# worker left them, and what the review agreed to leave. Null when the review names none. A
# title that was put right moves no head, so the review can still complain of the old one.
def open-findings-text [state: record, verdict: record]: nothing -> any {
  let review = report-text (report-file $state $verdict)
  let counted = finding-count $verdict [must should nit]
  let findings = if $counted > 0 { findings-of $review } else { [] }
  let has_unread = $counted > 0 and $findings == [] and $review != ""
  let agreed = left-open $review
  let round = polish-round $state
  let answer = if $round != null {
    $state.reports | where role == "implement" and order > $round.order | get -o 0
  }
  let reasons = if $counted > 0 and $answer != null { left-open (report-text (report-file $state $answer)) } else { [] }
  let is_retitled = $state.followups | any {|followup| $followup.kind == "dod" and $followup.to == "implement" and $followup.order > $verdict.order }
  let age = if $is_retitled { ", from before the title was corrected" }
  let still_open = $findings | each {|finding| $"($finding.mark): ($finding.words)" }
  let paragraphs = [
    (if $still_open != [] {
      $"Still open($age):\n($still_open | short-list ([$counted ($still_open | length)] | math max) $IN_REVIEW)"
    } else if $has_unread {
      $"Still open($age): see the findings in the attached review."
    })
    (if $round == null and ($still_open != [] or $has_unread) {
      if $state.caps.polish.used > 0 { "The worker's last round came before this review." } else { "The worker was not sent these to fix." }
    })
    (if $reasons != [] { $"Why the worker left them:\n($reasons | short-list ($reasons | length) more)" })
    (if $agreed != [] { $"Left for a reason the reviewer agrees with:\n($agreed | short-list ($agreed | length) $IN_REVIEW)" })
  ] | compact
  if $paragraphs != [] { $paragraphs | str join "\n\n" }
}

# The part of a merge ask that says where the work differs from the request: the list under
# `## Changed from the request` in the newest finished plan or implementer's report that has
# one. Null when there is none, or it says that nothing differs.
def request-changes-text [state: record]: nothing -> any {
  let differences = $state.reports | where role in [plan implement] and outcome == done | reverse
  | each {|report| request-changes (report-text (report-file $state $report)) } | compact | get -o 0
  if ($differences | default []) != [] {
    $"Differs from the request:\n($differences | short-list ($differences | length) more)"
  }
}

# The parts of an ask that only shows what a worker found: its report, which stands before the
# job's own lines, and after them what happened, who worked on it and what the owner can do. A
# report that is no answer to a consult is led by its `Next`. Where the whole is too long for the
# item, what happened gives way first, and then the report, which is attached.
def answer-parts [state: record, code: string]: nothing -> record {
  let file = report-file $state ($state.reports | last)
  let answer = answer-text (report-text $file)
  let shown = if $answer == "" { "The report with the answer cannot be read any more. Ask again in your own words." } else { $answer }
  let build = if $code == "consult" and (is-buildable-answer $state) {
    " `Build it` makes this an ordinary job, with a pull request for you to approve."
  }
  let more = if $code == "consult" {
    $"To ask more or to change something, answer in your own words: a new answer comes back here.($build)"
  } else {
    "To ask more, or to have something changed all the same, answer in your own words: a worker looks again."
  }
  {
    before: [(if $code != "consult" { next-line $file | yielding 4 }) ($shown | yielding 3 $ANSWER_CUT)]
    after: [
      (told-history $state | yielding 1)
      (crew-block $state | str join "\n")
      $"($more) `Done` ends the job, and nothing is changed."
    ]
  }
}

# A job's reports, each with its `text`, which is empty when the file is gone.
def reports-with-text [state: record]: nothing -> list<any> {
  $state.reports | each {|report| $report | insert text (report-text (report-file $state $report)) }
}

# What happened on a job, for the top of an ask, or null when it cannot be told: an ask that
# waits for its owner matters more than its history.
def told-history [state: record]: nothing -> any {
  try { what-happened $state (reports-with-text $state) } catch {|problem|
    print --stderr $"What happened on the job cannot be told: ($problem.msg | one-line)"
  }
}

# Writes what happened on a job into the factory's one comment on its pull request, which is
# posted when it is not there yet and left alone when nothing changed. GitHub tells nobody of an
# edit, so with `--anew` a changed one is posted again, as the newest comment there, and the one
# before it goes. It stands only where the factory follows what is written on its pull requests.
# `policy` is the repo's, or null to read it here. A comment that cannot be written is told and
# stops nothing: the next step writes it whole, and removes an older one that is still there.
def refresh-history [context: record, item: int, policy: any, identity: string, --anew] {
  if $context.dry_run or ($policy != null and $policy.pr_feedback? != "on") { return }
  try {
    let state = parse-state (read-item $context.orca $item) | insert kept_reports $"($context.state)/reports/($item)"
    if $state.chat_id != $context.chat { return }
    let rules = if $policy != null { $policy } else { (read-repo $context $state.repo $state.login).policy }
    if not (follows-feedback ($state | update closed false) $rules) { return }
    let body = history-comment $state (reports-with-text $state) (agent-stamp git ($identity | path expand | slashed))
    let login = $state.author | str replace --regex '^app/' ""
    let comments = $"repos/($state.repo)/issues/($state.pr.number)/comments"
    let own = gh-output $context.gh [
      api $"($comments)?per_page=100" "--paginate" "--jq"
      $".[] | select\(.user.login == \"($login)[bot]\"\) | {id, body}"
    ] | lines | each { from json } | where (is-history $it.body)
    let newest = $own | last
    let endpoint_of = {|comment| $"repos/($state.repo)/issues/comments/($comment.id)" }
    let body_file = $"($context.state)/bodies/($item)-history.md"
    let content = ["-F" $"body=@($body_file)"]
    let is_current = $newest != null and (same-text $newest.body $body)
    let is_posted = not $is_current and ($newest == null or $anew)
    let written = if $is_current { [] } else if $is_posted { [["POST" $comments ...$content]] } else {
      [["PATCH" (do $endpoint_of $newest) ...$content]]
    }
    let outdated = if $is_posted { $own } else { $own | drop 1 }
    if $written != [] { save-text $context $body_file $body }

    # The old comment goes last, so that a failure leaves two of them rather than none.
    for request in ($written ++ ($outdated | each {|comment| ["DELETE" (do $endpoint_of $comment)] })) {
      let problem = write-as-factory $context $state [api "--method" ...$request]
      if $problem != null { error make {msg: $problem} }
    }
  } catch {|problem|
    print --stderr $"The history on the pull request was not updated: ($problem.msg | one-line)"
  }
}

# Whether two comments read the same: GitHub may give back other line ends than it was sent, and
# off Windows the line that names the agent is only added on the way there.
def same-text [posted: string, body: string]: nothing -> bool {
  let words = [$posted $body] | each {|text|
    $text | str replace --all "\r\n" "\n" | str replace --regex '\n+[^\n]*Assisted-by: [^\n]*\s*$' "" | str trim
  }
  $words.0 == $words.1
}

# The protected paths that a pull request touches, in the words of an ask: as many as
# `PROTECTED_LENGTH` bytes hold, then how many more there are.
def protected-words [paths: list<string>]: nothing -> string {
  if $paths == [] { return "none" }
  mut shown = []
  for path in $paths {
    if $shown != [] and ($shown | append $path | str join ", " | str length) > $PROTECTED_LENGTH { break }
    $shown = $shown | append $path
  }
  let more = ($paths | length) - ($shown | length)
  $shown | append (if $more > 0 { $"and ($more) more" }) | str join ", "
}

# Raises an ask on a job's item, then writes the comment that names it. `ask` is {code,
# question, options, fields, pr, before, after, report}: the comment's fields, the live pull
# request or null, the paragraphs that stand before and after the job's own lines, and the
# report to attach, or null. A paragraph is a text, null or what `yielding` gives: Orca takes
# no comment of any length, and those say what gives way in one that is too long.
def raise-ask [context: record, state: record, ask: record] {
  let implemented = $state.reports | where role == implement | last
  let newest = $state.reports | last
  let facts = [
    (if $state.done_means != null { $"Done means: ($state.done_means | shortened $FACT_LENGTH)" })
    (if $state.pr != null { $"Pull request: ($state.pr.url)" })
    (if $ask.pr != null { $"Checks: ($ask.pr.checks)" })
    (if $newest != null { $"Assumptions: ($implemented | default $newest | get assumptions | default "" | into string | shortened $FACT_LENGTH)" })
    (if $ask.pr != null { $"Protected paths touched: (protected-words ($ask.pr.protected_hits | default []))" })
  ] | compact | str join "\n"

  let report_file = report-file $state $ask.report
  let attached = if $report_file != null { ["--file" $report_file] } else { [] }

  # The line end that closes the file counts towards what Orca takes, and so does the report.
  let room = $COMMENT_LIMIT - 1 - (if $report_file != null { $ATTACHED_ROOM } else { 0 })
  let text = [...$ask.before $facts ...$ask.after] | fitted-parts $room
  let text_file = $"($context.state)/bodies/($state.item)-ask.md"
  save-text $context $text_file $"($text)\n"

  let comment = if $text != "" { ["--comment-file" $text_file] } else { [] }
  let options = $ask.options | each {|option| ["--option" $option] } | flatten
  change-item $context [
    set $"($state.item)" "--status" needs-you ...$comment ...$attached "--ask" $ask.question ...$options "--recommended" "1"
  ] | ignore
  record-fact $context $state.item ask ({code: $ask.code} | merge $ask.fields)
}

# Raises one of the standard asks on a job's item.
def "main ask" [
  --item: int
  --code: string
  --cap: string
  --comment-file: path
  --identity: path = "~/.local/bin/agent-identity"  # The script that prints the agent's identity.
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  if $code in $UNBUILT_ASKS { refuse-unbuilt $"factory.nu ask --code ($code)" }
  require-flags {item: $item, code: $code}
  if $code == "merge" { misuse "Only land raises the merge ask." }
  if $code in $HEALTH_CODES { misuse $"Only health raises the ($code) ask." }
  if $code == "budget" and $cap not-in $RAISABLE_CAPS { misuse $"--cap is one of ($RAISABLE_CAPS | str join ', ')." }
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    let job = read-own-item $context $item
    if $job.closed { misuse $"Item ($item) is closed." }
    if $job.pr == null and $code in [merge-refused block changes checks conflict dod] {
      misuse $"The ask ($code) needs a recorded pull request."
    }
    let report = $job.reports | last
    if $report == null and $code == "blocked" { misuse "The ask blocked needs a report." }
    if $code == "no-change" and (not (needs-no-change $job $report) or (issue-place $job.source) == null) {
      misuse "The ask no-change needs an issue that its planner found nothing to change for."
    }

    let is_answer = $job.kind == "consult" and $report.role? in [plan investigate] and $report.outcome? == "done"
    if $code == "consult" and not $is_answer { misuse "The ask consult needs a consult whose worker has answered." }
    if $code == "unchanged" and (unchanged-ask $job $report) != "unchanged" {
      misuse "The ask unchanged needs a worker that found nothing to change. For an issue's planner it is no-change."
    }

    # Only one question needs the live pull request. Every other ask goes out without it when
    # GitHub cannot be read.
    let live = try {
      if $job.pr != null {
        let rows = (read-repo $context $job.repo $job.login).policy
        {policy: $rows, pr: (read-pr $gh $job.pr.url $rows)}
      }
    } catch {|problem|
      if $code == "dod" { error make {msg: $problem.msg} }
    }
    let pr = $live.pr?
    let missed = if $code == "dod" { lines-to-waive $job $pr $live.policy } else { [] }
    if $code == "dod" and $missed == [] {
      let words = $"No missed line is left to ask about: ($job.pr.url) is closed, moved after its review or meets its definition of done."
      stop 6 {refused: $words} $words
    }
    let finding = if $code in [blocked no-change unchanged] { next-line (report-file $job $report) }
    let next = $finding | default "see its report." | shortened 80
    let fields = match $code {
      "budget" => {cap: $cap}
      "dod" => {sha: $pr.head, line: ($missed | str join ",")}
      "blocked" | "changes" => {fail: (fail-type $job $code $report.role)}
      _ => ({})
    }
    let details = {bot: (load-policy $context.policy).factory.bot, cap: $cap, next: $next, sha: $pr.head?, lines: $missed}
    let doubts = if $code == "script-error" { doubted-records $job } else { [] }

    # In a comment that is too long, the given text gives way before what a worker found, but
    # keeps half of the comment. Where it is what the ask is about, it opens the comment.
    let is_fault = $code in [script-error merge-refused]
    let added = if $comment_file != null {
      let given = open --raw $comment_file | into string | str trim
      let shown = if $is_fault and $given != "" { $"**What went wrong**\n\n($given)" } else { $given }
      $shown | yielding 2 --floor ($COMMENT_LIMIT // 2)
    }
    let fault_help = if $code == "script-error" {
      "`Resume` tries again from where it stopped. `I will look` leaves the job with you, and `Stop` ends it."
    }
    let parts = if $code in [consult unchanged] { answer-parts $job $code } else { {before: [($finding | yielding 3)], after: []} }
    raise-ask $context $job (ask-form $job $code $details | merge {
      code: $code
      fields: $fields
      pr: $pr
      before: [(if $is_fault { $added }) ...(if ($doubts | is-not-empty) {
        [($"These records on the item do not count, since they contradict each other or what Orca holds: ($doubts | str join '; ')." | yielding 3)]
      } else { $parts.before })]
      after: [...$parts.after (if not $is_fault { $added }) $fault_help]
      report: ($job.reports | last)
    })
    if $job.pr != null { refresh-history $context $item $live.policy? $identity }
    show $context {asked: true, code: $code}
  }
}

# Whether GitHub says, or may still find, that a pull request conflicts with its base. It
# works that out anew after each merge into the base.
def may-conflict [context: record, url: string]: nothing -> bool {
  try {
    let view = gh-output $context.gh [pr view $url "--json" mergeable] | from json
    $view.mergeable in [CONFLICTING UNKNOWN]
  } catch { false }
}

# Merges the pull request at the reviewed commit, and returns what `land` prints.
def merge-pr [context: record, state: record, policy: record, pr: record, sha: string]: nothing -> record {
  require-login $context $state
  let squash = if $policy.merge_method == "squash" {
    let body_file = $"($context.state)/bodies/($state.item)-merge.md"
    let view = gh-output $context.gh [pr view $pr.url "--json" body] | from json
    save-text $context $body_file $view.body
    ["--subject" $"($pr.title) \(#($pr.number)\)" "--body-file" $body_file]
  } else { [] }
  let arguments = [
    pr merge $"($pr.number)" "-R" $state.repo $"--($policy.merge_method)" "--match-head-commit" $sha ...$squash
  ]
  if $context.dry_run {
    announce [$context.gh ...$arguments]
    return {decision: merge}
  }
  let run = run-ext $context.gh $arguments
  if $run.exit_code != 0 {
    if $run.stderr has "Base branch was modified" or (may-conflict $context $pr.url) {
      let words = $"the base may have changed: run `next` again. GitHub said: ($run.stderr | one-line)"
      stop 6 {refused: $words} $words
    }
    return {decision: refused, reason: ($run.stderr | one-line | default --empty $"gh pr merge exited ($run.exit_code)")}
  }
  let state_word = read-pr-state $context $pr.url
  if $state_word == "MERGED" { {decision: merged} } else {
    {decision: refused, reason: $"the pull request is still ($state_word)"}
  }
}

# Records how a merge was approved, for the job's history. `landing` is what `land-decision`
# returned. The merge is done, so what goes wrong here is only told.
def record-merge [context: record, item: int, landing: record] {
  let carried = if $landing.carried != null { {carried: $landing.carried} } else { {} }
  let fields = {sha: $landing.sha, approved: $landing.approved} | merge $carried
  try { record-done $context $item merged $fields "The pull request was merged" } catch {|problem|
    print --stderr ($problem.msg | one-line)
  }
}

# Asks the job's owner for a review of its pull request on GitHub, which can approve it there.
# GitHub takes no review of an author's own pull request, so one that the owner's account
# opened asks for none. Returns what went wrong, or nothing.
def request-owner-review [context: record, state: record]: nothing -> list<string> {
  if $state.author == $state.login { return [] }
  let arguments = [
    api "--method" POST $"repos/($state.repo)/pulls/($state.pr.number)/requested_reviewers"
    "-f" $"reviewers[]=($state.login)"
  ]
  if $context.dry_run {
    announce [$context.gh ...$arguments]
    return []
  }
  let problem = try {
    let run = write-with-gh {gh: $context.gh, state: $context.state} $state.repo $arguments --author $state.author
    if $run.exit_code != 0 { $run.stderr }
  } catch {|failure| $failure.msg }
  if $problem == null { [] } else { [$"The review was not requested on GitHub: ($problem | one-line)"] }
}

# Merges a job's pull request when its owner approved it, or asks.
def "main land" [
  --item: int
  --identity: path = "~/.local/bin/agent-identity"  # The script that prints the agent's identity.
  --orca: path = "orca", --gh: path = "gh", --state: path, --dry-run
] {
  require-flags {item: $item}
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, dry_run: $dry_run}
    let job = read-own-job $context $item
    if $job.closed {
      let words = $"Item ($item) is closed."
      stop 6 {refused: $words} $words
    }
    let rows = (read-repo $context $job.repo $job.login).policy
    let pr = if not $rows.excluded { read-live-pr $context $job $rows }
    let landing = if $rows.excluded {
      {decision: refuse, reason: $"the policy excludes the repo: ($rows.reason)"}
    } else if $pr == null {
      {decision: refuse, reason: "no pull request is recorded"}
    } else {
      land-decision $job $pr {policy: $rows}
    }
    let look = if $landing.decision in [merge raise] {
      try { {comments: (read-comments $context $job $rows)} } catch {|problem| {problem: ($problem.msg | one-line)} }
    }
    let refusal = if $look.problem? != null {
      $"the comments on the pull request were not read \(($look.problem)\): run `next` again"
    } else if $look.comments? != null and (has-owner-news $job $look.comments) {
      "your owner wrote on the pull request since: run `next` again"
    }
    if $refusal != null { stop 6 {refused: $refusal} $refusal }
    let comments = $look.comments?
    match $landing.decision {
      "refuse" => { stop 6 {refused: $landing.reason} $landing.reason }
      "merge" => {
        let outcome = merge-pr $context $job $rows $pr $landing.sha
        if $outcome.decision == "merged" { record-merge $context $item $landing }
        show $context $outcome
      }
      "raise" => {
        let waived = dod-check $job $pr $rows | get line
        let unchanged = unchanged-report $job $landing.sha
        let unchanged_file = report-file $job $unchanged
        let verdict = $job.verdicts | where sha == $landing.sha | last
        let places = if $job.author == $job.login { "Approve here" } else { "Approve here or on GitHub" }
        let change = if $comments == null { "answer" } else { "comment on it there, or answer here" }
        raise-ask $context $job (ask-form $job merge {sha: $landing.sha} | merge {
          code: merge
          fields: {sha: $landing.sha}
          pr: $pr
          before: [
            (told-history $job | yielding 1)
            (request-changes-text $job | yielding 4)
            (if ($waived | is-not-empty) { $"Definition of done waived: ($waived | str join ', ')." })
            (if $unchanged != null {
              $"The worker changed nothing for your last note.(if $unchanged_file != null { $' Its report: ($unchanged_file)' })"
            })
          ]
          after: [
            (crew-block $job | str join "\n")
            (open-findings-text $job $verdict | yielding 3 $REVIEW_CUT)
            (if $comments != null { others-text $job $comments | yielding 2 })
            $"($places), or merge it yourself on GitHub. For a change, ($change) in your own words."
          ]
          report: $verdict
        })
        let notes = if $landing.is_repeat { [] } else { request-owner-review $context $job }
        refresh-history $context $item $rows $identity --anew=(not $landing.is_repeat)
        show $context ({decision: asked} | merge (if $notes == [] { {} } else { {notes: $notes} }))
      }
      _ => { show $context {decision: $landing.decision} }
    }
  }
}

# Stops or releases every worker of a job, and returns what Orca refused to release.
def end-workers [context: record, state: record]: nothing -> list<string> {
  stop-workers $context $state | ignore
  mut notes = []
  for link in ($state.links | where kind == dispatch and state not-in [...$LIVE_LINK_STATES missing]) {
    let id = $link.latest | default $link.ref
    let release = change-orca $context [orchestration worker-release "--dispatch" $id "--json"]
    if not $release.ok { $notes = $notes | append $"The worker ($id) was not released: (orca-words $release)" }
  }
  $notes
}

# Deletes the local branch of a reviewer, which is never pushed. One that holds a commit
# the newest verdict did not cover is kept, and the result says so.
def delete-review-branch [context: record, state: record]: nothing -> any {
  let branch = $"f($state.item)-review"
  let clone = list-repos $context.orca | where repo == $state.repo | get -o 0
  if $clone == null { return $"The branch ($branch) was not looked for: Orca has no clone of ($state.repo)." }
  let found = run-ext git ["-C" $clone.path show-ref "--verify" "--quiet" $"refs/heads/($branch)"]
  if $found.exit_code != 0 { return null }
  let verdict = $state.verdicts | last
  let count = if $verdict != null {
    run-ext git ["-C" $clone.path rev-list "--count" $"($verdict.sha)..refs/heads/($branch)"]
  }
  if $count.exit_code? != 0 or ($count.stdout | str trim) != "0" {
    return $"The branch ($branch) was kept: it is not shown to hold only reviewed commits."
  }
  let arguments = ["-C" $clone.path branch "-D" $branch]
  if $context.dry_run { return (announce [git ...$arguments]) }
  let deleted = run-ext git $arguments
  if $deleted.exit_code != 0 { $"The branch ($branch) was not deleted: ($deleted.stderr | one-line)" }
}

# Removes the worktrees the job made, never by force, and returns what was left behind. A report
# that has no kept copy yet gets one first.
def remove-worktrees [context: record, state: record]: nothing -> list<string> {
  for report in $state.reports {
    let file = report-file $state $report
    if $file != null and $file != (kept-report $state $report) { keep-report $context $state $report }
  }
  mut notes = []
  for dispatch in ($state.dispatches | where created == yes | uniq-by worktree) {
    let removal = change-orca $context [worktree rm "--worktree" $dispatch.worktree "--delete-branch" "--json"]
    let note = if not $removal.ok {
      $"The worktree ($dispatch.worktree) was not removed: (orca-words $removal)"
    } else if $dispatch.role == "review" {
      # Orca says that it keeps this branch also when it is gone a moment later.
      delete-review-branch $context $state
    } else if not $context.dry_run and $removal.result.branchDeleted? != true {
      $"The branch of ($dispatch.worktree) was kept: ($removal.result.branchDeleteOutcome? | default unknown)"
    }
    $notes = $notes | append $note
  }
  $notes | compact
}

# What is left in the worktrees the job made, in words: `kept`, each worktree with the
# branch it is on, and `uncommitted`, those that hold uncommitted work or cannot be read.
def read-worktrees [state: record]: nothing -> record {
  let worktrees = $state.dispatches | where created == yes | uniq-by worktree | each {|dispatch|
    let path = $dispatch.worktree | split row "::" | last | slashed
    let status = run-ext git ["-C" $path status "--porcelain" "--branch"]
    if $status.exit_code != 0 { return {kept: null, uncommitted: $"($path) could not be read."} }
    let lines = $status.stdout | lines
    let count = ($lines | length) - 1
    let branch = $lines | first | parse --regex '^## (?<name>\S+?)(\.\.\.\S+( \[.*\])?)?$' | get -o 0.name
    {
      kept: $"The worktree ($path) was left(if $branch != null { $', on the branch ($branch)' })."
      uncommitted: (if $count > 0 {
        $"Uncommitted work is left in ($path): (if $count == 1 { '1 file' } else { $'($count) files' })."
      })
    }
  }
  {kept: ($worktrees.kept? | compact), uncommitted: ($worktrees.uncommitted? | compact)}
}

# Ends the script when the owner wrote more on the newest ask than was read, up to this place.
def refuse-newer-words [state: record, read_to: int, --hint: string = ""] {
  if (newest-words $state | any {|words| $words.order > $read_to }) {
    stop 6 {refused: "newer words"} $"The owner wrote more since these words were read($hint)."
  }
}

# Whether a worker was started or sent anything after this place, or words were saved for one that
# are more than a comment read with the answer.
def is-acted-on [state: record, order: int]: nothing -> bool {
  $state.dispatches ++ $state.followups ++ (other-notes $state) | any {|entry| $entry.order > $order }
}

# What the owner said on the newest ask, as the lead has read it: up to the mark `seen`, which
# `next` printed with it. None without a mark, on an answer that stands by itself, or once those
# words were acted on. Words that the lead has not read end the script.
def read-words [state: record, seen: any]: nothing -> list<any> {
  let ask = $state.asks | last
  if $seen == null or $ask.answer? == null or (is-standing-answer $ask) { return [] }
  refuse-newer-words $state $seen
  if (is-acted-on $state $seen) { [] } else { newest-words $state }
}

# What a refusal to close a job adds when the newest ask holds words of the owner's, still to be
# acted on, that came without their mark.
def missing-mark [state: record, seen: any]: nothing -> string {
  let said = newest-words $state
  if $seen != null or $said == [] or (is-acted-on $state ($said | last).order) { return "" }
  let is_button_alone = ($said | length) == 1 and not (is-own-words ($state.asks | last))
  if $is_button_alone { "" } else { "; the owner's words need --seen <n>" }
}

# Why a job may be closed as abandoned, or null. `said` is what the lead has read of the owner's
# words on the newest ask: whether they ask for the end of the job is for the lead to say.
def abandon-ground [context: record, state: record, --said: list<any>]: nothing -> any {
  let refusal = $state.refusals | last
  if $refusal != null { return $"My owner answered: ($refusal.text | shortened 200)" }
  if $said != [] { return $"My owner answered: ($said | get text | str join ' ' | one-line | shortened 200)" }
  if $state.pr != null and (read-pr-state $context $state.pr.url) == "CLOSED" { return "The pull request was closed." }
  let rows = (read-repo $context $state.repo $state.login).policy
  if $rows.excluded { return $"The policy excludes the repo: ($rows.reason)" }
  health-cancel $context $state.item
}

# The ground of a job whose `Factory health` ask the owner answered `Cancel`, or null.
def health-cancel [context: record, item: int]: nothing -> any {
  let row = home-health-row $context (load-policy $context.policy).factory.bot
  if $row == null { return null }
  let asks = (parse-state (read-item $context.orca $row.number)).asks
  let is_cancelled = $asks | any {|ask|
    $ask.about == $"($item)" and ($ask.answer.text? | default "" | str trim) == "Cancel"
  }
  if $is_cancelled { cancel-ground $item }
}

# The row of `orca bot item list` of the `Factory health` item that Home owns, or null. An
# item of that title that another chat owns does not count.
def home-health-row [context: record, bot: string]: nothing -> any {
  let home = list-home-chat $context.orca $bot
  if $home == null { return null }
  list-open-rows $context.orca $bot | where {|row| $row.title == $HEALTH_TITLE and $row.chat_id == $home } | get -o 0
}

def cancel-ground [item: int]: nothing -> string {
  $"My owner answered Cancel on the ($HEALTH_TITLE) ask about item ($item)."
}

# Cancels a job's item. Work that Orca lists as open stops it, unless that is only an open
# pull request, with no kind of work listed that this script does not know.
def cancel-item [context: record, item: int, reason: string] {
  let arguments = [bot item cancel $"($item)" "--reason" $reason]
  let cancel = change-orca $context [...$arguments "--json"]
  if $cancel.ok { return }
  let open_work = $cancel.error.data?.openWork?
  let is_only_a_pr = (
    $cancel.error.code == "item_has_open_work"
    and ($open_work | default {} | columns | sort) == [automations pullRequests workers]
    and ($open_work.pullRequests | is-not-empty)
    and $open_work.workers == []
    and $open_work.automations == []
  )
  let forced = if $is_only_a_pr { change-orca $context [...$arguments "--force" "--json"] } else { $cancel }
  if not $forced.ok { stop 6 {refused: $forced.error.code} (orca-words $forced) }
}

# Closes a job's issue as completed, or leaves it, as its owner answered the ask about it.
# `typed` is the choice, `close` or `keep`, that the owner's own words made. Returns {issue,
# note}: what became of the issue, as `issue_end` has it, or null when the newest ask was
# another, and what went wrong, or null.
def settle-issue [context: record, state: record, --typed: any]: nothing -> record {
  let ask = $state.asks | last
  let place = issue-place $state.source
  if $ask.code? != "no-change" or $place == null { return {issue: null, note: null} }
  let choice = $typed | default (match $ask.answer?.text? { "Close the issue" => "close", "Keep it open" => "keep", _ => null })
  if $choice != "close" { return {issue: (if $choice == "keep" { "kept" }), note: null} }
  let problem = write-as-factory $context $state [
    issue close $"($place.number)" "-R" $place.repo "--reason" completed
  ]
  if $problem == null { return {issue: closed, note: null} }
  {issue: open, note: $"The issue ($place.url) was not closed: ($problem)"}
}

# What to tell the owner of words that no worker was sent before the job ended.
def undelivered-words [state: record]: nothing -> list<string> {
  $state.undelivered_notes | each {|note| $"No worker was sent your words in ($note.path)." }
}

# Marks a job's item done. A refusal ends the script.
def finish-item [context: record, item: int, note: string] {
  let done = change-orca $context [bot item done $"($item)" "--note" ($note | shortened 200) "--json"]
  if not $done.ok { stop 6 {refused: $done.error.code} (orca-words $done) }
}

# Ends an abandoned job on its ground: its workers, its reminders and its reviewer's branch.
# Its worktrees, its branch, its pull request and its issue stay; uncommitted work in a worktree is
# named on the item, which is then cancelled unless it is closed already. Returns the notes.
def abandon-job [context: record, job: record, ground: string]: nothing -> list<string> {
  let item = $job.item
  let unended = (end-workers $context $job) ++ (clear-reminders $context $job)
  let has_reviewer = $job.dispatches | any {|dispatch| $dispatch.role == "review" and $dispatch.created == "yes" }
  let kept_branch = if $has_reviewer { delete-review-branch $context $job }
  let worktrees = read-worktrees $job
  let uncommitted = $worktrees.uncommitted
  if not $job.closed and ($uncommitted | is-not-empty) {
    let text_file = $"($context.state)/bodies/($item)-uncommitted.md"
    save-comment $context $text_file ($uncommitted | each { $"($in)\n" } | str join)
    change-item $context [comment $"($item)" "--text-file" $text_file] | ignore
  }
  if not $job.closed { cancel-item $context $item $ground }
  let kept_pr = if $job.pr != null {
    $"The pull request ($job.pr.url) and its branch ($job.pr.branch) were left as they are."
  }
  let asked_to_close = $job.asks | where code == "no-change" | last
  let is_issue_closed = $job.issue_end.issue? == "closed" and $job.issue_end.order > $asked_to_close.order?
  let kept_issue = if $asked_to_close != null and not $is_issue_closed { $"The issue ($job.source) was left as it is." }
  $unended ++ $uncommitted ++ $worktrees.kept ++ ([$kept_branch $kept_pr $kept_issue] | compact)
}

# The ideas that a look added to its repo's.
def added-ideas [context: record, state: record]: nothing -> list<any> {
  (read-ideas (ideas-file $context.state $state.repo)).ideas | where item == $state.item
}

# What a look for ideas found, a line each, for the owner. The job ends also when the repo's ideas
# cannot be read.
def look-words [context: record, state: record]: nothing -> list<string> {
  try { look-notes $state.repo (added-ideas $context $state) } catch {|problem|
    [$"The look through ($state.repo) is over. ($problem.msg)"]
  }
}

# Mails Home that a look for ideas is over, so that the owner reads there what it found. `ground`
# is why one ended early, in the script's own words, or null. Returns what to tell the owner in the
# job's chat, or null. A mail that does not go out is no error: the job is over.
def tell-look [context: record, state: record, ground: any]: nothing -> any {
  let added = try { added-ideas $context $state | length } catch { null }
  let problem = try {
    let bot = (load-policy $context.policy).factory.bot
    let body_file = $"($context.state)/handoffs/ideas-($state.item)-(date now | format date '%Y%m%d-%H%M%S').md"
    save-text $context $body_file (ideas-mail {repo: $state.repo, item: $state.item, added: $added, ground: $ground})
    let mail = change-orca $context [
      orchestration send "--to" $"bot:($bot)" "--type" handoff "--subject" $"Ideas for ($state.repo)" "--body-file" $body_file "--json"
    ]
    if not $mail.ok { orca-words $mail }
  } catch {|failure| $failure.msg }
  if $problem != null {
    return $"Home may not have heard that this look is over: ($problem | one-line). Ask me there what there is to do."
  }
  if ($added | default 0) > 0 { "I post the ideas in Home." }
}

# Ends a job: its workers, its reminders, its reviewer's branch, its worktrees unless it was
# abandoned, and its item, unless an earlier run closed that already. `--issue` is for the ask
# `no-change` alone, whose options neither approve nor merge anything: there the owner's own words
# may choose one. `--seen` goes with a close that the lead decided on the owner's words. The first
# run that ends a look for ideas tells Home.
def "main close" [
  --item: int
  --merged
  --abandoned
  --answered
  --issue: string  # What the owner's own words say to do with the issue: close or keep. With --answered.
  --seen: int  # The `seen` that next printed with the owner's words. With --answered or --abandoned.
  --identity: path = "~/.local/bin/agent-identity"  # The script that prints the agent's identity.
  --orca: path = "orca", --gh: path = "gh", --state: path, --dry-run
] {
  require-flags {item: $item}
  let ways = {merged: $merged, abandoned: $abandoned, answered: $answered} | items {|way, is_asked| if $is_asked { $way } } | compact
  if ($ways | length) != 1 { misuse "close takes one of --merged, --abandoned and --answered." }
  if $issue != null and (not $answered or $issue not-in [close keep]) { misuse "--issue takes close or keep, beside --answered." }
  if $seen != null and $merged { misuse "--seen goes with --answered or --abandoned." }
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, dry_run: $dry_run}
    let job = read-own-job $context $item
    let said = read-words $job $seen
    let hint = missing-mark $job $seen
    mut issue_end: any = null
    mut look_ground = "My owner ended it."
    let notes = if $merged {
      if $job.pr == null or (read-pr-state $context $job.pr.url) != "MERGED" {
        stop 6 {refused: "the pull request is not merged"} "The pull request is not merged."
      }
      let notes = (end-workers $context $job) ++ (clear-reminders $context $job) ++ (remove-worktrees $context $job)
      if not $job.closed { finish-item $context $item $"($job.pr.url) merged." }
      $notes
    } else if $answered {
      if $job.pr != null {
        stop 6 {refused: "a pull request is recorded"} $"The pull request ($job.pr.url) is recorded, so the job is not over."
      }

      # Without the mark this goes by the option alone, so no more words may belong to it.
      let ask = $job.asks | last
      let is_ending = $ask.answer? != null and (is-answered-done $ask)
      if $is_ending and $seen == null and not (is-acted-on $job $ask.answer.order) {
        refuse-newer-words $job $ask.answer.order --hint $hint
      }

      # An option that ends the job does so whatever a worker reports. Words are about the answer
      # that the owner saw.
      let is_pressed = $said != [] and $is_ending and $issue == null
      let is_worded = $said != [] and not $is_pressed
      let takes_words = $ask.code? == "unchanged" or ($ask.code? == "consult" and $job.kind == "consult")
      if $is_worded and $takes_words and (is-report-due $job) {
        stop 6 {refused: "an answer is under way"} "The worker's next answer is still to come."
      }
      if $is_worded and ($job.reports | last | get -o order | default (-1)) > ($said | last).order {
        stop 6 {refused: "a newer answer"} "A report came after the owner's words, and the owner has not seen it."
      }
      let is_answered = if $issue != null { $is_worded and $ask.code? == "no-change" } else {
        (is-answered-job $job) or $is_pressed or ($is_worded and $takes_words)
      }
      if not $is_answered {
        stop 6 {refused: "nothing says the job is answered"} $"Nothing says the job is answered($hint)."
      }
      let ended = (end-workers $context $job) ++ (clear-reminders $context $job)

      # `record` attached every other report. This one would go with its worktree.
      let report = $job.reports | last
      let report_file = report-file $job $report
      let next = next-line $report_file
      let is_unchanged = ($report.role? == "investigate" and $report.fix == "no") or (needs-no-change $job $report)
      let no_change = if $is_unchanged {
        $"No change made: ($next | default 'see the report on the item.')"
      }
      if not $job.closed and $report_file != null and $report.role == "implement" {
        change-item $context [comment $"($item)" "--text" "Implement report" "--file" $report_file] | ignore
      }
      let found = if (is-look-done $job $report) { look-words $context $job } else { [] }
      let unfinished = $ended ++ (remove-worktrees $context $job)
      let result = $found | get -o 0 | default $no_change | default $next | default "Left to my owner"
      if not $job.closed { finish-item $context $item $result }

      # A run that stopped after the item was done, and before that was recorded, may have left
      # the issue open.
      let settled = if not $job.closed or $job.closed_how == null { settle-issue $context $job --typed $issue }
      $issue_end = $settled.issue?
      let notes = [$settled.note? ...$unfinished] | compact

      # The ask has shown the owner what the worker found.
      if ($job.asks | last).code? in [no-change unchanged] { $notes } else { [...$found $no_change ...$notes] | compact }
    } else {
      let ground = abandon-ground $context $job --said $said
      if $ground == null {
        stop 6 {refused: "nothing says the job is abandoned"} $"Nothing says the job is abandoned($hint)."
      }

      # A ground that quotes the owner stays on the item.
      if $said == [] and ($job.refusals | is-empty) { $look_ground = $ground }
      abandon-job $context $job $ground
    }
    record-fact $context $item closed ({how: $ways.0} | merge (if $issue_end != null { {issue: $issue_end} } else { {} }))
    if $job.pr != null { refresh-history $context $item null $identity }
    let told = if $job.kind == $SCOUT and $job.closed_how == null {
      tell-look $context $job (if not (is-look-done $job ($job.reports | last)) { $look_ground })
    }
    show $context {closed: true, notes: ($notes ++ (undelivered-words $job) ++ ([$told] | compact))}
  }
}

def --wrapped "main issues" [...arguments: string] { refuse-unbuilt "factory.nu issues" }

# The lines of `stalled`: one for each open job item the sweep lists, {item, title, reason,
# nudged, sent, parked, nudged_at}, and one for each unrecorded link, {item, title, reason:
# unrecorded, dispatch}. A job's chat is found from its item, never from a chat's title. A
# pull request that GitHub cannot show counts as one that is still open.
def stalled-lines [context: record, usage: any]: nothing -> list<any> {
  let facts = stall-facts $context $usage
  mut lines = []
  for number in (list-open-items $context.orca $facts.bot) {
    $lines = $lines ++ (item-lines $context $facts $number)
  }
  $lines
}

# What `stalled-reason` needs besides the item, read once a pass: {bot, chats, home, work,
# weekly_hold, now, policy}.
def stall-facts [context: record, usage: any]: nothing -> record {
  let policy = load-policy $context.policy
  let bot = $policy.factory.bot
  let now = date now
  let weekly_hold = (usage-gate (read-usage $usage $now) $policy $now).weekly_hold
  let chats = orca-json $context.orca [bot chats "--bot" $bot]
  {
    bot: $bot, chats: (chat-ids $chats), home: (home-chat-id $chats), work: (list-work $context.orca $bot)
    weekly_hold: $weekly_hold, now: $now, policy: $policy
  }
}

# Whether anything on a job's pull request waits to be taken up. Not when it cannot be read,
# which is told. `policy` is the policy of the job's repo.
def has-new-comments [context: record, state: record, policy: record]: nothing -> bool {
  try {
    let comments = read-comments $context $state $policy
    $comments != null and (new-feedback $state $comments | values | any {|fresh| $fresh != [] })
  } catch {|problem|
    print --stderr $"The comments on the pull request of item ($state.item) were not read: ($problem.msg | one-line)"
    false
  }
}

# The lines of `stalled` for one item: none for an item that holds no open job.
def item-lines [context: record, facts: record, number: int]: nothing -> list<any> {
  let job = job-record (read-item $context.orca $number)
  let state = $job.state
  if not (is-job-item $state) { return [] }
  let standing = if $state.pr != null { try { read-pr-standing $context $state.pr.url } catch { null } }
  let rows = if $standing != null {
    policy-for $facts.policy $state.repo {login: $state.login, path: null, os: $nu.os-info.name}
  }
  let pr = if $standing != null {
    $standing | insert has_feedback ($standing.state == "OPEN" and (has-new-comments $context $state $rows))
  }
  let reason = stalled-reason $job ($facts | merge {pr: $pr, rows: $rows})
  let line = {item: $number, title: $state.title}
  let reasons = if $reason != null { [($line | merge $reason)] } else { [] }
  $reasons ++ (unrecorded-links $job | each {|dispatch| $line | merge {reason: unrecorded, dispatch: $dispatch} })
}

# The files under `<state>/health/` that name a job item, each {file, code, item}.
def health-files [context: record]: nothing -> list<any> {
  glob $"($context.state)/health/*.json" | each {|file|
    let name = $file | path basename | parse --regex '^(?<code>orphaned|unanswered)-(?<item>\d+)\.json$' | get -o 0
    if $name != null { {file: ($file | slashed), code: $name.code, item: ($name.item | into int)} }
  } | compact
}

def health-file [context: record, code: string, item: int]: nothing -> string {
  $"($context.state)/health/($code)-($item).json"
}

# Lists the stalled job items, one on each line.
def "main stalled" [
  --usage: path
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    stalled-lines $context $usage | each {|line| print ($line | to json --raw) } | ignore
  }
}

# Whether Orca's answer to a send leaves unknown if the mail went out: no answer it could
# read, or one that says the call timed out.
def is-unknown-delivery [mail: record]: nothing -> bool {
  $mail.error.code? == "orca_failed" or ($mail.error.code? | default "") =~ '(?i)time'
}

# Mails a quiet job's chat, and records on its item that it did. Orca lands the mail in
# the chat that owns the item. A send whose outcome is unknown counts as sent.
def nudge-job [context: record, bot: string, action: record]: nothing -> record {
  let item = $"($action.item)"
  let body_file = $"($context.state)/handoffs/nudge-($item)-(date now | format date '%Y%m%d-%H%M%S').md"
  save-text $context $body_file (nudge-body $action.item $action.ask_stalled)
  let mail = change-orca $context [
    orchestration send "--to" $"bot:($bot)" "--item" $item "--type" handoff "--subject" $"Nudge item ($item)"
    "--body-file" $body_file "--json"
  ]
  let next = if $action.ask_stalled { "ask-stalled" } else { "next" }
  let is_unknown = not $mail.ok and (is-unknown-delivery $mail)
  if not $mail.ok {
    print --stderr $"The nudge of item ($item) was not accepted: ($mail.error.code): ($mail.error.message | one-line)"
  }
  let sent = if $mail.ok or $is_unknown {
    {item: $action.item, done: nudged, do: $next} | merge (if $is_unknown { {delivery: unknown} } else { {} })
  } else {
    {item: $action.item, done: refused, code: $mail.error.code}
  }
  let text = if $mail.ok { "SWEEP nudge" } else if $is_unknown { "SWEEP nudge delivery=unknown" } else {
    $"SWEEP refused code=($mail.error.code)"
  }
  let recorded = try { change-item $context [comment $item "--text" $text] | ignore; null } catch {|problem| $problem.msg }
  if $recorded == null { $sent } else { $sent | merge {recorded: false, error: ($recorded | one-line)} }
}

# Moves a job's health file to its current code. It keeps the time of its first write and
# whether it was asked.
def refile-health [context: record, action: record] {
  let from = health-file $context $action.from $action.item
  let health = open --raw $from | from json | update code $action.code
  save-text $context (health-file $context $action.code $action.item) ($health | to json)
  if not $context.dry_run { rm $from }
}

# Does what `sweep-actions` asks for one line, and returns the line it prints.
def sweep-action [context: record, bot: string, action: record]: nothing -> record {
  match $action.do {
    "record" => {
      change-item $context [comment $"($action.item)" "--text" $"SWEEP unrecorded dispatch=($action.dispatch)"] | ignore
      {item: $action.item, done: recorded, dispatch: $action.dispatch}
    }
    "file" => {
      let at = date now | format date "%Y-%m-%dT%H:%M:%S%:z"
      let health = {code: $action.code, item: $action.item, title: $action.title, at: $at, asked: false}
      save-text $context (health-file $context $action.code $action.item) ($health | to json)
      {item: $action.item, done: filed, code: $action.code}
    }
    "refile" => {
      refile-health $context $action
      {item: $action.item, done: refiled, code: $action.code, from: $action.from}
    }
    "nudge" => (nudge-job $context $bot $action)
    _ => {item: $action.item, done: left, reason: $action.reason, why: $action.why}
  }
}

# The time as the factory's files hold it.
def time-text [time: datetime]: nothing -> string { $time | format date "%Y-%m-%dT%H:%M:%S%:z" }

# Every file under `<state>/health/` that parses, each {file, key, health}: its path, its name
# without `.json`, and what it holds.
def read-health [context: record]: nothing -> list<any> {
  glob $"($context.state)/health/*.json" | each {|file|
    let health = try { open --raw $file | from json } catch { null }
    if $health != null {
      {file: ($file | slashed), key: ($file | path basename | str replace --regex '\.json$' ''), health: $health}
    }
  } | compact
}

def save-health [context: record, file: string, health: record] {
  save-text $context $file ($health | to json)
}

def remove-file [context: record, file: string] {
  if not $context.dry_run and ($file | path exists) { rm $file }
}

# What the sweep records of its runs: `at`, the newest run, and `health_at`, the newest
# run of the daily doctor. A file that is not there or does not parse records nothing.
def sweep-record [context: record]: nothing -> record {
  try { open --raw $"($context.state)/sweep.json" | from json } catch { {} }
}

# Whether the time a field of `sweep.json` records is missing or at least a day old.
def is-a-day-since [context: record, field: string, now: datetime]: nothing -> bool {
  let at = try { sweep-record $context | get $field | into datetime } catch { null }
  $at == null or ($now - $at) >= $DOCTOR_GAP
}

def is-health-due [context: record, now: datetime]: nothing -> bool { is-a-day-since $context health_at $now }

def day-text [time: datetime]: nothing -> string { $time | format date "%Y-%m-%d" }

# Whether the daily `security` detector has had no clean run today: `sweep.json` records the day of
# the last as `security_on`.
def is-security-due [context: record, now: datetime]: nothing -> bool {
  (sweep-record $context).security_on? != (day-text $now)
}

def mark-security-run [context: record, now: datetime] {
  save-text $context $"($context.state)/sweep.json" (sweep-record $context | upsert security_on (day-text $now) | to json)
}

# Whether the owner's hold is on, under which the sweep runs no detector.
def is-held [context: record]: nothing -> bool { $"($context.state)/hold" | path exists }

# Runs `upkeep.nu detect` for one kind, with the sweep's commands, files and dry run. `facts`
# is {kind, flag, usage}, `flag` `--check` or `--apply`.
def run-detect [context: record, facts: record]: nothing -> record {
  let usage = if $facts.usage != null { ["--usage" $facts.usage] } else { [] }
  let dry_run = if $context.dry_run { ["--dry-run"] } else { [] }
  run-ext $nu.current-exe [
    "--no-config-file" $UPKEEP detect $facts.flag "--kind" $facts.kind "--orca" $context.orca "--gh" $context.gh
    "--policy" $context.policy "--state" $context.state ...$usage ...$dry_run
  ]
}

# What a child `upkeep.nu` said in words: its standard error on one line, else its exit code.
def detect-words [run: record]: nothing -> string {
  let words = $run.stderr | one-line
  if $words != "" { $words } else { $"exit ($run.exit_code)" }
}

# Records in a detector's state file that its `upkeep.nu` ended in a way of its own, neither
# done nor failed by its own account (a crash, a refusal, a wrong argument), so that doctor
# check 22 counts it as it counts the detector's own failures. A state file that does not
# parse is left as it is. `facts` is {kind, run}.
def record-detect-error [context: record, facts: record] {
  let file = $"($context.state)/upkeep/($facts.kind).json"
  let detector = if ($file | path exists) { try { open --raw $file | from json } catch { null } } else { {} }
  if ($detector | describe) !~ '^record' { return }
  let text = $"upkeep.nu detect --kind ($facts.kind) exited ($facts.run.exit_code): (detect-words $facts.run)"
  let counted = $detector | upsert last_error $text | upsert consecutive_errors (($detector.consecutive_errors? | default 0) + 1)
  save-text $context $file ($counted | to json)
}

# A detector's precheck, as {found, clean}: whether `--apply` would open an issue, and whether
# it ran with no failure and found nothing. A precheck that ends with neither 0 nor 1 is
# recorded as an error and counts as nothing found.
def detect-precheck [context: record, facts: record]: nothing -> record {
  let run = run-detect $context ($facts | insert flag "--check")
  if $run.exit_code not-in [0 1] {
    print --stderr $"upkeep.nu detect --kind ($facts.kind) exited ($run.exit_code): (detect-words $run)"
    record-detect-error $context {kind: $facts.kind, run: $run}
    return {found: false, clean: false}
  }
  let printed = try { $run.stdout | lines | last | from json } catch { {} }
  {found: ($run.exit_code == 0), clean: ($run.exit_code == 1 and $printed.failed? == 0)}
}

# Runs a detector with `--apply` and returns the line `sweep` prints: how many issues it
# opened and lines it reported, with its failure when it failed, or null when it did none of
# these. `facts` is {kind, usage, now}; a `security` run that did not fail is recorded as
# today's. An end with neither 0 nor 1 is recorded as the detector's error.
def apply-detect [context: record, facts: record]: nothing -> any {
  let run = run-detect $context {kind: $facts.kind, flag: "--apply", usage: $facts.usage}
  if $facts.kind == "security" and $run.exit_code == 0 { mark-security-run $context $facts.now }
  if $run.exit_code not-in [0 1] { record-detect-error $context {kind: $facts.kind, run: $run} }
  let printed = $run.stdout | lines | each {|line| try { $line | from json } catch { null } } | compact
  let counts = {
    opened: ($printed | where {|line| $line.done? == "opened" } | length)
    reported: ($printed | where {|line| $line.done? == "reported" } | length)
  }
  if $run.exit_code != 0 {
    return ({done: failed, part: $"detect ($facts.kind)"} | merge $counts | insert error (detect-words $run))
  }
  if $counts.opened > 0 or $counts.reported > 0 { {done: detect, kind: $facts.kind} | merge $counts }
}

# Whether the chat that runs the script is the bot's Home chat.
def is-home [context: record, bot: string]: nothing -> bool {
  ($context.chat | is-not-empty) and (list-home-chat $context.orca $bot) == $context.chat
}

# Whether a health file waits while Home's `Factory health` item has no open ask.
def is-health-waiting [context: record, bot: string]: nothing -> bool {
  let is_asked = {|| (home-health-row $context $bot).question? != null }
  (read-health $context | is-not-empty) and not (do $is_asked)
}

# Runs the daily doctor and keeps `<state>/health/doctor.json` in step with it. The file is
# written when the doctor fails or `first` (a line to put before the doctor's) is given,
# with the `at` of a file not yet asked; removed when the doctor passes and the file was not
# yet asked; left as it is once asked. `facts` is {usage, first, now}. Returns the line
# `sweep` prints.
def check-health [context: record, facts: record]: nothing -> record {
  let usage = if $facts.usage != null { ["--usage" $facts.usage] } else { [] }
  let run = run-ext $nu.current-exe [
    "--no-config-file" $DOCTOR "--quiet" "--orca" $context.orca "--gh" $context.gh "--policy" $context.policy
    "--state" $context.state ...$usage
  ]
  let recorded = sweep-record $context | upsert health_at (time-text $facts.now)
  let marked = if $facts.first != null { $recorded | upsert stalled_at (time-text $facts.now) } else { $recorded }
  save-text $context $"($context.state)/sweep.json" ($marked | to json)
  let file = $"($context.state)/health/doctor.json"
  let held = try { open --raw $file | from json } catch { null }
  let passed = $run.exit_code == 0
  if $held.asked? == true { return {done: doctor, passed: $passed, file: kept} }
  if $passed and $facts.first == null {
    if $held == null { return {done: doctor, passed: true} }
    remove-file $context $file
    return {done: doctor, passed: true, file: removed}
  }
  let printed = $run.stdout | lines | where {|line| $line != "" }
  let words = if $passed { [] } else if ($printed | is-not-empty) { $printed } else {
    [$"doctor.nu exited ($run.exit_code): ($run.stderr | one-line)"]
  }
  let health = {code: health, lines: ([$facts.first] ++ $words | compact), at: ($held.at? | default (time-text $facts.now)), asked: false}
  save-text $context $file ($health | to json)
  {done: doctor, passed: $passed, file: written}
}

# Tells Home, once in a run, that a health file waits while the `Factory health` item has
# no open ask. Run from Home it sends nothing and runs plain `health` itself. Returns the
# line `sweep` prints, or null when there is nothing to tell. `facts` is {bot, usage, identity}.
def tell-home [context: record, facts: record]: nothing -> any {
  if not (is-health-waiting $context $facts.bot) { return null }
  if (is-home $context $facts.bot) {
    let item = health-item $context ($facts | insert rows (list-open-rows $context.orca $facts.bot))
    return ({done: health} | merge (health-pass $context ($facts | insert item $item)))
  }
  let pending = read-health $context | length
  let body_file = $"($context.state)/handoffs/health-(date now | format date '%Y%m%d-%H%M%S').md"
  save-text $context $body_file (health-mail $pending)
  let mail = change-orca $context [
    orchestration send "--to" $"bot:($facts.bot)" "--type" handoff "--subject" $HEALTH_TITLE "--body-file" $body_file "--json"
  ]
  if $mail.ok { {done: told, pending: $pending} } else { {done: failed, part: mail, error: (orca-words $mail | one-line)} }
}

# The sweep. `--check` exits 0 when `--apply` would act on a stalled line, when a health
# file waits while the `Factory health` item has no open ask, when the daily doctor is due,
# when the `ci-red` detector or, once a day, the `security` one would open an issue, or when
# anything else it runs fails; it exits 1 only when it found nothing. A detector's failure
# is the detector's to record (check 22), and counts as nothing found. A `security` precheck
# that found nothing and failed in nothing records that detector's run for the day.
#
# `--apply` records each unrecorded link, writes a health file for a job whose chat is gone
# or did not answer two nudges, mails every other quiet job's chat, and removes the health
# file of an item it no longer lists so. It prints a line for each item as it is done, the
# listed ones it left alone too, and goes on to the next item when one fails. A failure of
# `stalled` itself skips that pass and runs the doctor at once. Then it runs the `ci-red`
# detector, and the `security` one when no run of it today went without a failure. The
# doctor runs once a day,
# and a waiting health file is told to Home. It exits 1 when a line failed. It raises no ask
# on a job item and sets no job item's status. Under the owner's hold it runs no detector.
#
# `--jobs` leaves it at the pass over the jobs, for a run that a GitHub event started: it may
# run beside the scheduled one, and two detectors at once could open the same issue twice.
def "main sweep" [
  --apply
  --check
  --jobs
  --usage: path
  --identity: path = "~/.local/bin/agent-identity"  # The script that prints the agent's identity.
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  if $apply == $check { misuse "Give one of --apply and --check." }
  if $jobs and $check { misuse "--jobs goes with --apply." }
  let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
  if $check {
    let found = try {
      let bot = (load-policy $context.policy).factory.bot
      let filed = health-files $context | select item code
      let actions = sweep-actions (stalled-lines $context $usage) {filed: $filed, now: (date now)}
      let is_acting = $actions | any {|action| $action.do != "none" }
      let now = date now
      if $is_acting or (is-health-waiting $context $bot) or (is-health-due $context $now) {
        true
      } else if (is-held $context) {
        false
      } else if (detect-precheck $context {kind: ci-red, usage: $usage}).found {
        true
      } else if not (is-security-due $context $now) {
        false
      } else {
        let precheck = detect-precheck $context {kind: security, usage: $usage}
        if $precheck.clean { mark-security-run $context $now }
        $precheck.found
      }
    } catch {|problem|
      print --stderr ($problem.msg | one-line)
      true
    }
    exit (if $found { 0 } else { 1 })
  }
  run-command {||
    let bot = (load-policy $context.policy).factory.bot
    let now = date now
    let shown = {|line| print ($line | merge (if $dry_run { {dry_run: true} } else { {} }) | to json --raw) }
    let listed = try { {lines: (stalled-lines $context $usage), error: null} } catch {|problem|
      {lines: [], error: ($problem.msg | one-line)}
    }
    mut failed = 0
    mut printed = 0
    if $listed.error != null {
      do $shown {done: skipped, part: stalled, error: $listed.error}
      $printed = $printed + 1
      if $jobs { $failed = $failed + 1 }
    } else {
      let files = health-files $context
      for action in (sweep-actions $listed.lines {filed: ($files | select item code), now: $now}) {
        let line = try { sweep-action $context $bot $action } catch {|problem|
          {item: $action.item, done: failed, error: ($problem.msg | one-line)}
        }
        if $line.done == "failed" or $line.recorded? == false { $failed = $failed + 1 }
        do $shown $line
        $printed = $printed + 1
      }
      let kept = health-items $listed.lines
      for file in ($files | where {|file| $file.item not-in $kept }) {
        if not $dry_run { rm $file.file }
        do $shown {item: $file.item, done: unfiled, code: $file.code}
        $printed = $printed + 1
      }
    }
    if not $jobs {
      save-text $context $"($context.state)/sweep.json" (sweep-record $context | upsert at (time-text $now) | to json)
    }

    # A failing `stalled` runs the doctor at once, but at most once a day, so its ask comes
    # back no more often than the daily one.
    let first = if $listed.error != null { $"the sweep skipped its pass over the jobs: factory.nu stalled failed: ($listed.error)" }
    let is_forced = $first != null and (is-a-day-since $context stalled_at $now)
    let is_detecting = not (is-held $context)
    let later = if $jobs { [] } else { [
      {part: ci-red, due: $is_detecting}
      {part: security, due: ($is_detecting and (is-security-due $context $now))}
      {part: doctor, due: ($is_forced or (is-health-due $context $now))}
      {part: mail, due: true}
    ] }
    for step in ($later | where due) {
      let line = try {
        match $step.part {
          "doctor" => (check-health $context {usage: $usage, first: $first, now: $now})
          "mail" => (tell-home $context {bot: $bot, usage: $usage, identity: $identity})
          _ => (apply-detect $context {kind: $step.part, usage: $usage, now: $now})
        }
      } catch {|problem| {done: failed, part: $step.part, error: ($problem.msg | one-line)} }
      if $line == null { continue }
      if $line.done == "failed" { $failed = $failed + 1 }
      do $shown $line
      $printed = $printed + 1
    }
    if $printed == 0 { do $shown {done: nothing} }
    if $failed > 0 { exit 1 }
  }
}

# The standing items, `Factory health` and `Factory digest`, that this chat (Home) owns no
# open item for, made here as Planned, so this chat owns them: an item of that title that
# another chat owns does not count. Returns each as {title, number}; the number is null when
# Orca's answer does not give it.
def make-standing [context: record, rows: list<any>]: nothing -> list<any> {
  mut made = []
  for title in $STANDING_TITLES {
    if ($rows | any {|row| $row.title == $title and $row.chat_id == $context.chat }) { continue }
    let result = change-item $context [add "--title" $title "--status" planned]
    $made = $made | append {title: $title, number: ($result | get -o item.number)}
  }
  $made
}

# The number of this chat's `Factory health` item. When it has none open, the standing
# items it lacks are made first, as `--setup` makes them, and every health file is set not
# asked, since an ask raised on a closed item went with it. `facts` is {bot, rows}: the
# bot's open items.
def health-item [context: record, facts: record]: nothing -> int {
  let own = $facts.rows | where {|row| $row.title == $HEALTH_TITLE and $row.chat_id == $context.chat } | get -o 0
  if $own != null { return $own.number }
  let made = make-standing $context $facts.rows | where title == $HEALTH_TITLE | get -o 0.number
  for entry in (read-health $context) { save-health $context $entry.file ($entry.health | upsert asked false) }
  if $context.dry_run { error make {msg: $"A dry run makes no ($HEALTH_TITLE) item, so health stops here."} }
  let number = $made | default (
    list-open-rows $context.orca $facts.bot | where {|row| $row.title == $HEALTH_TITLE and $row.chat_id == $context.chat }
    | get -o 0.number
  )
  if $number == null { error make {msg: $"Orca made no ($HEALTH_TITLE) item."} }
  $number
}

# Plain `health`: with no open ask on the `Factory health` item it settles each file whose
# ask is gone, then raises the ask of the oldest file not yet asked. `facts` is {bot, usage,
# item, identity}.
def health-pass [context: record, facts: record]: nothing -> record {
  let state = parse-state (read-item $context.orca $facts.item)
  if $state.question != null { return {raised: false, reason: "ask open"} }
  for entry in (read-health $context | where {|entry| $entry.health.asked? == true }) {
    let ask = health-ask $state $entry.key
    if $ask == null or $ask.answer == null or $ask.settled {
      save-health $context $entry.file ($entry.health | upsert asked false)
    } else {
      carry-out $context $facts $ask | ignore
      record-fact $context $facts.item settled {key: $entry.key}
    }
  }
  raise-health $context $facts.item
}

# Raises the ask of the oldest health file not yet asked, on the `Factory health` item. A
# file with a code that no ask has is set aside on the way. When the `FACTORY ask` comment
# that names the ask fails, the ask is ended by a status move, so no ask stays open that
# names no file.
def raise-health [context: record, item: int]: nothing -> record {
  let pending = read-health $context | where {|entry| $entry.health.asked? != true }
    | insert written {|entry| try { $entry.health.at | into datetime } catch { date now } } | sort-by written
  for entry in $pending {
    let health = $entry.health
    if ($health.code? | default "") not-in $HEALTH_CODES {
      set-aside $context $item $entry
      continue
    }
    let about = $health.item?
    let form = health-ask-form $health.code $about
    let body_file = $"($context.state)/bodies/health-($entry.key).md"
    save-comment $context $body_file (health-body $health)
    change-item $context [comment $"($item)" "--text-file" $body_file] | ignore
    let options = $form.options | each {|option| ["--option" $option] } | flatten
    change-item $context [set $"($item)" "--status" needs-you "--ask" $form.question ...$options "--recommended" "1"] | ignore
    let unrecorded = try { record-fact $context $item ask {code: $health.code, key: $entry.key, item: $about}; null } catch {|problem|
      $problem.msg
    }
    if $unrecorded != null {
      change-item $context [set $"($item)" "--status" in-progress] | ignore
      error make {msg: $"The ask on item ($item) was ended, since the comment that names it failed: ($unrecorded | one-line)"}
    }
    save-health $context $entry.file ($health | upsert asked true)
    return {raised: true, code: $health.code, item: $about}
  }
  {raised: false, reason: "nothing pending"}
}

# Moves a health file whose code no ask has to `<state>/health/aside/`, out of the queue,
# and says so on the `Factory health` item, once, since the file is no longer there.
def set-aside [context: record, item: int, entry: record] {
  let aside = $"($context.state)/health/aside/($entry.key).json"
  if not $context.dry_run {
    mkdir ($aside | path dirname)
    mv --force $entry.file $aside
  }
  let words = $"The health file ($entry.key).json has no code that an ask is raised for. It was moved to ($aside)."
  change-item $context [comment $"($item)" "--text" $words] | ignore
}

# Whether `stalled` lists a job item for a health file: as `orphaned`, or nudged twice.
def is-health-listed [context: record, usage: any, item: int]: nothing -> bool {
  health-items (item-lines $context (stall-facts $context $usage) $item) | is-not-empty
}

# Takes a job item over and closes it as abandoned, as `close --abandoned` does, on the
# owner's word. `facts` is {bot, item, ground, identity}: the ground the item is cancelled on,
# and the script that prints the agent's identity. Returns the notes.
def cancel-job [context: record, facts: record]: nothing -> list<string> {
  let item = $facts.item
  let job = parse-state (read-item $context.orca $item)
  if $job.chat_id != $context.chat {
    change-item $context [reassign $"($item)" "--to" $"bot:($facts.bot)" "--chat" $context.chat] | ignore
  }
  let notes = abandon-job $context $job $facts.ground
  record-fact $context $item closed {how: abandoned}
  if $job.pr != null { refresh-history $context $item null $facts.identity }
  $notes
}

# `health --cancel`: cancels an open job whose chat is gone, on the owner's word to Home, as
# the `Cancel` answer to an `orphaned` ask does, and settles what the factory's health holds
# about it. A job whose own chat is open is that chat's to cancel, so it is refused; one that
# Home took over, or whose item closed with no `FACTORY closed`, is a cancel left half done, and
# is finished.
def cancel-orphan [context: record, facts: record]: nothing -> record {
  let job = parse-state (read-item $context.orca $facts.item)
  let refuse = {|reason, sentence| stop 6 {cancelled: false, refused: $reason} $"Item ($facts.item) was not cancelled: ($sentence)." }
  if not $job.has_job { do $refuse "no job" "it holds no factory job" }
  if $job.closed and $job.closed_how != null { do $refuse "closed" "it is closed" }
  if $job.chat_id != $context.chat and $job.chat_id in (list-chats $context.orca $facts.bot) {
    do $refuse "chat open" "its chat is open, so pass the words on with forward"
  }
  let ground = $"My owner asked Home to cancel item ($facts.item), whose chat is gone."
  let notes = cancel-job $context ($facts | insert ground $ground)
  settle-health-of $context $facts
  {cancelled: true, item: $facts.item, notes: $notes}
}

# Ends what the factory's health holds about a job cancelled on the owner's word: the files of
# its `orphaned` and `unanswered` asks, and the newest ask on Home's `Factory health` item when
# it is about the job and not settled: an open one is ended, and either is settled with
# `FACTORY settled`, as an answered one is. `facts` is {bot, item}.
def settle-health-of [context: record, facts: record] {
  let keys = [orphaned unanswered] | each {|code| $"($code)-($facts.item)" }
  for key in $keys { remove-file $context $"($context.state)/health/($key).json" }
  let row = list-open-rows $context.orca $facts.bot | where {|row| $row.title == $HEALTH_TITLE and $row.chat_id == $context.chat } | get -o 0
  if $row == null { return }
  let state = parse-state (read-item $context.orca $row.number)
  let ask = health-ask $state null
  if $ask == null or $ask.key not-in $keys or $ask.settled { return }
  if $ask.answer == null and $state.question != null {
    change-item $context [set $"($row.number)" "--status" in-progress] | ignore
  }
  record-fact $context $row.number settled {key: $ask.key}
}

# Does what the owner's answer to a health ask asks for, short of raising the next ask, and
# returns {done, notes}: `done` is `acknowledged`, `moved-on`, `parked`, `cancelled` or
# `asked-again`. The file is set not asked before a job is parked or cancelled, so a run that
# fails there leaves the ask to be raised again. `facts` is {bot, usage, item, identity}.
def carry-out [context: record, facts: record, ask: record]: nothing -> record {
  let file = $"($context.state)/health/($ask.key).json"
  let held = try { open --raw $file | from json } catch { null }
  let is_label = $ask.code != "health" and ($ask.answer.text | str trim) in [Cancel "I will look"]
  let listed = $is_label and $held != null and $ask.about != null and (is-health-listed $context $facts.usage $ask.about)
  match (health-step $ask {filed: ($held != null), listed: $listed}) {
    "again" => {
      if $held != null { save-health $context $file ($held | upsert asked false) }
      {done: asked-again, notes: []}
    }
    "done" => {
      remove-file $context $file
      {done: acknowledged, notes: []}
    }
    "moved-on" => {
      remove-file $context $file
      change-item $context [comment $"($facts.item)" "--text" $"Item ($ask.about) moved on by itself; nothing was done."] | ignore
      {done: moved-on, notes: []}
    }
    "park" => {
      save-health $context $file ($held | upsert asked false)
      change-item $context [comment $"($ask.about)" "--text" "SWEEP parked"] | ignore
      remove-file $context $file
      {done: parked, notes: []}
    }
    _ => {
      save-health $context $file ($held | upsert asked false)
      let notes = cancel-job $context {bot: $facts.bot, item: $ask.about, ground: (cancel-ground $ask.about), identity: $facts.identity}
      remove-file $context $file
      {done: cancelled, notes: $notes}
    }
  }
}

# `health --answered`: carries out the owner's answer to the newest health ask, settles it
# with `FACTORY settled`, then runs plain `health`. An answer that is gone, or that is
# settled already, does nothing.
def health-answered [context: record, facts: record]: nothing -> record {
  let state = parse-state (read-item $context.orca $facts.item)
  let ask = health-ask $state null
  if $ask == null or $ask.answer == null or $ask.settled { return {handled: false} }
  let done = carry-out $context $facts $ask
  record-fact $context $facts.item settled {key: $ask.key}
  {
    handled: true, code: $ask.code, item: $ask.about, answer: ($ask.answer.text | str trim)
    done: $done.done, notes: $done.notes, next: (health-pass $context $facts)
  }
}

# Home's health: `--setup` makes the standing items; plain `health` raises the factory's
# own asks on the `Factory health` item, one at a time; `--answered` carries out the
# owner's answer to one; `--cancel` cancels a job whose chat is gone.
def "main health" [
  --setup
  --answered
  --cancel: int
  --usage: path
  --identity: path = "~/.local/bin/agent-identity"  # The script that prints the agent's identity.
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  if ([$setup $answered ($cancel != null)] | where {|given| $given } | length) > 1 {
    misuse "Give at most one of --setup, --answered and --cancel."
  }
  run-command {||
    let context = open-context {orca: $orca, gh: $gh, state: $state, policy: $policy, dry_run: $dry_run}
    let bot = (load-policy $context.policy).factory.bot
    if not (is-home $context $bot) {
      stop 6 {refused: "not the Home chat"} "health runs in the Home chat only."
    }
    if $cancel != null { return (show $context (cancel-orphan $context {bot: $bot, item: $cancel, identity: $identity})) }
    let rows = list-open-rows $context.orca $bot
    if $setup {
      show $context {made: (make-standing $context $rows | each {|entry| $entry.title })}
      return
    }
    let facts = {bot: $bot, usage: $usage, item: (health-item $context {bot: $bot, rows: $rows}), identity: $identity}
    show $context (if $answered { health-answered $context $facts } else { health-pass $context $facts })
  }
}
