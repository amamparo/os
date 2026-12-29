#!/bin/sh
# Runs the scripts in rootfs/usr/libexec/os against stand-ins for the tools they read and call.
# Each scenario starts from a healthy laptop, changes something, and compares all that the script says and does.
# A stand-in answers only the commands the real tool was seen to answer, in the words it answered with.
# A broken tree holds sed scripts, each named after the script it breaks: <script>.sed. Only the scenario that
# begins with the laptop the tree is named after then runs.
# The scenarios are called by their names, so nothing calls them in a way that shellcheck can see.
# shellcheck disable=SC2329
set -u

scripts=rootfs/usr/libexec/os
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# with-fixtures.sh runs this once for each tree, in one container, so the tools are fetched once.
if [ ! -e /tmp/host-tools ]; then
  mkdir "$work/flake"
  cp -R /src/flake.nix /src/flake.lock /src/home "$work/flake/"
  nix --extra-experimental-features 'nix-command flakes' shell --inputs-from "path:$work/flake" nixpkgs#jq nixpkgs#gnused nixpkgs#gawk \
    nixpkgs#age nixpkgs#gitMinimal nixpkgs#openssh nixpkgs#util-linux \
    --command sh -c 'echo "$PATH"' \
    > /tmp/host-tools 2> "$work/nix" || {
    cat "$work/nix"
    rm -f /tmp/host-tools
    exit 1
  }
fi
PATH=$(cat /tmp/host-tools)
export PATH TOOLS="$PATH"

mkdir "$work/scripts"
cp /src/$scripts/* "$work/scripts/"
broken=
for change in "$scripts"/*.sed; do
  [ -e "$change" ] || continue
  broken=$(basename "$change" .sed)
  sed -E -f "$change" "/src/$scripts/$broken" > "$work/scripts/$broken"
  [ "$(cat "/src/$scripts/$broken")" != "$(cat "$work/scripts/$broken")" ] || {
    echo "$change changes nothing"
    exit 1
  }
done

mkdir "$work/bin"
cat > "$work/bin/stand-in" << 'FAKE'
#!/bin/sh
# What a tool prints is in $STAGE/says/<name>. With no such file the tool fails, as it does when it cannot answer.
tool=${0##*/}
says() {
  [ -e "$STAGE/says/$1" ] || exit 1
  cat "$STAGE/says/$1"
}
did() { echo "$tool $*" >> "$STAGE/did"; }
really() {
  PATH=$TOOLS
  exec "$tool" "$@"
}

case "$tool $*" in
  'systemctl list-units --failed --output=json') says failed-units ;;
  'systemctl --user list-units --failed --output=json') says user-failed-units ;;
  # It waits until the session has started, and exits 1 for one with a failed unit.
  'systemctl --user is-active '*) says "state-of-$3" ;;
  # For a unit that is not there, is-active says "inactive".
  'systemctl --user show --property LoadState --value '*)
    if [ -e "$STAGE/says/state-of-$6" ]; then echo loaded; else echo not-found; fi
    ;;
  'systemctl --user is-system-running --wait')
    did "$@"
    echo degraded
    exit 1
    ;;
  'systemctl is-active '*)
    state=$(sed -n "s/^$2 //p" "$STAGE/says/unit-states")
    echo "${state:-active}"
    [ -z "$state" ] || exit 3
    ;;
  'systemctl start os-health-request.service' | 'systemctl start --no-block os-update.service' | \
    'systemctl stop os-update.service' | 'systemctl reset-failed os-update.service' | 'systemctl --user stop os-home.service')
    did "$@"
    [ ! -e "$STAGE/says/after-hold" ] || mv "$STAGE/says/after-hold" "$STAGE/says/systems"
    ;;
  'systemctl start os-update.service')
    did "$@"
    [ ! -e "$STAGE/says/after-update" ] || mv "$STAGE/says/after-update" "$STAGE/says/systems"
    [ "$(says update-result)" != exit-code ] || exit 1
    ;;
  # The unit is skipped while there is no key, and that is a success.
  'systemctl --user restart sops-nix.service')
    did "$@"
    [ ! -e "$HOME/.config/sops/age/keys.txt" ] || {
      mkdir -p "$HOME/.config/sops-nix/secrets"
      printf unlocked > "$HOME/.config/sops-nix/secrets/alert_url"
    }
    ;;
  'systemctl --user start os-report-request.service') did "$@" ;;
  'systemctl show --property Result --value os-update.service') says update-result ;;
  'rpm-ostree status --json') says systems ;;
  'rpm-ostree db diff '*) did "$@" ;;
  'ostree admin config-diff') says config-diff ;;
  # Seen with the real one: it throws away a waiting update, and swaps the running system with the other one.
  'bootc rollback')
    did "$@"
    [ ! -e "$STAGE/says/no-rollback" ] || exit 1
    jq '.deployments |= (map(select(.staged | not)) | [.[1], .[0]] + .[2:])' "$STAGE/says/systems" > "$STAGE/swapped"
    mv "$STAGE/swapped" "$STAGE/says/systems"
    ;;
  'getenforce ') says enforce ;;
  'mokutil --sb-state') says secure-boot ;;
  'findmnt --noheadings --nofsroot --output SOURCE /sysroot') echo /dev/mapper/luks ;;
  'lsblk --json --inverse --output NAME,TYPE /dev/mapper/luks') says disk ;;
  'bootupctl status --json') says bootloader ;;
  'fwupdmgr get-updates --json') says firmware ;;
  "stat --file-system --format %T $STAGE/root/var/home") says home-filesystem ;;
  "stat --format %i $STAGE/root/var/home") says home-inode ;;
  'snapper --jsonout --utc --config home list --columns date,cleanup') says snapshots ;;
  'snapper --jsonout --config home list --columns number,date') says numbered-snapshots ;;
  "btrfs subvolume list -o $STAGE/root/var/home") says subvolumes ;;
  "df --output=pcent $STAGE/root/var/home") says space ;;
  'ausearch --input-logs --message avc,user_avc,selinux_err --start boot --raw')
    cat "$STAGE/says/ausearch-errors" >&2
    [ ! -e "$STAGE/says/ausearch-code" ] || exit "$(cat "$STAGE/says/ausearch-code")"
    says denials
    [ -s "$STAGE/says/denials" ] || exit 1
    ;;
  'journalctl --boot --dmesg --no-pager --grep avc: +denied') says kernel-denials ;;
  'skopeo inspect --format {{.Digest}} docker://ghcr.io/amamparo/os:stable') says newest-digest ;;
  'skopeo list-tags docker://ghcr.io/amamparo/os') says tags ;;
  'getent passwd nixbld1') echo "nixbld1:x:30001:30000::$STAGE/root/var/home/nixbld1:/bin/bash" ;;
  # With another directory the real one lists nothing, and calls that a success.
  "runuser --user nixbld1 -- env XDG_RUNTIME_DIR=$STAGE/root/run/user/30001 flatpak ps --columns=application")
    says running-apps
    ;;
  "runuser --user nixbld1 -- mkdir --parents $STAGE/root/"*)
    shift 5
    mkdir -p "$@"
    chown nixbld1 "$@"
    ;;
  # The app is opened between the two moves, and makes its directory again.
  "mv --no-target-directory $STAGE/root/var/home/nixbld1/.var/app/"*)
    PATH=$TOOLS mv "$@" || exit
    [ ! -e "$STAGE/says/reopened" ] || mkdir -p "$2/fresh"
    ;;
  "find $STAGE/root/var/opt "*)
    [ ! -e "$STAGE/says/no-find" ] || exit 1
    really "$@"
    ;;
  # The real one refuses to keep an SELinux label on a kernel without SELinux, which this container has.
  'cp --archive --reflink=auto --preserve=context '*)
    [ ! -e "$STAGE/says/no-copy" ] || exit 1
    shift 3
    really --archive --reflink=auto "$@"
    ;;
  'nix hash path '*)
    [ ! -e "$STAGE/says/no-hash" ] || exit 1
    really --extra-experimental-features nix-command "$@"
    ;;
  # The directory of a checkout's copy is a new one each time.
  'nix run path:'*'#home-manager -- switch --flake path:'*'#root -b before-'*)
    flake=${2#path:}
    echo "applies $(cat "${flake%#*}/home/default.nix")" >> "$STAGE/did"
    [ ! -e "$STAGE/says/no-switch" ] || exit 1
    ;;
  'nix profile list --json') says nix-profile ;;
  'dconf dump /') says settings ;;
  # The address is not among the arguments, which every program can read.
  'curl --disable --config - --silent --fail --max-time 20 --retry 2 --data '*)
    shift 10
    echo "$(sed -n 's/^url = "\(.*\)"$/\1/p') $*" >> "$STAGE/calls"
    [ ! -e "$STAGE/says/no-answer" ] || exit 22
    # Seen with the real one: it answers this, and 200, for an address that no check has.
    if [ -e "$STAGE/says/no-check" ]; then echo 'OK (not found)'; else printf OK; fi
    ;;
  'nmcli networking connectivity') says connectivity ;;
  'wl-copy --clear') did "$@" ;;
  'flatpak run com.visualstudio.code --list-extensions') says vscode-extensions ;;
  'flatpak run com.visualstudio.code --install-extension '*)
    did "$@"
    [ "$4" != "$(cat "$STAGE/says/not-installable" 2> /dev/null)" ] || exit 1
    ;;
  'sleep 3')
    did "$@"
    [ ! -e "$STAGE/says/after-a-while" ] || mv "$STAGE/says/after-a-while" "$STAGE/says/connectivity"
    ;;
  'flatpak ps --columns=application') says running-apps ;;
  # The owner closes REAPER meanwhile, but not at once, and it writes its settings.
  'sleep 60')
    did "$@"
    [ "$(grep -c '^sleep 60$' "$STAGE/did")" -gt 1 ] || exit 0
    : > "$STAGE/says/running-apps"
    echo '[REAPER]
zoommode=1' > "$STAGE/root/var/home/nixbld1/.var/app/fm.reaper.Reaper/config/REAPER/reaper.ini"
    ;;
  'home-manager generations') says environments ;;
  'home-manager switch --rollback') did "$@" ;;
  'sudo '*) exec "$@" ;;
  'notify-send --app-name This laptop '*)
    shift 2
    did "$@"
    [ ! -e "$STAGE/says/no-desktop" ] || exit 1
    ;;
  'stat '* | 'cp '* | 'mv '* | 'find '*) really "$@" ;;
  *)
    echo "the stand-ins do not know: $tool $*" >&2
    echo "$tool $*" >> "$STAGE/unknown"
    exit 2
    ;;
esac
FAKE
chmod +x "$work/bin/stand-in"
for tool in systemctl rpm-ostree ostree bootc getenforce mokutil findmnt lsblk bootupctl fwupdmgr stat snapper btrfs df \
  ausearch journalctl skopeo getent runuser nix dconf curl home-manager flatpak nmcli sleep sudo notify-send wl-copy cp mv find; do
  ln -s stand-in "$work/bin/$tool"
done

now=$(date +%s)
days_ago() { echo $((now - $1 * 86400)); }
day() { date --utc --date "@$(days_ago "$1")" +%F; }
digest() { printf 'sha256:%s' "$(printf '%s' "$1" | sha256sum | cut -d' ' -f1)"; }

