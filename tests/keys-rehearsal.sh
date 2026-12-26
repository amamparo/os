#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export FAKES=$scratch/fakes
copy=$scratch/repo
log=$scratch/log
mkdir -p "$FAKES/bin"
cp -R "$repo" "$copy"

real=$(command -v podman || command -v docker)
image=$(awk '$1 == "flake" { print $2 }' "$repo/tests/images")
rehearsal_box=os-keys-rehearsal

fake() {
  cat > "$FAKES/bin/$1"
  chmod +x "$FAKES/bin/$1"
}

fake gh << 'FAKE'
#!/bin/sh
case "$1 $2" in
  "api "*) ;;
  "secret list") cat "$FAKES/secret-names" 2> /dev/null ;;
  "secret set")
    cat > "$FAKES/secret-$3"
    echo "$3" >> "$FAKES/secret-names"
    ;;
  *)
    echo "unexpected gh call: $*" >&2
    exit 1
    ;;
esac
FAKE

# Whatever lands on the clipboard, the stand-in owner pastes into the password manager.
fake pbcopy << 'FAKE'
#!/bin/sh
cat > "$FAKES/clipboard"
if [ -s "$FAKES/clipboard" ]; then
  cp "$FAKES/clipboard" "$FAKES/latest-note"
  cat "$FAKES/clipboard" >> "$FAKES/notes"
fi
FAKE

fake pbpaste << 'FAKE'
#!/bin/sh
if [ -e "$FAKES/copy-the-wrong-thing-once" ]; then
  rm "$FAKES/copy-the-wrong-thing-once"
  echo "something else the owner had copied"
else
  cat "$FAKES/latest-note"
fi
FAKE

fake open << 'FAKE'
#!/bin/sh
echo "$1" > "$FAKES/opened"
FAKE

# The runtime is wrapped for two reasons. A rehearsal may run beside a real `just keys`,
# so its container takes another name and publishes no port. And it cannot get a token
# from Google, so rclone's sign-in prints its usual line and leaves a made-up token.
fake "$(basename "$real")" << FAKE
#!/bin/sh
skip=false
for arg in "\$@"; do
  shift
  if \$skip; then
    skip=false
    continue
  fi
  case \$arg in
    --publish) skip=true ;;
    os-keys) set -- "\$@" $rehearsal_box ;;
    *) set -- "\$@" "\$arg" ;;
  esac
done
case " \$* " in
  *"rclone config create"*)
    echo '2026/01/01 00:00:00 ERROR : Failed to open browser automatically (exec: "xdg-open": executable file not found in \$PATH) - please go to the following link: http://127.0.0.1:53682/auth?state=rehearsal'
    printf '[gdrive]\ntype = drive\nscope = drive.file\ntoken = {"access_token":"rehearsal","token_type":"Bearer","refresh_token":"rehearsal","expiry":"2026-01-01T00:00:00Z"}\n' |
      "$real" exec --interactive $rehearsal_box sh -c 'cat > /keys/rclone.conf'
    ;;
  *"rclone lsd"*) ;;
  *) exec "$real" "\$@" ;;
esac
FAKE

expect() {
  local what=$1
  shift
  if ! "$@"; then
    echo "FAIL keys rehearsal: $what"
    exit 1
  fi
}

start_over() {
  rm -rf "$copy/.sops.yaml" "$copy/rootfs/usr/share/pki" "$copy/secrets"
  find "$FAKES" -maxdepth 1 -type f -delete
}

keys() { (cd "$copy" && PATH="$FAKES/bin:$PATH" ./keys.sh) > "$log" 2>&1; }

must_finish() {
  keys || {
    cat "$log"
    expect "the run exits cleanly" false
  }
}

must_stop() {
  if keys; then
    cat "$log"
    expect "the run stops" false
  fi
}

unlocked_names() {
  SOPS_AGE_KEY=$(grep '^AGE-SECRET-KEY' "$FAKES/notes" | tail -1) "$real" run --rm --user 0:0 \
    --volume "$copy:/src:ro,z" --workdir /src --env SOPS_AGE_KEY \
    --env NIX_CONFIG='experimental-features = nix-command flakes' \
    "$image" nix shell --inputs-from path:/src nixpkgs#sops nixpkgs#jq --command \
    sh -c 'sops decrypt secrets/thinkpad.json | jq -r "to_entries | map(select(.value != \"\") | .key) | join(\" \")"' 2> /dev/null
}

