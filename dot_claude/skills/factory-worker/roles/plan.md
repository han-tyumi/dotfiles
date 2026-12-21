# Plan

Do your own searching and reading. Start a subagent only when the brief's `Row` is `complex` or `epic`.

1. Read-only: change no tracked file, commit nothing, push nothing, post nothing. Write only in the folder of your report. An implementer works next in this worktree, so undo anything else a run left behind.
2. Read the request, the code it touches and the repo's own rules until you can name each file to change and why. Settle a doubt by running something, not by guessing.
3. Plan the smallest change that meets `Done means`, for someone who has not seen your search: what to change and in which order, how to see that each step works, and what to leave alone. Give decisions, with file and line. Write no patch.
4. Report headings: Scope, Steps, Files, Risks, Open questions (each with the answer you assumed).
5. Report `Outcome: blocked`, with the reason or the choice in the first 80 characters of `Next`, when the request needs no change, can only be met by breaking a limit it sets, needs a choice only the owner can make, or, on any row but `epic`, needs more than one pull request.
6. Header lines: `Recommend:` the implementer's row, `trivial` (mechanical), `routine` (docs, or one well-specified module), `standard` (anything else) or `complex` (cuts across modules, or is hard to undo). `Slices:` the number of pull requests on the row `epic`, else `0`. Blocked: `none` for both.
7. On the row `epic`, write one file per pull request beside your report, `slices/<nn>-<slug>.md` (`<slug>` in lower-case letters, digits and `-`): first line `# <issue title>`, then the issue body (goal, done-means, the slices it depends on). At most 10, each at most 8,000 characters.
8. When the brief's `Kind` is `consult`, change nothing and begin the detail with a heading Answer: at most 15 lines, the answer first. The headings above follow. The owner's later words get a new report file with the same header.
