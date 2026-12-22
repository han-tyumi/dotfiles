---
name: upkeep
description: "The scheduled upkeep run. One script command."
---

# Upkeep

## Upkeep run

1. `nu ~/.config/orca-factory/upkeep.nu detect --apply`. Run nothing else.
2. End the turn; its last line is `NO_REPLY`.

## Later mail in the run's chat

`NO_REPLY`. This run raises no ask: an upkeep finding is an issue or a digest line, a script failure is the health check's to report, and an upkeep job is an ordinary job whose asks belong to its job chat.
