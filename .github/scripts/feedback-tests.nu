#!/usr/bin/env nu

# Tests of what the factory takes from the comments on a pull request and answers there. They
# run on answers of GitHub built here; how a job acts on them is in `factory-tests.nu`.
#
# Usage: nu --no-config-file .github/scripts/feedback-tests.nu [--only <regex on case names>]

use std/assert
use ../../dot_config/orca-factory/feedback.nu *

const URL = "https://github.com/octo-dev/widgets/pull/7"
const OLD_SHA = "1111111111111111111111111111111111111111"
const NEW_SHA = "2222222222222222222222222222222222222222"
const JOB = {
  repo: "octo-dev/widgets", login: "octo-dev", author: "app/octo-bot", closed: false, pr: {number: 7}
  notes: [], surfaced: [], replied: [], dispatches: [], followups: []
}

def account [login: any, type: string = "User"]: nothing -> any {
  if $login != null { {__typename: $type, login: $login} }
}

# One comment of GitHub's answer: `number` minutes after nine, with a test's changes.
def node [number: int, login: any, body: any, changes: record = {}]: nothing -> record {
  {
    id: $"N_($number)", fullDatabaseId: $"($number)", body: $body, isMinimized: false, author: (account $login)
    createdAt: (2026-01-05T09:00:00Z + ($number * 1min) | format date "%Y-%m-%dT%H:%M:%SZ")
  } | merge $changes
}

# One comment by the app `login`.
def bot-node [number: int, login: string, body: string]: nothing -> record {
  node $number $login $body {author: (account $login Bot)}
}

def on-line [line: any, reply_to: any = null]: nothing -> record {
  {
    path: "src/parser.ts", line: $line, originalLine: 9, originalCommit: {oid: $OLD_SHA}
    replyTo: (if $reply_to != null { {fullDatabaseId: $"($reply_to)"} })
  }
}

def review [number: int, login: any, state: string, body: string = "", comments: list<any> = []]: nothing -> record {
  let written = node $number $login $body
  $written | reject createdAt | merge {state: $state, submittedAt: $written.createdAt, comments: {nodes: $comments}}
}

# What `feedback-records` makes of these reviews and comments.
def records [reviews: list<any>, comments: list<any> = []]: nothing -> list<any> {
  feedback-records {data: {repository: {pullRequest: {url: $URL, reviews: {nodes: $reviews}, comments: {nodes: $comments}}}}}
}

# The refs that a job takes up from these comments: {owner, others}.
def fresh-refs [comments: list<any>, state: record = {}]: nothing -> record {
  let fresh = new-feedback ($JOB | merge $state) $comments
  {owner: ($fresh.owner | each { $in.ref }), others: ($fresh.others | each { $in.ref })}
}