all_five="restic_password google_client_id google_client_secret google_token alert_url"
answers='rehearsal.apps.googleusercontent.com\nrehearsal-client-secret\nhttps://example.invalid/ping\n'

echo "rehearsal 1 of 6: the owner walks away before the note is saved"
start_over
printf 'n\n' | must_stop
expect "a key reached the clipboard" grep -q "^AGE-SECRET-KEY-PQ-1" "$FAKES/notes"
expect "the clipboard is emptied on the way out" test ! -s "$FAKES/clipboard"
expect "no public half is recorded for a key nobody confirmed" test ! -e "$copy/.sops.yaml"
expect "GitHub got nothing" test ! -e "$FAKES/secret-names"
expect "the tool container is gone" test -z "$("$real" ps --all --quiet --filter "name=$rehearsal_box")"

echo "rehearsal 2 of 6: the keys alone, with the wrong thing copied back the first time"
start_over
touch "$FAKES/copy-the-wrong-thing-once"
printf 'n\n\n\n\n\n\n\n' | must_finish
expect "the wrong copy is refused once" test "$(grep -c "did not hold" "$log")" = 1
expect "each key gets a note of its own" test "$(grep -c "^Keep this as" "$FAKES/notes")" = 3
expect "the signing note does not carry the secrets key" sh -c '! grep -q AGE-SECRET-KEY "$FAKES/latest-note"'
expect ".sops.yaml names a post-quantum recipient" grep -q "^    age: age1pq1" "$copy/.sops.yaml"
expect "the public signing key is in the repo" grep -q "BEGIN PUBLIC KEY" "$copy/rootfs/usr/share/pki/containers/os.pub"
expect "GitHub got the signing key" grep -q "BEGIN ENCRYPTED COSIGN PRIVATE KEY" "$FAKES/secret-SIGNING_KEY"
expect "the note holds the passphrase GitHub got" grep -qxF -e "$(cat "$FAKES/secret-SIGNING_PASSPHRASE")" "$FAKES/latest-note"
expect "the note holds the signing key GitHub got" grep -qF -e "$(sed -n 2p "$FAKES/secret-SIGNING_KEY")" "$FAKES/latest-note"
expect "the clipboard ends empty" test ! -s "$FAKES/clipboard"
expect "no secrets file is written without the Phase 0 values" test ! -e "$copy/secrets"
expect "the run says part 2 is still to do" grep -q "Still to do" "$log"

echo "rehearsal 3 of 6: the secrets alone, with a made-up Google token"
printf '%b' "y\n$answers" | must_finish
expect "the keys are not made twice" grep -q "Part 1 is already done" "$log"
expect "the browser is sent to the sign-in link" grep -qx "http://127.0.0.1:53682/auth?state=rehearsal" "$FAKES/opened"
expect "the secrets file passes the repo rules and gitleaks" "$copy/tests/check.sh" rules gitleaks
expect "the key in the note unlocks all five secrets" test "$(unlocked_names)" = "$all_five"

echo "rehearsal 4 of 6: nothing left to do"
must_finish < /dev/null
expect "both parts are reported as done" test "$(grep -c "already done" "$log")" = 2

echo "rehearsal 5 of 6: the secrets file is there but the record of its key is not"
rm "$copy/.sops.yaml"
must_stop < /dev/null
expect "the run explains why it will not make a new key" grep -q "would lock" "$log"
expect "no new key is made" test "$(grep -c "^AGE-SECRET-KEY" "$FAKES/notes")" = 2

echo "rehearsal 6 of 6: everything in one go"
start_over
printf '%b' "y\n\n\n\n\n$answers" | must_finish
expect "the key in the note unlocks all five secrets" test "$(unlocked_names)" = "$all_five"
expect "GitHub got the passphrase" test -s "$FAKES/secret-SIGNING_PASSPHRASE"
expect "the clipboard ends empty" test ! -s "$FAKES/clipboard"
expect "the tool container is gone" test -z "$("$real" ps --all --quiet --filter "name=$rehearsal_box")"

echo "ok keys rehearsal: six runs behaved"
