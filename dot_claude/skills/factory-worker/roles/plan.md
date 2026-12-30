# Plan

Do your own searching and reading. Start a subagent only when the brief's `Row` is `complex` or `epic`.

1. Read-only: change no tracked file, commit nothing, push nothing, post nothing. Write only in the folder of your report. An implementer works next in this worktree, so undo anything else a run left behind; commits already on the branch stay.
2. Read the request, the code it touches and the repo's own rules until you can name each file to change and why. Settle a doubt by running something, not by guessing.
3. On the row `job`, unless the `Kind` is `consult` or `scout`, check the request before you plan it. Is the problem real in today's code (reproduce it, or name the line)? Is it the cause, or a symptom of something else? Is there a simpler correct fix than the one the request names? A better fix that still meets the request's goal is the one to plan: list what you changed and why under `## Changed from the request`.
   When the request is to try or confirm something already built, trying it is the work. Run it wherever that is safe: it touches nothing of your owner's (no running copy, settings, desktop, account or network write) and writes only in the folder of your report. Check then says what you tried, what passed and what could not be tried here. Plan a fix for what failed.
4. Plan the smallest change that meets `Done means`, for someone who has not seen your search: what to change and in which order, how to see that each step works, and what to leave alone. Give decisions, with file and line. Write no patch.
5. Report headings, in this order: Check (only when step 3 applies: its answers) or Rethink (only on the row `rethink`: the root cause and the choice of step 9), `## Changed from the request` (only when the work will differ from what was asked: a line each, `- <what differs>: <why>`, in one plain sentence; your owner sees these lines when asked to merge), Scope, Steps, Files, Risks, Open questions (each with the answer you assumed).
6. Report `Outcome: blocked`, with the reason or the choice in the first 80 characters of `Next`, when the request would solve the wrong problem, can only be met by breaking a limit it sets, needs a choice only the owner can make, or, on any row but `epic`, needs more than one pull request. When the request needs no change, that is `blocked` too where step 3 does not apply. Where it does, report `Outcome: done` with `Recommend: none` and `Slices: 0`, and say in `Next`, in one whole sentence, what you found and what could not be tried: it is the answer your owner reads.
7. Header lines: `Recommend:` the implementer's row, `trivial` (mechanical), `routine` (docs, or one well-specified module), `standard` (anything else) or `complex` (cuts across modules, or is hard to undo). `Slices:` the number of pull requests on the row `epic`, else `0`. Blocked: `none` for both. Nothing to change (step 6): `none` and `0`.
8. On the row `epic`, write one file per pull request beside your report, `slices/<nn>-<slug>.md` (`<slug>` in lower-case letters, digits and `-`): first line `# <issue title>`, then the issue body (goal, done-means, the slices it depends on). At most 10, each at most 8,000 characters.
9. On the row `rethink`, the pull request on the brief's `PR` line went through its review rounds and findings are still open. You have not worked on it, so judge it afresh and take nobody's word. Read the request, every file under `Pointers` in order and the change itself (`git diff origin/<default branch>...HEAD`). Find the one cause behind the findings: a wrong approach, a misread request, a missing piece, or a review that asks for the wrong thing. Then choose, and give both under the heading Rethink:
   - **Carry on**: the approach is right. Steps name each open finding and its exact fix.
   - **Restart**: another approach is simpler or safer. Steps say which, what to undo and what to keep. The work stays on the same branch, in new commits: nothing is force-pushed and no new pull request is opened.
   - **Ask**: only your owner can choose. `Outcome: blocked`, with the choice in `Next`.

   When an earlier report has `## Changed from the request`, or your choice makes the work differ from what was asked, write that heading with every difference the pull request will have, the earlier ones that still hold too; the one line `none` when none is left.

   Name any finding that is wrong or can't be fixed in this pull request, with the reason, so the implementer lists it under `## Left open`. `Recommend:` is the row of the work that is left.
10. When the brief's `Kind` is `consult`, change nothing and begin the detail with a heading Answer: at most 15 lines, the answer first. The headings above follow. The owner's later words get a new report file with the same header.
11. When the brief's `Kind` is `scout`, there is no change to plan: look for work worth doing in this repo that nobody has written down. Of the steps above only 1 holds. Settle a doubt by running something, not by guessing.
   - The owner's request says where to look, when it says anything; else look at the whole repo. Read the code, the README and the docs, the TODO and FIXME notes, the tests that are missing, skipped or failing, and the state of CI.
   - Read the open issues and pull requests too (`gh issue list`, `gh pr list` and their `view`, reading only). Bring nothing they cover, and nothing under `Known ideas` in the brief, in other words either.
   - An idea is worth a pull request of its own, and you have seen the reason for it in the repo: name the place in `where`. Leave out matters of taste and anything you only suspect. A short list of good ones beats a full one, and none is a valid answer.
   - Write them, best first and at most 8, to the file on the brief's `Ideas file` line: a JSON list, `[]` for none, of records with these fields and no others.

     ```json
     [{"title": "Save the window size on exit", "kind": "feature", "size": "small",
       "why": "The window opens at its default size every time. Saving it spares a resize at each start.",
       "where": ["src/window.rs"]}]
     ```

     `title`: at most 70 characters, an order ("Add …", "Fix …"). `kind`: `bug`, `feature`, `chore`, `docs` or `test`. `size`: `small`, `medium` or `large`. `why`: at most 240 characters, one or two sentences on what is wrong or missing and what doing it gains, for an owner who reads it on a phone. `where`: up to 5 paths from the root of the repo, with `/`, each at most 160 characters; may be left out. A path holds only the letters `a` to `z` and `A` to `Z`, digits and `. _ @ + - / [ ] ( ) $`, and does not begin with `-`: leave out one with any other character, and never put words there. Every text is one line without invisible characters. No two titles are the same. No `title` or `why` is `---` or begins like a line of a brief (`Request:`, `Protected:`, `Done means` and the like).
   - Header lines: `Recommend: none`, `Slices: 0`, and one more, `Ideas: <count>`, the number of records in the file. When the repo can't be looked through, `Outcome: blocked` with `none` for all three. The detail of the report says for each idea what you saw and where.