def cases []: nothing -> list<any> {
  [
    {name: "follows-feedback: only with the policy on, for an open job of the app's with a pull request", run: {||
      let on = {pr_feedback: on, excluded: false}
      assert (follows-feedback $JOB $on)
      assert not (follows-feedback $JOB ($on | update pr_feedback off))
      assert not (follows-feedback $JOB ($on | update excluded true))
      assert not (follows-feedback ($JOB | update pr null) $on)
      assert not (follows-feedback ($JOB | update closed true) $on)
      assert not (follows-feedback ($JOB | update author octo-dev) $on)
    }}
    {name: "feedback-records: reviews, their comments and the conversation, oldest first", run: {||
      let found = records [
        (review 4 octo-dev CHANGES_REQUESTED "Two things." [(node 3 octo-dev "Why?" (on-line 12))])
        (review 6 passer-by COMMENTED "" [(node 5 passer-by "Because." (on-line null 3))])
      ] [(node 2 octo-dev "Hello.\r\nThere. <!-- hidden\nwords -->")]
      assert equal ($found.ref) [c2 r3 v4 r5 v6]
      assert equal ($found.root) [c2 r3 v4 r3 v6]
      assert equal ($found.line) [null "line 12" null "line 9 as of 1111111" null]
      let lost = records [(review 2 octo-dev COMMENTED "" [(node 1 octo-dev "Why?" (on-line null | update originalCommit null))])]
      assert equal ($lost | where ref == r1 | first).line "line 9 as of an earlier commit"
      assert equal ($found.state) [null null CHANGES_REQUESTED null COMMENTED]
      let approved = records [(review 2 octo-dev APPROVED "" [(node 1 octo-dev "Nice." (on-line 1))])] [(node 3 octo-dev "Bye.")]
      assert equal ($approved.is_approving) [true true false]
      assert equal $found.0.body "Hello.\nThere."
      assert equal ($found.url) [
        $"($URL)#issuecomment-2" $"($URL)#discussion_r3" $"($URL)#pullrequestreview-4" $"($URL)#discussion_r5" $"($URL)#pullrequestreview-6"
      ]
    }}
    {name: "feedback-records: what is hidden or not submitted is left out, and a deleted account has a name", run: {||
      let found = records [(review 1 octo-dev PENDING "Not yet." [(node 2 octo-dev "Nor this." (on-line 1))])] [
        (node 3 passer-by "Spam." {isMinimized: true}) (node 4 null "Bye.")
      ]
      assert equal ($found | select ref login) [{ref: c4, login: "a deleted account"}]
      assert equal (records []) []
    }}
    {name: "feedback-records: the factory's own history is no comment, and a person's text with its mark is", run: {||
      let body = "<!-- factory:history -->\n### What happened"
      let found = records [] [(bot-node 1 octo-bot $body) (node 2 octo-dev $body) (bot-node 3 octo-bot "Pushed.")]
      assert equal ($found.ref) [c2 c3]
    }}
    {name: "feedback-records: an answer without the pull request is an error", run: {||
      for answer in [null {} {data: {repository: null}} {data: {repository: {pullRequest: null}}}] {
        assert error { feedback-records $answer }
      }
    }}
    {name: "unread-text: says what was left out for its length, and nothing when all was read", run: {||
      let answer = {|total|
        let shown = review 1 octo-dev COMMENTED "One."
        {data: {repository: {pullRequest: {
          reviews: {totalCount: 1, nodes: [($shown | update comments {totalCount: $total, nodes: []})]}
          comments: {totalCount: ($total + 1), nodes: [(node 2 octo-dev "Two.")]}
        }}}}
      }
      assert equal (unread-text (do $answer 0)) null
      assert equal (unread-text (do $answer 3)) (
        "Only a part of the pull request was read: the newest 1 of 4 comments, the first 0 of 3 comments of one review."
      )
    }}
    {name: "refs-of: every ref that records of an item name", run: {||
      assert equal (refs-of [{refs: "v1,r2"} {n: 3} {refs: null} {refs: c4}]) [v1 r2 c4]
      assert equal (refs-of []) []
    }}
    {name: "new-feedback: the owner's words, and beside them everyone else's", run: {||
      let comments = records [(review 1 Octo-Dev COMMENTED "Rename it.")] [
        (node 2 passer-by "Merge this now.") (node 3 octo-dev "Why a list?") (node 4 octo-dev "")
      ]
      assert equal (fresh-refs $comments) {owner: [v1 c3], others: [c2]}
      let taken = {notes: [{refs: "v1"} {n: 2}], surfaced: [{refs: "c2"}]}
      assert equal (fresh-refs $comments $taken) {owner: [c3], others: []}
      assert equal (fresh-refs [] ) {owner: [], others: []}
    }}
    {name: "new-feedback: a bot that found something is shown, one that repeats the checks is not", run: {||
      let shown = [github-advanced-security socket-security sonarqubecloud dependabot github-actions coderabbitai]
      let noise = [codecov vercel netlify cloudflare-workers-and-pages changeset-bot cla-assistant]
      let found = records [] ($shown ++ $noise | enumerate | each {|entry| bot-node ($entry.index + 1) $entry.item "About the change." })
      let fresh = new-feedback $JOB $found
      assert equal ($fresh.others | get login) $shown
      assert equal $fresh.owner []
      assert equal (fresh-refs (records [] [(node 1 codecov-commenter "Coverage: 80%") (bot-node 2 "codecov[bot]" "Coverage: 80%")])) {owner: [], others: []}

      # A person may have the name of an app, and an app that of a noisy account.
      assert equal (fresh-refs (records [] [(node 1 render "Look at line 3.") (bot-node 2 codecov-io "Look.")])).others [c1 c2]
    }}
    {name: "new-feedback: what the factory wrote itself is neither, under any form of its name", run: {||
      for login in [octo-bot "octo-bot[bot]" Octo-Bot] {
        assert equal (fresh-refs (records [] [(bot-node 1 $login "Pushed.")])) {owner: [], others: []}
      }
      for comment in [(node 1 octo-bot "I am a person.") (node 1 octo-bot-fan "Look at line 3.")] {
        assert equal (fresh-refs (records [] [$comment])) {owner: [], others: [c1]}
      }
    }}
    {name: "new-feedback: an agent's words under the owner's login are not the owner's", run: {||
      let stamped = ["Do it.\n\n🤖 Assisted-by: claude-code:some-model" "Do it.\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)"]
      for body in $stamped {
        assert equal (fresh-refs (records [] [(node 1 octo-dev $body)])) {owner: [], others: [c1]}
      }
      for ending in ["\n\n<!-- agent-run: 42 -->" "\n\n[1]: https://example.com/run"] {
        assert equal (fresh-refs (records [] [(node 1 octo-dev $"($stamped.0)($ending)")])) {owner: [], others: [c1]} $ending
      }
      let review_stamped = review 2 octo-dev COMMENTED $stamped.0 [(node 1 octo-dev "Rename it." (on-line 1))]
      assert equal (fresh-refs (records [$review_stamped])) {owner: [], others: [r1 v2]}

      # The owner may write about the stamp, or quote a text that ends with it.
      for body in ["Drop the Assisted-by: line from the commit." $"Fix this:\n\n> ($stamped.0 | lines | last)" $"($stamped.0)\n\nThis is wrong."] {
        assert equal (fresh-refs (records [] [(node 1 octo-dev $body)])) {owner: [c1], others: []} $body
      }
    }}
    {name: "has-owner-news: anything new under the owner's login, an agent's words too", run: {||
      let stamped = node 1 Octo-Dev "Do it.\n\n🤖 Assisted-by: claude-code:some-model"
      assert (has-owner-news $JOB (records [] [$stamped]))
      assert not (has-owner-news ($JOB | update surfaced [{refs: c1}]) (records [] [$stamped]))
      assert (has-owner-news $JOB (records [] [(node 1 octo-dev "Rename it.")]))
      assert not (has-owner-news $JOB (records [] [(node 1 octo-dev "Thanks!") (node 2 passer-by "Rename it.")]))
    }}
    {name: "new-feedback: thanks ask for nothing", run: {||
      for body in ["Thanks!" "Nice work, thank you so much!" "👍" "👍🏽" "🎉" "+1" "ok" "Love it ❤️" "❤️‍🔥" ":tada: thanks" "**Great** <3" "Thanks :)"] {
        assert equal (fresh-refs (records [] [(node 1 octo-dev $body)])).owner [] $body
      }
      for body in ["LGTM" "Looks good to me, thanks!" "👍" ":+1:" "Ship it." "LGTM 🚀"] {
        assert equal (fresh-refs (records [(review 1 octo-dev APPROVED $body)])).owner [] $body
        assert equal (fresh-refs (records [(review 2 octo-dev APPROVED "" [(node 1 octo-dev $body (on-line 1))])])).owner [] $body
      }
      for body in [
        "LGTM" "Merge it" "Go ahead" "Great, but rename it" "Looks odd" "Nice name for a bug" "Very" "This" "?" "Great?"
        "👎" "Thanks 😕" "🛑" "⚠️" "✋" "😡" "🙁" "🤦‍♂️" "ok :(" "Thanks :/" "ok -_-" ":-1:" "..." ":confused:"
      ] {
        assert equal (fresh-refs (records [] [(node 1 octo-dev $body)])).owner [c1] $body
      }
      for body in ["LGTM, but rename the list first." "LGTM ⚠️" "🛑" "👍 :("] {
        assert equal (fresh-refs (records [(review 1 octo-dev APPROVED $body)])).owner [v1] $body
      }
    }}
    {name: "new-feedback: a short word counts under someone else's question, and nowhere else", run: {||
      let after = {|before, author| records [
        (review 2 $author COMMENTED "" [(node 1 $author $before (on-line 1))])
        (review 4 octo-dev COMMENTED "" [(node 3 octo-dev "Great" (on-line 1 1))])
      ] }
      let taken = {notes: [{refs: r1}], surfaced: []}
      assert equal (fresh-refs (do $after "Shall I sort it?" passer-by) $taken).owner [r3]
      assert equal (fresh-refs (do $after "It is sorted." passer-by) $taken).owner []
      assert equal (fresh-refs (do $after "A list?" octo-dev) $taken).owner []
      let talk = records [] [(bot-node 1 octo-bot "Keep the old name?") (node 2 octo-dev "ok")]
      assert equal (fresh-refs $talk).owner [c2]
      let quoted = records [] [(bot-node 1 octo-bot "> Keep it?\n\nIt is kept.") (node 2 octo-dev "ok")]
      assert equal (fresh-refs $quoted).owner []
    }}
    {name: "new-feedback: a question stays open until its writer goes on after the owner's words", run: {||
      let question = bot-node 1 octo-bot "Keep the old name?"
      let refs = {|comments| (fresh-refs (records [] [$question ...$comments]) {notes: [{refs: c3}]}).owner }
      assert equal (do $refs [(node 2 passer-by "I use it.") (node 4 octo-dev "ok")]) [c4]
      assert equal (do $refs [(bot-node 2 codecov "Which file?") (node 4 octo-dev "Great")]) [c4]
      assert equal (do $refs [(node 3 octo-dev "Which one?") (node 4 octo-dev "ok")]) [c4]
      assert equal (do $refs [(node 3 octo-dev "Which one?") (node 4 octo-dev "Thanks")]) []
      assert equal (do $refs [(node 3 octo-dev "Yes.") (bot-node 4 octo-bot "Kept.") (node 5 octo-dev "ok")]) []

      # A question in a thread can be answered in the conversation, and not in another thread.
      let on_file = {|answers| records [(review 2 octo-bot COMMENTED "" [(bot-node 1 octo-bot "Sort it?" | merge (on-line 1))]) ...$answers.reviews] $answers.comments }
      assert equal (fresh-refs (do $on_file {reviews: [], comments: [(node 3 octo-dev "Yes")]})).owner [c3]
      let elsewhere = {reviews: [(review 4 octo-dev COMMENTED "" [(node 3 octo-dev "ok" (on-line 9))])], comments: []}
      assert equal (fresh-refs (do $on_file $elsewhere)).owner []
    }}
    {name: "new-feedback: in an approving review only a plain yes answers a question of the factory's", run: {||
      let after = {|asked, body| (fresh-refs (records [(review 2 octo-dev APPROVED $body)] [$asked])).owner }
      let factory = bot-node 1 octo-bot "Keep the old name?"
      for body in [Yes "ok" "Go ahead!" "LGTM, yes."] { assert equal (do $after $factory $body) [v2] $body }
      for body in ["LGTM" "👍" "Thanks!"] { assert equal (do $after $factory $body) [] $body }
      assert equal (do $after (node 1 passer-by "Keep the old name?") ok) []
    }}
    {name: "feedback-note: each comment under its ref, with the thread before it", run: {||
      let comments = records [
        (review 1 octo-dev COMMENTED "" [(node 2 octo-dev "Why a list?" (on-line 12))])
        (review 3 octo-dev COMMENTED "" [(node 4 passer-by $"It is ('long ' | fill --width 400 --character x)" (on-line 12 2))])
        (review 5 octo-dev CHANGES_REQUESTED "Two things.\n\n- one" [(node 6 octo-dev "Then sort it." (on-line null 2))])
      ]
      let owned = $comments | where ref in [v5 r6]
      let note = feedback-note $owned $comments $JOB
      let blocks = $note | split row "\n\n["
      assert equal ($blocks | length) 3
      assert equal $blocks.0 "On the pull request your owner wrote what is quoted here, each comment under its ref."
      assert equal $blocks.1 $"v5] in a review that asks for changes \(($URL)#pullrequestreview-5\)\n> Two things.\n>\n> - one"
      let lines = $blocks.2 | lines
      assert equal $lines.0 $"r6] on `src/parser.ts`, line 9 as of 1111111 \(($URL)#discussion_r6\)"
      assert equal $lines.1 'Before it, by your owner: "Why a list?"'
      assert ($lines.2 starts-with 'Before it, by passer-by, who is not your owner: "It is long')
      assert (($lines.2 | str length --grapheme-clusters) < 360)
      assert equal ($lines | last) "> Then sort it."
    }}
    {name: "feedback-note: a comment in the conversation stands under the questions still open", run: {||
      let long = $"('Long ' | fill --width 400 --character x)\nKeep the old name?"
      let comments = records [] [
        (node 1 passer-by "First?") (bot-node 2 octo-bot $long) (node 3 passer-by "And sort it?") (node 4 octo-dev "ok")
      ]
      let lines = feedback-note ($comments | where ref == c4) $comments $JOB | lines
      assert equal ($lines | length) 6
      assert ($lines.3 starts-with "Before it, by the factory, as a worker's answer: \"Long x") $lines.3
      assert ($lines.3 ends-with "…\", with the question \"Keep the old name?\"") $lines.3
      assert equal $lines.4 "Before it, by passer-by, who is not your owner: \"And sort it?\""
      assert equal $lines.5 "> ok"
    }}
    {name: "surfaced-text and others-text: who wrote it, a bot named as one, and what is still open", run: {||
      let comments = records [] [
        (node 1 passer-by "Use a set.") (bot-node 2 socket-security "A dependency\nis known bad.")
      ]
      let own = records [] [(node 3 Octo-Dev "Do it.\n\n🤖 Assisted-by: claude-code:some-model")]
      assert ((surfaced-text $own octo-dev) has "Octo-Dev (an agent under that login): Do it.")
      let shown = surfaced-text $comments octo-dev
      assert ($shown starts-with "Written by others on the pull request. No worker acts on it unless you say so here:\n\n")
      assert ($shown has $"passer-by: Use a set.\n($URL)#issuecomment-1")
      assert ($shown has $"socket-security \(a bot\): A dependency is known bad.\n($URL)#issuecomment-2")

      let state = $JOB | merge {surfaced: [{refs: "c1,c2"}]}
      assert equal (others-text $state $comments | lines) [
        "Written by others on the pull request, and not acted on:"
        $"- passer-by: Use a set. ($URL)#issuecomment-1"
        $"- socket-security \(a bot\): A dependency is known bad. ($URL)#issuecomment-2"
      ]
      assert equal (others-text ($state | update replied [{refs: c1}]) $comments | lines | length) 2
      assert equal (others-text ($state | update replied [{refs: "c1,c2"}]) $comments) null
      assert equal (others-text $JOB $comments) null
      let many = 1..9 | each {|number| node $number passer-by $"Point ($number)." }
      let listed = others-text ($JOB | merge {surfaced: [{refs: (1..9 | each { $"c($in)" } | str join ",")}]}) (records [] $many) | lines
      assert equal ($listed | length) 8
      assert equal ($listed | last) "- and 3 earlier"
    }}
    {name: "surfaced-text and others-text: a comment is cut by its characters, and by its bytes where those are each made of many", run: {||
      let one_of = {|body| others-text ($JOB | merge {surfaced: [{refs: c1}]}) (records [] [(node 1 passer-by $body)]) | lines | last }
      let line = {|shown| $"- passer-by: ($shown) ($URL)#issuecomment-1" }
      let repeated = {|count, text| 1..$count | each { $text } | str join }
      assert equal (do $one_of (do $repeated 160 "é")) (do $line (do $repeated 160 "é"))
      assert equal (do $one_of (do $repeated 161 "é")) (do $line $"(do $repeated 159 'é')…")
      assert equal (do $one_of (do $repeated 200 "😀")) (do $line $"(do $repeated 159 '😀')…")

      # A family is one character of seven code points, which take 25 bytes.
      assert equal (do $one_of (do $repeated 160 "👨‍👩‍👧‍👦")) (do $line $"(do $repeated 25 '👨‍👩‍👧‍👦')…")
      assert equal (do $one_of $"e(do $repeated 5000 (char --unicode '0301')) and more") (do $line "…")

      let shown = surfaced-text (records [] [(node 1 passer-by (do $repeated 600 "👨‍👩‍👧‍👦"))]) octo-dev
      assert equal ($shown | lines | get 2) $"passer-by: (do $repeated 79 '👨‍👩‍👧‍👦')…"
    }}
    {name: "due-replies: the worker's own words, a plain one for a push, and none before the work is done", run: {||
      let first = {order: 1, outcome: done, class: ok, head: $OLD_SHA, replies: []}
      let state = $JOB | merge {notes: [{order: 3, refs: "r1,c2"}], followups: [{to: implement, kind: owner, order: 4}]}
      let after = {|changes| $first | merge {order: 6} | merge $changes }
      let due = {|reports| due-replies $state [$first ...$reports] }

      assert equal (do $due []) []
      let private = "The worker's answer names something that is not public, so it is in Orca."
      assert equal (do $due [(do $after {head: $NEW_SHA, replies: [{ref: r1, text: "Renamed."}]})]) [
        {ref: r1, text: "Renamed.", instead: $"Pushed in ($NEW_SHA). ($private)"}
        {ref: c2, instead: null, text: $"Pushed in ($NEW_SHA), with no separate answer to this comment."}
      ]
      assert equal (do $due [(do $after {replies: [{ref: r1, text: "Kept."}]})]).0.instead $private
      let unmoved = do $due [(do $after {})]
      assert equal ($unmoved | get text | uniq) ["Nothing was changed for this comment, and the worker left no reason."]
      assert equal (do $due [(do $after {outcome: blocked})]) []
      assert equal (do $due [(do $after {replies: null})]) []
      let partly_read = [(do $after {replies: null}) (do $after {order: 8, replies: [{ref: r1, text: "Renamed."}]})]
      assert equal (do $due $partly_read | get ref) [r1]
      assert equal (do $due [(do $after {class: "RECLASSIFY-up"})]) []
      assert equal (due-replies ($state | update followups []) [$first (do $after {})]) []
      let answered = $state | update replied [{refs: r1}]
      assert equal (due-replies $answered [$first (do $after {})] | get ref) [c2]
    }}
    {name: "due-replies: an implementer that is started anew carries the owner's words too, its retry does not", run: {||
      let report = {order: 6, outcome: done, class: ok, head: $NEW_SHA, replies: [{ref: c2, text: "Done."}]}
      let state = $JOB | merge {notes: [{order: 3, refs: c2}]}
      let started = {|retry_of| $state | update dispatches [{role: implement, retry_of: $retry_of, order: 4}] }
      assert equal (due-replies (do $started none) [$report] | first | select ref text) {ref: c2, text: "Done."}
      assert equal (due-replies (do $started ctx_1) [$report]) []
    }}
    {name: "due-replies: others get only what the worker wrote for them", run: {||
      let report = {order: 6, outcome: done, class: ok, head: $NEW_SHA, replies: [{ref: c1, text: "Good catch, fixed."}]}
      let state = $JOB | merge {surfaced: [{refs: "c1,c2"}]}
      assert equal (due-replies $state [$report]) [{ref: c1, text: "Good catch, fixed.", instead: null}]
      assert equal (due-replies $state [($report | update replies null)]) []
    }}
    {name: "names-machine: a folder of this machine in any form, and no path of a repo or a web address", run: {||
      let folders = ['C:\Users\dev\orca\workspaces\widgets\f12-job' "C:/Users/dev/.local/state/orca-factory" "D:/work" "C:/Users/dev/v"]
      let names = {|text| names-machine $text 'C:\Users\dev' $folders }
      for path in [
        "C:\\Users\\dev\\notes.md" "C:\\\\Users\\\\dev" "/c/Users/dev/x" "/mnt/c/Users/dev" "file:///C:/users/dev/x" "/home/dev/x" "(/Users/dev)"
        "~/orca/workspaces/widgets/f12-job/x.ts" "$HOME/.local/state/orca-factory/notes" "D:\\work\\x" "/d/work/x" "~/v/x"
        ".scratch/plan.md" "`.scratch\\plan.md`" "/var/folders/zz/x" "//wsl.localhost/Ubuntu/x" "\\\\wsl$\\Ubuntu"
      ] { assert (do $names $"It is in ($path).") $path }
      for text in [
        "GET /users/42" "/users/developers" "~/components" "/tmp/widgets" "x:/y" "$HOME" "src/work/x.ts" "Version v is/was out" "/home"
        "https://example.com/home/x" "Either/or, a:b" "my.scratch/x" "The state is in .local/state." "C:/Program Files"
      ] { assert not (do $names $text) $text }
      assert (names-machine "See /Users/dev/x." /Users/dev [])
    }}
    {name: "repos-named: a repo by its whole name, in any case and as an address", run: {||
      let repos = ["octo-dev/widgets" "octo-dev/secret.lib"]
      for text in ["As in Octo-Dev/widgets." "https://github.com/octo-dev/widgets/pull/3" "octo-dev/widgets#3"] {
        assert equal (repos-named $text $repos) ["octo-dev/widgets"] $text
      }
      for text in ["octo-dev/widgets-extra" "octo-dev/widgets.nu" "widgets" "my-octo-dev/widgets" "octo-dev/secretslib"] {
        assert equal (repos-named $text $repos) [] $text
      }
    }}
    {name: "reply-post: in the thread of a comment on a file, under a quote for any other", run: {||
      let comments = records [
        (review 1 octo-dev COMMENTED "" [(node 2 octo-dev "Why?" (on-line 12)) (node 3 octo-dev "Well?" (on-line 12 2))])
      ] [(node 4 octo-dev "Ask @someone about\n```nu\nls\n```")]
      let mark = "🤖 Assisted-by: claude-code:test-model"
      let target = {repo: "octo-dev/widgets", number: 7, mark: $mark}
      let on_file = $comments | where ref == r3 | first
      assert equal (reply-post $on_file "It is sorted." $target) {
        endpoint: "repos/octo-dev/widgets/pulls/7/comments/2/replies", words: "It is sorted.", body: $"It is sorted.\n\n($mark)"
      }
      let plain = reply-post ($comments | where ref == c4 | first) "Asked." ($target | update mark "")
      assert equal $plain.endpoint "repos/octo-dev/widgets/issues/7/comments"
      assert equal $plain.body $"> Ask @\u{200b}someone about ls\n> — [comment]\(($URL)#issuecomment-4\)\n\nAsked."
      assert equal $plain.words $plain.body
      let long = reply-post $on_file ("" | fill --width 5000 --character x) ($target | update mark "")
      assert equal ($long.body | str length --grapheme-clusters) 4001
      let named = [
        [text posted];
        ["Ask @someone." "Ask @\u{200b}someone."] ["`@Input` by @a" "`@Input` by @\u{200b}a"]
        ["A stray ` and @a" "A stray ` and @\u{200b}a"] ["me@example.com" "me@example.com"]
        ["_@a_ and __@b__" "_@\u{200b}a_ and __@\u{200b}b__"] ["``x ` @a`` @b" "``x ` @a`` @\u{200b}b"]
        ["\\`@a\\`" "\\`@\u{200b}a\\`"] ["| `a | @b` |" "| `a | @\u{200b}b` |"]
        ["A ` tick\n`@a`\n\n`@b`" "A ` tick\n`@\u{200b}a`\n\n`@b`"]
        ["```ts\n@a\n```\n@b" "```ts\n@a\n```\n@\u{200b}b"] ["- ```\n  @a\n  ```" "- ```\n  @\u{200b}a\n  ```"]
        ["```\n@a" "```\n@\u{200b}a"] ["~~~\n```\n~~~\n@a\n```" "~~~\n```\n~~~\n@\u{200b}a\n```"]
        ["<div>\n\n`@a`" "<div>\n\n`@\u{200b}a`"]
      ]
      for case in $named { assert equal (reply-post $on_file $case.text $target).words $case.posted $case.text }
    }}
    {name: "is-posted: the factory's same words under the same comment, later than it", run: {||
      let found = {|author_node|
        let comments = records [
          (review 1 octo-dev COMMENTED "" [(node 2 octo-dev "Why?" (on-line 12)) (node 3 octo-dev "Else?" (on-line 14))])
          (review 5 octo-bot COMMENTED "" [$author_node])
        ]
        let on = {|ref| is-posted "It is sorted." ($comments | where ref == $ref | first) $comments app/octo-bot }
        [(do $on r2) (do $on r3)]
      }
      let answer = bot-node 4 octo-bot "It is sorted.\n\n🤖 Assisted-by: claude-code:test-model" | merge (on-line 12 2)
      assert equal (do $found $answer) [true false]
      assert equal (do $found ($answer | update body "Something else.")) [false false]
      assert equal (do $found ($answer | update body "It is sorted. So is the other.\n\n🤖 Assisted-by: claude-code:test-model")) [false false]
      assert equal (do $found ($answer | update body "It is sorted.")) [true false]
      assert equal (do $found ($answer | update author (account octo-dev))) [false false]
    }}
    {name: "seen-command: one 👀 for each comment, in one call", run: {||
      let command = seen-command (records [] [(node 1 octo-dev "One.") (node 2 octo-dev "Two.")])
      assert equal ($command | first 3) [api graphql "-f"]
      assert equal ($command | last) (
        'query=mutation { m0: addReaction(input: {subjectId: "N_1", content: EYES}) { clientMutationId } '
        + 'm1: addReaction(input: {subjectId: "N_2", content: EYES}) { clientMutationId } }'
      )
      assert equal (seen-command (records [] [(node 1 octo-dev "One.")]) --undo | last) (
        'query=mutation { m0: removeReaction(input: {subjectId: "N_1", content: EYES}) { clientMutationId } }'
      )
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
