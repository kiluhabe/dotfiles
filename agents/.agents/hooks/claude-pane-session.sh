#!/usr/bin/env bash
# SessionStart hook: records which Claude session this tmux pane runs, so
# tmux-session-list can mark it and jump to it. Resume and clear fire
# SessionStart again, which keeps the record current.
set -uo pipefail

[ -n "${TMUX_PANE:-}" ] || exit 0
command -v tmux >/dev/null 2>&1 || exit 0

# Only the claude that _claude-pane started owns the pane: its hooks sit at most
# a shell wrapper away from it, while a nested claude -p run from a tool call
# is further down the process tree.
if [ -n "${CLAUDE_PANE_PID:-}" ]; then
  p=$$
  hops=0
  while [ "$p" != "$CLAUDE_PANE_PID" ]; do
    p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
    hops=$((hops + 1))
    if [ -z "$p" ] || [ "$p" -le 1 ] || [ "$hops" -gt 3 ]; then exit 0; fi
  done
fi

id=$(jq -r '.session_id // empty' 2>/dev/null) || exit 0
[ -n "$id" ] || exit 0

tmux set-option -p -t "$TMUX_PANE" @claude-session-id "$id" >/dev/null 2>&1 || true
exit 0
