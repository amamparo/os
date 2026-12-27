# List the recipes.
default:
    @just --list

# Run every check, or only the named ones, on the repo and on each check's broken fixtures.
check *checks:
    @tests/check.sh {{ checks }}

# Build the image here on Fedora's newest base. The build runs the image's own assertions and bootc's lint.
build:
    #!/bin/sh
    set -eu
    runtime=$(command -v podman || command -v docker)
    exec "$runtime" build --file Containerfile --tag os:local .

# Once per clone: scan for secrets before each commit and run every check before each push.
hooks:
    git config core.hooksPath hooks

# Open a shell with age, sops, skopeo and rclone from the locked nixpkgs. /keys is in memory and gone on exit.
keys-shell:
    #!/bin/sh
    set -eu
    runtime=$(command -v podman || command -v docker)
    image=$(awk '$1 == "flake" { print $2 }' tests/images)
    exec "$runtime" run --rm --interactive --tty --user 0:0 --tmpfs /keys \
      --volume "$PWD:/src:z" --workdir /src --publish 127.0.0.1:53682:53683 \
      --env NIX_CONFIG='experimental-features = nix-command flakes' \
      --env SOPS_AGE_KEY_FILE=/keys/age.txt \
      "$image" nix shell --inputs-from path:/src \
      nixpkgs#age nixpkgs#sops nixpkgs#skopeo nixpkgs#rclone nixpkgs#jq nixpkgs#socat

# Make the keys and lock the secrets, guided step by step. Safe to run again: it skips what is done.
keys:
    @./keys.sh

# Try `just keys` on a scratch copy with stand-ins for GitHub, the clipboard, the browser and Google.
keys-rehearsal:
    @tests/keys-rehearsal.sh

# Make the USB stick that installs the laptop, guided step by step. It asks before it erases the stick.
stick:
    @./stick.sh

# Try `just stick` with stand-ins for GitHub, the disks and the password prompt. Runs on a Mac only.
stick-rehearsal:
    @tests/stick-rehearsal.sh
