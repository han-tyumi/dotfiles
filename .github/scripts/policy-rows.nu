#!/usr/bin/env nu

# Checks a rendered factory policy: it parses, and every owner's and repo's row holds only
# keys and values the scripts know. Exits 1 naming the rows that do not.
#
# Usage: nu --no-config-file .github/scripts/policy-rows.nu <policy.toml>

use ../../dot_config/orca-factory/lib.nu *

def main [file: string] {
  let policy = load-policy $file
  let place = {login: "", path: null, os: windows}
  let owners = $policy.owners? | default {} | columns | where {|owner| not (is-valid-owner-row $policy $owner) }
  let repos = $policy.repos? | default {} | columns | where {|repo|
    (policy-for $policy $repo $place).reason == "invalid policy"
  }
  let invalid = $owners ++ $repos
  if ($invalid | is-not-empty) {
    print --stderr $"Policy rows with a key or value the scripts do not know: ($invalid | str join ', ')"
    exit 1
  }
}
