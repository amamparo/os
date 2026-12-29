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
  nix --extra-experimental-features 'nix-command flakes' shell --inputs-from "path:$work/flake" nixpkgs#jq nixpkgs#gnused \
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
  'nmcli networking connectivity') says connectivity ;;
  'sleep 3')
    did "$@"
    [ ! -e "$STAGE/says/after-a-while" ] || mv "$STAGE/says/after-a-while" "$STAGE/says/connectivity"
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
  ausearch journalctl skopeo getent runuser nix home-manager nmcli sleep sudo notify-send cp mv find; do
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
  mkdir -p "$flake/home"
  touch "$flake/flake.nix" "$flake/flake.lock"
  echo "$1" > "$flake/home/default.nix"
}

# begin <scenario>: a healthy laptop of its own, with the scripts under test pointed at its files.
begin() {
  scenario=$1
  stage=$work/stages/$1
  root=$stage/root
  state=$root/var/home/nixbld1/.local/state/os
  mkdir -p "$stage/says" "$root/etc/dnf/repos.override.d" "$root/run/os" "$root/var/lib/os" "$root/var/home" "$root/var/usrlocal/bin" "$root/var/opt" \
    "$root/usr/lib" "$root/proc" "$root/usr/libexec/os" "$root/usr/share/os"
  cp /src/rootfs/usr/share/os/* "$root/usr/share/os/"
  for script in "$work/scripts"/*; do
    sed -E "s@/(etc/(fstab|dnf)|ostree/deploy|run/os|run/user|var/(lib/os|lib/flatpak|home|usrlocal|opt|roothome)|usr/(share|libexec)/os|usr/lib/os-release|proc/(cmdline|uptime))@$root&@g" \
      "$script" > "$root/usr/libexec/os/${script##*/}"
    chmod +x "$root/usr/libexec/os/${script##*/}"
  done
  : > "$stage/did"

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

# checked <the lists of health.json> [hours ago]
checked() {
  jq --null-input --argjson time "$((now - ${2:-0} * 3600))" "{time: \$time, failures: [], drift: [], notices: []} + $1" \
    > "$root/run/os/health.json"
}

# with_a_session: a laptop whose owner has signed in, with the user environment applied.
with_a_session() {
  begin "$1"
  runs home
  checked '{}'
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
The list of the session's failed units could not be read
The user environment of this system could not be read" \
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
