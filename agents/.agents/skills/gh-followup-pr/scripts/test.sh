#!/usr/bin/env bash
set -euo pipefail

# Runs every fixtures/<filter>/<case>.json: feeds .input through
# lib/<filter>.jq, narrows the result with the jq expression in .pick, and
# compares it with .expected.

DIR=$(cd "$(dirname "$0")" && pwd)
pass=0
fail=0

for fixture in "$DIR"/fixtures/*/*.json; do
  filter=$(basename "$(dirname "$fixture")")
  expected=$(jq -cS .expected "$fixture")
  if actual=$(jq .input "$fixture" | jq -f "$DIR/lib/$filter.jq" 2>&1 |
    jq -cS "$(jq -r '.pick // "."' "$fixture")" 2>&1) && [ "$actual" = "$expected" ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL $filter/$(basename "$fixture" .json)"
    echo "  expected: $expected"
    echo "  actual:   $actual"
  fi
done

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
