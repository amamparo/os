#!/bin/sh
# Usage: with-fixtures.sh <check>. It runs the check on the repo, and then on each of its broken trees.
# With a tree as well, it runs the check on that one alone, which is how it starts them itself, several at a time.
set -u
check=$1
script=/src/tests/checks/$check.sh
fixtures=/src/tests/fixtures/$check

check_tree() (cd "$1" && sh "$script")

# Said in one piece, because other trees speak at the same time.
fail() {
  printf '%s\n' "${output:+$output
}FAIL $check: $1"
  exit 1
}

fixture() {
  name=$(basename "$1")
  expected=${name%%.*}
  if output=$(check_tree "$1" 2>&1); then
    [ "$name" = pass ] || fail "fixture $name was accepted"
  elif [ "$name" = pass ]; then
    fail "fixture pass was rejected"
  elif ! printf '%s\n' "$output" | grep -qF -e "$expected"; then
    fail "fixture $name was rejected without printing $expected"
  fi
}

if [ $# = 2 ]; then
  fixture "$2"
  exit
fi

status=0
# This one goes first and alone: what it fetches, the others use.
check_tree /src || (fail "the repo") || status=1

broken=$(find "$fixtures" -mindepth 1 -maxdepth 1 -type d ! -name pass 2> /dev/null | wc -l)
[ "$broken" -gt 0 ] || (fail "it has no broken fixture") || status=1
# The network check looks through the whole container for a password that was written down, so its trees take turns.
case $check in network) at_once=1 ;; *) at_once=$(($(nproc) / 2 + 1)) ;; esac
find "$fixtures" -mindepth 1 -maxdepth 1 -type d -print0 2> /dev/null |
  xargs -0 -r -n 1 -P "$at_once" sh "$0" "$check" || status=1

[ "$status" = 0 ] && echo "ok $check: the repo passes, $broken broken fixtures rejected"
exit "$status"
