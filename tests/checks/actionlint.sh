#!/bin/sh
set -eu

[ -d .github/workflows ] || exit 0
find .github/workflows -type f \( -name '*.yml' -o -name '*.yaml' \) -print0 |
  xargs -0 -r actionlint
