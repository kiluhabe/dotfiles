#!/usr/bin/env bash
# shellcheck disable=SC2016 # stub bodies are single-quoted so they expand when the stub runs
set -uo pipefail

# Tests for tmux-session-list's subcommands. Pass case names to run only those.

# shellcheck source=/dev/null # lib.sh is checked on its own
. "$(dirname "$0")/lib.sh"

# A suite run from inside claude would hand the hook its real wrapper pid.
unset CLAUDE_PANE_PID

ID1=11111111-1111-1111-1111-111111111111
ID2=22222222-2222-2222-2222-222222222222
ID3=33333333-3333-3333-3333-333333333333
HOOK=$BIN/../../agents/.agents/hooks/claude-pane-session.sh

find_cmd() { "$BIN/tmux-session-list" "$@"; }
cache() { printf '%s/claude-sessions' "$XDG_CACHE_HOME"; }

# Prints one index row. Arguments override columns as name=value.
index_row() {
  local -A v=(
    [id]=$ID1 [last_ts]=2026-12-01T10:40:00.000Z [repo]=myrepo [branch]=feat [flags]=""
    [cwd]=/p/myrepo [first_prompt]="first words" [last_prompt]="last words" [ai_title]="Some title"
    [pr_url]="" [pr_repo]="" [pr_number]="" [issue_url]="" [unreadable]=0 [prompts]=4
    [first_ts]=2026-12-01T10:00:00.000Z [cwd_now]=/p/myrepo [search_blob]="first words last words"
  )
  local kv out=() c
  for kv in "$@"; do v[${kv%%=*}]=${kv#*=}; done
  for c in "${COLS[@]}"; do out+=("${v[$c]}"); done
  (
    IFS=$'\t'
    echo "${out[*]}"
  )
}

# Replaces index.tsv with one row; add_index appends another.
write_index() {
  mkdir -p "$(cache)"
  index_row "$@" >"$(cache)/index.tsv"
}
add_index() { index_row "$@" >>"$(cache)/index.tsv"; }

test_preview_untouched() {
  local out
  write_index pr_number=7 pr_repo=o/r pr_url=https://github.com/o/r/pull/7
  out=$(find_cmd --preview "$ID1")
  assert_contains "$out" "press ctrl-g to fetch" pr
  assert_contains "$out" "press ctrl-s to summarize" summary
  assert_contains "$out" "first words" first
  assert_contains "$out" "last words" last
  assert_contains "$out" "Some title" title
}

test_preview_no_links() {
  write_index
  assert_contains "$(find_cmd --preview "$ID1")" "no PR/issue linked" links
}

test_preview_cached() {
  local out
  write_index pr_number=7 pr_repo=o/r
  mkdir -p "$(cache)/summary" "$(cache)/gh"
  printf 'Summary: did things\nStatus: waiting on CI\n' >"$(cache)/summary/$ID1.txt"
  printf 'PR #7 Fix it  OPEN  checks: pass\n' >"$(cache)/gh/$ID1.txt"
  out=$(find_cmd --preview "$ID1")
  assert_contains "$out" "did things" summary
  assert_contains "$out" "waiting on CI" status
  assert_contains "$out" "PR #7 Fix it" pr
  case "$out" in *press*)
    echo "still shows a press hint"
    exit 1
    ;;
  esac
}

test_preview_failed() {
  write_index
  mkdir -p "$(cache)/summary"
  printf 'auth required\nmore\n' >"$(cache)/summary/$ID1.err"
  assert_contains "$(find_cmd --preview "$ID1")" "failed: auth required" err
}

test_preview_waits_for_lock() {
  local out
  write_index
  mkdir -p "$(cache)/summary"
  : >"$(cache)/summary/$ID1.lock"
  (
    sleep 1
    printf 'Summary: late\nStatus: done\n' >"$(cache)/summary/$ID1.txt"
    rm "$(cache)/summary/$ID1.lock"
  ) &
  out=$(find_cmd --preview "$ID1")
  wait
  assert_contains "$out" "late" summary
}

test_preview_location_flags() {
  local out
  write_index flags=GW unreadable=3
  out=$(find_cmd --preview "$ID1")
  assert_contains "$out" "(gone)" gone
  assert_contains "$out" "(worktree)" worktree
  assert_contains "$out" "⚠ 3 unreadable lines" unreadable
}

