# Input:  the entries of one Claude Code transcript, as an array
# Output: URLs of the PRs its successful `gh pr create` calls printed

def blocks($type): .[] | select(.type == $type) | .message.content | arrays | .[];

[blocks("assistant")
 | select(.type == "tool_use"
          and (.input.command? // "" | test("(^|[;&|(\n])\\s*(\\w+=\\S*\\s+)*gh pr create\\b")))
 | .id] as $ids
| [blocks("user")
   | select(.type == "tool_result" and (.is_error | not)
            and (.tool_use_id as $id | $ids | index($id)))
   | .content | if type == "array" then map(.text? // "") | join("\n") else tostring end
   | scan("https://[^/\\s\"]+/[^/\\s\"]+/[^/\\s\"]+/pull/[0-9]+")]
| unique
