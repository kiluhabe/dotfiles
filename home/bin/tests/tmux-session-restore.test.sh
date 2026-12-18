#!/usr/bin/env bash
# shellcheck disable=SC2016 # stub bodies are single-quoted so they expand when the stub runs
set -uo pipefail

# Tests for tmux-session-save and tmux-session-restore. Pass case names to run
# only those.

# shellcheck source=/dev/null # lib.sh is checked on its own
. "$(dirname "$0")/lib.sh"

ID1=11111111-1111-1111-1111-111111111111

stub() { # name script-body
  mkdir -p "$T/stub"
  printf '#!/usr/bin/env bash\necho "$*" >>"%s/%s-calls"\n%s\n' "$T" "$1" "$2" >"$T/stub/$1"
  chmod +x "$T/stub/$1"
  export PATH="$T/stub:$PATH"
}

# $T/windows holds the save rows (\x1f-separated): window, session, window
# name, active, role, path. $T/panes holds tmux-session-list's open_panes rows:
# pane, window, session, id, tty, role; the tty doubles as the command on it.
stub_save() {
  : >"$T/windows"
  : >"$T/panes"
  echo 42-1000 >"$T/server"
  stub tmux 'case "$1" in
    display-message) cat "'"$T"'/server" ;;
    list-panes) case "$*" in
      *pane_tty*) cat "'"$T"'/panes" ;;
      *) cat "'"$T"'/windows" ;;
    esac ;;
  esac'
  stub ps 'awk -F"\037" "{ print NR, \$5, \$5 }" "'"$T"'/panes"'
  export XDG_STATE_HOME=$T/state CLAUDE_SESSIONS_DIR=$T/sessions
}

window() { printf '%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\n' "$@" >>"$T/windows"; }
open_pane() { printf '%s\x1f%s\x1f%s\x1f%s\x1fclaude\x1fagent\n' "$@" >>"$T/panes"; }
saved() { cat "$T/state/tmux-sessions/$(<"$T/server").tsv"; }

test_save_rows_per_window() {
  stub_save
  window @1 main w 1 agent /p/a
  window @1 main w 0 shell /p/other
  window @2 main w 1 "" /p/b
  open_pane %1 @1 main "$ID1"
  "$BIN/tmux-session-save"
  assert_eq "$(printf 'main\t/p/a\t%s\nmain\t/p/b\t' "$ID1")" "$(saved)" rows
}

test_save_skips_park() {
  stub_save
  window @1 main w 1 agent /p/a
  window @3 main _park 1 diff /p/a
  "$BIN/tmux-session-save"
  assert_eq "$(printf 'main\t/p/a\t')" "$(saved)" rows
}

test_save_keeps_file_when_nothing_open() {
  stub_save
  mkdir -p "$T/state/tmux-sessions"
  echo kept >"$T/state/tmux-sessions/42-1000.tsv"
  "$BIN/tmux-session-save"
  assert_eq kept "$(saved)" kept
}

test_save_unchanged_keeps_mtime() {
  stub_save
  window @1 main w 1 agent /p/a
  "$BIN/tmux-session-save"
  touch -t 202001010000 "$T/state/tmux-sessions/42-1000.tsv"
  "$BIN/tmux-session-save"
  assert_eq 202001010000 "$(date -r "$T/state/tmux-sessions/42-1000.tsv" +%Y%m%d%H%M)" mtime
}

test_save_keeps_last_five_servers() {
  local i
  stub_save
  window @1 main w 1 agent /p/a
  for i in 1 2 3 4 5 6 7; do
    echo "$i-100" >"$T/server"
    "$BIN/tmux-session-save"
    touch -t "20200101000$i" "$T/state/tmux-sessions/$i-100.tsv"
  done
  assert_eq "$(printf '3-100.tsv\n4-100.tsv\n5-100.tsv\n6-100.tsv\n7-100.tsv')" "$(ls "$T/state/tmux-sessions")" kept
}