# system <version> <days since it was built> [booted] [staged] [pinned] [again]
# "again" is an image that is installed a second time. One entry as rpm-ostree 2026.3 printed it, without the image's manifest.
system() {
  jq --null-input --compact-output --arg version "$1" --arg digest "$(digest "$1")" --argjson built "$(days_ago "$2")" \
    --arg flags "$*" '
    ($flags | split(" ")) as $flags
    | {unlocked: "none", "requested-local-packages": [], "base-removals": [], pinned: ("pinned" | IN($flags[])),
      osname: "default", "base-remote-replacements": {}, "regenerate-initramfs": false, checksum: "commit-\($version)",
      "container-image-reference-digest": $digest, "requested-base-local-replacements": [],
      id: "default-\($version).\(if "again" | IN($flags[]) then 1 else 0 end)", version: $version, "requested-local-fileoverride-packages": [],
      "requested-base-removals": [], "requested-packages": [], serial: 0, timestamp: $built,
      staged: ("staged" | IN($flags[])), booted: ("booted" | IN($flags[])),
      "container-image-reference": "ostree-image-signed:docker://ghcr.io/amamparo/os:stable", packages: [],
      "base-local-replacements": []}'
}

# In the order of the boot menu.
installed() {
  jq --slurp '{deployments: ., transaction: null, "cached-update": null, "update-driver": null}' > "$stage/says/systems"
  for id in $(jq --raw-output '.deployments[].id' "$stage/says/systems"); do
    units=$root/ostree/deploy/default/deploy/${id#default-}/usr/lib/systemd/system
    mkdir -p "$units"
    sed "s@/var/lib/os/hold@$root&@" /src/rootfs/usr/lib/systemd/system/os-update.service > "$units/os-update.service"
  done
}

says() { printf '%s\n' "$2" > "$stage/says/$1"; }
silent() { rm "$stage/says/$1"; }

snapshot_list() {
  printf '%s\n' "$@" | jq --raw-input --slurp '{home: ([{date: "", cleanup: ""}] +
    (split("\n") | map(select(. != "")) | map({date: (tonumber | strftime("%Y-%m-%d %H:%M:%S")), cleanup: "timeline"})))}' \
    > "$stage/says/snapshots"
}

# built_from <days since the Fedora base was made> <days until its support ends>
built_from() {
  echo "OSTREE_VERSION='45.$(date --utc --date "@$(days_ago "$1")" +%Y%m%d).0'
SUPPORT_END=$(date --utc --date "@$((now + $2 * 86400))" +%F)" > "$root/usr/lib/os-release"
}

# up <seconds since the laptop started>
up() { echo "$1.25 99.00" > "$root/proc/uptime"; }

# holds_environment <what it says> [directory]
holds_environment() {
  flake=${2:-$root/usr/share/os/flake}
  mkdir -p "$flake/home" "$flake/secrets"
  touch "$flake/flake.nix" "$flake/flake.lock"
  echo "$1" > "$flake/home/default.nix"
}

# begin <scenario>: a healthy laptop of its own, with the scripts under test pointed at its files.
begin() {
  scenario=$1
  stage=$work/stages/$1
  root=$stage/root
  mine=$root/var/home/nixbld1
  state=$mine/.local/state/os
  mkdir -p "$stage/says" "$root/etc/dnf/repos.override.d" "$root/run/os" "$root/var/lib/os" "$root/var/home" "$root/var/usrlocal/bin" "$root/var/opt" \
    "$root/usr/lib" "$root/proc" "$root/usr/libexec/os" "$root/usr/share/os"
  cp /src/rootfs/usr/share/os/* "$root/usr/share/os/"
  for script in "$work/scripts"/*; do
    sed -E "s@/(etc/(fstab|dnf)|ostree/deploy|run/os|run/user|var/(lib/os|lib/flatpak|home|usrlocal|opt|roothome)|usr/(share|libexec)/os|usr/lib/os-release|proc/(cmdline|uptime))@$root&@g" \
      "$script" > "$root/usr/libexec/os/${script##*/}"
    chmod +x "$root/usr/libexec/os/${script##*/}"
  done
  : > "$stage/did"
  : > "$stage/calls"

  touch "$root/var/lib/os/update-checked"
  built_from 1 300
  up 3600
  holds_environment first
  says user-failed-units '[]'
  echo 'BOOT_IMAGE=(hd0,gpt2)/vmlinuz rd.luks.uuid=luks-1 root=UUID=2 vconsole.keymap=us rootflags=subvol=root rw ostree=/ostree/boot.1' \
    > "$root/proc/cmdline"
  echo '# Created by anaconda
UUID=3 /boot ext4 ro 1 2
UUID=3-4 /boot/efi vfat umask=0077,shortname=winnt 0 2
UUID=2 /home btrfs subvol=home,compress=zstd:1 0 0
UUID=2 /var btrfs subvol=var,compress=zstd:1 0 0' > "$root/etc/fstab"
  # As Fedora's tool left it on the laptop, whose owner does not use sources from outside Fedora.
  echo '# Generated by libdnf5.
# Do not modify this file manually, use dnf5 config-manager instead.
[rpmfusion-nonfree-nvidia-driver]
enabled=0
[rpmfusion-nonfree-steam]
enabled=0' > "$root/etc/dnf/repos.override.d/99-config_manager.repo"
  system new 1 booted | installed
  says failed-units '[]'
  : > "$stage/says/unit-states"
  says enforce Enforcing
  says secure-boot 'SecureBoot enabled'
  says disk '{"blockdevices":[{"name":"luks","type":"crypt","children":[{"name":"nvme0n1p3","type":"part"}]}]}'
  says bootloader '{"aleph-version":null,"boot-method":"EFI","components":{"EFI":{"installed":{"version":"a"},"interrupted":null,"update":{"version":"a"},"updatable":"at-latest-version","adopted-from":null}},"adoptable":{"BIOS":{"version":{"version":"a"},"confident":true}}}'
  says firmware '{"Devices": []}'
  says home-filesystem btrfs
  says home-inode 256
  snapshot_list "$((now - 90000))" "$((now - 1800))"
  says subvolumes 'ID 257 gen 9 top level 256 path home/.snapshots'
  says space ' 18%'
  : > "$stage/says/ausearch-errors"
  : > "$stage/says/denials"
  : > "$stage/says/kernel-denials"
  says config-diff 'M    passwd
M    selinux/targeted/active/commit_num
M    pki/ca-trust/extracted/java/cacerts
A    selinux/targeted/semanage.read.LOCK
A    selinux/targeted/semanage.trans.LOCK
A    colord
A    dnf/repos.override.d/99-config_manager.repo
A    locale.conf
A    NetworkManager/system-connections/A network.nmconnection'
}

problem() { echo "$scenario: $*" >> "$work/problems"; }

# runs <script> [argument...]. $code is how it ended.
runs() {
  name=$1
  shift
  code=0
  STAGE=$stage SUDO_USER=nixbld1 HOME=$root/var/home/nixbld1 PATH=$work/bin:$PATH sh "$root/usr/libexec/os/$name" "$@" > "$stage/out" 2> "$stage/err" ||
    code=$?
  [ ! -e "$stage/unknown" ] || problem "$name called what no stand-in answers: $(cat "$stage/unknown")"
}

# answers <what the owner types, with \n between two lines> <script> [argument...]
answers() {
  printf '%b\n' "$1" > "$stage/typed"
  shift
  runs "$@" < "$stage/typed"
}

# same <what> <expected> <actual>
same() {
  [ "$2" = "$3" ] || problem "$1 was
$3
and not
$2"
}

ended() { same "the exit code" "$1" "$code"; }
said() { grep -qF -e "$1" "$stage/out" || problem "it did not say: $1. It said: $(cat "$stage/out" "$stage/err")"; }
did() { same "what it did" "$1" "$(cat "$stage/did")"; }
next_is() { same "the next system" "$1" "$(jq --raw-output '.deployments[0].version' "$stage/says/systems")"; }

# reports <the lines of health.json, each after the name of its list>
reports() {
  runs health
  ended 0
  same "the report" "$1" "$(jq --raw-output 'to_entries[] | select(.value | type == "array") | .key as $list | .value[] | "\($list): \(.)"' \
    "$root/run/os/health.json" | sed "s@$root@@g")"
  same "the time of the report" recent "$(jq --raw-output --argjson now "$now" 'if .time >= $now then "recent" else .time end' "$root/run/os/health.json")"
  same "the mode of the report" 644 "$(stat -c %a "$root/run/os/health.json")"
  same "what the journal is told" "$(printf '%s\n' "$1" | sed -n 's/^failures: /<3>/p')" "$(sed "s@$root@@g" "$stage/out")"
}

health_healthy() {
  begin healthy
  reports ''
}

health_failed_units() {
  begin failed-units
  says failed-units '[{"unit":"a.service","load":"loaded","active":"failed","sub":"failed","description":"A"},{"unit":"b.mount","load":"loaded","active":"failed","sub":"failed","description":"B"}]'
  says unit-states 'nix-daemon.service inactive
os-update.timer inactive
os-health.path inactive
os-health.timer inactive
bootc-status-updated.path inactive
fwupd-refresh.timer inactive
snapper-timeline.timer failed
snapper-cleanup.timer inactive
tailscaled.service inactive'
  reports 'failures: a.service has failed. Its log: journalctl --boot --unit a.service
failures: b.mount has failed. Its log: journalctl --boot --unit b.mount
failures: nix-daemon.service is not running. It is inactive
failures: os-update.timer is not running. It is inactive
failures: os-health.path is not running. It is inactive
failures: os-health.timer is not running. It is inactive
failures: bootc-status-updated.path is not running. It is inactive
failures: fwupd-refresh.timer is not running. It is inactive
failures: snapper-cleanup.timer is not running. It is inactive
failures: tailscaled.service is not running. It is inactive'
}

health_nothing_readable() {
  begin nothing-readable
  rm -r "$stage/says" "$root/usr/lib/os-release" "$root/usr/share/os/known-denials"
  mkdir "$stage/says"
  echo 'Error opening /var/log/audit/audit.log (No such file or directory)' > "$stage/says/ausearch-errors"
  echo 'nix-daemon.service unknown' > "$stage/says/unit-states"
  reports 'failures: The list of failed units could not be read
failures: nix-daemon.service is not running. It is unknown
failures: The installed systems could not be read
failures: SELinux is not enforcing
failures: Secure Boot is not on
failures: The disk is not encrypted
failures: The state of the bootloader could not be read
failures: The waiting firmware updates could not be read
failures: /var/home is not a btrfs subvolume of its own, so it has no snapshots
failures: The free space on the disk could not be read
failures: What SELinux denied could not be read
failures: Not everything the repo should know about could be read. To see why: sudo /usr/libexec/os/drift'
}

# Each of these is a second way for something to be unreadable, which the scenario above cannot tell apart.
health_half_readable() {
  begin half-readable
  echo 'Error opening /var/log/audit/audit.log (No such file or directory)' > "$stage/says/ausearch-errors"
  silent subvolumes
  reports 'failures: The subvolumes of /var/home could not be read
failures: What SELinux denied could not be read'
}