test_outside_tmux() {
  local out code
  out=$(TMUX='' find_cmd %1 2>&1)
  code=$?
  assert_eq 1 "$code" exit
  assert_contains "$out" "must be run inside tmux" message
}

wait_unlocked() { # lock file
  local i
  for i in $(seq 1 100); do
    [ -e "$1" ] || return 0
    sleep 0.1
  done
  echo "still locked: $1"
  exit 1
}

# Puts stub commands first on PATH. Each records its args and stdin under $T.
stub() { # name script-body
  mkdir -p "$T/stub"
  printf '#!/usr/bin/env bash\necho "$*" >>"%s/%s-calls"\n%s\n' "$T" "$1" "$2" >"$T/stub/$1"
  chmod +x "$T/stub/$1"
  export PATH="$T/stub:$PATH"
}

transcript() { # writes a transcript for ID1 with the given user prompts
  local f p i=0
  f=$(session_file -p-myrepo "$ID1")
  for p in "$@"; do
    rec_user /p/myrepo feat "$i" "$p" >>"$f"
    i=$((i + 1))
  done
  rec_assistant /p/myrepo "$i" "final answer text" >>"$f"
}

test_summarize_writes_cache() {
  write_index
  transcript "please fix it"
  stub claude 'cat >"'"$T"'/claude-stdin"; printf "Summary: x\nStatus: y\n"'
  find_cmd --summarize "$ID1"
  wait_unlocked "$(cache)/summary/$ID1.lock"
  assert_eq "$(printf 'Summary: x\nStatus: y')" "$(cat "$(cache)/summary/$ID1.txt")" summary
  assert_contains "$(cat "$T/claude-stdin")" "please fix it" input
  assert_contains "$(cat "$T/claude-stdin")" "final answer text" input-assistant
  assert_contains "$(cat "$T/claude-calls")" "--model haiku" model
  assert_contains "$(cat "$T/claude-calls")" "--safe-mode" safe-mode
  assert_contains "$(cat "$T/claude-stdin")" "<transcript>" wrapped
}

test_summarize_truncates_input() {
  local a z
  write_index
  a=$(printf 'A%.0s' $(seq 25000))
  z=$(printf 'Z%.0s' $(seq 25000))
  transcript "HEAD$a" "$z"
  stub claude 'cat >"'"$T"'/claude-stdin"; echo "Summary: s"'
  find_cmd --summarize "$ID1"
  wait_unlocked "$(cache)/summary/$ID1.lock"
  [ "$(wc -m <"$T/claude-stdin")" -le 30100 ] || {
    echo "input too long: $(wc -m <"$T/claude-stdin")"
    exit 1
  }
  assert_contains "$(cat "$T/claude-stdin")" "HEAD" head
  assert_contains "$(cat "$T/claude-stdin")" "final answer text" tail
}

test_summarize_failure() {
  write_index
  transcript "x"
  stub claude 'echo "auth required" >&2; exit 1'
  find_cmd --summarize "$ID1"
  wait_unlocked "$(cache)/summary/$ID1.lock"
  assert_eq "" "$(find "$(cache)/summary" -name "$ID1.txt")" "no cache"
  assert_eq "auth required" "$(cat "$(cache)/summary/$ID1.err")" err
}

test_summarize_skips_when_locked() {
  write_index
  transcript "x"
  stub claude 'echo "Summary: s"'
  mkdir -p "$(cache)/summary"
  : >"$(cache)/summary/$ID1.lock"
  find_cmd --summarize "$ID1"
  sleep 0.5
  assert_eq "" "$(find "$T" -name claude-calls)" "claude not called"
  [ -e "$(cache)/summary/$ID1.lock" ] || {
    echo "lock removed"
    exit 1
  }
}

test_fetch_gh_pr_and_issue() {
  write_index pr_repo=o/r pr_number=7 issue_url=https://github.com/o/r/issues/42
  stub gh 'case "$1" in
    pr) echo "{\"number\":7,\"title\":\"Fix login\",\"state\":\"OPEN\",\"statusCheckRollup\":[{\"status\":\"COMPLETED\",\"conclusion\":\"SUCCESS\"}]}" ;;
    issue) echo "{\"number\":42,\"title\":\"Login broken\",\"state\":\"CLOSED\"}" ;;
  esac'
  find_cmd --fetch-gh "$ID1"
  wait_unlocked "$(cache)/gh/$ID1.lock"
  assert_eq 2 "$(grep -c . "$T/gh-calls")" calls
  assert_contains "$(cat "$(cache)/gh/$ID1.txt")" "PR #7 Fix login  OPEN  checks: pass" pr
  assert_contains "$(cat "$(cache)/gh/$ID1.txt")" "Issue #42 Login broken  CLOSED" issue
}

