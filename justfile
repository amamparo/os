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

# On the laptop: what the last check of the host found. It runs at each start, once a day and after a failure.
[group('laptop')]
status:
    @/usr/libexec/os/status

# On the laptop: apply the user environment in this checkout now, to try a change to `home/` before it is pushed.
[group('laptop')]
home-try:
    @/usr/libexec/os/home "$PWD"

# On the laptop: put the secrets key on it and make the private files that git needs, guided step by step.
[group('laptop')]
place-keys:
    @/usr/libexec/os/place-keys

# On the laptop: go back to the user environment before this one. It shows the command and asks first.
[group('laptop')]
home-rollback:
    @/usr/libexec/os/home-rollback

# On the laptop: look for a newer system now, and fetch it. It starts at the next restart.
[group('laptop')]
update:
    @sudo /usr/libexec/os/update

# On the laptop: the systems that can be started or gone back to.
[group('laptop')]
generations:
    @/usr/libexec/os/generations

# On the laptop: the packages that the next restart changes, or that the last one changed.
[group('laptop')]
diff:
    @/usr/libexec/os/diff

# On the laptop: go back to the other installed system. It shows the command and asks first.
[group('laptop')]
os-rollback:
    @sudo /usr/libexec/os/rollback

# On the laptop: stop updates, with a reason, until `just release`.
[group('laptop')]
hold +reason:
    @sudo /usr/libexec/os/hold {{ quote(reason) }}

# On the laptop: end a hold.
[group('laptop')]
release:
    @sudo /usr/libexec/os/release

# On the laptop: bring back an app's settings and data from a snapshot. Without a number it lists the snapshots.
[group('laptop')]
restore-app app snapshot='':
    @sudo /usr/libexec/os/restore-app {{ quote(app) }} {{ quote(snapshot) }}
