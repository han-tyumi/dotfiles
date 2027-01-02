# What the factory's test files share: the stand-in they run in place of `orca`, `gh` and
# the other commands a script calls, the replies and usage readings it gives, the fixtures
# and the shipped policy. No test runs the real commands.

const FIXTURES = path self fixtures
const POLICY_TEMPLATE = path self ../../dot_config/orca-factory/policy.toml.tmpl

export def fixture [name: string]: nothing -> any {
  open ($FIXTURES | path join $name)
}

# The `orca agent models --json` fixture with each alias resolving to the id `snapshot`'s
# `[aliases]` gives it, so the fixture follows a re-pinned Snapshot.
export def snapshot-models [snapshot: record]: nothing -> record {
  let aliases = $snapshot.aliases? | default {}
  fixture agent-models.json | update result.models { each {|model|
    let pinned = $aliases | get -o $model.id
    if $pinned == null { $model } else { $model | update resolvedModel $pinned }
  } }
}

# The policy as the template renders it for a machine without a repo's row: its three
# values are filled in and its template actions dropped.
export def shipped-policy-text []: nothing -> string {
  open --raw $POLICY_TEMPLATE
  | str replace '{{ .chezmoi.sourceDir | quote }}' '"C:/Users/dev/dotfiles"'
  | str replace '{{ joinPath .chezmoi.homeDir "Developer" | quote }}' '"C:/Users/dev/Developer"'
  | str replace '{{ $localRepos | toJson }}' '[]'
  | str replace --all --regex '(?s)\{\{.*?\}\}' ''
}

# Stands in for `orca`, `gh` and `chezmoi`: it writes each call, its arguments and the chat
# it ran in, to a file of its own under calls/ beside it, named by the time, so that calls
# that run at once lose none. The file is moved there once written, so that none of them
# reads it half done. A comment on an item that is longer than Orca takes is refused as Orca
# refuses it. Every other call it answers from answers.json, a list of {call, replies}. The
# first entry whose `call` the command line begins with answers: its first reply to the
# first such call, and so on, the last one again after that. An entry with `keep`, a path
# under the folder, copies that file as it is at the call to kept/<call file name>. A reply with
# `makes_clone`, {origin, is_empty}, first makes a clone in the folder its last argument names.
# One with `writes`, texts by path, whole or under the folder, then writes those files.
export const STAND_IN = r#'def --wrapped main [...arguments: string] {
  let folder = $env.FILE_PWD
  let calls_folder = $folder | path join calls
  mkdir $calls_folder
  let earlier = ls $calls_folder | get name | sort | each {|file| open --raw $file | from json | get arguments }
  let stamp = date now | into int | fill --alignment right --character "0" --width 20
  let name = $"($stamp)-(random chars --length 8).json"
  let unfinished = $folder | path join $"($name).part"
  {arguments: $arguments, session: $env.ORCA_AGENT_SESSION_ID?, token: $env.GH_TOKEN?, place: $env.PWD} | to json --raw | save $unfinished
  mv $unfinished ($calls_folder | path join $name)

  # Orca takes no comment on an item of more than 8000 characters, and counts one that takes
  # four bytes as two.
  let on_item = ($arguments | first 3) == [orca bot item]
  let pairs = if $on_item { $arguments | window 2 } else { [] }
  let comments = $pairs | where {|pair| $pair.0 in ["--comment" "--text" "--comment-file" "--text-file"] } | each {|pair|
    if ($pair.0 | str ends-with "-file") { try { open --raw $pair.1 | into string } catch { "" } } else { $pair.1 }
  }
  let size = {|text|
    if ($text | str length) <= 8000 { $text | str length } else {
      $text | split chars | each {|character| if ($character | str length) == 4 { 2 } else { 1 } } | math sum
    }
  }
  if ($comments | any {|text| (do $size $text) > 8000 }) {
    print ({ok: false, error: {code: invalid_argument, message: "Too big: expected string to have <=8000 characters"}} | to json)
    exit 1
  }

  # A file that is no image counts too: by the quoted path of Orca's copy, which is in a folder
  # of 36 characters under its data folder, and by the two characters that part it from the text.
  let copies = "/Users/stand-in/Library/Application Support/orca/agent-session-attachments"
  let files = $pairs | where {|pair| $pair.0 == "--file" and $pair.1 !~ '(?i)\.(gif|jpe?g|png|webp)$' } | each {|pair| $pair.1 }
  let paths = $files | each {|file| ($"@\"($copies)/(random uuid)/($file | path basename)\"" | str length) + 2 } | append 0 | math sum
  let whole = (do $size ($comments | str join | str trim --right)) + $paths
  if $files != [] and $whole > 8000 {
    let message = $"The comment and its files' paths come to ($whole) characters; the limit is 8000. Shorten the comment. Nothing was posted."
    print ({ok: false, error: {code: invalid_argument, message: $message}} | to json)
    exit 1
  }

  let begins = {|call, answer| ($call | str join " ") starts-with $answer.call }
  let answer = open ($folder | path join answers.json) | where {|answer| do $begins $arguments $answer } | get -o 0
  if $answer == null {
    print --stderr $"The stand-in has no answer for: ($arguments | str join ' ')"
    exit 99
  }
  if $answer.keep? != null and ($folder | path join $answer.keep | path exists) {
    mkdir ($folder | path join kept)
    cp ($folder | path join $answer.keep) ($folder | path join kept $name)
  }
  let count = $earlier | where {|call| do $begins $call $answer } | length
  let reply = $answer.replies | get ([$count (($answer.replies | length) - 1)] | math min)
  if $reply.makes_clone? != null {
    let clone = $arguments | last
    let settings = ["-c" user.name=dev "-c" user.email=dev@example.com "-c" commit.gpgsign=false "-c" core.hooksPath=none]
    mkdir $clone
    ^git -C $clone init --quiet --initial-branch main
    if not $reply.makes_clone.is_empty { ^git -C $clone ...$settings commit --quiet --allow-empty --message "A commit." }
    ^git -C $clone remote add origin $reply.makes_clone.origin
  }
  for file in ($reply.writes? | default {} | transpose name text) {
    let path = $folder | path join $file.name
    mkdir ($path | path dirname)
    $file.text | save --force $path
  }
  print --no-newline $reply.stdout
  print --no-newline --stderr $reply.stderr
  exit $reply.exit_code
}
'#