test_fetch_gh_none() {
  write_index
  stub gh 'echo "{}"'
  find_cmd --fetch-gh "$ID1"
  wait_unlocked "$(cache)/gh/$ID1.lock"
  assert_eq "" "$(find "$T" -name gh-calls)" "gh not called"
  assert_eq "no PR/issue found" "$(cat "$(cache)/gh/$ID1.err")" err
}

test_summarize_survives_popup_close() {
  local pgid
  write_index
  transcript "x"
  stub claude 'touch "'"$T"'/started"; sleep 1; echo "Summary: kept"'
  # Job control makes the command a process group leader, like the popup's
  # pty session; hanging that group up is what closing the popup does.
  pgid=$(
    set -m
    find_cmd --summarize "$ID1" &
    echo $!
    wait
  )
  for _ in $(seq 1 50); do [ -e "$T/started" ] && break; sleep 0.1; done
  kill -HUP -- "-$pgid" || {
    echo "could not hang up group $pgid"
    exit 1
  }
  wait_unlocked "$(cache)/summary/$ID1.lock"
  assert_eq "Summary: kept" "$(cat "$(cache)/summary/$ID1.txt" 2>/dev/null)" summary
}

dead_pid() {
  sleep 0 &
  local p=$!
  wait "$p"
  echo "$p"
}

test_preview_ignores_stale_lock() {
  local p
  write_index
  mkdir -p "$(cache)/summary"
  dead_pid >"$(cache)/summary/$ID1.lock"
  find_cmd --preview "$ID1" >"$T/out" &
  p=$!
  sleep 2
  if kill -0 "$p" 2>/dev/null; then
    kill "$p"
    echo "preview still waiting on a dead job's lock"
    exit 1
  fi
  assert_contains "$(cat "$T/out")" "press ctrl-s to summarize" summary
}

test_summarize_replaces_stale_lock() {
  write_index
  transcript "x"
  stub claude 'echo "Summary: fresh"'
  mkdir -p "$(cache)/summary"
  dead_pid >"$(cache)/summary/$ID1.lock"
  find_cmd --summarize "$ID1"
  wait_unlocked "$(cache)/summary/$ID1.lock"
  assert_eq "Summary: fresh" "$(cat "$(cache)/summary/$ID1.txt" 2>/dev/null)" summary
}

# $T/panes holds the `list-panes -a` rows (\x1f-separated): pane, window, session, session id.
# $T/clients holds the `list-clients` rows; the last-used client is on @3.
stub_tmux() {
  : >"$T/panes"
  printf '5\t/dev/ttys009\t@9\n100\t/dev/ttys001\t@3\n' >"$T/clients"
  stub tmux 'case "$1" in
    list-clients) cat "'"$T"'/clients" ;;
    new-session) printf "\$7\t%%9\n" ;;
    list-panes) case "$*" in
      *" -a "*) cat "'"$T"'/panes" ;;
      *) printf "%%9 sessions\n%%10 agent\n" ;;
    esac ;;
  esac'
  stub tmux-default-layout 'echo layout >>"'"$T"'/tmux-calls"; echo "TMUX_PANE=$TMUX_PANE ARGS=$1 $2" >>"'"$T"'/layout-env"'
  # `ps -A -o pid=,tty=,comm=`: each pane row's tty field doubles as the command
  # on it, with the row number as its pid.
  stub ps 'awk -F"\037" "{ print NR, \$5, \$5 }" "'"$T"'/panes"'
  export CLAUDE_SESSIONS_DIR=$T/sessions
  unset TMUX_PANE
}

# pane window session id [command-on-tty [role]]; a live txdf agent pane by default.
pane_row() { printf '%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\n' "$1" "$2" "$3" "$4" "${5:-claude}" "${6:-agent}" >>"$T/panes"; }

# mark title id: an open session's row, bold in the session's colour.
open_mark() { printf '\e[1;38;5;%sm%s %s\e[0m' "$("$BIN/claude-session-color" "$3")" "$1" "$2"; }

