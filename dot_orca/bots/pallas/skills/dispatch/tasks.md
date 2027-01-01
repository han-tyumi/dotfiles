# Writing a task

`tasks.md` holds the lead-written part of a brief. The script adds the fixed header above it and the lens blocks and the owner's request below it.
Lines may not begin with `FACTORY-WORKER`, `Authority:`, `Untrusted text:`, `Protected:`, `Lenses:`, `Check command:`, `Repro:`, `Request:`, `PR title:`, `Changelog:`, `Earlier report:`, `Ideas file:`, `Known ideas` or `Finishing work`, and no line is exactly `---`.

```
<Imperative title, under 70 characters>
Goal: <what must be true when you finish>
Done means: <done_means from the action, verbatim; with redefine, the text of <dir>/done.md>
Source: <the issue URL, or "owner request" (the script appends the text)>
Pointers: <absolute paths of earlier reports this role may read, or none>
Allowed protected paths: <CI workflow, hook, lockfile or other protected paths the request itself names, or none>
Limits: <paths not to touch, or none>
```

Role notes:

- Copy `Done means` and `Source` from the action `next` printed, never from memory (with `redefine`, `Done means` is the text just written to `<dir>/done.md`).
- Review gets `Pointers: none` always (the script adds the PR and branch).
- An escalated or retried worker gets what the hint carries (the findings path, the failed check names, the conflict base; a hint `dod title` gives the Goal "Make the pull request title match the brief's `PR title` line", `dod changelog` the Goal "Add the entry the brief's `Changelog` line asks for", and `dod ran` or `dod must` starts a review, which needs no note; a hint `fix <path>` or `polish <path>` gives the Goal "Fix every finding in the review under Pointers; one whose fix would be wrong or can't be made in this pull request yet goes under `## Left open` with its reason"; a hint `blocked <path>` is the report of a worker that was blocked until my owner said `Resume`: its path goes under Pointers, except for a review).
- A plan on the row `rethink` (a hint `rethink <paths>`) gets the Goal "Find out why the reviews keep finding problems, and decide how this job goes on", with every path of the hint under Pointers.
- A plan on the row `job` whose hint is a path gets that path under Pointers: the report of an implementer that found the job bigger than its row.
- A plan for an epic gets "Write one slice file per PR".
- A job with `previous_pr` gets that URL under Pointers.
- An implementer that follows a plan or investigate report (the hint is its path) needs nothing for it: the script names that report in the brief.
- A consult gets the question as its Goal and the line "Change nothing; answer in your report."
- A routing review (my owner asks to review the routing) is a consult on plan `job` with the Goal "Do the review that `~/.config/orca-factory/routing.md` describes under Review."
- A look for ideas (the hint `template:scout`) gets the Goal "Find work worth doing in this repo that no open issue or pull request covers" and the line "Change nothing; write the ideas file the brief names."
- A request that is a chosen idea (it says "This is an idea the factory found") names no protected path: its `Where:` line is the look's guess, not my owner's words, so the task gets `Allowed protected paths: none`.
- An upkeep job (any other hint that starts `template:`) gets the Goal "Do what the issue asks." and protected paths only as the issue names them.
- The lead never writes a lens, a check command or a `Repro` line: the script adds them.
