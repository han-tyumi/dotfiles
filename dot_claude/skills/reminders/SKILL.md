---
name: reminders
description: Reads and changes the user's Apple Reminders with the RemCTL command line, including sections, flags, dates, alerts, tags, subtasks, colors and emoji list icons.
when_to_use: User asks for a reminder, a to-do or shopping list in Apple Reminders, or a plan they can share from Reminders, or asks to add, change, sort, check off or look up something there
argument-hint: "[what to add, change or find]"
---

# reminders

Request: $ARGUMENTS

The tool is `~/.local/bin/remctl` on the user's MacBook. Add `--json` to every command. Flags: `remctl <command> --help`. Full guide: https://github.com/viticci/remctl/blob/main/SKILL.md (reference only; the rules below win).

## Rules

- Ask before deleting a reminder, list or section, and before any `--force`. A deleted list cannot be recovered.
- Never convert a list to a Smart List: it moves the reminders out and cannot be undone.
- Leave sharing to the user. Do not rename or restructure a shared list unless asked.
- Touch only the lists the request is about. Reminders are private: do not copy their contents into memory, commits or outside services.
- Do not turn on RemCTL's MCP server, Tailscale serving or webhooks unless asked.

## How the user likes lists

- Short task names that start with a verb. Details go in the notes.
- Real due dates, not "Wed:" in the name. A date without a time for normal tasks; a time only when an alert is wanted. Few alerts.
- Sections for a list of more than about 10 tasks. Flags only for the few tasks that matter most.
- An emoji icon and a color on a new list.

## Commands

```bash
remctl lists --json
remctl show "LIST" --json
remctl list-create "LIST" --color purple --private --emoji 🎉 --json
remctl section-create "SECTION" -l "LIST" --private --json
remctl add "TITLE" -l "LIST" -d 2026-12-31 -n "NOTES" --private --section "SECTION" --json
remctl add "TITLE" -l "LIST" -d "2026-12-31 23:30" -f --json
remctl edit ID -d 2027-01-02 --json
remctl done ID --json
```

- Before adding, run `show` and look for the same task, so nothing is doubled. If `add` returns warnings, fix the returned id; do not add again.
- On this Mac `date` is the GNU version: `date -d '+10 min'`, not `date -v`.

## Check the result

Read the list back and compare count, dates, sections and flags. A read-back does not prove an icon shows on the iPhone; AppleScript once stored an emoji that never appeared. Say what was read back and ask the user to look when it matters.

If a command says access is missing, run `remctl doctor --for-agent` and give the user the one permission to switch on. Do not try another route around it.

After a macOS update, test on a throwaway list first: sections, icons and tags use Apple interfaces that can change.
