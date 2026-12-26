#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

runtime=$(command -v podman || command -v docker) || {
  echo "the checks need podman or docker" >&2
  exit 1
}

for wanted in "$@"; do
  grep -q "^$wanted " tests/images || {
    echo "no such check: $wanted" >&2
    exit 1
  }
done

status=0
while read -r check image <&3; do
  case $check in '' | '#'*) continue ;; esac
  case " $* " in '  ' | *" $check "*) ;; *) continue ;; esac
  "$runtime" run --rm --user 0:0 --volume "$PWD:/src:ro,z" --entrypoint sh \
    "$image" /src/tests/with-fixtures.sh "$check" || status=1
done 3< tests/images
exit "$status"
