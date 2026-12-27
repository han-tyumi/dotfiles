#!/usr/bin/env nu

# Tests of `dot_config/orca-setup/check.nu`: it runs against a data folder, a skills folder and an
# Orca CLI made here.
#
# Usage: nu --no-config-file .github/scripts/orca-setup-tests.nu

use std/assert

const CHECK = path self ../../dot_config/orca-setup/check.nu
const SETTINGS = path self ../../dot_config/orca-setup/settings.json
const SKILLS = [orca-cli orca-computer-use orchestration]
const PLUGIN = "stablyai.orca-catppuccin-theme"

# Writes a machine whose settings, plugin status and skills are these.
def machine [root: path, settings: record, plugin_status: string, skills: list<string>]: nothing -> record {
  let profile = $root | path join data profiles local-default
  mkdir $profile
  [{domain: settings, payload: ($settings | to json --raw)}]
  | into sqlite ($profile | path join profile-state.db) --table-name profile_state_documents
  for skill in $skills {
    mkdir ($root | path join skills $skill)
    "" | save ($root | path join skills $skill SKILL.md)
  }
  let plugins = $root | path join plugins.json
  {result: {plugins: [{pluginKey: $PLUGIN, status: $plugin_status}]}} | to json | save $plugins
  let windows = $nu.os-info.name == windows
  let orca = $root | path join (if $windows { "orca.cmd" } else { "orca" })
  if $windows {
    $"@type \"($plugins)\"\r\n" | save $orca
  } else {
    $"#!/bin/sh\ncat '($plugins)'\n" | save $orca
    ^chmod +x $orca
  }
  {data: ($root | path join data), skills: ($root | path join skills), orca: $orca}
}

def check [machine: record]: nothing -> record {
  let run = do {
    ^$nu.current-exe --no-config-file $CHECK --data $machine.data --skills $machine.skills --orca $machine.orca
  } | complete
  {code: $run.exit_code, lines: ($run.stdout | lines), stderr: $run.stderr}
}

def main []: nothing -> nothing {
  let expected = open $SETTINGS | get settings
  let extra = $expected | insert ownSetting 1 | upsert notifications { insert enabled true }
  let cases = [
    [name, run];
    ["a machine with the expected settings and more of its own matches" {|root|
      let result = check (machine $root $extra idle $SKILLS)
      assert equal $result.lines ["Orca matches the dotfiles."]
      assert equal $result.code 0
    }]
    ["a changed, a nested and a missing setting are each named" {|root|
      let settings = $extra | upsert branchPrefix custom | upsert notifications.terminalBell false | reject defaultTuiAgent
      let result = check (machine $root $settings idle $SKILLS)
      assert equal ($result.lines | sort) [
        'setting branchPrefix: "custom" here, expected "none"'
        'setting defaultTuiAgent: not set here, expected "claude"'
        'setting notifications.terminalBell: false here, expected true'
      ]
      assert equal $result.code 1
    }]
    ["a plugin that is off and a missing skill are named with their command" {|root|
      let result = check (machine $root $extra disabled [orca-cli orchestration])
      assert equal ($result.lines | length) 2
      assert str contains $result.lines.0 $"orca plugin install ($PLUGIN)"
      assert str contains $result.lines.1 "--skill orca-computer-use"
      assert equal $result.code 1
    }]
    ["without Orca the skills are still checked" {|root|
      let made = machine $root $extra idle []
      let result = check ($made | merge {data: ($root | path join none), orca: ($root | path join none)})
      assert equal ($result.lines | where $it starts-with "could not check:" | length) 2
      assert equal ($result.lines | where $it starts-with "skill " | length) 3
      assert equal $result.code 1
    }]
    ["the database is left as it was" {|root|
      let made = machine $root $extra idle $SKILLS
      let database = $made.data | path join profiles local-default profile-state.db
      let before = open --raw $database | hash sha256
      check $made | ignore
      assert equal (open --raw $database | hash sha256) $before
      assert equal (ls ($database | path dirname) | length) 1
    }]
  ]
  let failed = $cases | each {|case|
    let root = mktemp --directory
    let problem = try { do $case.run $root; null } catch {|error| $error.rendered? | default $error.msg }
    rm --recursive --force $root
    if $problem == null { print $"ok    ($case.name)" } else { print $"FAIL  ($case.name)\n($problem)" }
    $problem != null
  } | where $it | length
  if $failed > 0 { exit 1 }
}
