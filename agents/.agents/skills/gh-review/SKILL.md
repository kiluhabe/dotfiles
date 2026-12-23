---
name: gh-review
description: Use when the user wants to work through the GitHub pull requests waiting on their review — "レビュー依頼を捌く", "PR レビューを回す", "review my requested PRs" — including PRs where the author has replied to or pushed after the user's earlier review. Needs gh, tmux (txdf layout with glow viewer and Hunk diff panes), fzf and jq.
---

# gh-review

## Overview

Turns the user's review queue into sent reviews, one PR at a time: collect
and classify, let the user pick, have a subagent do a first-pass review,
put its findings in Hunk, agree with the user on what to send, then send it
in the user's own voice with a note that Claude sent it on their behalf.

Nothing reaches GitHub without the user's explicit OK on the exact payload.
That covers reviews, replies, reactions, and clones.

`<skill>` below is this skill's directory. Scripts that call `gh`, `git` or
`tmux` must run with the sandbox disabled: gh fails TLS inside it, and git
and tmux write outside the workspace. Pass `$TMUX_PANE` as `<pane>`.

## Setup (once per run)

1. `RUN=~/.cache/gh-review/runs/$(date +%Y%m%d-%H%M%S) && mkdir -p $RUN`.
2. If `~/.cache/gh-review/style.md` is missing, or the user asked to refresh
   it, build it (see "Style guide").
3. `bash <skill>/scripts/gh-review-list $RUN`. It lists review requests opened
   within the last month and reviewed PRs updated within it, newest first,
   and flags dependency updates and drafts (listed only when the user or
   their team is a requested reviewer). Exit 2 means gh isn't
   authenticated; tell the user to run `! gh auth login`.
4. `bash <skill>/scripts/gh-review-pick $RUN <pane>`. Exit 1 means nothing
   was picked; stop. Otherwise `$RUN/selected.json` holds the queue. In the
   picker, ctrl-o shows the PR under the cursor in the glow pane, ctrl-x
   shows or hides dependency updates and ctrl-d drafts (both hidden at
   first); tell the user so.

## Prepare every PR (before the first one is discussed)

`<key>` is `<owner>__<repo>__<n>`; keep each PR's files in `$RUN/<key>/`.
All first-pass reviews run at once, so by the time the user is done with one
PR the next is usually ready.

1. **Checkout**, one PR after another (checkouts of the same repo would
   collide): `bash <skill>/scripts/gh-review-checkout <repo> <n> [--since <since_sha>]`
   (`--since` only for reacted). Exit 4 = no clone under `~/work` or `~/code`:
   collect these and ask once, for all of them, whether to clone and into
   which root, then rerun with `--clone-into <root>`; drop the PRs declined.
   Keep each output; `fallback_full` is told to the user when that PR comes up.
2. **Conversation and CI.** For each PR,
   `bash <skill>/scripts/gh-review-threads <repo> <n> > $RUN/<key>/threads.json`,
   then `bash <skill>/scripts/gh-review-desc $RUN <key>`. The description now
   also holds the PR's comments and reviews and its failing checks.
3. **Pick the reviewers** and show them as one table, a line of why for each:
   - `architect` for design or structural changes, public interfaces,
     schemas or migrations, auth and security, concurrency, large changes
     spanning layers, or a reacted PR whose open points were about design.
   - `implementer` otherwise (the default).
4. **Dispatch them all** in one message, in the background, each with
   `references/review-brief.md` filled in (`ci_failures` from threads.json).
   Each writes `$RUN/<key>/findings.json`.

## Per PR (in selected.json order)

1. **Wait** for this PR's findings, then `bash <skill>/scripts/gh-review-desc $RUN <key>`
   again so the CI section carries the reviewer's analysis. If `fallback_full`
   was true, tell the user the last reviewed commit is gone (force push) and
   the whole PR is shown.