health_broken_tools() {
  begin broken-tools
  echo 127 > "$stage/says/ausearch-code"
  for tool in failed-units bootloader firmware; do
    : > "$stage/says/$tool"
  done
  reports 'failures: The list of failed units could not be read
failures: The state of the bootloader could not be read
failures: The waiting firmware updates could not be read
failures: What SELinux denied could not be read'
}

health_inside_every_limit() {
  begin inside-every-limit
  touch -d "@$(days_ago 5)" "$root/var/lib/os/update-checked"
  system new 5 booted | installed
  built_from 15 32
  snapshot_list "$((now - 82800))"
  says space ' 89%'
  reports ''
  { system new 0 staged; system old 7 booted; } | installed
  built_from 17 32
  reports 'notices: new is ready. It starts at the next restart'
}

health_no_update_check() {
  begin no-update-check
  touch -d "@$(days_ago 6)" "$root/var/lib/os/update-checked"
  system old 6 booted | installed
  reports 'failures: The laptop has not managed to look for an update for 6 days'
}

health_looking_for_an_update() {
  begin looking-for-an-update
  touch -d "@$(days_ago 6)" "$root/var/lib/os/update-checked"
  says unit-states 'os-update.service activating'
  reports 'notices: The laptop is looking for an update now. It last managed to 6 days ago'
}

health_pinned_system() {
  begin a-pinned-system
  { system new 1 booted; system kept 9 pinned; } | installed
  reports 'notices: kept is pinned, so it stays installed until it is unpinned'
}

health_no_check_date() {
  begin no-check-date
  rm "$root/var/lib/os/update-checked"
  reports 'failures: The date of the last look for an update could not be read'
}

health_nothing_published() {
  begin nothing-published
  { system old 6 booted; system older 7; } | installed
  built_from 6 300
  reports 'failures: No new system has been published for 6 days'
}

health_on_hold() {
  begin on-hold
  touch -d "@$(days_ago 6)" "$root/var/lib/os/update-checked"
  printf 'the sound broke\nand so did the lid\n' > "$root/var/lib/os/hold"
  system old 9 booted | installed
  built_from 9 300
  reports "notices: Updates are on hold since $(date +%F): the sound broke and so did the lid"
}

health_update_ready() {
  begin update-ready
  { system new 0 staged; system old 1 booted; } | installed
  reports 'notices: new is ready. It starts at the next restart'
}

health_update_waiting() {
  begin update-waiting
  { system new 0 staged; system old 8 booted; } | installed
  built_from 8 300
  reports 'failures: This system is 8 days old, and new is waiting for a restart'
}

health_going_back() {
  begin going-back
  { system old 2; system new 1 booted; } | installed
  reports 'notices: The next restart goes to old, from new'
}

health_old_release() {
  begin old-release
  built_from 12 30
  reports "failures: This system was built from a Fedora base that was 11 days old
failures: Fedora stops updating this release on $(date --utc --date "@$((now + 30 * 86400))" +%F). docs/runbooks/release-upgrade.md has the way on"
}

# A foreign image that waits for the restart need not say its version.
health_nameless_system() {
  begin nameless-system
  { system x 0 staged | jq --compact-output 'del(.version)'; system old 1 booted; } | installed
  reports 'notices: default-x.0 is ready. It starts at the next restart'
}

health_no_release_dates() {
  begin no-release-dates
  echo 'SUPPORT_END=2099-01-01' > "$root/usr/lib/os-release"
  reports 'failures: The age of the Fedora base and the end of its support could not be read'
}

health_weak_machine() {
  begin weak-machine
  says enforce Permissive
  says secure-boot 'SecureBoot enabled
SecureBoot validation is disabled in shim'
  says disk '{"blockdevices":[{"name":"nvme0n1p3","type":"part"}]}'
  reports 'failures: SELinux is not enforcing
failures: Secure Boot is not on
failures: The disk is not encrypted'
}

health_stuck_bootloader() {
  begin stuck-bootloader
  says bootloader '{"components":{"EFI":{"interrupted":null,"updatable":"upgradable"},"BIOS":{"interrupted":{"x":1},"updatable":"at-latest-version"}},"adoptable":{}}'
  reports 'failures: The bootloader (EFI) has an update that was not applied. Its log: journalctl --boot --unit bootloader-update.service
failures: The bootloader (BIOS) has an update that was not applied. Its log: journalctl --boot --unit bootloader-update.service'
  says bootloader '{"boot-method":"EFI","components":{},"adoptable":{"BIOS":{"confident":true},"EFI":{"confident":true}}}'
  reports 'failures: The bootloader (EFI) has an update that was not applied. Its log: journalctl --boot --unit bootloader-update.service'
}

health_firmware() {
  begin firmware
  says firmware '{"Devices":[{"Name":"System Firmware","Version":"1.10","Releases":[{"Version":"1.12"},{"Version":"1.11"}]},{"Name":"Dock","Version":"2","Releases":[]}]}'
  reports 'notices: Firmware is waiting: System Firmware 1.10 to 1.12. To install it: fwupdmgr update'
}

health_no_snapshot() {
  begin no-snapshot
  snapshot_list
  reports 'failures: There is no snapshot of /var/home'
}

health_old_snapshot() {
  begin old-snapshot
  snapshot_list "$(days_ago 9)" "$(days_ago 1)"
  says subvolumes 'ID 257 gen 9 top level 256 path home/.snapshots
ID 300 gen 9 top level 256 path home/aaron/machines'
  says space ' 90%'
  reports "failures: The newest snapshot of /var/home is from $(date --date "@$(days_ago 1)" +%F)
failures: The disk is 90% full
notices: home/aaron/machines is a btrfs subvolume of its own, so the snapshots of /var/home leave it out"
}

health_plain_home() {
  begin plain-home
  says home-inode 4242
  reports 'failures: /var/home is not a btrfs subvolume of its own, so it has no snapshots'
}

health_denials() {
  begin denials
  says denials 'type=AVC msg=audit(1798485353.101:200): avc:  denied  { mac_admin } for  pid=812 comm="chcon" capability=33  scontext=system_u:system_r:tuned_t:s0 tcontext=system_u:system_r:tuned_t:s0 tclass=capability2 permissive=0
type=AVC msg=audit(1798495131.602:401): avc:  denied  { unlink } for  pid=1770 comm="systemd-hostnam" name="default-hostname" dev="tmpfs" ino=790 scontext=system_u:system_r:systemd_hostnamed_t:s0 tcontext=system_u:object_r:init_var_run_t:s0 tclass=file permissive=0
type=SELINUX_ERR msg=audit(1798485353.101:200): op=setxattr invalid_context="system_u:object_r:invalid_bootcinstall_testlabel_t:s0"
type=AVC msg=audit(1798485353.102:201): avc:  denied  { read write } for  pid=900 comm="a" name="x" dev="dm-0" ino=5 scontext=system_u:system_r:accountsd_t:s0-s0:c0.c1023 tcontext=system_u:object_r:var_t:s0 tclass=file permissive=0
type=AVC msg=audit(1798485354.102:202): avc:  denied  { read write } for  pid=901 comm="a" name="x" dev="dm-0" ino=5 scontext=system_u:system_r:accountsd_t:s0-s0:c0.c1023 tcontext=system_u:object_r:var_t:s0 tclass=file permissive=0'
  says kernel-denials 'Dec 28 10:00:00 thinkpad kernel: audit: type=1400 audit(1798485350.1:4): avc:  denied  { search } for  pid=1 comm="systemd" name="/" scontext=system_u:system_r:init_t:s0 tcontext=system_u:object_r:nfs_t:s0 tclass=dir permissive=0'
  reports 'notices: SELinux denied accountsd_t: read write on file var_t
notices: SELinux denied init_t: search on dir nfs_t'
}

health_no_known_denials() {
  begin no-known-denials
  printf '# only a comment\n\n' > "$root/usr/share/os/known-denials"
  reports 'failures: What SELinux denied could not be read'
}

health_drifted() {
  begin drifted
  says config-diff 'A    systemd/system/foo.service'
  reports 'drift: added /etc/systemd/system/foo.service'
}

health_unreadable_drift() {
  begin unreadable-drift
  silent config-diff
  touch "$root/var/opt/tool"
  reports 'failures: Not everything the repo should know about could be read. To see why: sudo /usr/libexec/os/drift
drift: file /var/opt/tool'
}

# drifts <the expected lines>
drifts() { same "the drift" "$1" "$(sed "s@$root@@g" "$stage/out")"; }

drift_none() {
  begin no-drift
  { system new 0 staged; system old 1 booted; } | installed
  runs drift
  ended 0
  drifts ''

  rm "$root/etc/dnf/repos.override.d/99-config_manager.repo"
  runs drift
  ended 0
  drifts ''
}

drift_every_kind() {
  begin every-kind-of-drift
  says config-diff 'M    ssh/sshd_config
D    fedora-release
A    systemd/system/multi-user.target.wants/a unit.service
A    passwd.mine
A    containers/policy.json'
  { system new 0 staged; system old 1 booted; } |
    jq --compact-output 'if .staged then ."container-image-reference" = "ostree-unverified-registry:quay.io/other/os:1"
        | .unlocked = "hotfix" | ."regenerate-initramfs" = true
        | ."requested-packages" = ["1"] | ."requested-local-packages" = ["2"] | ."requested-local-fileoverride-packages" = ["3"]
        | ."requested-base-removals" = ["4"] | ."requested-base-local-replacements" = ["5"]
        | ."requested-base-remote-replacements" = {"6": 1} | .packages = ["7"] | ."base-removals" = ["8"]
        | ."base-local-replacements" = ["9"]
      elif .booted then .unlocked = "development" | ."base-remote-replacements" = {"a": 1} else . end' | installed
  echo 'root=UUID=2 rootflags=subvol=root rw selinux=0' > "$root/proc/cmdline"
  echo '  nas:/music /mnt/music nfs defaults 0 0' >> "$root/etc/fstab"
  echo 'gpgcheck=0
[google-chrome]
enabled=1
[updates]
enabled=0' >> "$root/etc/dnf/repos.override.d/99-config_manager.repo"
  mkdir -p "$root/var/roothome/.config/containers" "$root/var/lib/flatpak/app/org.example.App" "$root/var/lib/flatpak/runtime/org.example.Platform"
  ln -s /nowhere "$root/var/usrlocal/bin/tool"
  touch "$root/var/opt/thing" "$root/var/roothome/.config/containers/policy.json"
  runs drift
  ended 0
  drifts 'a package was layered, replaced or removed: ["1"]
a package was layered, replaced or removed: ["2"]
a package was layered, replaced or removed: ["3"]
a package was layered, replaced or removed: ["4"]
a package was layered, replaced or removed: ["5"]
a package was layered, replaced or removed: ["7"]
a package was layered, replaced or removed: ["8"]
a package was layered, replaced or removed: ["9"]
a package was layered, replaced or removed: {"6":1}
a package was layered, replaced or removed: {"a":1}
added /etc/containers/policy.json
added /etc/passwd.mine
added /etc/systemd/system/multi-user.target.wants/a unit.service
changed /etc/ssh/sshd_config
file /var/opt/thing
file /var/roothome/.config/containers/policy.json
file /var/usrlocal/bin/tool
kernel argument selinux=0
mount /mnt/music
new builds its own initramfs, which stops updates
new comes from ostree-unverified-registry:quay.io/other/os:1
new has its system files unlocked: hotfix
old has its system files unlocked: development
package source [google-chrome] has enabled=1
package source [rpmfusion-nonfree-steam] has gpgcheck=0
package source [updates] has enabled=0
removed /etc/fedora-release
system Flatpak app org.example.App
system Flatpak runtime org.example.Platform'
}