strip_ansi() { sed $'s/\033\\[[0-9;]*m//g'; }

ago() { jq -nr --argjson d "$1" 'now - $d * 86400 | todate'; }

test_groups_by_date() {
  stub_tmux
  write_index id=$ID1 last_ts="$(ago 0)" ai_title=today
  add_index id=$ID2 last_ts="$(ago 1)" ai_title=yesterday
  add_index id=$ID3 last_ts="$(ago 5)" ai_title=week
  add_index id=44444444-4444-4444-4444-444444444444 last_ts="$(ago 30)" ai_title=old
  assert_eq "$(printf '今日\n  today\n昨日\n  yesterday\n過去 7 日\n  week\nそれ以前\n  old')" \
    "$(find_cmd --list | cut -f2 | strip_ansi)" order
}

test_title_falls_back() {
  stub_tmux
  write_index ai_title="" first_prompt="do the thing"
  assert_contains "$(find_cmd --list | cut -f2 | strip_ansi)" "  do the thing" title
}

test_marks_open_sessions() {
  local here other plain
  stub_tmux
  write_index id=$ID1 ai_title=here-title
  add_index id=$ID2 ai_title=other-title
  add_index id=$ID3 ai_title=closed-title
  pane_row %5 @3 main "$ID1"
  pane_row %6 @4 work "$ID2"
  here=$(find_cmd --list | grep "^$ID1" | cut -f2)
  other=$(find_cmd --list | grep "^$ID2" | cut -f2)
  plain=$(find_cmd --list | grep "^$ID3" | cut -f2)
  assert_eq "$(open_mark ● here-title "$ID1")" "$here" here
  assert_eq "$(open_mark ▸ other-title "$ID2")" "$other" other
  assert_eq "  closed-title" "$plain" closed
}

test_enter_open_jumps() {
  local out calls
  stub_tmux
  write_index id=$ID2
  pane_row %6 @4 work "$ID2"
  out=$(find_cmd --enter "$ID2")
  calls=$(<"$T/tmux-calls")
  assert_eq "" "$out" output
  assert_contains "$calls" "switch-client -c /dev/ttys001 -t work" switch
  assert_contains "$calls" "select-window -t @4" window
  assert_contains "$calls" "select-pane -t %6" pane
  case "$calls" in *new-session*)
    echo "created a session"
    exit 1
    ;;
  esac
}

test_here_follows_latest_client() {
  stub_tmux
  write_index id=$ID1 ai_title=one
  add_index id=$ID2 ai_title=two
  pane_row %5 @3 main "$ID1"
  pane_row %6 @4 work "$ID2"
  printf '100\t/dev/ttys001\t@3\n200\t/dev/ttys002\t@4\n' >"$T/clients"
  assert_eq "$(open_mark ● two "$ID2")" "$(find_cmd --list | grep "^$ID2" | cut -f2)" here
  assert_eq "$(open_mark ▸ one "$ID1")" "$(find_cmd --list | grep "^$ID1" | cut -f2)" other
}

test_lists_all_repos() {
  stub_tmux
  write_index id=$ID1 repo=alpha
  add_index id=$ID2 repo=beta
  assert_eq 2 "$(find_cmd --list | grep -c -E "^($ID1|$ID2)")" rows
}

test_popup_on_latest_client() {
  stub_tmux
  write_index
  find_cmd --popup "$ID1"
  assert_contains "$(<"$T/tmux-calls")" "display-popup -c /dev/ttys001" client
}

test_switch_enter_uses_latest_client() {
  stub tmux 'case "$1" in list-clients) printf "5\t/dev/ttys009\t\$9\n100\t/dev/ttys001\t\$1\n" ;; esac'
  "$BIN/tmux-session-switch" --enter '$3'
  assert_contains "$(<"$T/tmux-calls")" 'switch-client -c /dev/ttys001 -t $3' switch
}

test_switch_marks_latest_client_session() {
  stub tmux 'case "$1" in
    list-clients) printf "5\t/dev/ttys009\t\$9\n100\t/dev/ttys001\t\$1\n" ;;
    list-sessions) printf "\$1\tmain\t2\t/p\n\$9\twork\t1\t/q\n" ;;
  esac'
  assert_contains "$("$BIN/tmux-session-switch" --list | grep main | strip_ansi)" "● main" mark
}

