#!/bin/bash
set -Eeuo pipefail
cd "$(dirname "$0")"

environment=signing
box=os-keys
recipients_file=.sops.yaml
public_key=rootfs/usr/share/pki/containers/os.pub
secrets_file=secrets/thinkpad.json
tools=
box_started=false
key_on_clipboard=false

say() { printf '\n%s\n' "$*"; }

die() {
  printf '\n%s\n' "$*" >&2
  exit 1
}

empty_clipboard() { printf '' | pbcopy; }

cleanup() {
  if $key_on_clipboard; then empty_clipboard || true; fi
  if $box_started; then "$runtime" rm --force "$box" > /dev/null 2>&1 || true; fi
}

trap cleanup EXIT
trap 'exit 130' INT TERM
trap 'printf "\nA step failed (line %s) and the script stopped. It is safe to run again.\n" "$LINENO" >&2' ERR

squash() { tr -d '[:space:]'; }

feed_box() { "$runtime" exec --interactive ${tools:+--env "PATH=$tools"} "$box" "$@"; }

in_box() { feed_box "$@" < /dev/null; }

random_password() { in_box sh -c 'head -c 32 /dev/urandom | base64 -w0'; }

start_box() {
  say "Fetching the tools. This takes about a minute."
  "$runtime" rm --force "$box" > /dev/null 2>&1 || true
  box_started=true
  "$runtime" run --detach --rm --name "$box" --user 0:0 --tmpfs /keys \
    --volume "$PWD:/src:ro,z" --workdir /src --publish 127.0.0.1:53682:53683 \
    --env NIX_CONFIG='experimental-features = nix-command flakes' \
    "$(awk '$1 == "flake" { print $2 }' tests/images)" sleep infinity > /dev/null
  tools=$(in_box nix shell --inputs-from path:/src \
    nixpkgs#age nixpkgs#sops nixpkgs#skopeo nixpkgs#rclone nixpkgs#jq nixpkgs#socat \
    --command sh -c 'printf %s "$PATH"' 2> /dev/null) ||
    die "The tools could not be fetched. Check the network, then run this again."
}

holds_all() {
  local text=$1 secret
  shift
  for secret in "$@"; do
    [[ $text == *"$(printf '%s' "$secret" | squash)"* ]] || return 1
  done
}

# A key's public half is recorded only after this returns. Written down for a key that
# nobody saved, it would lock the secrets, or the laptop's updates, for good.
hand_over() {
  local title=$1 note=$2 saved
  shift 2
  while :; do
    key_on_clipboard=true
    printf '%s\n' "$note" | pbcopy
    echo "It is on the clipboard now."
    echo "  1. In your password manager, make a secure note called '$title'."
    echo "     If one is there from an earlier try, replace its text."
    echo "  2. Paste into the note and save it."
    read -r -p "Press Enter when the note is saved. "
    empty_clipboard
    key_on_clipboard=false

    say "Now show that the note is whole: copy its text back out of the password manager."
    read -r -p "Press Enter when it is copied. "
    saved=$(pbpaste | squash)
    empty_clipboard
    holds_all "$saved" "$@" && break
    say "What you copied did not hold the key, so this step starts again."
  done
  echo "Confirmed: your password manager holds it. The clipboard is empty again."
}

make_secrets_key() {
  local key recipient
  key=$(in_box age-keygen 2> /dev/null | grep AGE-SECRET-KEY)
  recipient=$(printf '%s\n' "$key" | feed_box age-keygen -y)
  say "Key 1 of 2, the secrets key. It unlocks the secrets in this repo. A rebuild of the laptop needs it, and your password manager will hold the only copy."
  hand_over "os secrets key" "Keep this as 'os secrets key'. It unlocks secrets/ in the os repo. Made $(date +%Y-%m-%d).
Its public half, in .sops.yaml, starts ${recipient:0:20}.

$key" "$key"
  printf 'creation_rules:\n  - path_regex: ^secrets/\n    age: %s\n' "$recipient" > "$recipients_file"
}

make_signing_key() {
  local passphrase private public
  passphrase=$(random_password)
  printf '%s' "$passphrase" | feed_box sh -c 'rm -f /keys/os.private /keys/os.pub
    cat > /keys/passphrase
    skopeo generate-sigstore-key --output-prefix /keys/os --passphrase-file /keys/passphrase' > /dev/null
  private=$(in_box cat /keys/os.private)
  public=$(in_box cat /keys/os.pub)
  say "Key 2 of 2, the image signing key. GitHub signs every OS image with it, so the laptop can refuse an image that is not yours. This is your spare copy."
  hand_over "os image signing key" "Keep this as 'os image signing key'. GitHub signs the os images with it. Made $(date +%Y-%m-%d).

Passphrase:
$passphrase

Private key:
$private" "$passphrase" "$private"
  say "Giving GitHub its copy."
  printf '%s' "$private" | gh secret set SIGNING_KEY --env "$environment"
  printf '%s' "$passphrase" | gh secret set SIGNING_PASSPHRASE --env "$environment"
  mkdir -p "$(dirname "$public_key")"
  printf '%s\n' "$public" > "$public_key"
}

ask_hidden() {
  local name=$1 value
  read -r -s -p "$2 (nothing shows as you paste), then press Enter: " value
  echo
  [[ -n $value ]] || die "That was empty. Run this again when you have it."
  echo "  Got ${#value} characters."
  printf -v "$name" '%s' "$value"
}

