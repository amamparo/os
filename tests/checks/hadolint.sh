#!/bin/sh
set -eu

find . -path ./tests/fixtures -prune -o -type f \( -name Containerfile -o -name '*.Containerfile' \) -print0 |
  xargs -0 -r hadolint --no-color
