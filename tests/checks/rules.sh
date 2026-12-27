#!/bin/sh
set -eu

unparsable() {
  format=$1
  shift
  find . -path ./.git -prune -o -path ./tests/fixtures -prune -o -type f \( "$@" \) -print |
    while IFS= read -r file; do
      yq -p "$format" -o yaml . "$file" > /dev/null 2>&1 ||
        echo "unparsable: $file is not valid $format"
    done
}

restarts_itself() {
  [ -d rootfs ] || return 0
  grep -rnE -e '--apply|--reboot|systemctl +(reboot|soft-reboot|kexec)|Action=(reboot|soft-reboot|kexec)' rootfs |
    sed 's/^/restarts-itself: /'
}

silent_failure() {
  for dir in rootfs/usr/lib/systemd/system rootfs/usr/lib/systemd/user; do
    [ -d "$dir" ] || continue
    handlers=$(cat "$dir"/*.service 2> /dev/null |
      sed -n 's/^OnFailure=//p' | tr ' ' '\n' | sed 's/@[^.]*\./@./' | sort -u)
    for handler in $handlers; do
      [ -e "$dir/$handler" ] ||
        echo "silent-failure: OnFailure= names $handler, which is not in $dir"
    done
    for unit in "$dir"/*.service; do
      [ -e "$unit" ] || continue
      grep -q '^OnFailure=.' "$unit" && continue
      printf '%s\n' "$handlers" | grep -qxF -e "${unit##*/}" && continue
      echo "silent-failure: $unit has no OnFailure="
    done
  done
}

pull_request_trigger() {
  [ -d .github/workflows ] || return 0
  grep -rn -e pull_request .github/workflows | sed 's/^/pull-request-trigger: /'
}

unpinned_action() {
  [ -d .github/workflows ] || return 0
  find .github/workflows -type f | while IFS= read -r file; do
    yq -N '.. | select(tag == "!!map" and has("uses")) | .uses' "$file" 2> /dev/null |
      grep -vE -e '^[^ ]+@[0-9a-f]{40}$' |
      sed "s|^|unpinned-action: $file uses |"
  done
}

unverified_image() {
  policy=rootfs/usr/share/containers/policy.json
  if [ -e "$policy" ]; then
    # The most specific scope decides, so one under ghcr.io/amamparo must be as strict as the namespace.
    yq -e -p json -o yaml '.transports.docker | (has("ghcr.io/amamparo") and
      (to_entries | map(select(.key | test("^ghcr[.]io/amamparo(/|$)")) | .value |
        ((length > 0) and all_c(.type == "sigstoreSigned" and .signedIdentity.type == "matchRepository"))) | all))' \
      "$policy" > /dev/null 2>&1 ||
      echo "unverified-image: $policy must require a sigstoreSigned, matchRepository signature for ghcr.io/amamparo and every scope under it"
  elif [ -e Containerfile ]; then
    echo "unverified-image: there is a Containerfile but no $policy"
  fi
}

# What the kickstart's %pre script must be, to the letter. The installer fetches the image before any of the
# image's own files exist, under a policy of its own that accepts anything. This script is all that changes that.
installer_trust() {
  cat << 'SCRIPT'
set -eu
umask 022
mkdir -p /etc/containers/registries.d /usr/share/pki/containers
cat > /etc/containers/policy.json << 'END'
@rootfs/usr/share/containers/policy.json@
END
cat > /etc/containers/registries.d/os.yaml << 'END'
@rootfs/usr/share/containers/registries.d/os.yaml@
END
cat > /usr/share/pki/containers/os.pub << 'END'
@rootfs/usr/share/pki/containers/os.pub@
END
SCRIPT
}

script_of() {
  awk -v start="%$1" '$1 == start { inside = 1; next } $1 == "%end" { inside = 0 } inside' "$2"
}

unverified_install() {
  kickstart=installer/os.ks
  [ -e "$kickstart" ] || return 0
  image=ghcr.io/amamparo/os:stable

  [ "$(grep -E -e '^[[:space:]]*%' "$kickstart" | tr '\n' ' ')" = "%pre --erroronfail %end %post --erroronfail %end " ] ||
    echo "unverified-image: $kickstart must hold one '%pre --erroronfail' and one '%post --erroronfail', and no other section or include"

  [ "$(awk '$1 == "%end" { inside = 0; next } /^[[:space:]]*%/ { inside = 1 } !inside' "$kickstart" |
    grep -E -e '^[[:space:]]*(ostreecontainer|ostreesetup|bootc|liveimg|url|cdrom|harddrive|nfs|hmc)([[:space:]]|$)')" = \
    "ostreecontainer --transport=registry --url=$image" ] ||
    echo "unverified-image: $kickstart must install $image from the registry, and nothing else"

  [ "$(script_of pre "$kickstart")" = "$(installer_trust)" ] ||
    echo "unverified-image: the %pre script of $kickstart must be, to the letter, the one in tests/checks/rules.sh"

  post=$(script_of post "$kickstart")
  { [ "$(printf '%s\n' "$post" | head -n 1)" = "set -eu" ] &&
    printf '%s\n' "$post" | grep -qxF -e "bootc switch --mutate-in-place --enforce-container-sigpolicy --transport registry $image"; } ||
    echo "unverified-image: the %post script of $kickstart must start with 'set -eu' and record $image as an image whose updates must be verified"
}

# A kickstart has many ways to carry a passphrase, a password or a key, and its parser accepts any
# unambiguous start of an option's name. The line is named and not shown, because this output ends up in CI logs.
secret_in_kickstart() {
  kickstart=installer/os.ks
  [ -e "$kickstart" ] || return 0
  tr -d "\"'\\\\" < "$kickstart" |
    grep -nE -e '^[[:space:]]*(rootpw|user|sshkey|sshpw|iscsi|realm)([[:space:]]|$)' \
      -e '--(pa|plain|isc|wpa|wep|hw-pass|reverse-pass|one-time)' |
    grep -vxE -e '[0-9]+:rootpw --lock' | cut -d: -f1 |
    sed "s|.*|plaintext-secret: $kickstart, line &, can hold a passphrase, a password or a key|"
}

plaintext_secret() {
  [ -d secrets ] || return 0
  find secrets -type f | while IFS= read -r file; do
    case $file in
      *.json) ;;
      *)
        echo "plaintext-secret: $file is not a .json file, the only format this rule reads"
        continue
        ;;
    esac
    yq -e -p json -o yaml '.sops.mac and (.sops.age | length > 0)' "$file" > /dev/null 2>&1 ||
      echo "plaintext-secret: $file has no sops metadata"
    yq -p json -o yaml 'del(.sops) | .. | select(kind == "scalar") |
      select(tag != "!!str" or (test("^ENC\[AES256_GCM,") | not)) | path | join(".")' "$file" 2> /dev/null |
      while IFS= read -r key; do
        echo "plaintext-secret: $file holds $key in plain text"
      done
  done
}

violations=$(
  unparsable json -name '*.json' -o -name flake.lock
  unparsable toml -name '*.toml'
  unparsable yaml -name '*.yaml' -o -name '*.yml'
  restarts_itself
  silent_failure
  pull_request_trigger
  unpinned_action
  unverified_image
  unverified_install
  secret_in_kickstart
  plaintext_secret
)

[ -n "$violations" ] || exit 0
printf '%s\n' "$violations"
exit 1