test_enter_closed_creates_session() {
  local verbs calls
  mkdir "$T/proj"
  stub_tmux
  write_index cwd="$T/proj"
  find_cmd --enter "$ID1"
  calls=$(<"$T/tmux-calls")
  assert_eq "TMUX_PANE=%9 ARGS= $T/proj" "$(<"$T/layout-env")" layout-dir
  verbs=$(grep -E '^(new-session|layout|send-keys|switch-client)' "$T/tmux-calls" | awk '{print $1}')
  assert_eq "$(printf 'new-session\nlayout\nsend-keys\nswitch-client')" "$verbs" order
  assert_contains "$calls" "new-session -d -P -F" new-session
  assert_contains "$calls" "-c $T/proj" cwd
  assert_contains "$calls" "send-keys -t %10 claude --resume $ID1 Enter" send-keys
  assert_contains "$calls" 'switch-client -c /dev/ttys001 -t $7' switch
}

test_enter_closed_uses_launch_cwd() {
  mkdir "$T/a" "$T/b"
  stub_tmux
  write_index cwd="$T/a" cwd_now="$T/b"
  find_cmd --enter "$ID1"
  assert_contains "$(<"$T/tmux-calls")" "-c $T/a" cwd
}

test_enter_refuses_missing_cwd() {
  local out
  stub_tmux
  write_index cwd="$T/gone"
  out=$(find_cmd --enter "$ID1")
  assert_contains "$out" "change-header:tab detail" keeps-keys
  assert_contains "$out" "⚠ cwd gone: $T/gone" message
  if grep -q new-session "$T/tmux-calls" 2>/dev/null; then
    echo "created a session"
    exit 1
  fi
}

test_enter_on_header_noop() {
  local out
  stub_tmux
  write_index
  out=$(find_cmd --enter -0)
  assert_eq "" "$out" output
  [ ! -e "$T/tmux-calls" ] || {
    echo "tmux was called: $(<"$T/tmux-calls")"
    exit 1
  }
}

test_cursor_follows_window_session() {
  local calls
  stub_tmux
  stub curl 'true'
  write_index id=$ID1 last_ts=2026-12-01T10:00:00.000Z
  add_index id=$ID2 last_ts=2026-12-01T11:00:00.000Z
  pane_row %5 @3 main "$ID1"
  export HERE_STATE=$T/here
  echo "$ID2" >"$HERE_STATE"
  find_cmd --tick "$T/sock"
  calls=$(<"$T/curl-calls")
  assert_contains "$calls" "reload-sync(" reload
  case "$calls" in *pos\(*)
    echo "chained pos after reload-sync, which fzf skips under --track"
    exit 1
    ;;
  esac
  assert_eq "$ID2" "$(<"$HERE_STATE")" "state kept until the move is sent"
  : >"$T/curl-calls"
  find_cmd --tick "$T/sock"
  assert_contains "$(<"$T/curl-calls")" "pos(3)" pos
  assert_eq "$ID1" "$(<"$HERE_STATE")" state
  : >"$T/curl-calls"
  find_cmd --tick "$T/sock"
  assert_eq "" "$(<"$T/curl-calls")" "no reload or move when nothing changed"
}

test_cursor_waits_for_indexed_session() {
  stub_tmux
  stub curl 'true'
  write_index id=$ID2
  pane_row %5 @3 main "$ID1"
  export HERE_STATE=$T/here
  : >"$HERE_STATE"
  find_cmd --tick "$T/sock"
  case "$(<"$T/curl-calls")" in *pos\(*)
    echo "moved to a session that is not indexed"
    exit 1
    ;;
  esac
  assert_eq "" "$(<"$HERE_STATE")" "state kept for retry"
  add_index id=$ID1
  find_cmd --tick "$T/sock"
  : >"$T/curl-calls"
  find_cmd --tick "$T/sock"
  assert_contains "$(<"$T/curl-calls")" "pos(" pos
  assert_eq "$ID1" "$(<"$HERE_STATE")" state
}

test_cursor_stays_while_querying() {
  stub_tmux
  stub curl 'case "$*" in *" -d "*) ;; *) echo "{\"query\":\"abc\"}" ;; esac'
  write_index id=$ID1
  pane_row %5 @3 main "$ID1"
  export HERE_STATE=$T/here
  : >"$HERE_STATE"
  find_cmd --tick "$T/sock"
  case "$(<"$T/curl-calls")" in *pos\(*)
    echo "moved the cursor during a query"
    exit 1
    ;;
  esac
  assert_eq "" "$(<"$HERE_STATE")" "state kept for retry"
}

