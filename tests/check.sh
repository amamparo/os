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

# The checks do not depend on each other, so they run side by side, and each says how it went when it ends.
results=$(mktemp -d)
trap 'rm -rf "$results"' EXIT
while read -r check image <&3; do
  case $check in '' | '#'*) continue ;; esac
  case " $* " in '  ' | *" $check "*) ;; *) continue ;; esac
  # Taken away only when the check has passed, so that one that was killed counts as failed.
  : > "$results/$check.unfinished"
  {
    "$runtime" run --rm --user 0:0 --volume "$PWD:/src:ro,z" --entrypoint sh \
      "$image" /src/tests/with-fixtures.sh "$check" > "$results/$check" 2>&1 && rm "$results/$check.unfinished"
    cat "$results/$check"
  } &
done 3< tests/images
wait
[ -z "$(find "$results" -name '*.unfinished')" ]
