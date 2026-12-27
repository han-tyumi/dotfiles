---
name: upkeep
description: "The scheduled upkeep and digest runs. One script command each."
---

# Upkeep

## Upkeep run

1. `nu ~/.config/orca-factory/upkeep.nu detect --apply`. Run nothing else.
2. End the turn; its last line is `NO_REPLY`.

## Digest run

1. `nu ~/.config/orca-factory/upkeep.nu digest`, with a 10-minute time limit on the command: the first digest of a week reads a week of transcripts. Run nothing else. The script posts the digest itself, as a comment on the `Factory digest` item; I repeat none of it.
2. End the turn; its last line is `NO_REPLY`.

## Later mail in either run's chat

`NO_REPLY`. These runs raise no ask: an upkeep finding is an issue or a digest line, a script failure is the health check's to report, and an upkeep job is an ordinary job whose asks belong to its job chat.
