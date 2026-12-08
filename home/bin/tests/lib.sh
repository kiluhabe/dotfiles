#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031 # each case exports its env inside its own subshell on purpose
# Shared helpers for the home/bin tests. Each case runs in a subshell with
# CLAUDE_PROJECTS_DIR and XDG_CACHE_HOME pointed at a fresh temp dir, so the
# real ~/.claude and ~/.cache are never touched.

BIN=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
COLS=(id last_ts repo branch flags cwd first_prompt last_prompt ai_title pr_url pr_repo pr_number issue_url unreadable prompts first_ts cwd_now search_blob)
pass=0
fail=0

run_case() { # name
  local name=$1 out
  if [ "${#SELECTED[@]}" -gt 0 ] && ! printf '%s\n' "${SELECTED[@]}" | grep -qx "$name"; then
    return 0
  fi
  T=$(mktemp -d "${TEST_TMPDIR:-${TMPDIR:-/tmp}}/home-bin-test.XXXXXX") || exit 1
  if out=$(
    export CLAUDE_PROJECTS_DIR="$T/projects" XDG_CACHE_HOME="$T/cache"
    mkdir -p "$CLAUDE_PROJECTS_DIR"
    cd "$T" && set -e && "test_$name" 2>&1
  ); then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL $name"
    printf '%s\n' "$out" | sed 's/^/  /'
  fi
  rm -rf "$T"
}

run_all() { # [case...]
  local f
  SELECTED=("$@")
  for f in $(declare -F | awk '{print $3}' | grep '^test_'); do
    run_case "${f#test_}"
  done
  echo "$pass passed, $fail failed"
  [ "$fail" -eq 0 ]
}

# Builds JSONL records. Timestamps are minutes past 2026-12-01T10:00Z.
ts() { printf '2026-12-01T10:%02d:00.000Z' "$1"; }
rec_user() { # cwd branch minute text
  jq -nc --arg c "$1" --arg b "$2" --arg t "$(ts "$3")" --arg x "$4" \
    '{type:"user",cwd:$c,gitBranch:$b,timestamp:$t,message:{role:"user",content:$x}}'
}
rec_meta() { # cwd minute text
  jq -nc --arg c "$1" --arg t "$(ts "$2")" --arg x "$3" \
    '{type:"user",isMeta:true,cwd:$c,timestamp:$t,message:{role:"user",content:$x}}'
}
rec_assistant() { # cwd minute text
  jq -nc --arg c "$1" --arg t "$(ts "$2")" --arg x "$3" \
    '{type:"assistant",cwd:$c,timestamp:$t,message:{role:"assistant",content:[{type:"text",text:$x}]}}'
}
rec_title() { jq -nc --arg x "$1" '{type:"ai-title",aiTitle:$x}'; }
rec_last_prompt() { jq -nc --arg x "$1" '{type:"last-prompt",lastPrompt:$x}'; }
rec_pr() { # repo number
  jq -nc --arg r "$1" --argjson n "$2" \
    '{type:"pr-link",prNumber:$n,prRepository:$r,prUrl:"https://github.com/\($r)/pull/\($n)"}'
}

session_file() { # project id
  mkdir -p "$CLAUDE_PROJECTS_DIR/$1"
  printf '%s/%s/%s.jsonl' "$CLAUDE_PROJECTS_DIR" "$1" "$2"
}

index() { "$BIN/claude-session-index" "$@"; }

row() { # id -- prints that session's TSV row from the last index run
  printf '%s\n' "$INDEX" | awk -F'\t' -v id="$1" '$1 == id'
}

field() { # id column
  local i
  for i in "${!COLS[@]}"; do
    if [ "${COLS[$i]}" = "$2" ]; then
      row "$1" | cut -f $((i + 1))
      return
    fi
  done
  echo "no column $2" >&2
  return 1
}

assert_eq() { # expected actual label
  if [ "$1" != "$2" ]; then
    printf '%s\n  expected: %s\n  actual:   %s\n' "$3" "$1" "$2"
    exit 1
  fi
}

assert_contains() { # haystack needle label
  case "$1" in
    *"$2"*) ;;
    *)
      printf '%s\n  missing: %s\n  in: %s\n' "$3" "$2" "$1"
      exit 1
      ;;
  esac
}
