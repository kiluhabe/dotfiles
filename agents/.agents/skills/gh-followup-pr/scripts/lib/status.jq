# Input:  {"login": <viewer login>, "prs": [PullRequest nodes (pr.graphql)]}
# Output: one status per PR, newest first:
#   reasons        why the PR needs follow-up: conflict, conflict? (GitHub
#                  hasn't worked it out), ci:<n>, review:<n>, approved,
#                  truncated (more activity than was fetched)
#   points         every review thread, review body and PR-level comment by
#                  someone else; `open` marks the ones still to handle.
#                  PR-level comments by bots are listed but never open, since
#                  most are CI notices
#   ci             failed and pending checks on the head commit; `truncated`
#                  when there are more than were fetched
#   merge_blockers what stands between this PR and a merge; [] means mergeable
# A thread is handled once the viewer has the last word in it, or gave the last
# comment a thumbs-up after replying earlier. A thread the viewer never replied
# in stays open whatever its reactions. PR-level points have no threads, so
# only a thumbs-up closes one; a later comment by the viewer may have been
# about something else and just sets `viewer_spoke_later`.
# Missing connections count as empty so fixtures only need what matters.

def is_bot: . != null and (.__typename == "Bot" or (.login // "" | endswith("[bot]")));
def nodes($c): $c.nodes // [];
def truncated($c): ($c.pageInfo.hasNextPage // false) or ($c.pageInfo.hasPreviousPage // false);
def acked: any((.reactionGroups // [])[]; .content == "THUMBS_UP" and .viewerHasReacted);
def comment($me): {
  id: .databaseId, node_id: .id, author: (.author.login // "ghost"), bot: (.author | is_bot),
  mine: (.author.login? == $me), acked: acked, body: (.body // ""), created_at: (.createdAt // .submittedAt)
};

.login as $me
| [.prs | unique_by(.id)[]
   | . as $pr
   | ([(nodes(.comments)[], (nodes(.reviews)[] | select((.body // "") != "" and .state != "PENDING")))
       | select(.author.login? == $me) | .createdAt // .submittedAt] | max // "") as $spoke
   | [nodes(.reviewThreads)[]
      | [nodes(.comments)[] | comment($me)] as $cs
      | select(any($cs[]; .mine | not))
      | ($cs | map(.mine) | rindex(true)) as $my_last
      | $cs[($my_last // -1) + 1:] as $unanswered
      | {
          kind: "review_comment", root_id: $cs[0].id, path, line: (.line // .originalLine),
          side: .diffSide, resolved: .isResolved, outdated: (.isOutdated // false), comments: $cs,
          open: ((.isResolved | not) and ($unanswered | length > 0)
                 and ($my_last == null or ($unanswered[-1].acked | not))),
          to_ack: [$unanswered[] | select(.acked | not) | .node_id]
        }] as $threads
   | [((nodes(.reviews)[]
        | select((.body // "") != "" and .state != "PENDING")
        | {kind: "review", state} + {c: comment($me), min: (.isMinimized // false)}),
       (nodes(.comments)[]
        | {kind: "issue_comment"} + {c: comment($me), min: (.isMinimized // false)}))
      | select((.c.mine | not) and (.min | not))
      | {
          kind, state, root_id: .c.id, comments: [.c],
          open: ((.c.acked or (.kind == "issue_comment" and .c.bot)) | not),
          viewer_spoke_later: ($spoke > .c.created_at),
          to_ack: (if .c.acked or (.kind == "issue_comment" and .c.bot) then [] else [.c.node_id] end)
        }] as $remarks
   | ($threads + $remarks) as $points
   | [$points[] | select(.open)] as $open
   | nodes(.commits.nodes[0].commit.statusCheckRollup.contexts) as $checks
   | {
       failed: [$checks[]
         | if .__typename == "CheckRun" then
             select(.conclusion as $c
                    | ["FAILURE", "TIMED_OUT", "STARTUP_FAILURE", "CANCELLED", "ACTION_REQUIRED", "STALE"] | index($c))
             | {name, conclusion, url: .detailsUrl, run_id: .checkSuite.workflowRun.databaseId}
           else
             select(.state == "FAILURE" or .state == "ERROR")
             | {name: .context, conclusion: .state, url: .targetUrl, run_id: null}
           end],
       pending: [$checks[]
         | if .__typename == "CheckRun" then select(.status != "COMPLETED") | .name
           else select(.state == "PENDING" or .state == "EXPECTED") | .context end]
     } as $ci
   | (truncated(.reviews) or truncated(.reviewThreads) or truncated(.comments)
      or any(nodes(.reviewThreads)[]; truncated(.comments))
      or truncated(.commits.nodes[0].commit.statusCheckRollup.contexts)) as $truncated
   | nodes(.latestOpinionatedReviews) as $opinions
   | [$opinions[] | select(.state == "CHANGES_REQUESTED") | .author.login // "ghost"] as $against
   | (.reviewDecision == "APPROVED"
      or (.reviewDecision == null and ($against | length) == 0 and any($opinions[]; .state == "APPROVED"))) as $approved
   | {
       repo: .repository.nameWithOwner, number, title, url, state, draft: (.isDraft // false),
       author: (.author.login // "ghost"), created_at: .createdAt,
       base: .baseRefName, default_branch: .repository.defaultBranchRef.name,
       head_ref: .headRefName, head_repo: .headRepository.nameWithOwner, head_sha: .headRefOid,
       mergeable, merge_state: .mergeStateStatus, review_decision: .reviewDecision, approved: $approved,
       approvals: [$opinions[] | select(.state == "APPROVED")
                   | {author: (.author.login // "ghost"), submitted_at: .submittedAt,
                      on_head: (.commit.oid == $pr.headRefOid)}],
       changes_requested_by: $against,
       merge_queue: (.isMergeQueueEnabled // false),
       merge_methods: [(if .repository.mergeCommitAllowed then "merge" else empty end),
                       (if .repository.squashMergeAllowed then "squash" else empty end),
                       (if .repository.rebaseMergeAllowed then "rebase" else empty end)],
       default_merge_method: (.repository.viewerDefaultMergeMethod // "" | ascii_downcase),
       ci: ($ci + {truncated: truncated(.commits.nodes[0].commit.statusCheckRollup.contexts)}), points: $points,
       reasons: [
         (if .mergeable == "CONFLICTING" then "conflict" elif .mergeable == "UNKNOWN" then "conflict?" else empty end),
         (if $ci.failed != [] then "ci:\($ci.failed | length)" else empty end),
         (if $open != [] then "review:\($open | length)" else empty end),
         (if $approved then "approved" else empty end),
         (if $truncated then "truncated" else empty end)
       ],
       merge_blockers: [
         (if .state != "OPEN" then "state is \(.state)" else empty end),
         (if .isDraft then "draft" else empty end),
         (if $approved then empty else "not approved" end),
         (if $against != [] then "changes requested by \($against | join(", "))" else empty end),
         (if .mergeable != "MERGEABLE" then "mergeable is \(.mergeable)" else empty end),
         (if $ci.failed != [] then "failed checks: \([$ci.failed[].name] | join(", "))" else empty end),
         (if $checks == [] then "no checks reported" else empty end),
         (if $ci.pending != [] then "pending checks: \($ci.pending | join(", "))" else empty end),
         (if $open != [] then "\($open | length) open points" else empty end),
         (if .mergeStateStatus | . == "BLOCKED" or . == "BEHIND" or . == "UNKNOWN"
          then "merge state is \(.mergeStateStatus)" else empty end),
         (if $truncated then "too much activity to read in full" else empty end)
       ]
     }
  ]
| sort_by(.created_at // "", .number) | reverse