test_tick_refreshes_index() {
  stub_tmux
  stub curl 'true'
  write_index id=$ID1
  export HERE_STATE=$T/here
  : >"$HERE_STATE"
  echo 5 >"$HERE_STATE.ticks"
  find_cmd --tick "$T/sock"
  assert_eq "" "$(<"$(cache)/index.tsv")" "index rebuilt from the (empty) projects dir"
}

test_open_needs_live_claude() {
  stub_tmux
  write_index id=$ID1 ai_title=t
  pane_row %5 @4 main "$ID1" zsh
  assert_eq "  t" "$(find_cmd --list | grep "^$ID1" | cut -f2)" stale
}

test_open_from_claude_pid_file() {
  stub_tmux
  write_index id=$ID1 ai_title=t
  pane_row %5 @4 main "" claude
  mkdir -p "$CLAUDE_SESSIONS_DIR"
  echo '{"pid":1,"sessionId":"'"$ID1"'","kind":"interactive"}' >"$CLAUDE_SESSIONS_DIR/1.json"
  assert_eq "$(open_mark ▸ t "$ID1")" "$(find_cmd --list | grep "^$ID1" | cut -f2)" pid-file
}

test_pid_file_needs_interactive() {
  stub_tmux
  write_index id=$ID1 ai_title=t
  pane_row %5 @4 main "" claude
  mkdir -p "$CLAUDE_SESSIONS_DIR"
  echo '{"pid":1,"sessionId":"'"$ID1"'","kind":"print"}' >"$CLAUDE_SESSIONS_DIR/1.json"
  assert_eq "  t" "$(find_cmd --list | grep "^$ID1" | cut -f2)" non-interactive
}

test_hook_id_beats_pid_file() {
  stub_tmux
  write_index id=$ID1 ai_title=one
  add_index id=$ID2 ai_title=two
  pane_row %5 @4 main "$ID2" claude
  mkdir -p "$CLAUDE_SESSIONS_DIR"
  echo '{"pid":1,"sessionId":"'"$ID1"'","kind":"interactive"}' >"$CLAUDE_SESSIONS_DIR/1.json"
  assert_eq "  one" "$(find_cmd --list | grep "^$ID1" | cut -f2)" stale-pid-file
  assert_eq "$(open_mark ▸ two "$ID2")" "$(find_cmd --list | grep "^$ID2" | cut -f2)" hook
}

test_here_needs_agent_role() {
  stub_tmux
  write_index id=$ID1 ai_title=t
  pane_row %5 @3 main "$ID1" claude shell
  assert_eq "$(open_mark ▸ t "$ID1")" "$(find_cmd --list | grep "^$ID1" | cut -f2)" other-role
}

test_hook_skips_nested_claude() {
  printf '#!/usr/bin/env bash\nn=$1; shift\nif [ "$n" -gt 0 ]; then "$0" $((n - 1)) "$@"; else "$@"; fi\ntrue\n' >"$T/nest"
  chmod +x "$T/nest"
  stub tmux 'true'
  echo '{"session_id":"x"}' | CLAUDE_PANE_PID=$BASHPID TMUX_PANE=%4 "$T/nest" 1 "$HOOK"
  assert_contains "$(<"$T/tmux-calls")" "@claude-session-id x" direct
  rm "$T/tmux-calls"
  echo '{"session_id":"x"}' | CLAUDE_PANE_PID=$BASHPID TMUX_PANE=%4 "$T/nest" 3 "$HOOK"
  [ ! -e "$T/tmux-calls" ] || {
    echo "a nested claude overwrote the pane's session"
    exit 1
  }
}

test_pane_session_hook() {
  stub tmux 'true'
  echo '{"session_id":"x"}' | TMUX_PANE=%4 "$HOOK"
  assert_eq "set-option -p -t %4 @claude-session-id x" "$(<"$T/tmux-calls")" set
  rm "$T/tmux-calls"
  echo '{"session_id":"x"}' | env -u TMUX_PANE "$HOOK"
  [ ! -e "$T/tmux-calls" ] || {
    echo "tmux was called without a pane"
    exit 1
  }
}

run_all "$@"