drift_unreadable() {
  begin nothing-to-read-drift-from
  silent config-diff
  silent systems
  rm "$root/proc/cmdline" "$root/etc/fstab" "$root/etc/dnf/repos.override.d/99-config_manager.repo"
  mkdir "$root/etc/fstab" "$root/etc/dnf/repos.override.d/99-config_manager.repo"
  : > "$stage/says/no-find"
  printf '# only a comment\n\n' > "$root/usr/share/os/known-drift"
  runs drift
  ended 1
  drifts ''
  for what in 'what differs in /etc' 'the installed systems' 'the mounts in /etc/fstab' "the kernel's arguments" \
    'the settings of package sources' 'the places outside the image' 'the list of known drift'; do
    sed "s@$root@@g" "$stage/err" | grep -qxF -e "could not be read: $what" || problem "it did not say that it could not read $what"
  done
}

drift_without_a_list() {
  begin no-list-of-known-drift
  rm "$root/usr/share/os/known-drift"
  runs drift
  ended 1
  grep -qxF -e 'changed /etc/passwd' "$stage/out" || problem "it hid drift that no list explains"
}

left_behind() {
  grep -qF -e "$1" "$root/var/lib/os/hold" || problem "the hold does not say: $1. It says: $(cat "$root/var/lib/os/hold")"
}

rollback_to_the_other() {
  begin back-to-the-other
  { system new 1 booted; system old 2; } | installed
  answers '2\nyes' rollback
  ended 0
  next_is old
  did 'systemctl start os-health-request.service
bootc rollback
systemctl start os-health-request.service'
  said '  bootc rollback'
  said 'Updates stay on hold.'
  left_behind "over new, built on $(day 1), $(digest new)"
}

# The older system was picked in the boot menu, so the broken one still comes first.
rollback_after_the_boot_menu() {
  begin picked-in-the-boot-menu
  { system new 1; system old 2 booted; } | installed
  answers '1\nyes' rollback
  ended 0
  next_is old
  left_behind "over new, built on $(day 1), $(digest new)"

  # The update came by once more before the owner got to this.
  begin broken-one-fetched-again
  { system new 1 staged again; system new 1; system old 2 booted; } | installed
  answers '1\nyes' rollback
  ended 0
  said 'The next restart starts 2.'
  next_is old
}

rollback_while_an_update_arrives() {
  begin an-update-in-between
  { system newest 0 staged; system old 2; system new 1 booted; } | installed
  mv "$stage/says/systems" "$stage/says/after-hold"
  { system old 2; system new 1 booted; } | installed
  answers '2\nyes' rollback
  ended 0
  next_is old
}

rollback_to_a_system_without_holds() {
  begin too-old-for-a-hold
  { system new 1 booted; system old 2; } | installed
  sed -i '/hold/d' "$root/ostree/deploy/default/deploy/old.0/usr/lib/systemd/system/os-update.service"
  answers '2\nyes' rollback
  ended 0
  said 'sudo systemctl disable --now os-update.timer'
  ! grep -qF -e 'Updates stay on hold' "$stage/out" || problem "it promised a hold that the chosen system does not keep"
}

rollback_unreadable() {
  begin an-unreadable-list
  silent systems
  answers '2\nyes' rollback
  ended 1
  did ''
  [ ! -e "$root/var/lib/os/hold" ] || problem "updates were put on hold for a choice nobody could make"
}

rollback_twice() {
  begin already-back
  { system old 2; system new 1 booted; } | installed
  printf 'the sound broke\nChose new, built on 2026-12-27, over old, built on 2026-12-26, %s\n' "$(digest old)" > "$root/var/lib/os/hold"
  answers '2\nyes' rollback
  ended 0
  next_is old
  did 'systemctl start os-health-request.service
systemctl start os-health-request.service'
  same "the hold" "the sound broke
Chose old, built on $(day 2), over new, built on $(day 1), $(digest new)" \
    "$(cat "$root/var/lib/os/hold")"
}

rollback_over_an_update() {
  begin back-over-an-update
  { system newest 0 staged; system old 2; system new 1 booted; system kept 9 pinned; } | installed
  says unit-states 'os-update.service activating'
  answers '2\nyes' rollback
  ended 0
  said 'throws it away'
  said 'More are installed.'
  left_behind "and over newest, built on $(day 0), $(digest newest)"
  next_is old
  did 'systemctl stop os-update.service
systemctl reset-failed os-update.service
systemctl start os-health-request.service
bootc rollback
bootc rollback
systemctl start os-health-request.service'
}

rollback_declined() {
  for typed in 3 '' '2
no' 2; do
    begin "declined-$(printf '%s' "$typed" | tr '\n' '-')"
    { system new 1 booted; system old 2; } | installed
    answers "$typed" rollback
    ended 1
    said 'Nothing has changed.'
    did ''
    [ ! -e "$root/var/lib/os/hold" ] || problem "updates were put on hold without a yes"
  done
}

rollback_with_one_system() {
  begin only-one-system
  { system newest 0 staged; system new 1 booted; } | installed
  answers '2\nyes' rollback
  ended 1
  said 'Only one system is installed'
  did ''
}

rollback_that_fails() {
  begin a-rollback-that-fails
  { system new 1 booted; system old 2; } | installed
  : > "$stage/says/no-rollback"
  answers '2\nyes' rollback
  ended 1
  said 'This did not work: the next restart starts new'
  [ -e "$root/var/lib/os/hold" ] || problem "updates are not on hold"
}

hold_with_a_reason() {
  begin a-hold
  runs hold the sound broke
  ended 0
  runs hold and the lid
  same "the hold" 'the sound broke
and the lid' "$(cat "$root/var/lib/os/hold")"
  runs hold
  ended 2
}

hold_during_an_update() {
  begin a-hold-during-an-update
  says unit-states 'os-update.service activating'
  runs hold the sound broke
  ended 0
  did 'systemctl stop os-update.service
systemctl reset-failed os-update.service
systemctl start os-health-request.service'
}

release_an_ordinary_hold() {
  begin an-ordinary-release
  echo 'the sound broke' > "$root/var/lib/os/hold"
  runs release < /dev/null
  ended 0
  said 'the sound broke'
  [ ! -e "$root/var/lib/os/hold" ] || problem "updates are still on hold"
  did 'systemctl start --no-block os-update.service
systemctl start os-health-request.service'
  runs release < /dev/null
  ended 0
  said 'Updates are not on hold.'
}

# left_by_a_rollback <scenario> <the newest system, or nothing if GitHub does not answer> <typed> <hold after>
left_by_a_rollback() {
  begin "$1"
  echo "Chose old, built on 2026-12-26, over new, built on 2026-12-27, $(digest new)" > "$root/var/lib/os/hold"
  [ -z "$2" ] || says newest-digest "$(digest "$2")"
  answers "$3" release
  same "the hold" "$4" "$([ -e "$root/var/lib/os/hold" ] && echo held)"
}

release_while_still_broken() {
  left_by_a_rollback release-while-still-broken new no held
  ended 1
  said 'brings it back'
  runs release < /dev/null
  ended 1
  [ -e "$root/var/lib/os/hold" ] || problem "the hold ended without a yes"
  left_by_a_rollback release-while-still-broken-anyway new yes ''
  left_by_a_rollback release-with-no-answer '' no held
  said 'could not be asked'
  left_by_a_rollback release-once-fixed fixed '' ''
  ended 0
  said 'If it was not fixed in the repo, it comes back.'
}

update_now() {
  begin an-update-now
  says update-result success
  runs update
  ended 0
  said 'new is running, and it is the newest.'
  { system newest 0 staged; system new 1 booted; } | installed
  runs update
  said 'newest is ready.'
  says update-result exec-condition
  runs update
  ended 1
  said 'not online'
  says update-result exit-code
  runs update
  ended 1
  said 'The update failed.'
}

update_on_hold() {
  begin an-update-on-hold
  echo 'the sound broke' > "$root/var/lib/os/hold"
  runs update
  ended 1
  said 'the sound broke'
  did ''
}

app=org.example.App

# with_an_app <scenario>: the app's data now, and as it was in snapshot 7. Snapshot 8 does not hold it.
with_an_app() {
  begin "$1"
  live=$root/var/home/nixbld1/.var/app/$app
  saved=$root/var/home/.snapshots/7/snapshot/nixbld1/.var/app/$app
  mkdir -p "$live" "$saved/config" "$root/var/home/.snapshots/8/snapshot/nixbld1"
  echo now > "$live/settings"
  echo before > "$saved/config/settings"
  chown -R nixbld1 "$root/var/home/nixbld1" "$root/var/home/.snapshots/7/snapshot/nixbld1"
  : > "$stage/says/running-apps"
  says numbered-snapshots '{"home":[{"number":0,"date":""},{"number":7,"date":"2026-12-27 10:00:00"},{"number":8,"date":"2026-12-27 11:00:00"}]}'
}

untouched() {
  same "the app's data" 'now' "$(cat "$live/settings")"
  same "what was left behind" '' "$(find "$root/var/home/nixbld1/.var" -path '*before-restore/*')"
}

restore_app_from_a_snapshot() {
  with_an_app a-restored-app
  answers yes restore-app "$app" 7
  ended 0
  same "the app's data" before "$(cat "$live/config/settings")"
  [ ! -e "$live/settings" ] || problem "the old data was mixed with the new"
  same "its owner" nixbld1 "$(stat -c %U "$live/config/settings")"
  same "what the app had before" now "$(cat "$root/var/home/nixbld1/.var/app-before-restore/$app"-*/settings)"
  same "copies left behind" '' "$(find "$root/var/home/nixbld1/.var" -name '.copy.*')"
}

restore_app_that_is_gone() {
  with_an_app an-app-that-is-gone
  rm -r "$root/var/home/nixbld1/.var"
  answers yes restore-app "$app" 7
  ended 0
  same "the app's data" before "$(cat "$live/config/settings")"
  same "the owner of the new directories" nixbld1 "$(stat -c %U "$root/var/home/nixbld1/.var/app")"
}

restore_app_over_a_dead_link() {
  with_an_app a-link-to-nowhere
  rm -r "$live"
  ln -s /nowhere "$live"
  answers yes restore-app "$app" 7
  ended 0
  same "the app's data" before "$(cat "$live/config/settings")"
  same "what the app had before" /nowhere "$(readlink "$root/var/home/nixbld1/.var/app-before-restore/$app"-*)"
}

