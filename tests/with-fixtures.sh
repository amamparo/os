#!/bin/sh
set -u
check=$1
script=/src/tests/checks/$check.sh
status=0
broken=0

check_tree() (cd "$1" && sh "$script")

fail() {
  echo "FAIL $check: $1"
  status=1
}

check_tree /src || fail "the repo"

for tree in /src/tests/fixtures/"$check"/*/; do
  [ -d "$tree" ] || continue
  name=$(basename "$tree")
  expected=${name%%.*}
  [ "$name" = pass ] || broken=$((broken + 1))

  if output=$(check_tree "$tree" 2>&1); then
    [ "$name" = pass ] || fail "fixture $name was accepted"
  elif [ "$name" = pass ]; then
    printf '%s\n' "$output"
    fail "fixture pass was rejected"
  elif ! printf '%s\n' "$output" | grep -qF -e "$expected"; then
    printf '%s\n' "$output"
    fail "fixture $name was rejected without printing $expected"
  fi
done

[ "$broken" -gt 0 ] || fail "it has no broken fixture"
[ "$status" = 0 ] && echo "ok $check: the repo passes, $broken broken fixtures rejected"
exit "$status"