2. **Show it.** `tmux-glow-open $RUN/desc/<key>.md`, then
   `bash <skill>/scripts/gh-review-hunk open $RUN <pane> <worktree> <range>`,
   adding `-- <paths...>` from the checkout output for reacted PRs. Exit 6 =
   no diff pane, exit 7 = Hunk didn't start; report and stop.
3. **Earlier conversation.**
   `jq -f <skill>/scripts/lib/threads-to-hunk.jq $RUN/<key>/threads.json | hunk session comment apply --repo <worktree> --stdin`
   puts every inline thread, others' included, into Hunk. For a reacted PR
   shown with `-- <paths...>`, pipe `jq --argjson paths '<paths as a JSON array>' '. + {paths: $paths}' $RUN/<key>/threads.json`
   into the filter instead, so only threads on the shown files go in; PR-level comments
   and reviews are in the glow pane. GitHub comment text goes to Hunk only
   through that pipe, never as a command-line argument (it may contain
   backticks or `$(…)`).
   For a reacted PR, show in chat each thread from `threads` and each of
   `issue_comments` as it was written: every comment as `@author:` followed
   by its body verbatim in a `>` blockquote, in order. Put your own reading
   after the quotes, never in place of them. The user judges the tone from
   the original words. Skip comments by bots and CI notices. For any PR, say
   in one line which checks fail and who has requested changes, going by
   each person's latest review in `timeline` (a later approval cancels it).
4. **Into Hunk.**
   `jq --arg agent <reviewer> '{agent: $agent, findings: .findings}' $RUN/<key>/findings.json | jq -f <skill>/scripts/lib/findings-to-hunk.jq | hunk session comment apply --repo <worktree> --stdin --focus`.
   In chat, give the summary, counts per level, `unread_links`, and the
   reviewer's `thread_responses`, each under the verbatim quote of the
   comment it answers.
5. **Agree.** The user replies on the notes in Hunk ("送る", "削除",
   "書き換え: …", or free text) and/or in chat. Read Hunk replies with
   `hunk session comment list --repo <worktree> --type user --json`.
   Settle every finding and every thread response: send or drop, and at
   which level. The exact wording is the user's to finish in step 7.
6. **Draft `$RUN/<key>/plan.json`.**

   ```json
   {"repo": "owner/repo", "number": 1, "commit_id": "<head_sha from checkout>", "login": "<gh login>",
    "event": "APPROVE|COMMENT|REQUEST_CHANGES", "body": "string",
    "comments": [{"path": "", "line": 0, "side": "RIGHT|LEFT", "body": ""}],
    "replies": [{"comment_id": 0, "kind": "review_comment|issue_comment", "body": ""}],
    "reactions": [{"comment_id": 0, "kind": "review_comment|issue_comment", "content": "+1|heart"}]}
   ```

   - Draft every body in the style of `style.md`, and start each inline
     comment with its level (see `references/comment-levels.md`).
   - `event`: `APPROVE` only if no MUST is being sent and the user agreed.
     With a MUST it is `COMMENT`; use `REQUEST_CHANGES` only if the user says
     so. For an approve with nothing else to say, leave `body` empty:
     "LGTM！" is filled in.
   - Leave out the "sent by Claude" note. The script adds it, with the
     login, to each comment and reply; the review body (e.g. "LGTM！") gets
     none.
   - A reply to a review thread uses the thread's `root_id` with
     `kind: review_comment`, because GitHub only takes replies on the root. A
     reply to a PR-level comment uses `kind: issue_comment`; it is posted as a
     new PR comment, so quote or @-mention what it answers. Reactions target
     the exact comment being acknowledged (its `id`).
   - With only reactions or replies, set `event: COMMENT` and leave `body`
     and `comments` empty. No review is posted then.
