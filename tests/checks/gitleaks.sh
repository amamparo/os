#!/bin/sh
set -eu

export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*'

scan() {
  gitleaks "$1" . --config /src/.gitleaks.toml --no-banner --no-color --log-level warn --redact --verbose
}

scan dir
[ ! -d .git ] || scan git
