#!/usr/bin/env bash
set -uo pipefail

# Tests for claude-session-index. Pass case names to run only those.

# shellcheck source=/dev/null # lib.sh is checked on its own
. "$(dirname "$0")/lib.sh"

ID1=11111111-1111-1111-1111-111111111111
ID2=22222222-2222-2222-2222-222222222222

test_index_parses_normal() {
  local f
  f=$(session_file -p-repo "$ID1")
  {
    rec_user /p/repo main 0 "fix the login bug https://github.com/o/r/issues/42"
    rec_assistant /p/repo 1 "done"
    rec_user /p/repo main 2 "now open a PR"
    rec_pr o/r 7
    rec_title "Login fix"
    rec_last_prompt "now open a PR"
  } >"$f"
  INDEX=$(index)
  assert_eq "/p/repo" "$(field "$ID1" cwd)" cwd
  assert_eq "main" "$(field "$ID1" branch)" branch
  assert_eq "fix the login bug https://github.com/o/r/issues/42" "$(field "$ID1" first_prompt)" first_prompt
  assert_eq "now open a PR" "$(field "$ID1" last_prompt)" last_prompt
  assert_eq "Login fix" "$(field "$ID1" ai_title)" ai_title
  assert_eq "https://github.com/o/r/pull/7" "$(field "$ID1" pr_url)" pr_url
  assert_eq "o/r" "$(field "$ID1" pr_repo)" pr_repo
  assert_eq "7" "$(field "$ID1" pr_number)" pr_number
  assert_eq "https://github.com/o/r/issues/42" "$(field "$ID1" issue_url)" issue_url
  assert_eq "2" "$(field "$ID1" prompts)" prompts
  assert_eq "$(ts 0)" "$(field "$ID1" first_ts)" first_ts
  assert_eq "$(ts 2)" "$(field "$ID1" last_ts)" last_ts
  assert_eq "0" "$(field "$ID1" unreadable)" unreadable
  assert_contains "$(field "$ID1" flags)" P flags
}

test_index_skips_broken_line() {
  local f
  f=$(session_file -p-repo "$ID1")
  {
    rec_user /p/repo main 0 "first"
    printf '{"type":"user","cwd":\n'
    rec_user /p/repo main 2 "second"
    printf '{"type":"assistant","mess'
  } >"$f"
  INDEX=$(index)
  assert_eq "1" "$(printf '%s\n' "$INDEX" | grep -c .)" rows
  assert_eq "2" "$(field "$ID1" unreadable)" unreadable
  assert_eq "second" "$(field "$ID1" last_prompt)" last_prompt
}

test_index_excludes_promptless() {
  local f
  f=$(session_file -p-repo "$ID1")
  {
    rec_title "nothing"
    rec_assistant /p/repo 0 "hi"
  } >"$f"
  INDEX=$(index)
  assert_eq "" "$INDEX" index
}

test_index_excludes_empty_and_all_broken() {
  : >"$(session_file -p-repo "$ID1")"
  printf 'garbage\n{"x":\n' >"$(session_file -p-repo "$ID2")"
  INDEX=$(index) || {
    echo "exit $?"
    exit 1
  }
  assert_eq "" "$INDEX" index
}

test_index_sanitizes_fields() {
  local f long
  f=$(session_file -p-repo "$ID1")
  long=$(printf 'a%.0s' $(seq 10000))
  {
    rec_user /p/repo main 0 "$(printf 'tab\there\nnew line')"
    rec_user /p/repo main 1 "$long"
  } >"$f"
  INDEX=$(index)
  assert_eq "18" "$(row "$ID1" | awk -F'\t' '{print NF}')" columns
  assert_eq "1" "$(printf '%s\n' "$INDEX" | grep -c .)" rows
  assert_eq "tab here new line" "$(field "$ID1" first_prompt)" first_prompt
  [ "$(field "$ID1" search_blob | tr -d "\n" | wc -m)" -le 4001 ] || {
    echo "search_blob too long"
    exit 1
  }
}

test_index_readable_prompts() {
  local f
  f=$(session_file -p-repo "$ID1")
  {
    rec_meta /p/repo 0 "Caveat: meta noise"
    rec_user /p/repo main 1 "<local-command-stdout>noise</local-command-stdout>"
    rec_user /p/repo main 1 "$(printf "<command-name>/clear</command-name>\n<command-message>clear</command-message>\n<command-args></command-args>")"
    rec_user /p/repo main 2 "$(printf '<command-message>foo</command-message>\n<command-name>/foo</command-name>\n<command-args>bar baz</command-args>')"
    rec_user /p/repo main 3 "plain"
  } >"$f"
  INDEX=$(index)
  assert_eq "/foo bar baz" "$(field "$ID1" first_prompt)" first_prompt
  assert_eq "2" "$(field "$ID1" prompts)" prompts
}

test_index_launch_cwd() {
  local f
  f=$(session_file -p-a "$ID1")
  {
    rec_user /p/a main 0 "start"
    rec_user /p/b feat 1 "moved"
  } >"$f"
  INDEX=$(index)
  assert_eq "/p/a" "$(field "$ID1" cwd)" cwd
  assert_eq "/p/b" "$(field "$ID1" cwd_now)" cwd_now
  assert_eq "feat" "$(field "$ID1" branch)" branch
}

test_index_cache_reuses() {
  rec_user /p/repo main 0 "x" >"$(session_file -p-repo "$ID1")"
  rec_user /p/repo main 0 "y" >"$(session_file -p-repo "$ID2")"
  CLAUDE_SESSION_INDEX_STATS=1 index >/dev/null 2>"$T/stats1"
  CLAUDE_SESSION_INDEX_STATS=1 index >/dev/null 2>"$T/stats2"
  assert_eq "parsed 2" "$(cat "$T/stats1")" first
  assert_eq "parsed 0" "$(cat "$T/stats2")" second
}

test_index_cache_invalidates() {
  local f
  f=$(session_file -p-repo "$ID1")
  rec_user /p/repo main 0 "x" >"$f"
  rec_user /p/repo main 0 "y" >"$(session_file -p-repo "$ID2")"
  index >/dev/null
  rec_user /p/repo main 5 "appended prompt" >>"$f"
  INDEX=$(CLAUDE_SESSION_INDEX_STATS=1 index 2>"$T/stats")
  assert_eq "parsed 1" "$(cat "$T/stats")" stats
  assert_eq "appended prompt" "$(field "$ID1" last_prompt)" last_prompt
}

test_index_drops_deleted() {
  local f
  f=$(session_file -p-repo "$ID1")
  rec_user /p/repo main 0 "x" >"$f"
  index >/dev/null
  rm "$f"
  INDEX=$(index)
  assert_eq "" "$INDEX" index
  assert_eq "" "$(find "$XDG_CACHE_HOME/claude-sessions/files" -name "$ID1*")" cache
}

test_index_concurrent() {
  local i out1 out2
  for i in $(seq 1 30); do
    rec_user /p/repo main 0 "prompt $i" >"$(session_file -p-repo "0000000$i-0000-0000-0000-000000000000")"
  done
  index >"$T/o1" &
  index >"$T/o2" &
  wait
  out1=$(grep -c . "$T/o1")
  out2=$(grep -c . "$T/o2")
  assert_eq "30" "$out1" rows1
  assert_eq "30" "$out2" rows2
  for i in "$XDG_CACHE_HOME"/claude-sessions/files/*.json; do
    jq -e . "$i" >/dev/null || {
      echo "unreadable cache $i"
      exit 1
    }
  done
}

run_all "$@"