restore_app_reopened() {
  with_an_app an-app-opened-in-between
  : > "$stage/says/reopened"
  answers yes restore-app "$app" 7
  ended 1
  said "This did not work. What $app had is in $root/var/home/nixbld1/.var/app-before-restore/$app-"
  same "what the app had before" now "$(cat "$root/var/home/nixbld1/.var/app-before-restore/$app"-*/settings)"
}

restore_app_list() {
  with_an_app a-list-of-snapshots
  runs restore-app "$app"
  ended 0
  said '  7  2026-12-27 10:00:00'
  ! grep -qF -e '  8  ' "$stage/out" || problem "it lists a snapshot that does not hold the app"
  untouched
}

restore_app_refused() {
  with_an_app a-running-app
  says running-apps "$app"
  answers yes restore-app "$app" 7
  ended 1
  said 'is running'
  untouched

  with_an_app a-link-to-the-app
  rm -r "$saved"
  ln -s "$live" "$saved"
  answers yes restore-app "$app" 7
  ended 1
  said 'is a link to another place'
  untouched

  with_an_app a-declined-restore
  answers no restore-app "$app" 7
  ended 1
  untouched

  with_an_app a-snapshot-without-the-app
  answers yes restore-app "$app" 8
  ended 1
  untouched

  with_an_app a-copy-that-fails
  : > "$stage/says/no-copy"
  answers yes restore-app "$app" 7
  ended 1
  untouched

  with_an_app a-path-for-a-name
  runs restore-app ../../.ssh 7 < /dev/null
  ended 2
  runs restore-app "$app" ../7 < /dev/null
  ended 2
  untouched
}

generations_listed() {
  begin a-list-of-systems
  { system newest 0 staged; system new 1 booted; system kept 9 pinned; } | installed
  says tags '{"Tags":["base-45","stable","sha256-1.sig","20261209.9-aaaaaaa","20261227.41-ccccccc","20261227.9-bbbbbbb","20261227.41.2-ddddddd"]}'
  runs generations
  ended 0
  same "the list" "On this laptop, in the order of the boot menu:
  newest, built on $(day 0), starts at the next restart
  new, built on $(day 1), running now
  kept, built on $(day 9), pinned
Published, newest first:
  20261227.41.2-ddddddd
  20261227.41-ccccccc
  20261227.9-bbbbbbb
  20261209.9-aaaaaaa" "$(cat "$stage/out")"
}

diff_of_the_next() {
  begin a-diff
  { system newest 0 staged; system new 1 booted; system old 2; } | installed
  runs diff
  did 'rpm-ostree db diff commit-new commit-newest'
  { system new 1 booted; system old 2; } | installed
  runs diff
  did 'rpm-ostree db diff commit-new commit-newest
rpm-ostree db diff commit-old commit-new'
  system new 1 booted | installed
  runs diff
  ended 0
  said 'Only one system is installed'
  silent systems
  runs diff
  ended 1
}

home_of_a_new_system() {
  begin a-new-environment
  runs home needed
  ended 0
  runs home
  ended 0
  did 'systemctl --user is-system-running --wait
applies first'
  runs home needed
  ended 1
  holds_environment second
  runs home needed
  ended 0
}

home_that_fails() {
  begin an-environment-that-fails
  says no-switch ''
  runs home
  ended 1
  runs home needed
  ended 0
}

# The one that was tried stays, although the system holds another. A system with yet another one takes over.
home_from_a_checkout() {
  begin a-checkout
  runs home
  holds_environment tried "$stage/checkout"
  echo private > "$stage/checkout/notes"
  : > "$stage/did"
  runs home "$stage/checkout"
  ended 0
  did 'systemctl --user is-system-running --wait
applies tried'
  runs home needed
  ended 1
  holds_environment second
  runs home needed
  ended 0
  runs home "$stage"
  ended 2
  said 'There is no flake.nix'
}

home_with_no_answer_from_nix() {
  begin nix-that-does-not-answer
  says no-hash ''
  runs home needed
  ended 2
}

home_with_an_empty_stamp() {
  begin an-empty-stamp
  runs home
  : > "$state/home-applied"
  runs home needed
  ended 0
}

two_environments() {
  says environments "2026-12-28 09:00 : id 2 -> /nix/store/b-home-manager-generation$1
2026-12-27 09:00 : id 1 -> /nix/store/a-home-manager-generation$2"
  : > "$stage/did"
}

home_rollback_agreed() {
  begin a-bad-environment
  holds_environment tried "$stage/checkout"
  runs home "$stage/checkout"
  two_environments ' (current)' ''
  answers yes home-rollback
  ended 0
  did 'systemctl start os-health-request.service
systemctl --user stop os-home.service
home-manager switch --rollback'
  same "the hold" 'Went back to an older user environment' "$(cat "$root/var/lib/os/hold")"
  same "the number of environments in the stamp" 1 \
    "$(wc -w < "$state/home-applied")"
  runs home needed
  ended 1
}

home_rollback_declined() {
  begin a-second-thought
  runs home
  two_environments ' (current)' ''
  answers y home-rollback
  ended 1
  did ''
  runs home needed
  ended 1
}

home_rollback_with_none_older() {
  begin the-oldest-environment
  two_environments '' ' (current)'
  answers yes home-rollback
  ended 1
  said 'there is none to go back to'
  did ''
}

online_soon() {
  begin a-network-that-comes
  says connectivity unknown
  says after-a-while full
  runs online
  ended 0
  did 'sleep 3'
  : > "$stage/did"
  runs online
  ended 0
  did ''
}

online_never() {
  begin a-hotel-network
  says connectivity portal
  runs online
  ended 1
  said 'There is no internet.'
  # Fedora's systemd ends the start of a unit after 45 seconds, this wait included, and calls that a failure.
  waited=$(grep -c '^sleep 3$' "$stage/did")
  [ "$waited" -gt 5 ] && [ "$waited" -lt 14 ] || problem "it waited $waited times 3 seconds"
}

home_missing() {
  begin no-environment
  rm -r "$root/usr/share/os/flake"
  runs home needed
  ended 2
}

# tells <the lines of report.json, each after the name of its list> <what the desktop shows>
tells() {
  : > "$stage/did"
  runs report
  ended 0
  same "the report" "$1" "$(jq --raw-output 'to_entries[] | select(.value | type == "array") | .key as $list | .value[] | "\($list): \(.)"' \
    "$state/report.json" | sed "s@$root@@g")"
  same "what the desktop shows" "$2" "$(sed "s@$root@@g" "$stage/did")"
}

# fails <the failures of a new report>
fails() {
  runs report
  same "the failures" "$1" "$(jq --raw-output '.failures[]' "$state/report.json" | sed "s@$root@@g")"
}

# checked <the lists of health.json> [hours ago]
checked() {
  jq --null-input --argjson time "$((now - ${2:-0} * 3600))" "{time: \$time, failures: [], drift: [], notices: []} + $1" \
    > "$root/run/os/health.json"
}

# with_an_account <scenario>: an account that has what the repo declares and nothing else.
with_an_account() {
  begin "$1"
  mkdir -p "$mine/.local/share/os" "$mine/.local/share/flatpak/app/org.gimp.GIMP" "$mine/.local/share/flatpak/overrides" \
    "$mine/.config/sops-nix/secrets"
  echo org.gimp.GIMP > "$mine/.local/share/os/apps"
  echo org.gimp.GIMP > "$mine/.local/share/os/overrides"
  touch "$mine/.local/share/flatpak/overrides/org.gimp.GIMP"
  # As dconf 0.49 and 51 print them.
  echo "[org/gnome/Ptyxis]
profile-uuids=['a', 'b']

[org/gnome/desktop/interface]
color-scheme='prefer-dark'
show-battery-percentage=true" > "$mine/.local/share/os/settings"
  cp "$mine/.local/share/os/settings" "$stage/says/settings"
  # As Nix 2.35 printed it for a profile that Home Manager made.
  says nix-profile '{"elements":{"home-manager-path":{"active":true,"priority":5,"storePaths":["/nix/store/a-home-manager-path"]}},"version":3}'
  printf https://ping.invalid/not-to-be-seen > "$mine/.config/sops-nix/secrets/alert_url"
  says connectivity full
}

# with_a_session: a laptop whose owner has signed in, with the user environment applied and the secrets unlocked.
with_a_session() {
  with_an_account "$1"
  runs home
  checked '{}'
}

# with_locked_secrets <scenario>: secrets that a throwaway key opens. The key is in $key.
with_locked_secrets() {
  begin "$1"
  mkdir -p "$mine" "$root/usr/share/os/flake/secrets"
  key=$(age-keygen 2> /dev/null | grep AGE-SECRET-KEY)
  jq --null-input --arg recipient "$(printf '%s\n' "$key" | age-keygen -y)" '{alert_url: "ENC[]", sops: {age: [{recipient: $recipient}]}}' \
    > "$root/usr/share/os/flake/secrets/thinkpad.json"
}