7. **Hand edit.** Skip this and step 8 when `comments` and `replies` are both
   empty (only the review body and reactions); go to step 9. Otherwise `bash <skill>/scripts/gh-review-drafts export $RUN/<key>/plan.json $RUN/<key>/drafts.md`,
   then `tmux-editor-open $RUN/<key>/drafts.md`. Tell the user to edit and
   save it, keep the `gh-review:` marker lines with nothing after `-->`,
   and empty a body to drop that comment or reply (an empty review body on
   an approve sends "LGTM！"). Wait for them to say they're done, then
   `bash <skill>/scripts/gh-review-drafts import $RUN/<key>/drafts.md $RUN/<key>/plan.json`.
   Exit 2 from either command means nothing was written; relay its message
   and let the user fix the file. Import turns codes such as `:bow:` into the
   emoji (not in code or URLs). From here on the text is the user's:
   don't reword it.
8. **Typo check.** Read the imported bodies for misspellings, wrong
    particles and doubled words only; leave style and markdown structure
    alone. List each as `before → after` in chat, quoting enough of the
    line that it matches one place. Apply only the ones the user OKs, by
    replacing exactly those strings in `drafts.md`, then import again
    (tell the user to reload the file if it is open). With none found, say
    so and move on.
9. **Confirm.** Show `bash <skill>/scripts/gh-review-submit --dry-run $RUN/<key>/plan.json`
   output in chat and get an explicit OK on it. If `plan.json` changes after
   that for any reason, run the dry-run again and ask again.
10. **Send.** `bash <skill>/scripts/gh-review-submit $RUN/<key>/plan.json`.
    - Exit 2: the plan is malformed; nothing was sent. Fix it, then go back to step 9.
    - Exit 3: the PR moved since the review; nothing was sent. Ask whether
      to review the new commits (checkout again with `--since <old head>`, refresh threads and description, delete `$RUN/<key>/findings.json`, run a new first pass for just this PR, and go on from step 1).
    - Exit 5: a request failed; report it. Rerunning resumes without
      double-posting.

## Finish

If the user stops before the end of the queue, stop the first passes still
running before cleanup; they work in the worktrees it removes.

`bash <skill>/scripts/gh-review-hunk restore $RUN <pane>`, then
`bash <skill>/scripts/gh-review-cleanup` to remove the review worktrees
(without asking). Exit 1 means some had changes and were left; name them.
Show a table of PR, event, and counts sent (or skipped and why).

There is no resume. Running the skill again re-lists everything: PRs you
reviewed drop out, and come back as reacted once someone responds.

## Style guide

1. `bash <skill>/scripts/gh-review-style-sample $RUN/style-sample.json`.
2. Dispatch `mechanical`: read that file and write a draft `style.md`
   (max 800 words) to `$RUN/style-draft.md`. The draft covers sentence endings and
   politeness, emoji, how levels are written, how suggestions are phrased
   (suggestion blocks or not), length, and recurring phrases, with short
   generic examples.
3. Before showing the draft, remove any repository name, URL, person,
   product name, or code fragment from it. Show the draft and save it to
   `~/.cache/gh-review/style.md` only once the user approves. Then delete
   the sample file and the draft file.

## Common mistakes

| Mistake | Instead |
|---------|---------|
| Posting with `gh api` directly | Always go through `gh-review-submit` (head check, diff-range check, note, resume). |
| Waiting for one first pass before dispatching the next | Dispatch every reviewer together in "Prepare every PR". |
| Sending after "looks good" on the findings | The OK has to be on the dry-run payload. |
| Writing the "sent by Claude" note into `plan.json` | The script adds it; writing it too doubles it. |
| Running `hunk diff` in your own shell | It's a TUI; the diff pane gets it via `gh-review-hunk open`. |
| Reviewing every file of a reacted PR | Review the `range` from checkout; the earlier review covered the rest. |
| Copying repo or company names into `style.md` | It holds abstract traits only. |
| Summarizing what the author or other reviewers said | Quote it verbatim; summaries lose the tone. |
| Polishing the user's edited text after import | Only typo fixes they OK'd in step 8 change it. |
