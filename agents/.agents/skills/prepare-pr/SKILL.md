---
name: prepare-pr
description: Use when opening a pull request or writing / updating its description (e.g. `gh pr create`, filling in a PR template, drafting the PR body). Writes the description, lets the user edit it in their editor, opens the PR as a draft, then watches CI and automated reviews and fixes failures until they are clear.
---

# Prepare PR

The diff already shows *what* changed and *how*. The description exists to carry what the diff cannot: why the change is needed, what it does beyond the code, what was decided along the way, and how a reviewer can check it by hand. Write only that.

## Format

Use this format as-is. Keep every heading, in this order. When a section has nothing real to say, write `なし` under it — don't invent content to fill it, and don't drop the heading. If the repository has a PR template (`.github/pull_request_template.md` or similar), fill that template instead, and put the content of each section below under the template heading it fits. If a section has no matching heading, ask the user where it goes; don't change the template's structure on your own.

Never change the format on your own: no added, removed, renamed, or reordered sections. If the change seems to need a different shape, ask the user first and change it only with their OK.

```markdown
## 意図

## 影響

## リスク

## 実装中に決めたこと

## レビューで判断してほしいこと

## 動作確認
- [ ] 
```

1. **意図 — why.** What problem, need, or decision forced this change; why *not* making it was unacceptable. Link the issue or document it comes from. Not "added X" but "X was needed because …".
2. **影響.** Behavior the change produces that a reviewer can't infer from the diff: runtime behavior, user-visible effects, downstream or operational consequences.
3. **リスク.** What is gained and given up by merging, and how sure you are of each. Name foreseeable failure modes and their likelihood; say so when a risk is unverified.
4. **実装中に決めたこと.** Choices the issue or documents didn't state, that you settled while implementing — a spec gap you filled, a behavior you picked between options, a scope you cut. One line each: what you chose and why. Not choices the issue already made.
5. **レビューで判断してほしいこと.** Points you decided during implementation to leave to the reviewer instead of settling yourself. State the question, the options, and which one the PR currently takes.
6. **動作確認.** A `- [ ]` checklist of steps to operate the actual application and see the change work: where to go, what to do, what should happen. Each item is one action plus its expected result.

## What to leave out

- **What the diff shows.** No file-by-file walkthrough, no re-listing of functions, flags, or config keys, no "Changes" section paraphrasing the patch.
- **What CI shows.** No "tests pass", "lint clean", or commands CI already runs. 動作確認 covers only what a person has to do by hand.
- **Filler.** An empty section says `なし`. A forced sentence is worse than none.

## Workflow

When the user asks only for the description (not to open the PR), do steps 1–3, apply it with `gh pr edit` if a PR exists, and stop.

1. **Gather.** Find the base branch, the diff and commits against it, any linked issue or document (branch name, commit messages, conversation), and the repo's PR template. If the current branch is the default branch, stop and ask.
2. **Draft.** Write the title on the first line, a blank line, then the body in the format above, to a file in the session's temp directory (e.g. `$TMPDIR/pr-<branch>.md`).
3. **Hand edit.** Run `tmux-editor-open <file>`; if it fails, give the user the path instead. Tell the user to edit and save it, and keep the first line as the title. Wait for them to say they're done. From here on the text is the user's: don't reword it. Their "done" is the go-ahead to create the PR.
4. **Create as draft.** Push the branch if it has no upstream or is ahead of it (`git push -u origin HEAD`). Write lines 3+ of the file to a second file as the body, then `gh pr create --draft --base <base> --title <first line> --body-file <body file>`. If a PR for the branch already exists, update it with `gh pr edit <pr> --title <first line> --body-file <body file>` instead and leave its draft state alone. Print the PR URL.
5. **Watch CI.** Run `gh pr checks <pr> --watch` (in the background if the harness supports it) until it exits. Don't read pass/fail from its exit code — a failure and "no checks reported" both exit 1. Read the result from `gh pr checks <pr> --json name,state,bucket,link`. Checks can take a moment to register after a push; if none are reported, retry a few times over a minute or two before treating the repo as having no CI.
6. **Collect automated reviews.** Bot reviews (e.g. Copilot, CodeRabbit) arrive asynchronously and are not always checks, so after CI finishes, keep polling for a few minutes until a bot review newer than the last push appears or nothing changes. Fetch unresolved threads with `gh api graphql` on `pullRequest.reviewThreads { isResolved comments { databaseId body path line author { login __typename } } }`, plus top-level reviews from `gh pr view <pr> --json reviews`. A bot is an author with `__typename: Bot` or a `[bot]` login. Record handled comment IDs in `$TMPDIR/pr-<branch>.handled` and skip them in later rounds.
7. **Fix and repeat.**
   - **Failed check:** for a GitHub Actions check, take the run ID from its `link`, read `gh run view <run-id> --log-failed`, fix the cause, commit (a new commit), push, go back to step 5. If the failure is unrelated to the change (infra, flaky test), rerun it once with `gh run rerun <run-id> --failed`; if it fails again, report it instead of fixing around it. For a non-Actions check, report it with its link.
   - **Automated review comment:** fix it when it is correct, then commit, push, and go back to step 5. When you disagree with it or it needs a design call, don't fix or dismiss it silently — list it for the user.
   - Don't reply to or resolve review threads, and don't mark the PR ready for review; those are the user's.
   - If a fix changes what 影響 / リスク / 実装中に決めたこと say, propose the body edit in chat and apply it with `gh pr edit --body-file` only after the user OKs it.
   - Stop and report after three fix-and-push rounds in total, or sooner when the same check still fails after a fix.
8. **Report.** Done when every check is green and every automated comment is fixed or handed to the user. Report the PR URL, what was fixed per round, and anything left for the user.

## Common mistakes

- **Implementation dump.** A bullet list mirroring the diff. Cut it and write intent/impact/risk.
- **Missing why.** Opening with "Added…". If the first sentence of 意図 isn't a reason, rewrite it.
- **"No risk."** Every change trades something. If you truly see none, state what you checked to conclude that.
- **CI restated as verification.** "Unit tests pass" in 動作確認. CI already says so; list hand steps or write `なし`.
- **Unrecorded decisions.** A spec gap filled silently in code. If the issue didn't say it, it goes under 実装中に決めたこと.
- **Format drift.** Merging, renaming, or adding sections without asking.
