#!/usr/bin/env nu

# Says whether the factory's own starts are held. The other subcommands are not built.
#
# `hold status` prints plain lines on stdout. A refusal prints one JSON object on stdout
# and one line for a person on stderr.
#
# Exit codes:
#   0   done
#   1   something the script ran failed
#   2   wrong arguments
#   13  the part that was asked for is not built

use lib.nu *

# The policy file beside the script, read when `--policy` is not given.
const OWN_POLICY = path self policy.toml

const NO_USAGE = {weekly: null, fable_weekly: null, series: []}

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

def --wrapped "main hold on" [...arguments: string] { refuse-unbuilt "upkeep.nu hold on" }

def --wrapped "main hold off" [...arguments: string] { refuse-unbuilt "upkeep.nu hold off" }

# Prints `held` while the owner's hold file exists and `running` while it does not, then
# `weekly-hold <n>%` while the weekly limit holds new jobs.
def "main hold status" [
  --usage: path
  --orca: path = "orca", --gh: path = "gh", --state: path, --policy: path, --dry-run
] {
  run-command {||
    let state_folder = $state | default "~/.local/state/orca-factory" | path expand | slashed
    let rows = load-policy ($policy | default $OWN_POLICY)
    let gate = usage-gate $NO_USAGE $rows (date now)
    print (if ($"($state_folder)/hold" | path exists) { "held" } else { "running" })
    if $gate.weekly_hold { print $"weekly-hold ($gate.weekly)%" }
  }
}
