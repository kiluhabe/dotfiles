# Input:  {"login": <viewer login>, "pr": gh-review-threads' GraphQL PullRequest}
# Output:
#   threads         review threads the viewer took part in (reacted review)
#   issue_comments  PR-level comments by others since the viewer's last review
#   all_threads     every review thread not started by a bot (for Hunk)
#   timeline        PR-level comments and reviews by others, oldest first,
#                   bots left out (for the description in glow)
#   ci_failures     failing checks on the head commit; run_id is set only for
#                   GitHub Actions, whose logs gh can read
# Threads are {path, line, side, resolved, root_id, comments: [{id, author,
# body, created_at}]}.

def is_bot: . != null and (.__typename == "Bot" or (.login // "" | endswith("[bot]")));
def c: {id: .databaseId, author: (.author.login // "ghost"), body, created_at: .createdAt};
def thread: {path, line: (.line // .originalLine), side: .diffSide, resolved: .isResolved,
             root_id: .comments.nodes[0].databaseId, comments: [.comments.nodes[] | c]};

.login as $me
| .pr
| (.mine.nodes[0].submittedAt // "") as $t
| (.reviewThreads.nodes // []) as $threads
| (.comments.nodes // []) as $comments
| {
    threads: [$threads[] | select(any(.comments.nodes[]; .author.login == $me)) | thread],
    issue_comments: [$comments[] | select(.createdAt > $t and .author.login != $me) | c],
    all_threads: [$threads[] | select(.comments.nodes[0].author | is_bot | not) | thread],
    timeline: ([($comments[] | select(.author | is_bot | not) | c + {kind: "comment"}),
                ((.reviews.nodes // [])[]
                 | select((.author | is_bot | not) and .state != "PENDING"
                          and (.state != "COMMENTED" or (.body // "") != ""))
                 | {author: (.author.login // "ghost"), body: (.body // ""), created_at: .submittedAt,
                    kind: "review", state})]
               | map(select(.author != $me)) | sort_by(.created_at)),
    ci_failures: [(.commits.nodes[0].commit.statusCheckRollup.contexts.nodes // [])[]
                  | if .__typename == "CheckRun" then
                      select(.conclusion as $s | ["FAILURE", "TIMED_OUT", "STARTUP_FAILURE"] | index($s))
                      | {name, url: .detailsUrl, run_id: .checkSuite.workflowRun.databaseId}
                    else
                      select(.state == "FAILURE" or .state == "ERROR")
                      | {name: .context, url: .targetUrl, run_id: null}
                    end]
  }
