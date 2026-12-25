# What people write on a job's pull request on GitHub, and what the factory answers there.
#
# A comment goes by its ref everywhere: a letter and GitHub's number of it. `v` is what a
# review says as a whole, `r` a comment on a file of the change, and `c` one in the pull
# request's conversation. The refs that a job took up are in its item's comments: `note` for
# the owner's, `surfaced` for everyone else's, and `replied` for those that were answered.

use lib.nu *

# Apps, without `[bot]`, that only report what a pull request's checks show already: coverage,
# previews, sizes, signed agreements and release notes. Any other bot may have found something,
# so what it writes is shown like a person's.
const NOISE_BOTS = [
  codecov codspeed-hq
  vercel netlify cloudflare-pages cloudflare-workers-and-pages render railway-app
  cla-assistant cla-bot google-cla linux-foundation-easycla
  changeset-bot pkg-pr-new stale
]

# The same for services that write from an ordinary account, which GitHub does not call a bot.
const NOISE_ACCOUNTS = [codecov-commenter codecov-io coveralls claassistant googlebot k8s-ci-robot]

# The last line of an agent's text. Text that ends with it is not the owner's words, whatever
# login it is under.
const AGENT_STAMP = '(?i)^[^\w>]*(assisted-by: *[a-z0-9-]+:|generated with \[?claude code)'

# Words of the owner's that ask for nothing: thanks and praise, and what may stand around them.
const PRAISE = 'thanks|thank you|thx|ty|cheers|nice|great|awesome|amazing|perfect|excellent|beautiful|cool|neat|ok|okay|love it|love this|well done|good job|good work|good stuff'
const AROUND_PRAISE = 'many|much|so|a lot|again|very|really|this is|this|looks|work|job|one|and|for this|for that|for the fix|for the change'

# Signs that say something against the work, with no word beside them.
const OBJECTION_SIGNS = '[👎❌⛔🚫😕🤔]'

# A question outside a quote, on any line.
const QUESTION = '(?m)^[^>\n][^\n]*\?([\s)"*_\]]|$)|^\?'

# Words that only repeat what an approving review says already.
const APPROVAL_TALK = '^(lgtm|sgtm|approved?|looks good( to me)?|all good|good to (go|merge)|ship it|merge it|go ahead|go for it|yes|yep|ok|okay|sure|done)$'

# How much of a comment is shown where it is only named: as context in a note, on the item, in
# an ask, and as the quote above an answer.
const CONTEXT_LENGTH = 300
const SURFACED_LENGTH = 500
const LISTED_LENGTH = 160
const QUOTE_LENGTH = 160
const LISTED_OTHERS = 6

# The most that an answer holds.
const REPLY_LENGTH = 4000

# How many of a pull request's reviews and of its comments are read, the newest ones, and how
# many of the comments of one review. GitHub gives no more at once.
const READ_AT_ONCE = 100

# How many answers up a thread its first comment is looked for.
const THREAD_DEPTH = 200

