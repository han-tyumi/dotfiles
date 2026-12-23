#!/usr/bin/env nu

# Sets up the factory's bot in Orca: the lead's model and effort, Look around off, and its
# automations, which it creates disabled: four scheduled ones, and `Factory events` on a
# machine that is signed in to Orca Cloud. It is run by hand outside any bot
# chat and may be run again: it changes only what differs. `--check` prints what it would
# change and changes nothing. Then it names each repo whose default branch is not
# protected; it changes no repo setting.
#
# Exit codes:
#   0   done, or nothing to change
#   1   a read or a change failed
#   2   the bot is missing from Orca, or Orca made a second folder for it

use lib.nu *

# The policy file beside the script, read when `--policy` is not given.
const OWN_POLICY = path self policy.toml

# The folder the factory's scripts are in.
const CFG = path self .

def slashed []: string -> string { str replace --all '\' '/' }

def fail [message: string, code: int] {
  print --stderr $message
  exit $code
}

# Runs a command of Orca that changes something, and raises with Orca's words when it is
# refused.
def change-orca [orca: string, arguments: list<string>]: nothing -> any {
  orca-json $orca $arguments
}

# Sets the lead's pair when the file of the last one set differs, and writes the pair the
# receipt returns. Prints the change and returns how many it made or would make.
def provision-lead [context: record, policy: record]: nothing -> int {
  let wanted = {model: $policy.lead.model, effort: $policy.lead.effort}
  if (read-lead-pair $context.state) == $wanted { return 0 }
  if $context.check {
    print $"would set the lead pair to ($wanted.model) ($wanted.effort)"
    return 1
  }
  let receipt = change-orca $context.orca [
    bot set "--bot" $policy.factory.bot "--model" $wanted.model "--effort" $wanted.effort
  ]
  let launch = $receipt | require-fields "bot set" [bot] | get bot | require-fields "the bot" [launch] | get launch
  let saved = {model: $launch.model?, effort: $launch.options?.effort?}
  mkdir $context.state
  $saved | to json | save --force $"($context.state)/lead.json"
  print $"set the lead pair to ($saved.model) ($saved.effort)"
  1
}

# Creates each automation that is missing, disabled, and edits each that differs, printing
# each change as it is made. Returns how many it made or would make.
def provision-automations [context: record, policy: record, bot_id: string]: nothing -> int {
  let listed = list-automations $context.orca | get automations | where {|entry| $entry.bot_id == $bot_id }
  let owner = event-owner $context.orca $context.gh
  mut count = 0
  for row in (factory-automations $policy $context.places --owner $owner) {
    let named = $listed | where {|entry| $entry.name == $row.name }
    if ($named | length) > 1 {
      error make {msg: $"($named | length) automations are named ($row.name): remove all but one"}
    }
    if ($named | is-empty) {
      if not $context.check {
        change-orca $context.orca [
          automations create "--name" $row.name "--bot" $policy.factory.bot ...$row.flags "--disabled"
        ] | ignore
      }
      print $"(if $context.check { 'would create' } else { 'created' }) ($row.name), disabled"
      $count += 1
      continue
    }
    let drift = automation-drift $named.0.settings $row.settings
    if ($drift | is-empty) { continue }
    if not $context.check { change-orca $context.orca [automations edit $named.0.id ...$row.flags] | ignore }
    print $"(if $context.check { 'would edit' } else { 'edited' }) ($row.name): ($drift | str join ', ')"
    $count += 1
  }
  $count
}

# One line for each repo the policy does not exclude whose default branch is not protected.
def protection-lines [context: record, policy: record]: nothing -> list<string> {
  let repos = listed-repos $context.orca $context.gh $policy | where {|clone| not $clone.policy.excluded }
  mut lines = []
  for clone in $repos {
    let protection = try { read-protection $context.gh $clone.repo } catch {|problem| {error: $problem.msg} }
    if $protection.error? != null {
      $lines = $lines | append $"($clone.repo): ($protection.error)"
    } else if $protection.kind == "no-plan" {
      $lines = $lines | append $"($clone.repo): unprotected, and its plan offers no branch protection"
    } else if not $protection.protected {
      $lines = $lines | append $"($clone.repo): ($protection.branch) is not protected against force pushes and deletion"
    }
  }
  $lines
}

def main [
  --check
  --home: path
  --state: path
  --policy: path
  --orca: path = "orca", --gh: path = "gh", --nushell: path = "nu"
  --mise: path = "mise", --git: path = "git", --claude: path = "claude"
  --usage: path
] {
  # An automation made from a bot chat runs in that chat.
  hide-env --ignore-errors ORCA_AGENT_SESSION_ID

  let policy_record = try { load-policy ($policy | default $OWN_POLICY) } catch {|problem| fail $problem.msg 1 }
  let bot = $policy_record.factory.bot
  let home = $home | default "~" | path expand | slashed
  let found = try { list-bots $orca | where {|entry| $entry.name == $bot } } catch {|problem| fail $problem.msg 1 }
  if ($found | is-empty) { fail $"Create the bot named ($bot) in Orca first" 2 }
  let second = $"($home)/.orca/bots/($bot | lowercase | str replace --all ' ' '-')-2"
  if ($second | path exists) { fail $"($second) exists: Orca made a second folder for the bot; remove it first" 2 }

  let context = try {
    {
      check: $check
      orca: $orca
      gh: $gh
      state: ($state | default "~/.local/state/orca-factory" | path expand | slashed)
      places: (machine-places {
        nu: $nushell, cfg: $CFG, orca: $orca, gh: $gh, mise: $mise, git: $git, claude: $claude
        usage: ($usage | default (default-usage-path))
      })
    }
  } catch {|problem| fail $problem.msg 1 }

  # Each change is printed as it is made, so a failure still shows those before it.
  let changed = try {
    let lead = provision-lead $context $policy_record
    if not $check { change-orca $orca [bot look-around set "--bot" $bot "--off"] | ignore }
    $lead + (provision-automations $context $policy_record $found.0.id)
  } catch {|problem| fail ($problem.msg | str trim) 1 }
  if $changed == 0 { print "nothing to change" }
  if $check { print "look-around is set off on every run: Orca has no read of it" }

  let unprotected = try { protection-lines $context $policy_record } catch {|problem| [$"branch protection was not read: ($problem.msg)"] }
  $unprotected | each { print $in } | ignore
}

# Makes the factory's two labels in a repo, or sets them as they are.
def "main labels" [repo: string, --gh: path = "gh", --policy: path] {
  let policy_record = try { load-policy ($policy | default $OWN_POLICY) } catch {|problem| fail $problem.msg 1 }
  for label in [$policy_record.factory.intake_label $policy_record.factory.claimed_label] {
    let run = run-ext $gh [label create $label "-R" $repo "--force"]
    if $run.exit_code != 0 { fail $"gh label create ($label) failed: ($run.stderr | str trim)" 1 }
    print $"($repo): label ($label)"
  }
}