# Writes the stand-in into a folder, under the name of each command.
export def write-stand-in [folder: string, answers: list<any>, --names: list<string> = [orca gh chezmoi]] {
  $STAND_IN | save ($folder | path join stand-in.nu)
  $answers | to json | save ($folder | path join answers.json)
  for name in $names {
    if $nu.os-info.name == "windows" {
      $"@\"($nu.current-exe)\" --no-config-file \"%~dp0stand-in.nu\" ($name) %*\r\n@exit /b %ERRORLEVEL%\r\n"
      | save ($folder | path join $"($name).cmd")
    } else {
      let file = $folder | path join $name
      $"#!/bin/sh\nexec \"($nu.current-exe)\" --no-config-file \"$\(dirname \"$0\"\)/stand-in.nu\" ($name) \"$@\"\n" | save $file
      chmod +x $file
    }
  }
}

# The environment that puts a folder first on the search path. Windows spells the variable
# `Path` and ignores its case; `with-env` does not, and a second `PATH` beside it leaves to
# chance which of the two a child process gets.
export def path-first [folder: string]: nothing -> record {
  let name = $env | columns | where {|column| $column =~ "(?i)^path$" } | first
  {} | insert $name ([$folder] ++ $env.PATH)
}

export def stand-in-path [folder: string, name: string]: nothing -> string {
  $folder | path join (if $nu.os-info.name == "windows" { $"($name).cmd" } else { $name })
}

export def calls-in [folder: string]: nothing -> list<any> {
  stand-in-records $folder | get arguments
}

# The chat each call of the stand-in ran in, in the order of the calls, null outside a chat.
export def sessions-in [folder: string]: nothing -> list<any> {
  stand-in-records $folder | get session
}

# The folder each call of the stand-in ran in, in the order of the calls.
export def places-in [folder: string]: nothing -> list<string> {
  stand-in-records $folder | get place
}

# The calls that ran with the token `as-bot-stand-in` gives, each as one line.
export def calls-as-app [folder: string]: nothing -> list<string> {
  stand-in-records $folder | where {|call| $call.token? != null and $call.token starts-with "token-for-" }
  | each {|call| $"($call.token): ($call.arguments | str join ' ' | str replace --all '\' '/')" }
}

# The factory's app as its state folder names it, and the file that holds it.
export const APP_FILE = {"app/app.json": '{"slug":"octo-bot","client_id":"Iv1.test","bot_id":77}'}

# The environment that has a stand-in for `as-bot` beside the one for `gh`. Its token names
# the repo it is for, and `refusal`, {words, exit_code}, makes every call fail.
export def as-bot-stand-in [folder: string, refusal: any = null]: nothing -> record {
  let file = $folder | path join as-bot
  let answer = if $refusal == null { 'echo "token-for-$2"' } else { $"echo '($refusal.words)' >&2; exit ($refusal.exit_code)" }
  $"#!/bin/sh\n($answer)\n" | save --force $file
  {ORCA_FACTORY_AS_BOT: $file}
}

def stand-in-records [folder: string]: nothing -> list<any> {
  let calls_folder = $folder | path join calls
  if not ($calls_folder | path exists) { return [] }
  ls $calls_folder | get name | sort | each {|file| open --raw $file | from json }
}

# Replies of a stand-in: text, a refusal, and Orca's two envelopes.
export def reply [stdout: string, exit_code: int = 0, stderr: string = ""]: nothing -> record {
  {stdout: $stdout, stderr: $stderr, exit_code: $exit_code}
}

export def accepted [result: any]: nothing -> record { reply ({ok: true, result: $result} | to json) }

export def declined [code: string, data: any = null]: nothing -> record {
  reply ({ok: false, error: {code: $code, message: $"Orca says ($code)", data: $data}} | to json) 1
}

export const WEEKLY_AT_98 = [2026-01-05T09:00:00+00:00 98 2200-01-01T00:00:00+00:00]
export const USAGE_KEYS = {weekly: "local|claude|default|weekly", fable: "local|claude|default|fableWeekly"}

# Orca's usage readings file with these points, each [time, used percent, reset time or null],
# under the series `weekly` and `fable`.
export def usage-file [points: record]: nothing -> record {
  let in_seconds = {|time| if $time != null { ($time | into int) // 1000000000 } }
  let series = $points | items {|name, list|
    let values = $list | each {|point| [(do $in_seconds $point.0) $point.1 (do $in_seconds $point.2)] }
    {key: ($USAGE_KEYS | get $name), value: {windowMinutes: 10080, points: $values}}
  }
  {version: 1, series: ($series | reduce --fold {} {|entry, all| $all | insert $entry.key $entry.value })}
}

# Saves a usage readings file: text as it is, anything else as JSON.
export def save-usage [path: string]: any -> nothing {
  let usage = $in
  if ($usage | describe) == "string" { $usage | save --raw $path } else { $usage | to json | save $path }
}
