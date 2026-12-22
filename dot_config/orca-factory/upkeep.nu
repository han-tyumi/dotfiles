#!/usr/bin/env nu

# Holds and lets go the factory's own starts, and says whether they are held. The other
# subcommands are not built.
#
# `hold` prints plain lines on stdout; with --dry-run `hold on` and `hold off` change
# nothing, say on stderr what they would change, and print the lines they would end with. A
# refusal prints one JSON object on stdout and one line for a person on stderr.
#
# Exit codes:
#   0   done
#   1   something the script ran failed
#   2   wrong arguments
#   13  the part that was asked for is not built

use lib.nu *

# The policy file beside the script, read when `--policy` is not given.
const OWN_POLICY = path self policy.toml

def slashed []: string -> string { str replace --all '\' '/' }

def one-line []: string -> string { str trim | str replace --all --regex '\s*\n\s*' ' ' }

# Ends the script with an object on stdout and one line on stderr.
def stop [exit_code: int, printed: record, words: string] {
  print ($printed | to json --raw)
  print --stderr ($words | one-line)
  exit $exit_code
}

def refuse-unbuilt [part: string] {
  stop 13 {refused: "not built", part: $part} $"Not built yet: ($part)."
}

# Runs a subcommand's work. An error ends the script with the error's text.
def run-command [work: closure] {
  try { do $work } catch {|problem|
    print --stderr ($problem.msg | one-line)
    exit 1
  }
}

def main [] {
  print --stderr "Usage: upkeep.nu <detect|digest|hold> [flags]"
  exit 2
}

def --wrapped "main detect" [...arguments: string] { refuse-unbuilt "upkeep.nu detect" }

def --wrapped "main digest" [...arguments: string] { refuse-unbuilt "upkeep.nu digest" }

def "main hold" [] {
  print --stderr "Usage: upkeep.nu hold <on|off|status>"
  exit 2
}

# The owner's hold file and the policy, from the flags every `hold` subcommand takes.
def hold-context [flags: record]: nothing -> record {
  let state_folder = $flags.state | default "~/.local/state/orca-factory" | path expand | slashed
  {file: $"($state_folder)/hold", policy: (load-policy ($flags.policy | default $OWN_POLICY)), usage: $flags.usage}
}

# Prints `held` or `running`, then `weekly-hold <n>%` while the weekly limit holds new jobs.
def print-hold [context: record, is_held: bool] {
  let now = date now
  let gate = usage-gate (read-usage $context.usage $now) $context.policy $now
  print (if $is_held { "held" } else { "running" })
  if $gate.weekly_hold { print $"weekly-hold ($gate.weekly)%" }
}

# Holds the factory's own starts: writes the owner's hold file, or writes it again, which
# starts its 7 days over, then prints what `hold status` prints.
def "main hold on" [
  --usage: path
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  run-command {||
    let context = hold-context {state: $state, policy: $policy, usage: $usage}
    if $dry_run {
      print --stderr $"Would write ($context.file)."
    } else {
      mkdir ($context.file | path dirname)
      date now | format date "%Y-%m-%dT%H:%M:%S%:z" | save --force --raw $context.file
    }
    print-hold $context true
  }
}

# Lets the factory's own starts go: removes the owner's hold file, then prints what
# `hold status` prints. The weekly limit is not the owner's hold, and this leaves it be.
def "main hold off" [
  --usage: path
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  run-command {||
    let context = hold-context {state: $state, policy: $policy, usage: $usage}
    if ($context.file | path exists) {
      if $dry_run { print --stderr $"Would remove ($context.file)." } else { rm --force $context.file }
    }
    print-hold $context false
  }
}

# Prints `held` while the owner's hold file exists and `running` while it does not, then
# `weekly-hold <n>%` while the weekly limit holds new jobs.
def "main hold status" [
  --usage: path
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  run-command {||
    let context = hold-context {state: $state, policy: $policy, usage: $usage}
    print-hold $context ($context.file | path exists)
  }
}