# A path on the machine the worker ran on, which has no place in a public answer: one with a
# drive, one in a home or temporary folder in the form of any system or of Git Bash and WSL,
# one that begins with a variable, and one in the folder that the workers' files go in.
const LOCAL_PATH = '(?ix)
  \b[a-z]:[\\/]
  | (^|[^\w./-]) (/[a-z]|/mnt/[a-z])? /(users|home|tmp)/
  | file://
  | /private/(tmp|var)/ | /var/folders/
  | %\w+%[\\/] | \$\{?home\b | \$env:
  | (^|[^\w.-]) ~[\\/]
  | \.scratch[\\/] | \bappdata[\\/] | \\users\\
'

# The settings of `pr_feedback` under which a job's pull request is read. One that the owner's
# own login opened shows no difference between what the factory and the owner write.
export def follows-feedback [state: record, policy: record]: nothing -> bool {
  $policy.pr_feedback? == "on" and not $policy.excluded and not $state.closed and $state.pr != null and $state.author != $state.login
}

# Everything written on a pull request, oldest first: `feedback-records` of what GitHub holds.
export def read-feedback [gh: string, repo: string, number: int]: nothing -> list<any> {
  let names = $repo | parse "{owner}/{name}" | first
  let common = 'id fullDatabaseId body isMinimized author { __typename login }'
  let query = (
    'query($owner: String!, $name: String!, $number: Int!) { repository(owner: $owner, name: $name) { '
    + 'pullRequest(number: $number) { url '
    + $"reviews\(last: ($READ_AT_ONCE)\) { totalCount nodes { " + $common
    + $" state submittedAt comments\(first: ($READ_AT_ONCE)\) { totalCount nodes { "
    + $common + ' createdAt path line originalLine originalCommit { oid } replyTo { fullDatabaseId } } } } } '
    + $"comments\(last: ($READ_AT_ONCE)\) { totalCount nodes { " + $common + ' createdAt } } } } }'
  )
  let answer = gh-output $gh [
    api graphql "-f" $"owner=($names.owner)" "-f" $"name=($names.name)" "-F" $"number=($number)" "-f" $"query=($query)"
  ] | from json
  let records = feedback-records $answer
  let unread = unread-text $answer
  if $unread != null { print --stderr $unread }
  $records
}

# What that answer leaves out for its length, or null.
export def unread-text [answer: any]: nothing -> any {
  let page = $answer.data.repository.pullRequest
  let lists = [
    {list: $page.reviews, name: "newest", what: "reviews"}
    {list: $page.comments, name: "newest", what: "comments"}
    ...($page.reviews.nodes | each {|review| {list: $review.comments, name: "first", what: "comments of one review"} })
  ]
  let cut_off = $lists | where {|entry| ($entry.list.totalCount? | default 0) > ($entry.list.nodes | length) }
    | each {|entry| $"the ($entry.name) ($entry.list.nodes | length) of ($entry.list.totalCount) ($entry.what)" }
  if $cut_off != [] { $"Only a part of the pull request was read: ($cut_off | str join ', ')." }
}

# That answer as [{ref, id, login, is_bot, is_stamped, state, path, line, body, at, root, url}],
# oldest first. `id` is what GitHub's GraphQL calls the comment, `state` the review's for a `v`
# and null for the others, `line` the line a comment is on in words, and `root` the ref of the
# comment that begins its thread, itself for the first. `is_stamped` tells that an agent wrote
# it: its text says so, or that of the review it came with. What GitHub hides, and a review
# that is not submitted yet, are left out.
export def feedback-records [answer: any]: nothing -> list<any> {
  let page = $answer.data?.repository?.pullRequest? | require-fields "the pull request's comments" [url reviews comments]
  let reviews = $page.reviews.nodes | require-each-fields "a review" [id fullDatabaseId body author state submittedAt comments]
    | where state != "PENDING"
  mut records = []
  for review in $reviews {
    $records = $records | append (comment-record $review v {
      state: $review.state, at: $review.submittedAt, url: $"($page.url)#pullrequestreview-($review.fullDatabaseId)"
    })
    for comment in ($review.comments.nodes | require-each-fields "a review comment" [id fullDatabaseId body author createdAt path]) {
      $records = $records | append (comment-record $comment r {
        path: $comment.path
        line: (line-words $comment)
        is_stamped: ((is-stamped $comment.body) or (is-stamped $review.body))
        at: $comment.createdAt
        parent: (if $comment.replyTo? != null { $"r($comment.replyTo.fullDatabaseId)" })
        url: $"($page.url)#discussion_r($comment.fullDatabaseId)"
      })
    }
  }
  for comment in ($page.comments.nodes | require-each-fields "a comment" [id fullDatabaseId body author createdAt]) {
    $records = $records | append (comment-record $comment c {
      at: $comment.createdAt, url: $"($page.url)#issuecomment-($comment.fullDatabaseId)"
    })
  }
  let parents = $records | where parent != null | reduce --fold {} {|record, parents| $parents | upsert $record.ref $record.parent }
  $records | each {|record| $record | insert root (thread-root $record.ref $parents) }
  | where not is_hidden | reject parent is_hidden | sort-by at
}

def comment-record [node: record, letter: string, fields: record]: nothing -> record {
  let login = $node.author?.login? | default "a deleted account"
  {
    ref: $"($letter)($node.fullDatabaseId)"
    id: $node.id
    login: $login
    is_bot: ($node.author?.__typename? == "Bot")
    is_stamped: (is-stamped $node.body)
    state: null
    path: null
    line: null
    body: ($node.body | default "" | str replace --all --regex '(?s)<!--.*?-->' "" | str replace --all "\r\n" "\n" | str trim)
    is_hidden: ($node.isMinimized? | default false)
    parent: null
  } | merge $fields | update at { into datetime }
}

# Whether a text ends with the line that names the agent which wrote it.
def is-stamped [body: any]: nothing -> bool {
  let ending = $body | default "" | lines | str trim | where $it != "" | last
  $ending != null and $ending =~ $AGENT_STAMP
}

def line-words [comment: record]: nothing -> any {
  if $comment.line? != null { return $"line ($comment.line)" }
  if $comment.originalLine? == null { return null }
  let sha = $comment.originalCommit?.oid?
  let commit = if $sha != null { $sha | str substring 0..6 } else { "an earlier commit" }
  $"line ($comment.originalLine) as of ($commit)"
}

def thread-root [ref: string, parents: record]: nothing -> string {
  mut root = $ref
  for _ in 1..$THREAD_DEPTH {
    let parent = $parents | get -o $root
    if $parent == null { break }
    $root = $parent
  }
  $root
}

# The refs that these records of an item name: its `notes`, `surfaced` or `replied`.
export def refs-of [entries: list<any>]: nothing -> list<string> {
  $entries | get -o refs | each {|refs| list-field $refs } | flatten
}

# Whether a comment is the owner's own words: under the owner's login, and not by an agent.
def is-owners [comment: record, login: string]: nothing -> bool {
  not $comment.is_bot and not $comment.is_stamped and ($comment.login | lowercase) == ($login | lowercase)
}

# Whether the factory itself wrote a comment, as the app that opened the job.
def is-by-factory [comment: record, author: string]: nothing -> bool {
  $comment.is_bot and (account-name $comment.login) == (account-name $author)
}

# What stands before a comment where people read it, or null: in its thread, or for one that
# is on no file the comment or review before it.
def comment-before [comment: record, comments: list<any>]: nothing -> any {
  let earlier = $comments | take until {|other| $other.ref == $comment.ref }
  if $comment.root != $comment.ref { return ($earlier | where root == $comment.root | last) }
  if $comment.path == null { $earlier | where path == null and body != "" | last }
}

# Whether a comment of the owner's asks for nothing. Under someone's question none does, since
# "Great" there may say yes to it.
def is-small-talk [comment: record, comments: list<any>, login: string]: nothing -> bool {
  let is_approving = $comment.state == "APPROVED"
  let before = comment-before $comment $comments
  let is_answer = $before != null and not (is-owners $before $login) and $before.body =~ $QUESTION
  if $is_answer and not $is_approving or $comment.body =~ $QUESTION or $comment.body =~ $OBJECTION_SIGNS { return false }
  let phrases = $comment.body | lowercase | str replace --all --regex '(^|\s)\+1\b' '${1}ok'
    | str replace --all --regex '[^\p{L}\p{N}\s.,;!:-]' "" | split row --regex '[.,;!:\n-]+' | str trim | where $it != ""
  $phrases | all {|phrase| $phrase =~ $APPROVAL_TALK and $is_approving or (is-praise $phrase) }
}

# Whether a phrase is made of nothing but thanks and praise.
def is-praise [phrase: string]: nothing -> bool {
  let words = $"\(?:($PRAISE)|($AROUND_PRAISE)\)"
  $phrase =~ $"^($words)\(?:\\s+($words)\)*$" and $phrase =~ $"\\b\(?:($PRAISE)\)\\b"
}

# An account's bare name: `x` for `x[bot]` and for the `app/x` of an app.
def account-name [login: string]: nothing -> string { $login | lowercase | str replace --regex '^(app/)?(.*?)(\[bot\])?$' '${2}' }

# What was written on the pull request that the job has not taken up yet, as {owner, others}.
# Only the owner's own words can start work; a comment that an agent wrote under the owner's
# login is one of the others, and so is a bot's. What the factory itself wrote is neither.
export def new-feedback [state: record, comments: list<any>]: nothing -> record {
  let taken = refs-of ($state.notes ++ $state.surfaced ++ $state.replied)
  let open = $comments | where {|comment|
    let noise = if $comment.is_bot { $NOISE_BOTS } else { $NOISE_ACCOUNTS }
    $comment.body != "" and $comment.ref not-in $taken and (account-name $comment.login) not-in $noise and not (is-by-factory $comment $state.author)
  }
  {
    owner: ($open | where {|comment| (is-owners $comment $state.login) and not (is-small-talk $comment $comments $state.login) })
    others: ($open | where {|comment| not (is-owners $comment $state.login) })
  }
}

# Whether anything under the owner's login waits to be taken up, an agent's words included.
# Nothing is merged before the owner was shown those.
export def has-owner-news [state: record, comments: list<any>]: nothing -> bool {
  let fresh = new-feedback $state $comments
  $fresh.owner != [] or ($fresh.others | any {|comment| ($comment.login | lowercase) == ($state.login | lowercase) })
}

def cut [count: int]: string -> string {
  let text = $in | str trim | str replace --all --regex '\s+' ' '
  if ($text | str length --grapheme-clusters) <= $count { return $text }
  $"($text | str substring --grapheme-clusters 0..<($count - 1) | str trim)…"
}

def quoted []: string -> string { lines | each {|line| $"> ($line)" | str trim --right } | str join "\n" }

# The owner's new comments as the words of one note. Each stands under its ref, with the comment
# that begins its thread and the one it follows as context.
export def feedback-note [owned: list<any>, comments: list<any>, login: string]: nothing -> string {
  let blocks = $owned | each {|comment|
    let where_words = [
      (if $comment.path != null { $"on `($comment.path)`(if $comment.line != null { $', ($comment.line)' })" })
      (match $comment.state {
        "CHANGES_REQUESTED" => "in a review that asks for changes"
        "APPROVED" => "in a review that approves, before these words"
        null => null
        _ => "in a review"
      })
    ] | compact | append $"\(($comment.url)\)" | str join " "
    let thread = if $comment.root == $comment.ref { [] } else {
      $comments | where root == $comment.root and ref != $comment.ref and at <= $comment.at
    }
    let context = [($thread | get -o 0) ($thread | last)] | compact | uniq-by ref | each {|earlier|
      let writer = if (is-owners $earlier $login) { "your owner" } else { $"(writer-name $earlier $login), who is not your owner" }
      $"Before it, by ($writer): \"($earlier.body | cut $CONTEXT_LENGTH)\""
    }
    [$"[($comment.ref)] ($where_words)" ...$context ($comment.body | quoted)] | str join "\n"
  }
  ["On the pull request your owner wrote what is quoted here, each comment under its ref." ...$blocks] | str join "\n\n"
}

# Who wrote a comment that is not the owner's, in words. One under the owner's login is an agent's.
def writer-name [comment: record, login: string]: nothing -> string {
  let kind = if $comment.is_bot {
    " (a bot)"
  } else if ($comment.login | lowercase) == ($login | lowercase) {
    " (an agent under that login)"
  }
  $"($comment.login)($kind)"
}

# What the job's item shows of other people's new comments.
export def surfaced-text [others: list<any>, login: string]: nothing -> string {
  let blocks = $others | each {|comment|
    let file = if $comment.path != null { $" on ($comment.path)" }
    $"(writer-name $comment $login)($file): ($comment.body | cut $SURFACED_LENGTH)\n($comment.url)"
  }
  ["Written by others on the pull request. No worker acts on it unless you say so here:" ...$blocks] | str join "\n\n"
}

# The part of a merge ask that lists what others wrote and nobody answered, or null.
export def others-text [state: record, comments: list<any>]: nothing -> any {
  let answered = refs-of $state.replied
  let shown = refs-of $state.surfaced
  let left = $comments | where {|comment| $comment.ref in $shown and $comment.ref not-in $answered }
  if $left == [] { return null }
  let lines = $left | last $LISTED_OTHERS | each {|comment| $"- (writer-name $comment $state.login): ($comment.body | cut $LISTED_LENGTH) ($comment.url)" }
  let earlier = ($left | length) - ($lines | length)
  let more = if $earlier > 0 { [$"- and ($earlier) earlier"] } else { [] }
  ["Written by others on the pull request, and not acted on:" ...$lines ...$more] | str join "\n"
}

# The answers that can be posted now, each {ref, text}. An answer the worker wrote comes
# first; without one, a comment of the owner's gets a plain sentence once the work is done.
# `reports` is the implementer's reports that count, in order, each {order, outcome, class,
# head, replies}, with `replies` from `replies-of`.
export def due-replies [state: record, reports: list<any>]: nothing -> list<any> {
  let answered = refs-of $state.replied
  let sent = $state.dispatches | where role == "implement" and retry_of == "none" | get order
    | append ($state.followups | where to == "implement" and kind == "owner" | get order)
  let owned = $state.notes | each {|note|
    let sent_at = $sent | where $it > $note.order | sort | get -o 0
    let later = if $sent_at == null { [] } else { $reports | where order > $sent_at }
    let done = $later | where {|report| $report.outcome == "done" and $report.class !~ '^RECLASSIFY' } | last
    let before = $reports | where order < ($sent_at | default 0) | last
    list-field $note.refs? | where $it not-in $answered | each {|ref|
      let own = own-reply $later $ref
      if $own != null { {ref: $ref, text: $own} } else if $done != null {
        let is_pushed = $done.head? != null and $done.head != $before.head?
        {ref: $ref, text: (if $is_pushed {
          $"Pushed in ($done.head), with no separate answer to this comment."
        } else {
          "Nothing was changed for this comment, and the worker left no reason."
        })}
      }
    } | compact
  } | flatten
  let others = refs-of $state.surfaced | where $it not-in $answered | each {|ref|
    let own = own-reply $reports $ref
    if $own != null { {ref: $ref, text: $own} }
  } | compact
  $owned ++ $others
}

# The worker's newest answer to a comment, or null. One that names a path of its machine is
# none, since the answer is read on GitHub.
def own-reply [reports: list<any>, ref: string]: nothing -> any {
  let text = $reports | each {|report| $report.replies | where ref == $ref | get text } | flatten | last
  if $text != null and $text !~ $LOCAL_PATH { $text }
}

# A text whose `@name`s call nobody. Those in code are left, since GitHub links none there.
def without-mentions []: string -> string {
  let parts = $in | split row "`"
  let is_paired = ($parts | length) mod 2 == 1
  $parts | enumerate | each {|part|
    if $is_paired and $part.index mod 2 == 1 { $part.item } else {
      $part.item | str replace --all --regex '(^|\W)@(\w)' "${1}@\u{200b}${2}"
    }
  } | str join "`"
}

# Where an answer is posted and with what text, as {endpoint, words, body}: in the thread of a
# comment on a file, and for any other in the conversation, under a quote that shows what it
# answers. `target` is {repo, number, mark}: the pull request, and the line that ends the
# answer or "". `words` is the body without that line.
export def reply-post [comment: record, text: string, target: record]: nothing -> record {
  let is_threaded = $comment.ref starts-with "r"
  let quote = if not $is_threaded {
    let start = $comment.body | str replace --all --regex '`{3,}\w*' "" | cut $QUOTE_LENGTH | str replace --all "@" "@\u{200b}"
    $"> ($start)\n> — [comment]\(($comment.url)\)"
  }
  let answer = if ($text | str length --grapheme-clusters) <= $REPLY_LENGTH { $text } else {
    $"($text | str substring --grapheme-clusters 0..<$REPLY_LENGTH)…"
  }
  let words = [$quote ($answer | without-mentions)] | compact | str join "\n\n"
  let endpoint = if $is_threaded {
    $"repos/($target.repo)/pulls/($target.number)/comments/($comment.root | str substring 1..)/replies"
  } else {
    $"repos/($target.repo)/issues/($target.number)/comments"
  }
  {endpoint: $endpoint, words: $words, body: (if $target.mark == "" { $words } else { $"($words)\n\n($target.mark)" })}
}

# Whether the factory posted these words under a comment already, though no record says so.
export def is-posted [words: string, comment: record, comments: list<any>, author: string]: nothing -> bool {
  $comments | any {|other|
    let is_under = $comment.path == null or $other.root == $comment.root
    $is_under and $other.at > $comment.at and (is-by-factory $other $author) and ($other.body starts-with ($words | str trim))
  }
}

# The arguments for `gh` that mark comments as seen, with an 👀 on each.
export def seen-command [comments: list<any>]: nothing -> list<string> {
  let marks = $comments | enumerate | each {|entry|
    $"m($entry.index): addReaction\(input: {subjectId: ($entry.item.id | to json), content: EYES}\) { clientMutationId }"
  }
  [api graphql "-f" $"query=mutation { ($marks | str join ' ') }"]
}
