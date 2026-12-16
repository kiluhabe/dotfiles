#!/usr/bin/env bash
# Stop / Notification hook: marks this tmux pane as waiting on the user, so the
# tmux status line shows a chip for it until the chip is clicked.
# usage: claude-attention.sh done|ask
set -uo pipefail

[ -n "${TMUX_PANE:-}" ] || exit 0
command -v tmux >/dev/null 2>&1 || exit 0

case "${1:-}" in
  done) mark="✓" ;;
  ask) mark="?" ;;
  *) exit 0 ;;
esac

# Same ownership check as claude-pane-session.sh: a nested claude -p run from a
# tool call shares TMUX_PANE but sits deeper below the _claude-pane wrapper.
if [ -n "${CLAUDE_PANE_PID:-}" ]; then
  p=$$
  hops=0
  while [ "$p" != "$CLAUDE_PANE_PID" ]; do
    p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
    hops=$((hops + 1))
    if [ -z "$p" ] || [ "$p" -le 1 ] || [ "$hops" -gt 3 ]; then exit 0; fi
  done
fi

input=$(cat)
id=$(jq -r '.session_id // empty' <<<"$input" 2>/dev/null) || exit 0
[ -n "$id" ] || exit 0

# The idle notice repeats after a minute of no input; it would bring back a
# chip the user already clicked away. Only real asks count.
if [ "$mark" = "?" ] && jq -e '(.notification_type // "") == "idle_prompt"
    or ((.message // "") | test("waiting for your input"; "i"))' <<<"$input" >/dev/null 2>&1; then
  exit 0
fi

# Without the wrapper, the recorded session still tells a nested run apart.
pane_id=$(tmux show-options -p -v -t "$TMUX_PANE" @claude-session-id 2>/dev/null || true)
if [ -n "$pane_id" ] && [ "$pane_id" != "$id" ]; then exit 0; fi

# The chip shows the start of the reply (or the ask). jq slices by character,
# so Japanese text isn't cut mid-byte; "#" is doubled so tmux shows it as text.
text=$(jq -r '.last_assistant_message // .message // empty' <<<"$input" 2>/dev/null || true)
if [ -z "$text" ] && [ "$mark" = "✓" ]; then
  transcript=$(jq -r '.transcript_path // empty' <<<"$input" 2>/dev/null || true)
  if [ -n "$transcript" ] && [ -f "$transcript" ]; then
    text=$(jq -rs '[.[] | select(.type == "assistant") | .message.content[]?
      | select(.type == "text") | .text] | last // empty' "$transcript" 2>/dev/null || true)
  fi
fi
text=$(jq -Rrs 'gsub("^\\s+|\\s+$"; "") | gsub("\\s+"; " ")
  | if length > 10 then .[0:10] + "..." else . end | gsub("#"; "##")' <<<"$text")

COLOR=$(command -v claude-session-color || echo "$HOME/bin/claude-session-color")
color=$("$COLOR" "$id" 2>/dev/null) || exit 0
tmux set-option -p -t "$TMUX_PANE" @claude-color "$color" >/dev/null 2>&1 || true
tmux set-option -p -t "$TMUX_PANE" @claude-attention-text "$text" >/dev/null 2>&1 || true
tmux set-option -p -t "$TMUX_PANE" @claude-attention "$mark" >/dev/null 2>&1 || true
exit 0