# talks <script> [<what the terminal must show> <what the owner then types>]... It runs on a terminal of its own.
talks() {
  name=$1
  shift
  mkfifo "$stage/keys"
  : > "$stage/out"
  # A script that waits for more than it is told would wait for ever.
  STAGE=$stage HOME=$mine PATH=$work/bin:$PATH timeout 20 script --quiet --flush --return \
    --command "sh $root/usr/libexec/os/$name" /dev/null < "$stage/keys" > "$stage/out" 2> "$stage/err" &
  run=$!
  exec 7> "$stage/keys"
  while [ $# -gt 0 ]; do
    tries=0
    until grep -qF -e "$1" "$stage/out"; do
      tries=$((tries + 1))
      [ "$tries" -lt 100 ] || {
        problem "the terminal did not show: $1. It showed: $(cat "$stage/out")"
        kill "$run"
        return
      }
      sleep 0.1
    done
    # Nobody reads it if the script has ended too early, which its exit code or its words then show.
    (trap '' PIPE; printf '%b\n' "$2" >&7) 2> /dev/null
    shift 2
  done
  # A question that is not in the list finds the end of the input.
  exec 7>&-
  code=0
  wait "$run" || code=$?
  rm "$stage/keys"
  [ ! -e "$stage/unknown" ] || problem "$name called what no stand-in answers: $(cat "$stage/unknown")"
}

place_keys_on_a_new_laptop() {
  with_locked_secrets a-new-laptop
  # The note as keys.sh writes it, and pasted twice, because nothing shows.
  note="Keep this as 'os secrets key'.\nIts public half starts age1.\n\n$key"
  talks place-keys 'The key: ' "$note\n$note" \
    'type yes: ' yes 'Your name: ' 'Ada "Test" Example' 'address for commits: ' nobody 'not an email address' ada@example.invalid \
    '1. Open' '' '2. Open' ''
  ended 0
  said 'That is the right key.'
  said "The laptop's secrets are unlocked."
  said 'Git is ready.'
  did 'wl-copy --clear
systemctl --user restart sops-nix.service
systemctl --user start os-report-request.service'
  same "the key" "$key" "$(cat "$mine/.config/sops/age/keys.txt")"
  same "its mode and its directory's" "600 700" \
    "$(stat -c %a "$mine/.config/sops/age/keys.txt") $(stat -c %a "$mine/.config/sops/age")"
  ! grep -qF -e "$key" "$stage/out" || problem "the terminal showed the key"
  same "what else holds the key" "$mine/.config/sops/age/keys.txt" "$(grep -rlF -e "$key" "$root")"
  same "the private SSH key's mode" 600 "$(stat -c %a "$mine/.ssh/id_ed25519")"
  same "what is left behind" '' "$(find "$mine/.config" -name '.*.??????')"

  # git itself, with the settings of home/git.nix.
  export HOME="$mine" GIT_CONFIG_GLOBAL="$stage/gitconfig"
  echo "[include]
path = $mine/.config/git/identity
[gpg]
format = ssh
[gpg \"ssh\"]
allowedSignersFile = $mine/.config/git/allowed_signers
[user]
signingKey = $mine/.ssh/id_ed25519.pub" > "$stage/gitconfig"
  git init --quiet "$stage/repo"
  git -C "$stage/repo" commit --quiet --gpg-sign --allow-empty --message test
  same "the commit" 'G Ada "Test" Example ada@example.invalid' "$(git -C "$stage/repo" log --format='%G? %an %ae')"
}

place_keys_again() {
  with_locked_secrets a-laptop-with-its-keys
  mkdir -p "$mine/.config/sops/age" "$mine/.config/git" "$mine/.config/sops-nix/secrets" "$mine/.ssh"
  printf '# a comment\n%s\n' "$key" > "$mine/.config/sops/age/keys.txt"
  for file in .config/git/identity .config/git/allowed_signers .config/sops-nix/secrets/alert_url .ssh/id_ed25519 .ssh/id_ed25519.pub; do
    echo mine > "$mine/$file"
  done
  before=$(find "$mine" -type f -exec sha256sum {} + | sort)
  talks place-keys
  ended 0
  same "the owner's files" "$before" "$(find "$mine" -type f -exec sha256sum {} + | sort)"
  said 'https://github.com/settings/ssh/new'
  said mine
  did 'systemctl --user start os-report-request.service'
}

# with_untrusted_ssh_key <scenario>: all is in place but the list of trusted keys.
with_untrusted_ssh_key() {
  with_locked_secrets "$1"
  mkdir -p "$mine/.config/sops/age" "$mine/.config/git" "$mine/.config/sops-nix/secrets" "$mine/.ssh"
  echo "$key" > "$mine/.config/sops/age/keys.txt"
  echo mine > "$mine/.config/sops-nix/secrets/alert_url"
  git config --file "$mine/.config/git/identity" user.email ada@example.invalid
  ssh-keygen -q -t ed25519 -N '' -C '' -f "$mine/.ssh/id_ed25519"
}

place_keys_with_one_file_missing() {
  with_untrusted_ssh_key a-file-missing
  before=$(find "$mine" -type f -exec sha256sum {} + | sort)
  talks place-keys 'type yes: ' yes
  ended 0
  same "the list of trusted keys" "ada@example.invalid namespaces=\"git\" $(cut -d' ' -f1,2 "$mine/.ssh/id_ed25519.pub")" \
    "$(cat "$mine/.config/git/allowed_signers")"
  rm "$mine/.config/git/allowed_signers"
  same "the owner's other files" "$before" "$(find "$mine" -type f -exec sha256sum {} + | sort)"
}

# As a full disk, a mistyped passphrase or a backup that lacks one file leaves them.
place_keys_after_a_stop() {
  with_untrusted_ssh_key files-cut-short
  half=$(cat "$mine/.ssh/id_ed25519.pub")
  : > "$mine/.ssh/id_ed25519.pub"
  : > "$mine/.config/git/allowed_signers"
  talks place-keys 'type yes: ' yes
  ended 0
  same "the public half" "$half" "$(cat "$mine/.ssh/id_ed25519.pub") "
  trusted="ada@example.invalid namespaces=\"git\" $(echo "$half" | cut -d' ' -f1,2)"
  same "the list of trusted keys" "$trusted" "$(cat "$mine/.config/git/allowed_signers")"

  rm "$mine/.ssh"/*
  talks place-keys 'type yes: ' yes '1. Open' '' '2. Open' ''
  ended 0
  same "the list of trusted keys" "$trusted
ada@example.invalid namespaces=\"git\" $(cut -d' ' -f1,2 "$mine/.ssh/id_ed25519.pub")" "$(cat "$mine/.config/git/allowed_signers")"

  echo 'not a key' > "$mine/.ssh/id_ed25519"
  rm "$mine/.ssh/id_ed25519.pub"
  talks place-keys 'type yes: ' yes
  ended 1
  same "the SSH keys" id_ed25519 "$(ls -A "$mine/.ssh")"
}

place_keys_refused() {
  with_locked_secrets another-key
  talks place-keys 'The key: ' "$(age-keygen 2> /dev/null | grep AGE-SECRET-KEY)"
  ended 1
  said "That key does not open this laptop's secrets"
  same "what the owner has" '' "$(find "$mine" -type f)"
  did ''
  runs place-keys
  ended 1
  said 'without sudo'
}

place_keys_after_a_new_key() {
  with_locked_secrets a-key-that-was-replaced
  mkdir -p "$mine/.config/sops/age" "$mine/.config/sops-nix/secrets"
  echo 'from the key before' > "$mine/.config/sops-nix/secrets/alert_url"
  age-keygen 2> /dev/null > "$mine/.config/sops/age/keys.txt"
  old=$(cat "$mine/.config/sops/age/keys.txt")
  talks place-keys 'The key: ' "$key" 'type yes: ' ''
  ended 0
  said 'No file for git was made.'
  same "the key" "$key" "$(cat "$mine/.config/sops/age/keys.txt")"
  same "the address for alerts" unlocked "$(cat "$mine/.config/sops-nix/secrets/alert_url")"
  same "the key before it" "$old" "$(cat "$mine/.config/sops/age/keys.txt.before-"*)"
  same "the files for git" '' "$(find "$mine/.ssh" "$mine/.config/git" 2> /dev/null)"
}

report_healthy() {
  with_a_session nothing-to-tell
  tells '' ''
}

report_failures() {
  with_a_session something-wrong
  checked '{failures: ["a", "b", "c"]}'
  says user-failed-units '[{"unit":"x.service"}]'
  wrong='failures: a
failures: b
failures: c
failures: x.service has failed. Its log: journalctl --user --unit x.service'
  shown='notify-send --urgency critical Something is wrong with this laptop a
b
c
x.service has failed. Its log: journalctl --user --unit x.service
Everything: /usr/libexec/os/status'
  tells "$wrong" "$shown"
  tells "$wrong" ''
  touch -d "@$((now - 21 * 3600))" "$state/told/failures"
  tells "$wrong" "$shown"
  checked '{}'
  says user-failed-units '[]'
  tells '' ''
  checked '{failures: ["a", "b", "c"]}'
  says user-failed-units '[{"unit":"x.service"}]'
  tells "$wrong" "$shown"
}

report_failure_that_gnome_cleared() {
  with_a_session a-new-session
  mkdir "$state/failed"
  touch "$state/failed/x.service"
  says state-of-x.service activating
  tells '' ''
  says state-of-x.service inactive
  runs report
  same "the failures" "x.service has failed. Its log: journalctl --user --unit x.service" \
    "$(jq --raw-output '.failures[]' "$state/report.json")"
  says user-failed-units '[{"unit":"x.service"}]'
  runs report
  same "the number of failures" 1 "$(jq '.failures | length' "$state/report.json")"
}

# Its unit is skipped from then on, so it never succeeds.
report_environment_that_failed() {
  with_a_session an-environment-that-failed
  says state-of-os-home.service inactive
  mkdir "$state/failed"
  touch "$state/failed/os-home.service"
  tells '' ''
  holds_environment second
  touch "$state/failed/os-home.service"
  fails "os-home.service has failed. Its log: journalctl --user --unit os-home.service"
  echo why > "$root/var/lib/os/hold"
  tells '' ''
}

report_drift_once() {
  with_a_session something-unknown
  checked '{drift: ["one"]}'
  tells 'drift: one' 'notify-send Something on this laptop is not in the repo one
Everything: /usr/libexec/os/status'
  touch -d "@$(days_ago 40)" "$state/told/drift"
  tells 'drift: one' ''
  checked '{drift: ["one", "two"]}'
  tells 'drift: one
drift: two' 'notify-send Something on this laptop is not in the repo one
two
Everything: /usr/libexec/os/status'
}

report_update_once() {
  with_a_session an-update-to-tell
  checked '{notices: ["new is ready. It starts at the next restart", "Firmware is waiting: x"]}'
  told='notices: new is ready. It starts at the next restart
notices: Firmware is waiting: x'
  tells "$told" 'notify-send An update is ready It starts at the next restart, whenever that suits you.'
  tells "$told" ''
}

report_unreadable() {
  with_a_session nothing-to-report-from
  rm -r "$root/run/os/health.json" "$root/usr/share/os/flake"
  silent user-failed-units
  up 1200
  runs report
  ended 0
  same "the report" "The host has not been checked since the laptop started
The user environment of this system could not be read
The list of the session's failed units could not be read" \
    "$(jq --raw-output '.failures[]' "$state/report.json")"
  echo 'not a report' > "$root/run/os/health.json"
  runs report
  same "the first failure" "The last check of the host could not be read" \
    "$(jq --raw-output '.failures[0]' "$state/report.json")"
}

report_soon_after_the_start() {
  with_a_session just-started
  rm "$root/run/os/health.json"
  up 1199
  tells '' ''
}

report_old_check() {
  with_a_session an-old-check
  checked '{}' 37
  runs report
  same "the failures" "The host was last checked on $(date --date "@$((now - 37 * 3600))" +%F)" \
    "$(jq --raw-output '.failures[]' "$state/report.json")"
}

report_environment_waiting() {
  with_a_session an-environment-waiting
  holds_environment second
  tells '' ''
  waiting=$state/home-waiting
  touch -d "@$((now - 86000))" "$waiting"
  tells '' ''
  touch -d "@$((now - 86400))" "$waiting"
  runs report
  same "the failures" "This system's user environment has been waiting to be applied for over a day" \
    "$(jq --raw-output '.failures[]' "$state/report.json")"
  echo why > "$root/var/lib/os/hold"
  tells '' ''
  rm "$root/var/lib/os/hold"
  tells '' ''
  touch -d "@$((now - 86400))" "$waiting"
  runs home
  tells '' ''
  [ ! -e "$waiting" ] || problem "an environment that was applied still counts as waiting"
}

report_old_apps() {
  with_a_session apps-that-stand-still
  tells '' ''
  touch -d "@$(days_ago 5)" "$state/apps-updated"
  tells '' ''
  touch -d "@$(days_ago 6)" "$state/apps-updated"
  runs report
  same "the failures" "The apps have not been updated for 6 days" \
    "$(jq --raw-output '.failures[]' "$state/report.json")"
}

report_from_a_checkout() {
  with_a_session tried-out
  holds_environment tried "$stage/checkout"
  runs home "$stage/checkout"
  tells 'notices: The user environment was applied from a checkout of the repo' ''
  touch -d "@$((now - 86401))" "$state/home-applied"
  tells 'drift: The user environment was applied from a checkout of the repo, over a day ago' \
    'notify-send Something on this laptop is not in the repo The user environment was applied from a checkout of the repo, over a day ago
Everything: /usr/libexec/os/status'
}

# With no desktop to show it, the failure was not told, and the next report tries again.
report_without_a_desktop() {
  with_a_session nowhere-to-show-it
  checked '{failures: ["a"]}'
  says no-desktop ''
  runs report
  ended 1
  silent no-desktop
  tells 'failures: a' 'notify-send --urgency critical Something is wrong with this laptop a
Everything: /usr/libexec/os/status'
}

user_drift_none() {
  with_an_account nothing-of-my-own
  echo "
[org/gnome/desktop/app-folders/folders/Utilities]
name='X-GNOME-Utilities.directory'
translate=true

[org/gnome/desktop/notifications/application/org-gimp-gimp]
application-id='org.gimp.GIMP.desktop'

[org/gnome/nautilus/window-state]
initial-size=(890, 550)

[org/gnome/shell]
welcome-dialog-last-shown-version='51.1'

[org/gnome/evolution-data-server]
migrated=true" >> "$stage/says/settings"
  runs user-drift
  ended 0
  same "the drift" '' "$(cat "$stage/out" "$stage/err")"
}

user_drift_every_kind() {
  with_an_account things-of-my-own
  mkdir "$mine/.local/share/flatpak/app/org.example.App"
  touch "$mine/.local/share/flatpak/overrides/org.gimp.GIMP.Plugin"
  says nix-profile '{"elements":{"hello":{"active":true},"home-manager-path":{"active":true}},"version":3}'
  says settings "[org/gnome/Ptyxis]
profile-uuids=['a', 'b', 'c']
restore-session=false

[org/gnome/desktop/interface]
clock-format='a=b'
color-scheme='default'

[org/gnome/mutter]
experimental-features=['x', 'y']

[org/gnome/shell]
favorite-apps=@as []"
  runs user-drift
  ended 0
  same "the drift" "Flatpak app org.example.App
Flatpak permissions of org.gimp.GIMP.Plugin
Nix package hello
setting /org/gnome/Ptyxis/profile-uuids is ['a', 'b', 'c']
setting /org/gnome/desktop/interface/clock-format is 'a=b'
setting /org/gnome/desktop/interface/color-scheme is 'default'
setting /org/gnome/desktop/interface/show-battery-percentage was reset
setting /org/gnome/mutter/experimental-features is ['x', 'y']
setting /org/gnome/shell/favorite-apps is @as []" "$(cat "$stage/out" "$stage/err")"
}

user_drift_unreadable() {
  with_an_account nothing-of-mine-readable
  silent nix-profile
  silent settings
  rm "$mine/.local/share/os/apps" "$mine/.local/share/os/overrides"
  runs user-drift
  ended 1
  same "what it says" "could not be read: the Flatpak apps
could not be read: the Flatpak permissions
could not be read: the Nix packages
could not be read: the desktop's settings" "$(cat "$stage/out" "$stage/err")"
}

user_drift_without_a_list() {
  with_an_account no-list-of-my-known-drift
  : > "$root/usr/share/os/known-user-drift"
  mkdir "$mine/.local/share/flatpak/app/org.example.App"
  runs user-drift
  ended 1
  same "what it says" "Flatpak app org.example.App
could not be read: the list of known drift" "$(cat "$stage/out" "$stage/err")"
}

report_my_own_drift() {
  with_a_session something-of-my-own
  mkdir "$mine/.local/share/flatpak/app/org.example.App"
  tells 'drift: Flatpak app org.example.App' 'notify-send Something on this laptop is not in the repo Flatpak app org.example.App
Everything: /usr/libexec/os/status'
  silent nix-profile
  fails "Not everything in your account that the repo should know about could be read. To see why: /usr/libexec/os/user-drift"
}

report_no_key() {
  with_a_session no-key-yet
  rm "$mine/.config/sops-nix/secrets/alert_url"
  fails "The secrets key is not on this laptop yet, so no alert leaves it. To place the key: /usr/libexec/os/place-keys"
  mkdir -p "$mine/.config/sops/age"
  touch "$mine/.config/sops/age/keys.txt"
  fails "The secrets are locked, so no alert leaves this laptop. Their log: journalctl --user --boot --unit sops-nix.service"
  same "the calls" '' "$(cat "$stage/calls")"
  # The first user environment is what brings the unit that unlocks them.
  rm "$state/home-applied"
  tells '' ''
}

# calls <the calls since the last time it was asked, each with its address and what it says>
calls() {
  runs report
  same "the calls" "$1" "$(cat "$stage/calls")"
  : > "$stage/calls"
}

report_calls_healthchecks() {
  with_a_session someone-to-call
  well='https://ping.invalid/not-to-be-seen failures: 0, drift: 0'
  calls "$well"
  calls ''
  touch -d "@$((now - 18000))" "$state/called"
  calls "$well"
  checked '{failures: ["a unit named after the owner", "b"], drift: ["c"]}'
  calls 'https://ping.invalid/not-to-be-seen/fail failures: 2, drift: 1'
  calls ''
  checked '{}'
  calls "$well"
  ! grep -rqF not-to-be-seen "$stage/out" "$stage/err" "$stage/did" "$state" || problem "the address for alerts was written down"
}

report_call_unanswered() {
  with_a_session nobody-answers
  says no-answer ''
  tells '' ''
  touch -d "@$(days_ago 1)" "$state/called"
  tells 'failures: No call has reached Healthchecks for over a day, though there is internet' \
    'notify-send --urgency critical Something is wrong with this laptop No call has reached Healthchecks for over a day, though there is internet
Everything: /usr/libexec/os/status'
  silent no-answer
  : > "$stage/calls"
  calls 'https://ping.invalid/not-to-be-seen failures: 0, drift: 0'
}

report_call_to_no_check() {
  with_a_session a-check-that-was-deleted
  says no-check ''
  tells '' ''
  touch -d "@$(days_ago 1)" "$state/called"
  fails "No call has reached Healthchecks for over a day, though there is internet"
}

report_call_before_the_first_check() {
  with_a_session a-restart-with-a-failure
  checked '{failures: ["a"]}'
  calls 'https://ping.invalid/not-to-be-seen/fail failures: 1, drift: 0'
  mv "$root/run/os/health.json" "$stage/health"
  up 45
  calls ''
  mv "$stage/health" "$root/run/os/health.json"
  calls ''
}

report_failure_of_a_unit_that_is_gone() {
  with_a_session a-unit-that-is-gone
  mkdir "$state/failed"
  touch "$state/failed/x.service"
  tells '' ''
  same "the records" '' "$(ls "$state/failed")"
}

report_call_without_a_network() {
  with_a_session just-woken-up
  says no-answer ''
  says connectivity none
  runs report
  touch -d "@$(days_ago 1)" "$state/called"
  fails ''
  same "the calls" '' "$(cat "$stage/calls")"
  silent no-answer
  says after-a-while full
  calls 'https://ping.invalid/not-to-be-seen failures: 0, drift: 0'
}

# What home/reaper.nix makes, in small, and a home directory in which REAPER has never been started.
with_reaper() {
  begin "$1"
  : > "$stage/says/running-apps"
  settings=$mine/.var/app/fm.reaper.Reaper/config/REAPER
  mkdir -p "$stage/declared/home/Music/REAPER/Backups" "$stage/declared/merge" \
    "$stage/declared/home/.var/app/fm.reaper.Reaper/config/REAPER/ColorThemes"
  echo theme > "$stage/declared/home/.var/app/fm.reaper.Reaper/config/REAPER/ColorThemes/A theme.zip"
  echo '[REAPER]
recfile_wildcards=100%s & more
zoommode=0' > "$stage/declared/merge/reaper.ini"
  echo '[MM_CTX_ARRANGE]
mm_0=2 m

[MM_CTX_RULER]
mm_0=10 m
mm_2=1 m' > "$stage/declared/merge/reaper-mouse.ini"
  echo 'KEY 255 248 989 0
KEY 255 252 988 0
KEY 255 248 40432 32060' > "$stage/declared/merge/reaper-kb.ini"
}

reaper_never_started() {
  with_reaper reaper-never-started
  runs reaper "$stage/declared"
  ended 0
  same "its settings" "$(cat "$stage/declared/merge/reaper.ini")" "$(grep . "$settings/reaper.ini")"
  same "its mouse" "$(grep . "$stage/declared/merge/reaper-mouse.ini")" "$(grep . "$settings/reaper-mouse.ini")"
  same "its keys" "$(cat "$stage/declared/merge/reaper-kb.ini")" "$(cat "$settings/reaper-kb.ini")"
  same "its theme" "theme 644" "$(cat "$settings/ColorThemes/A theme.zip") $(stat --format %a "$settings/ColorThemes/A theme.zip")"
  [ -d "$mine/Music/REAPER/Backups" ] || problem "the empty directory was not made"
}

# As REAPER 7.86 writes them: sorted, without comments, and with an empty line after each section.
reaper_with_settings() {
  with_reaper reaper-with-settings
  mkdir -p "$settings"
  echo '[audioconfig]
zoommode=7

[reaper]
ZoomMode=3
lastproject=/var/home/aaron/Music/song = one.rpp
projmasternch=2

[Recent]
recent01=/var/home/aaron/Music/café.rpp
' > "$settings/reaper.ini"
  echo '[MM_CTX_RULER]
mm_0=1 m
mm_4=9 m
' > "$settings/reaper-mouse.ini"
  echo 'KEY 255 248 990 0		 # Main : Mousewheel : OVERRIDE DEFAULT
KEY 255 6396 988 0
KEY 255 248 40000 32061
KEY 1 252 40001 0
SCR 4 0 RSabc "Custom: a.lua" a.lua' > "$settings/reaper-kb.ini"
  chmod 600 "$settings/reaper.ini"
  echo "a licence" > "$settings/reaper-license.rk"
  runs reaper "$stage/declared"
  ended 0
  same "its settings" '[audioconfig]
zoommode=7
[reaper]
recfile_wildcards=100%s & more
zoommode=0
lastproject=/var/home/aaron/Music/song = one.rpp
projmasternch=2
[Recent]
recent01=/var/home/aaron/Music/café.rpp' "$(grep . "$settings/reaper.ini")"
  same "the mode of its settings" 600 "$(stat --format %a "$settings/reaper.ini")"
  same "its mouse" '[MM_CTX_RULER]
mm_0=10 m
mm_2=1 m
mm_4=9 m
[MM_CTX_ARRANGE]
mm_0=2 m' "$(grep . "$settings/reaper-mouse.ini")"
  same "its keys" 'KEY 255 6396 988 0
KEY 255 248 40000 32061
KEY 1 252 40001 0
SCR 4 0 RSabc "Custom: a.lua" a.lua
KEY 255 248 989 0
KEY 255 248 40432 32060' "$(cat "$settings/reaper-kb.ini")"
  same "its licence" "a licence" "$(cat "$settings/reaper-license.rk")"

  cp -R "$settings" "$stage/before"
  runs reaper "$stage/declared"
  ended 0
  same "what a second run changed" "" "$(for file in "$stage/before"/*.*; do
    [ "$(cat "$file")" = "$(cat "$settings/${file##*/}")" ] || echo "$file"
  done)"
}

