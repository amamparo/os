#!/bin/sh
set -eu

# The image ships the flake as these files alone, with no git checkout around them.
flake=$(mktemp -d)
cp -R /src/flake.nix /src/flake.lock /src/home /src/secrets "$flake"/
[ "$PWD" = /src ] || cp -R . "$flake"/

# CI passes its own flags, to build what the local check only evaluates.
[ $# -gt 0 ] || set -- --no-build --all-systems

nix --extra-experimental-features 'nix-command flakes' flake check \
  "$@" --no-update-lock-file "path:$flake"
