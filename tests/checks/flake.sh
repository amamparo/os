#!/bin/sh
set -eu

# The image ships the flake as these files alone, with no git checkout around them.
flake=$(mktemp -d)
cp -R /src/flake.nix /src/flake.lock /src/home "$flake"/
[ "$PWD" = /src ] || cp -R . "$flake"/

nix --extra-experimental-features 'nix-command flakes' flake check \
  --no-build --all-systems --no-update-lock-file "path:$flake"