reaper_open() {
  with_reaper reaper-that-is-open
  mkdir -p "$settings"
  says running-apps 'org.gimp.GIMP
fm.reaper.Reaper'
  runs reaper "$stage/declared"
  ended 0
  did 'sleep 60
sleep 60'
  same "its settings" "$(cat "$stage/declared/merge/reaper.ini")" "$(grep . "$settings/reaper.ini")"

  silent running-apps
  echo '[REAPER]
zoommode=1' > "$settings/reaper.ini"
  runs reaper "$stage/declared"
  ended 1
  grep -qxF zoommode=1 "$settings/reaper.ini" || problem "it changed the settings of a REAPER that may be open"
}

# A newer theme arrives, unless something else has put its own in that place.
reaper_with_other_files() {
  with_reaper files-of-reaper
  theme=$settings/ColorThemes/'A theme.zip'
  runs reaper "$stage/declared"
  echo newer > "$stage/declared/home/${theme#"$mine/"}"
  echo mine > "$settings/ColorThemes/Mine.zip"
  runs reaper "$stage/declared"
  same "its theme" newer "$(cat "$theme")"
  same "the owner's theme" mine "$(cat "$settings/ColorThemes/Mine.zip")"
  echo changed > "$theme"
  runs reaper "$stage/declared"
  ended 0
  said "Left as it is, because something else has changed it: $theme"
  runs reaper "$stage/declared"
  same "its theme" changed "$(cat "$theme")"
  rm "$theme"
  runs reaper "$stage/declared"
  same "its theme" newer "$(cat "$theme")"
}

