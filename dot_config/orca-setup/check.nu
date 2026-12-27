#!/usr/bin/env nu

# Shows where this machine's Orca differs from the dotfiles: the settings in `settings.json`,
# the plugins its themes come from, and Orca's global skills. It changes nothing.
#
# Usage: nu ~/.config/orca-setup/check.nu
#
# Exit codes:
#   0   nothing differs
#   1   something differs, or a check could not run

const EXPECTED = path self settings.json

const SKILLS = [orca-cli orca-computer-use orchestration]

# A plugin in one of these states supplies its themes.
const WORKING_PLUGIN = [running idle]

# The folder where Orca keeps its data.
def default-data-folder []: nothing -> string {
  match $nu.os-info.name {
    windows => ($env.APPDATA | path join orca)
    macos => ($nu.home-dir | path join Library "Application Support" orca)
    _ => ($nu.home-dir | path join .config orca)
  }
}

# Reads the settings from a copy of Orca's database, so that the one in use is never opened.
def stored-settings [data_folder: path]: nothing -> record {
  let database = $data_folder | path join profiles local-default profile-state.db
  if not ($database | path exists) { error make {msg: "Orca has no saved settings here yet: start it once"} }
  let scratch = mktemp --directory
  try {
    let copy = $scratch | path join state.db
    cp $database $copy
    if ($"($database)-wal" | path exists) { cp $"($database)-wal" $"($copy)-wal" }
    let rows = open $copy | query db "select payload from profile_state_documents where domain = 'settings'"
    rm --recursive --force $scratch
    $rows.0.payload | from json
  } catch {|problem|
    rm --recursive --force $scratch
    error make {msg: $"Orca's settings could not be read: ($problem.msg)"}
  }
}

# The settings whose value here is not the expected one. A record is compared by the fields that
# the expected one names.
def differing-settings [expected: record, actual: record, prefix: string = ""]: nothing -> list<string> {
  $expected | transpose name wanted | each {|setting|
    let name = $"($prefix)($setting.name)"
    if $setting.name not-in ($actual | columns) {
      [$"setting ($name): not set here, expected ($setting.wanted | to json --raw)"]
    } else {
      let found = $actual | get $setting.name
      if ($setting.wanted | describe --detailed).type == record and ($found | describe --detailed).type == record {
        differing-settings $setting.wanted $found $"($name)."
      } else if $found != $setting.wanted {
        [$"setting ($name): ($found | to json --raw) here, expected ($setting.wanted | to json --raw)"]
      } else { [] }
    }
  } | flatten
}

# The plugins that the expected settings take a theme from, written `plugin:<id>/<theme>`.
def expected-plugins [settings: record]: nothing -> list<string> {
  $settings | values
  | where {|value| ($value | describe) == string and ($value | str starts-with "plugin:") }
  | each { str replace "plugin:" "" | split row "/" | first }
  | uniq
}

def missing-plugins [orca: path, settings: record]: nothing -> list<string> {
  let run = do { ^$orca plugin list --json } | complete
  if $run.exit_code != 0 { error make {msg: "`orca plugin list` failed: is Orca running?"} }
  let working = $run.stdout | from json | get result.plugins | where status in $WORKING_PLUGIN | get pluginKey
  expected-plugins $settings | where $it not-in $working
  | each {|plugin| $"plugin ($plugin): not installed or not on, run `orca plugin install ($plugin)`" }
}

def missing-skills [folder: path]: nothing -> list<string> {
  $SKILLS | where {|skill| not ($folder | path join $skill SKILL.md | path exists) }
  | each {|skill| $"skill ($skill): missing, run `npx skills add https://github.com/stablyai/orca --skill ($skill) --global -y`" }
}

# What a check found, or the reason it could not run.
def attempt [check: closure]: nothing -> list<string> {
  try { do $check } catch {|problem| [$"could not check: ($problem.msg)"] }
}

def main [
  --data: path     # Orca's data folder.
  --skills: path   # The folder with Claude Code's skills.
  --orca: path     # The Orca CLI.
]: nothing -> nothing {
  let expected = open $EXPECTED | get settings
  let data_folder = $data | default (default-data-folder)
  let skills_folder = $skills | default ($nu.home-dir | path join .claude skills)
  let orca_cli = $orca | default ($env.ORCA_CLI_COMMAND? | default orca)

  let findings = [
    ...(attempt { differing-settings $expected (stored-settings $data_folder) })
    ...(attempt { missing-plugins $orca_cli $expected })
    ...(attempt { missing-skills $skills_folder })
  ]
  if ($findings | is-empty) {
    print "Orca matches the dotfiles."
    return
  }
  $findings | each { print $in } | ignore
  exit 1
}