lock_secrets() {
  local client_id client_secret alert_url google_token restic_password encrypted line link
  say "Part 2. Three things to paste, one at a time."
  ask_hidden client_id "Paste the Google client ID"
  [[ $client_id == *.apps.googleusercontent.com ]] ||
    die "That does not look like a Google client ID: one ends in .apps.googleusercontent.com. Run this again."
  ask_hidden client_secret "Paste the Google client secret"
  ask_hidden alert_url "Paste the Healthchecks ping URL"
  [[ $alert_url == https://* ]] || die "A ping URL starts with https://. Run this again."

  # rclone listens for Google's answer on its own loopback only, out of the browser's reach.
  "$runtime" exec --detach --env "PATH=$tools" "$box" \
    socat TCP-LISTEN:53683,fork,reuseaddr TCP:127.0.0.1:53682

  say "Opening Google in your browser. Sign in and approve the access it asks for."
  echo "Google may first warn that it has not verified the app. The app is your own, from Phase 0: choose Continue."
  echo "This waits until you approve."
  printf '%s\n%s\n' "$client_id" "$client_secret" |
    feed_box sh -c 'read -r id; read -r secret
      exec rclone config create gdrive drive scope=drive.file client_id="$id" client_secret="$secret" \
        --config /keys/rclone.conf 2>&1 > /dev/null' |
    while IFS= read -r line; do
      case $line in
        *http://127.0.0.1:53682/auth*)
          link=http://127.0.0.1:53682/auth${line##*http://127.0.0.1:53682/auth}
          open "$link" < /dev/null || true
          echo "If no browser window opened, go to: $link"
          ;;
      esac
    done || die "The Google sign-in did not finish. Run this again."

  google_token=$(in_box sh -c 'rclone config dump --config /keys/rclone.conf | jq -r .gdrive.token')
  printf '%s' "$google_token" |
    feed_box jq -e '((.access_token // "") != "") and ((.refresh_token // "") != "")' > /dev/null ||
    die "Google gave no lasting sign-in. Run this again."
  in_box rclone lsd gdrive: --config /keys/rclone.conf > /dev/null ||
    die "Google signed in, but Drive then refused the connection. The lines above say why.
If they mention the Drive API, turn it on (docs/runbooks/keys.md, 'Getting the three things'), then run this again."
  say "Google Drive sign-in works."

  restic_password=$(random_password)
  encrypted=$(printf '%s\n' "$restic_password" "$client_id" "$client_secret" "$google_token" "$alert_url" |
    feed_box sh -c 'jq -Rn "[inputs] | {restic_password: .[0], google_client_id: .[1],
        google_client_secret: .[2], google_token: .[3], alert_url: .[4]}" |
      sops encrypt --filename-override secrets/thinkpad.json /dev/stdin')
  mkdir -p "$(dirname "$secrets_file")"
  printf '%s\n' "$encrypted" > "$secrets_file"
  echo "The backup settings are locked into $secrets_file."
}

signing_key_in_place() {
  local names
  [[ -e $public_key ]] || return 1
  names=$(gh secret list --env "$environment" --json name --jq '.[].name')
  [[ $names == *SIGNING_KEY* && $names == *SIGNING_PASSPHRASE* ]]
}

# Everything runs from a function, so bash has read the whole file before the first prompt:
# an edit to this file while a run waits for the owner cannot change that run.
main() {
  command -v pbcopy > /dev/null || die "Run this on the Mac: it hands you the keys through the Mac clipboard."
  runtime=$(command -v podman || command -v docker) || die "This needs Docker. Install Docker Desktop, then run this again."
  "$runtime" info > /dev/null 2>&1 || die "Docker is not running. Start Docker Desktop, then run this again."
  gh api "repos/{owner}/{repo}/environments/$environment" --silent 2> /dev/null ||
    die "GitHub did not answer for this repo's '$environment' environment. Check with: gh auth status"

  if [[ -e $secrets_file && ! -e $recipients_file ]]; then
    die "$secrets_file exists, but $recipients_file, the record of its key, is missing.
A new key made now would lock that file for good. Bring the record back with: git checkout $recipients_file"
  fi

  need_secrets_key=true
  need_signing_key=true
  need_secrets=true
  [[ -e $recipients_file ]] && need_secrets_key=false
  signing_key_in_place && need_signing_key=false
  [[ -e $secrets_file ]] && need_secrets=false

  if $need_secrets_key || $need_signing_key; then
    say "Part 1 makes the keys and has you save each one in your password manager. Have it open. About 3 minutes."
  else
    say "Part 1 is already done: the keys exist."
  fi

  if $need_secrets; then
    say "Part 2 locks the backup settings into the repo. About 3 minutes. It needs three things, which you get from two websites:"
    echo "  - the Google client ID and the Google client secret: the name and password of a small app"
    echo "    that you register with Google, so the backups are allowed into your Google Drive"
    echo "  - the Healthchecks ping URL: the address the laptop calls to say all is well,"
    echo "    so Healthchecks.io can email you when it stops calling"
    echo "Getting them takes about 20 minutes. The steps are in docs/runbooks/keys.md, under 'Getting the three things'."
    read -r -p "Do you have all three in front of you? [y/N] " ready
    if [[ $ready != [yY]* ]]; then
      need_secrets=false
      echo "Then part 2 waits until you have them."
    fi
  else
    say "Part 2 is already done: $secrets_file exists."
  fi

  if $need_secrets_key || $need_signing_key || $need_secrets; then
    start_box
    if $need_secrets_key; then make_secrets_key; fi
    if $need_signing_key; then make_signing_key; fi
    if $need_secrets; then lock_secrets; fi
  fi

  say "These files hold only public or locked values. They are safe to commit, and need committing:"
  for file in "$recipients_file" "$public_key" "$secrets_file"; do
    if [[ -e $file ]]; then echo "  $file"; fi
  done
  if [[ ! -e $secrets_file ]]; then
    say "Still to do: part 2. Get the three things (docs/runbooks/keys.md, 'Getting the three things'), then run 'just keys' again."
  fi
}

main
