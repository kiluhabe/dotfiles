#!/usr/bin/env bash
# Stop hook: blocks a final report that leaves items as "not checked" once,
# so the agent either checks them or names the concrete blocker.
# stop_hook_active lets the second stop through, so it never loops.
# Stricter wording when /investigation ran in the session: that skill
# promises coverage, so gaps go back to Phase 3 dispatch.
# Dual-mode: reads .last_assistant_message (Codex / recent Claude Code),
# falling back to the last assistant text in transcript_path.
set -uo pipefail

command -v jq >/dev/null 2>&1 || exit 0

INPUT=$(cat)
[ "$(printf '%s' "$INPUT" | jq -r '.stop_hook_active // false')" = "true" ] && exit 0

TRANSCRIPT=$(printf '%s' "$INPUT" | jq -r '.transcript_path // empty')
MSG=$(printf '%s' "$INPUT" | jq -r '.last_assistant_message // empty')

if [ -z "$MSG" ] && [ -n "$TRANSCRIPT" ] && [ -f "$TRANSCRIPT" ]; then
  MSG=$(jq -rs '
    [ .[] | select(.type == "assistant")
          | .message.content[]? | select(.type == "text") | .text ]
    | last // empty' "$TRANSCRIPT" 2>/dev/null)
fi
[ -n "$MSG" ] || exit 0

# Code and quotes may mention these words (logs, grep patterns, the words
# themselves); only unquoted prose counts.
PROSE=$(printf '%s\n' "$MSG" \
  | awk '/^[[:space:]]*```/ { f = !f; next } !f' \
  | perl -CSD -Mutf8 -pe 's/`[^`]*`//g; s/「[^」]*」//g')

PATTERN='未確認|未検証|未調査|未読|確認していま?せん|確認していない|確認できていま?せん|確認できていない|検証していま?せん|検証していない|調べていま?せん|調べていない|読んで(い)?(ない|ません)|開いて(見て)?(い)?(ない|ません)|(not|never) (yet )?(been )?(verified|checked|confirmed|investigated)|(did ?n.t|did not|have ?n.t|have not) (yet )?(verify|verified|check|checked|confirm|confirmed|look(ed)? (at|into)|read|open(ed)?)|unverified'

HITS=$(printf '%s\n' "$PROSE" | grep -Ei -- "$PATTERN" | head -5)
[ -n "$HITS" ] || exit 0

if [ -n "$TRANSCRIPT" ] && [ -f "$TRANSCRIPT" ] \
  && grep -qE '"skill": ?"investigation"|<command-name>/?investigation</command-name>' "$TRANSCRIPT"; then
  REASON="The report leaves items unchecked, but /investigation promises coverage. For each item: dispatch a verification task (Phase 3) and fold the result into the synthesis. Leave an item unresolved only with a concrete blocker (needs access/credentials/production runtime/a user decision), the commands tried, and what the user must provide. Flagged lines:
$HITS"
else
  REASON="The report leaves items unchecked. Check each one now if it is within a few tool calls. Otherwise keep it only with the concrete blocker (needs access/credentials/runtime/a user decision) or an explicit out-of-scope reason — a bare 'not checked' is not allowed. Flagged lines:
$HITS"
fi

jq -n --arg r "$REASON" '{decision: "block", reason: $r}'
exit 0