test_restore_takes_newest_other_server() {
  local out
  mkdir -p "$T/state/tmux-sessions" "$T/old" "$T/older"
  printf 'old\t%s\t\n' "$T/old" >"$T/state/tmux-sessions/2-200.tsv"
  printf 'older\t%s\t\n' "$T/older" >"$T/state/tmux-sessions/1-100.tsv"
  printf 'now\t%s\t\n' "$T" >"$T/state/tmux-sessions/3-300.tsv"
  touch -t 202001010001 "$T/state/tmux-sessions/1-100.tsv"
  touch -t 202001010002 "$T/state/tmux-sessions/2-200.tsv"
  stub_restore
  stub tmux 'case "$1" in display-message) echo 3-300 ;; has-session) exit 1 ;; esac'
  out=$(XDG_STATE_HOME=$T/state "$BIN/tmux-session-restore" --dry-run 2>&1)
  assert_contains "$out" "old  $T/old" newest-other
  case "$out" in *"now  "* | *"older  "*)
    echo "took the wrong save: $out"
    exit 1
    ;;
  esac
}

# A saved file with two sessions, one of them with two windows.
restore_file() {
  mkdir -p "$T/a" "$T/b" "$T/c"
  printf 'main\t%s\t%s\nmain\t%s\t\nwork\t%s\t\n' "$T/a" "$ID1" "$T/b" "$T/c" >"$T/saved.tsv"
}

stub_restore() {
  stub tmux 'case "$1" in
    has-session) case "$*" in *=taken*) exit 0 ;; *) exit 1 ;; esac ;;
    new-session|new-window) n=$(cat "'"$T"'/n" 2>/dev/null || echo 0); echo $((n + 1)) >"'"$T"'/n"; echo "%$((n + 1))" ;;
    list-panes) printf "%%90 agent\n" ;;
  esac'
  stub tmux-default-layout 'echo "layout $TMUX_PANE $2" >>"'"$T"'/tmux-calls"'
  export TMUX=/tmp/fake,1,0
}

test_restore_creates_sessions_and_windows() {
  local calls
  restore_file
  stub_restore
  "$BIN/tmux-session-restore" "$T/saved.tsv" >/dev/null
  calls=$(<"$T/tmux-calls")
  assert_eq 2 "$(grep -c '^new-session' <<<"$calls")" sessions
  assert_eq 1 "$(grep -c '^new-window -d -t =main:' <<<"$calls")" windows
  assert_contains "$calls" "new-session -d -s main -c $T/a" first-dir
  assert_contains "$calls" "layout %2 $T/b" second-window
  assert_eq 1 "$(grep -c 'claude --resume' <<<"$calls")" resumes
  assert_contains "$calls" "send-keys -t %90 claude --resume $ID1 Enter" resume
}

test_restore_skips_taken_name() {
  restore_file
  sed -i '' 's/^work/taken/' "$T/saved.tsv"
  stub_restore
  "$BIN/tmux-session-restore" "$T/saved.tsv" >/dev/null 2>&1
  case "$(<"$T/tmux-calls")" in *"-s taken"*)
    echo "recreated a session that exists"
    exit 1
    ;;
  esac
}

test_restore_missing_dir_skips_resume() {
  printf 'main\t%s\t%s\n' "$T/gone" "$ID1" >"$T/saved.tsv"
  stub_restore
  "$BIN/tmux-session-restore" "$T/saved.tsv" >/dev/null 2>&1
  case "$(<"$T/tmux-calls")" in *"claude --resume"*)
    echo "resumed outside the session's directory"
    exit 1
    ;;
  esac
  assert_contains "$(<"$T/tmux-calls")" "-c $HOME" home
}

test_restore_continues_after_failure() {
  restore_file
  stub_restore
  stub tmux-default-layout 'echo "layout $TMUX_PANE $2" >>"'"$T"'/tmux-calls"; exit 1'
  "$BIN/tmux-session-restore" "$T/saved.tsv" >/dev/null 2>&1
  assert_eq 2 "$(grep -c '^new-session' "$T/tmux-calls")" sessions
  assert_eq 3 "$(grep -c '^layout' "$T/tmux-calls")" windows
}

test_restore_dry_run() {
  local out
  restore_file
  stub_restore
  out=$("$BIN/tmux-session-restore" --dry-run "$T/saved.tsv")
  assert_contains "$out" "main  $T/a  claude --resume $ID1" listed
  if grep -q -E '^(new-session|new-window|send-keys)' "$T/tmux-calls" 2>/dev/null; then
    echo "dry run changed tmux"
    exit 1
  fi
}

run_all "$@"
