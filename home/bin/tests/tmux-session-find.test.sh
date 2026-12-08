#!/usr/bin/env bash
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

run_all "$@"
