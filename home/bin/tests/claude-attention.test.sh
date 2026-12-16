#!/usr/bin/env bash
# shellcheck disable=SC2016 # stub bodies and expected tmux targets are literal
set -uo pipefail

# Tests for the status-line attention chips: claude-session-color, the
# claude-attention.sh hook and tmux-claude-jump. Pass case names to run only
# those.

# shellcheck source=/dev/null # lib.sh is checked on its own
. "$(dirname "$0")/lib.sh"

# A suite run from inside claude would hand the hook its real wrapper pid.
unset CLAUDE_PANE_PID

HOOK=$BIN/../../agents/.agents/hooks/claude-attention.sh

# name script-body: a command on PATH that logs its args to $T/<name>-calls.
stub() {
  mkdir -p "$T/stub"
  printf '#!/usr/bin/env bash\necho "$*" >>"%s/%s-calls"\n%s\n' "$T" "$1" "$2" >"$T/stub/$1"
  chmod +x "$T/stub/$1"
  export PATH="$T/stub:$BIN:$PATH"
}

test_color_is_stable() {
  local a b c
  a=$("$BIN/claude-session-color" 11111111-1111-1111-1111-111111111111)
  b=$("$BIN/claude-session-color" 11111111-1111-1111-1111-111111111111)
  c=$("$BIN/claude-session-color" 22222222-2222-2222-2222-222222222222)
  assert_eq "$a" "$b" same-id
  case "$c" in '' | *[!0-9]*)
    echo "not a colour number: $c"
    exit 1
    ;;
  esac
}

test_hook_marks_pane() {
  local color
  stub tmux 'case "$1" in show-options) echo x ;; esac'
  color=$("$BIN/claude-session-color" x)
  echo '{"session_id":"x"}' | TMUX_PANE=%4 "$HOOK" ask
  assert_contains "$(<"$T/tmux-calls")" "set-option -p -t %4 @claude-color $color" color
  assert_contains "$(<"$T/tmux-calls")" "set-option -p -t %4 @claude-attention ?" mark
}

test_hook_marks_pane_without_recorded_id() {
  stub tmux 'true'
  echo '{"session_id":"x"}' | TMUX_PANE=%4 "$HOOK" "done"
  assert_contains "$(<"$T/tmux-calls")" "@claude-attention ✓" mark
}

test_hook_skips_nested_claude() {
  stub tmux 'case "$1" in show-options) echo pane-session ;; esac'
  echo '{"session_id":"nested"}' | TMUX_PANE=%4 "$HOOK" "done"
  case "$(<"$T/tmux-calls")" in *set-option*)
    echo "a nested claude marked the pane"
    exit 1
    ;;
  esac
}

test_hook_ignores_idle_notice() {
  stub tmux 'true'
  echo '{"session_id":"x","notification_type":"idle_prompt","message":"Claude is waiting for your input"}' |
    TMUX_PANE=%4 "$HOOK" ask
  [ ! -e "$T/tmux-calls" ] || case "$(<"$T/tmux-calls")" in *set-option*)
    echo "the idle notice brought a chip back"
    exit 1
    ;;
  esac
}

test_jump_switches_the_clicking_client() {
  stub tmux 'case "$1" in display-message) printf "\$2\t@7\n" ;; esac'
  "$BIN/tmux-claude-jump" %9 /dev/ttys003
  assert_contains "$(<"$T/tmux-calls")" 'switch-client -c /dev/ttys003 -t $2' client
}

test_hook_shows_reply_start() {
  stub tmux 'true'
  jq -nc '{session_id: "x", last_assistant_message: "了解です。\n  #1 をコミットしました。"}' |
    TMUX_PANE=%4 "$HOOK" "done"
  assert_contains "$(<"$T/tmux-calls")" "@claude-attention-text 了解です。 ##1 を..." text
}

test_hook_shows_short_ask_whole() {
  stub tmux 'true'
  jq -nc '{session_id: "x", message: "Allow?"}' | TMUX_PANE=%4 "$HOOK" ask
  grep -qx "set-option -p -t %4 @claude-attention-text Allow?" "$T/tmux-calls" || {
    echo "a short ask was not shown whole"
    exit 1
  }
}

test_hook_needs_pane() {
  stub tmux 'true'
  echo '{"session_id":"x"}' | env -u TMUX_PANE "$HOOK" "done"
  [ ! -e "$T/tmux-calls" ] || {
    echo "tmux was called without a pane"
    exit 1
  }
}

test_jump_goes_to_pane_and_clears() {
  stub tmux 'case "$1" in display-message) printf "\$2\t@7\n" ;; esac'
  "$BIN/tmux-claude-jump" %9
  assert_eq "$(printf '%s\n' \
    "display-message -p -t %9 #{session_id}	#{window_id}" \
    'switch-client -t $2' \
    "select-window -t @7" \
    "select-pane -t %9" \
    "set-option -p -u -t %9 @claude-attention")" "$(<"$T/tmux-calls")" calls
}

test_jump_ignores_gone_pane() {
  stub tmux 'exit 1'
  "$BIN/tmux-claude-jump" %9
  assert_eq 1 "$(wc -l <"$T/tmux-calls" | tr -d ' ')" "only the lookup ran"
}

run_all "$@"
