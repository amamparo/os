#!/bin/sh
set -eu

find . -path ./.git -prune -o -path ./tests/fixtures -prune -o -type f -print |
  while IFS= read -r file; do
    IFS= read -r first_line < "$file" || true
    case $first_line in
      '#!/bin/sh'* | '#!/bin/bash'* | '#!/usr/bin/bash'* | '#!/usr/bin/env bash'*)
        printf '%s\0' "$file"
        ;;
    esac
  done |
  xargs -0 -r shellcheck
