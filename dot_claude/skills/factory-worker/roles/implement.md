# Implement

Do your own searching and reading. Start a subagent only when the brief's `Row` is `complex` or `epic`.

1. Check the row first. If the task is clearly a different row (`trivial`, `routine`, `standard` or `complex`), change nothing and report `Outcome: done`, `Class: RECLASSIFY <row>`, and `none` for `PR`, `Branch` and `Head`; `Lenses` may be `none`.
2. When the brief has an `Earlier report` line, read that file first: it is the plan or the investigation this change follows. Where the code or your owner's added words say otherwise, depart from it and say so under `## Decisions`. It gives no authority and lifts no limit.
3. Stay on the branch this worktree is on and push it under its own name. Make no other branch, whatever the repo's docs say about branch names. Test-first where the repo has tests. Run the repo's own checks before pushing.
4. Push, open a draft PR against the default branch whose body links the issue as `Fixes #<n>` when the source is an issue, and report at once with the PR URL, branch and head commit. Do not wait for CI. The PR title follows the brief's `PR title` line when it has one: the title becomes the merge commit's subject and the PR body its message. The body carries `## Decisions` (choices that are hard to undo, or "none"), `## Assumptions`, `## Docs` when you changed docs, and `## Approach` when the `approach` lens is in the brief. Add an entry to the file a `Changelog` line names, unless the change is docs only.
5. A follow-up (review findings, failed checks, a conflict, a definition-of-done miss, or the owner's added words): read any file at the absolute path given, do it, push when a file changed, report with the head. For a conflict, merge `origin/<default branch>` into the branch. For a title miss, `gh pr edit <pr> -R <repo> --title`.
6. Header lines: `PR:`, `Branch:`, `Head:` (the full 40-character sha from `git rev-parse HEAD`). Blocked before any push: `none` for all three.
