#!/usr/bin/env bash
# shellcheck disable=SC2016 # stub bodies are single-quoted so they expand when the stub runs
set -uo pipefail

# Tests for tmux-session-find's subcommands. Pass case names to run only those.

# shellcheck source=/dev/null # lib.sh is checked on its own
. "$(dirname "$0")/lib.sh"

ID1=11111111-1111-1111-1111-111111111111

find_cmd() { "$BIN/tmux-session-find" "$@"; }
cache() { printf '%s/claude-sessions' "$XDG_CACHE_HOME"; }

# Writes a one-row index.tsv. Arguments override columns as name=value.
write_index() {
  local -A v=(
    [id]=$ID1 [last_ts]=2026-12-01T10:40:00.000Z [repo]=myrepo [branch]=feat [flags]=""
    [cwd]=/p/myrepo [first_prompt]="first words" [last_prompt]="last words" [ai_title]="Some title"
    [pr_url]="" [pr_repo]="" [pr_number]="" [issue_url]="" [unreadable]=0 [prompts]=4
    [first_ts]=2026-12-01T10:00:00.000Z [cwd_now]=/p/myrepo [search_blob]="first words last words"
  )
  local kv out=() c
  for kv in "$@"; do v[${kv%%=*}]=${kv#*=}; done
  for c in "${COLS[@]}"; do out+=("${v[$c]}"); done
  mkdir -p "$(cache)"
  (
    IFS=$'\t'
    echo "${out[*]}"
  ) >"$(cache)/index.tsv"
}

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

stub_tmux() {
  stub tmux 'case "$1" in
    new-window) echo %9 ;;
    display-message) echo @3 ;;
    list-panes) printf "%%9 watch\n%%10 agent\n" ;;
  esac'
  stub tmux-default-layout 'echo "TMUX_PANE=$TMUX_PANE" >>"'"$T"'/layout-env"'
}

test_resume_refuses_missing_cwd() {
  local out code
  write_index cwd="$T/gone"
  stub_tmux
  out=$(find_cmd --resume "$ID1" 2>&1)
  code=$?
  assert_eq 1 "$code" exit
  assert_contains "$out" "cwd gone: $T/gone" message
  if grep -q new-window "$T/tmux-calls" 2>/dev/null; then
    echo "opened a window"
    exit 1
  fi
}

test_resume_opens_txdf_window() {
  mkdir "$T/proj"
  write_index cwd="$T/proj" cwd_now="$T/proj"
  stub_tmux
  find_cmd --resume "$ID1"
  assert_contains "$(cat "$T/tmux-calls")" "new-window -c $T/proj -n feat" new-window
  assert_eq "TMUX_PANE=%9" "$(cat "$T/layout-env")" layout
  assert_contains "$(cat "$T/tmux-calls")" "send-keys -t %10 claude --resume $ID1 Enter" send-keys
}

test_resume_uses_launch_cwd() {
  mkdir "$T/a" "$T/b"
  write_index cwd="$T/a" cwd_now="$T/b"
  stub_tmux
  find_cmd --resume "$ID1"
  assert_contains "$(cat "$T/tmux-calls")" "new-window -c $T/a " new-window
}

test_enter_action() {
  local ok gone
  mkdir "$T/proj"
  stub_tmux
  write_index cwd="$T/proj"
  ok=$(find_cmd --enter "$ID1")
  write_index cwd="$T/gone"
  gone=$(find_cmd --enter "$ID1")
  assert_eq "abort" "$ok" success
  assert_eq "change-header:cwd gone: $T/gone" "$gone" failure
}

run_all "$@"
