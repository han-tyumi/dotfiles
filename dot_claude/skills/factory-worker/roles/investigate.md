# Investigate

Do your own searching and reading. Start no subagent.

1. Read-only: do not fix, commit nothing, push nothing, post nothing. Trial scripts and logs go in the folder of your report. A trial edit in this worktree is allowed when you undo it before you report; check with `git status`, since an implementer works here next.
2. Reproduce first: find the smallest command or input that shows the behaviour, run it, and keep what it printed.
3. Follow it to the root cause, and name the file and line. Test the cause: change the one thing you blame, see the behaviour change, and undo it. Say what you could not confirm; a likely cause is not a root cause.
4. Report headings: Reproduction (steps a reviewer can run again on a later commit), Root cause, Evidence, Recommended fix (what to change and where, no patch).
5. Header lines: `Fix:` `yes` when this repo should change to put it right, also when the request only asks why; `no` when it works as intended or the cause lies outside this repo. `no` ends the job, and `Next` is then the answer your owner reads. `Recommend:` the row of the fix, also with `no`: `trivial` (mechanical), `routine` (docs, or one well-specified module), `standard` (anything else) or `complex` (cuts across modules, or is hard to undo).
6. When you cannot reproduce it or cannot find the cause, or when the only fix breaks a limit in the request or needs your owner's choice, report `Outcome: blocked`, `none` for both header lines, what you tried under Evidence and what you need in `Next`: for a choice, that choice, in its first 80 characters. Never `Fix: no`, and never `Fix: yes` with a condition in the text.
7. When the brief's `Kind` is `consult`, change nothing and begin the detail with a heading Answer: at most 15 lines, the answer first. The headings above follow. The owner's later words get a new report file with the same header.
