#!/bin/sh
set -eu

export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*'

errors=$(mktemp)
scan() {
  gitleaks "$1" . --config /src/.gitleaks.toml --no-banner --no-color --log-level warn --redact --verbose 2> "$errors" || {
    cat "$errors"
    return 1
  }
  # A history that it cannot read is an error in its log and no more: it still ends with 0.
  if grep ERR "$errors"; then
    echo "unread: gitleaks could not read everything"
    return 1
  fi
}

scan dir
# A fixture with a history is a bare repository, because git refuses to hold a directory named .git.
if [ -d .git ] || [ -f HEAD ]; then scan git; fi