# restore-app brings back the files as well, in the versions they had then.
reaper_restored_from_a_snapshot() {
  with_reaper reaper-from-a-snapshot
  theme=$settings/ColorThemes/'A theme.zip'
  runs reaper "$stage/declared"
  echo newer > "$stage/declared/home/${theme#"$mine/"}"
  runs reaper "$stage/declared"
  echo theme > "$theme"
  runs reaper "$stage/declared"
  ended 0
  same "its theme" newer "$(cat "$theme")"
}

# The files in the Nix store are read-only, and so is a copy that was stopped before it was made writable. Root could
# write into it all the same, so this runs as the owner. An empty file is what a power cut can leave.
reaper_stopped_half_way() {
  with_reaper reaper-stopped-half-way
  theme=$settings/ColorThemes/'A theme.zip'
  mkdir -p "${theme%/*}"
  : > "$theme"
  echo the > "$theme.new"
  cp "$theme.new" "$settings/reaper.ini.new"
  chmod 444 "$theme.new" "$settings/reaper.ini.new"
  echo '[REAPER]' > "$settings/reaper.ini"
  before=$(stat --format %i "$settings/reaper.ini")
  chmod 711 "$work" "$work/stages"
  chown -R nixbld1 "$stage"
  code=0
  STAGE=$stage HOME=$mine PATH=$work/bin:$PATH setpriv --reuid nixbld1 --clear-groups \
    sh "$root/usr/libexec/os/reaper" "$stage/declared" > "$stage/out" 2> "$stage/err" || code=$?
  ended 0
  same "its theme" "theme 644" "$(cat "$theme") $(stat --format %a "$theme")"
  same "its settings" "$(cat "$stage/declared/merge/reaper.ini")" "$(grep . "$settings/reaper.ini")"
  [ "$before" != "$(stat --format %i "$settings/reaper.ini")" ] || problem "the settings were not replaced in one step"
}

status_of_the_host() {
  begin a-report
  echo "{\"time\": $now, \"failures\": [\"a.service has failed\"], \"drift\": [], \"notices\": [\"one\", \"two\"]}" \
    > "$root/run/os/health.json"
  runs status
  ended 0
  same "the report" "Checked $(date --date "@$now" '+%Y-%m-%d %H:%M')
failures: 1
  a.service has failed
drift: 0
notices: 2
  one
  two" "$(cat "$stage/out")"

  # The owner's report from before the last start is older than the check of the host.
  mkdir -p "$state"
  echo "{\"time\": $now, \"failures\": [\"mine\"]}" > "$state/report.json"
  runs status
  said '  mine'
  touch -d "@$(days_ago 1)" "$state/report.json"
  runs status
  said '  a.service has failed'

  begin no-report-yet
  runs status
  ended 1
  said 'No check of the host has ended since the last start.'
}

# written <file> <its lines>
written() {
  mkdir -p "${1%/*}"
  printf '%s\n' "$2" > "$1"
}

# As VS Code leaves its file, with what the owner may write into it by hand.
merge_json_into_the_settings_of_an_app() {
  begin settings-by-hand
  file=$mine/.var/app/com.visualstudio.code/config/Code/User/settings.json
  declared=$stage/declared.json
  echo '{"terminal.integrated.defaultProfile.linux": "zsh", "terminal.integrated.profiles.linux": {"zsh": {"path": "/app/bin/host-spawn", "args": ["zsh"]}}}' \
    > "$declared"
  by_hand='{
    // Mine, and https://example.org has the reason
    "editor.fontSize": 13,
    "terminal.integrated.defaultProfile.linux": "bash",
    "terminal.integrated.profiles.linux": {
        "bash": { "path": "bash", "icon": "terminal-bash" }, /* "fish": {}, */
        "zsh": { "path": "zsh", "overrideName": true },
    },
    "http.proxy": "http://proxy.example.org:8080", // not at home
    "files.exclude": { "**/*.tmp": true, "a \"quoted, }\" // name": false },
    "[markdown]": { "editor.rulers": [ 80, 120, ], },
}'
  written "$file" "$by_hand"
  chmod 644 "$file"
  before=$(stat --format %i "$file")
  runs merge-json "$declared" "$file"
  ended 0
  same "the file from before" "$before" "$(stat --format %i "$file".before-*)"
  same "the settings" '{"editor.fontSize":13,"terminal.integrated.defaultProfile.linux":"zsh","terminal.integrated.profiles.linux":{"bash":{"path":"bash","icon":"terminal-bash"},"zsh":{"path":"/app/bin/host-spawn","overrideName":true,"args":["zsh"]}},"http.proxy":"http://proxy.example.org:8080","files.exclude":{"**/*.tmp":true,"a \"quoted, }\" // name":false},"[markdown]":{"editor.rulers":[80,120]}}' \
    "$(jq --compact-output . "$file")"
  same "the settings from before" "$by_hand" "$(cat "$file".before-*)"

  begin settings-with-a-comment
  file=$root/settings.json
  echo '{"a": {"b": 1}}' > "$stage/declared.json"
  by_hand='{ "a": { "b": 1, "c": 2 }, // stays
}'
  written "$file" "$by_hand"
  runs merge-json "$stage/declared.json" "$file"
  ended 0
  same "the settings" "$by_hand" "$(cat "$file")"
  same "the files" settings.json "$(cd "$root" && echo settings.json*)"

  begin settings-cut-short
  file=$root/settings.json
  echo '{"a": 1}' > "$stage/declared.json"
  written "$file" '{ "b": 2, "c": '
  runs merge-json "$stage/declared.json" "$file"
  ended 1
  said "settings.json could not be read as JSON. Nothing in it was changed."
  same "the settings" '{ "b": 2, "c": ' "$(cat "$file")"
  same "the files" settings.json "$(cd "$root" && echo settings.json*)"

  begin no-settings-yet
  file=$root/new/settings.json
  echo '{"a": 1}' > "$stage/declared.json"
  runs merge-json "$stage/declared.json" "$file"
  ended 0
  same "the settings" '{"a":1}' "$(jq --compact-output . "$file")"
  : > "$file"
  runs merge-json "$stage/declared.json" "$file"
  ended 0
  same "the settings after an empty file" '{"a":1}' "$(jq --compact-output . "$file")"
  same "the files" settings.json "$(cd "$root/new" && echo settings.json*)"
}

bookmark_in_the_sidebar() {
  begin a-list-of-bookmarks
  list=$mine/.config/gtk-3.0/bookmarks
  mkdir -p "${list%/*}"
  printf 'file://%s/git-old\nsftp://example.org/srv Server' "$mine" > "$list"
  runs bookmark "$mine/git"
  ended 0
  same "the bookmarks" "file://$mine/git-old
sftp://example.org/srv Server
file://$mine/git git" "$(cat "$list")"
  [ -d "$mine/git" ] || problem "there is no folder"

  begin a-renamed-bookmark
  list=$mine/.config/gtk-3.0/bookmarks
  written "$list" "file://$mine/git Code"
  runs bookmark "$mine/git"
  ended 0
  same "the bookmarks" "file://$mine/git Code" "$(cat "$list")"

  begin no-bookmarks
  runs bookmark "$mine/git"
  ended 0
  same "the bookmarks" "file://$mine/git git" "$(cat "$mine/.config/gtk-3.0/bookmarks")"
}

vscode_extensions_that_are_missing() {
  begin an-extension-missing
  says vscode-extensions 'Ms-Python.python
vendor.other-long'
  runs vscode-extensions ms-python.python vendor.other anthropic.claude-code
  ended 0
  did 'flatpak run com.visualstudio.code --install-extension vendor.other
flatpak run com.visualstudio.code --install-extension anthropic.claude-code'

  begin an-extension-withdrawn
  : > "$stage/says/vscode-extensions"
  says not-installable vendor.gone
  runs vscode-extensions vendor.gone anthropic.claude-code
  ended 1
  did 'flatpak run com.visualstudio.code --install-extension vendor.gone
flatpak run com.visualstudio.code --install-extension anthropic.claude-code'

  begin no-vscode
  runs vscode-extensions anthropic.claude-code
  ended 1
  did ''
}

# A scenario is a function whose name starts with the name of the script it runs.
names=${broken:-$(ls "/src/$scripts")}
sed -nE "s/^($(printf '%s\n' "$names" | tr - _ | paste -s -d '|' -))_([A-Za-z0-9_]+)\(\) \{\$/\1_\2/p" "$0" \
  > "$work/scenarios"
# A broken tree is named after the laptop that must show the fault, and only the scenario that has it can.
if [ -n "$broken" ]; then
  laptop=$(basename "$PWD")
  laptop=${laptop%%.*}
  while IFS= read -r line; do
    case $line in
      [a-z]*'() {') name=${line%%(*} ;;
      ' '*" $laptop" | ' '*" $laptop "* | ' '*" \"$laptop-"*) echo "$name" ;;
    esac
  done < "$0" > "$work/with-the-laptop"
  grep -xF -f "$work/with-the-laptop" "$work/scenarios" > "$work/chosen"
  mv "$work/chosen" "$work/scenarios"
fi
[ -s "$work/scenarios" ] || {
  echo "no scenario runs $broken on a laptop of that name"
  exit 1
}
while IFS= read -r scenario; do
  { ("$scenario") < /dev/null 2>&1 || echo "$scenario stopped before its end"; } >> "$work/problems" &
done < "$work/scenarios"
wait

[ -s "$work/problems" ] || exit 0
cat "$work/problems"
exit 1
