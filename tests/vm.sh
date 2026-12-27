#!/bin/sh
# Run as root on a disk-installed, booted copy of the image: inside the test VM, or on the laptop.
# Usage: vm.sh <nixpkgs revision> [installer]. Every check runs, so one CI run shows every failure.
# With "installer", the VM was installed by the USB installer, and what only that leaves is checked too.
# Usage: vm.sh laptop. The owner runs it with sudo on the laptop the stick installed. It checks what the
# installer's VM is checked for, as the owner's own account, and it adds, stops and installs nothing.
set -u

report=/run/os-laptop-check.txt
mode=vm
account=probe
failed=0

fail() {
  echo "FAIL $1"
  failed=1
}

expect() {
  what=$1
  shift
  if "$@" > /dev/null 2>&1; then echo "ok   $what"; else fail "$what"; fi
}

expect_output() {
  what=$1
  wanted=$2
  shift 2
  if [ "$("$@" 2> /dev/null)" = "$wanted" ]; then echo "ok   $what"; else fail "$what"; fi
}

# What the command said comes after its verdict, where the laptop's screen shows it if the check failed.
expect_as_user() {
  if output=$(runuser --login "$account" --command "$2" 2>&1); then echo "ok   $1"; else fail "$1"; fi
  printf '%s\n' "$output"
}

# mcelog gives up on a modern AMD processor. Fedora's unit skips it there only while the AMD
# error module is loaded, which a VM never does. GitHub's runners can be AMD; the laptop is Intel.
boot() {
  state=$(timeout 600 systemctl is-system-running --wait)
  failures=$(systemctl --failed --no-legend --plain | cut -d' ' -f1)
  if [ "$state $failures" = "running " ] ||
    { [ "$state $failures" = "degraded mcelog.service" ] && grep -q AuthenticAMD /proc/cpuinfo; }; then
    echo "ok   no unit failed during boot${failures:+, apart from $failures on an AMD processor}"
    return
  fi
  fail "the boot ended as '$state'"
  systemctl --failed --no-pager
  for unit in $failures; do
    journalctl --boot --no-pager --lines 30 --unit "$unit"
  done
}

updates() {
  expect_output "the update timer is enabled" enabled systemctl is-enabled os-update.timer
  expect_output "the update timer is waiting" active systemctl is-active os-update.timer
  expect_output "the stock timer that reboots is disabled" disabled systemctl is-enabled bootc-fetch-apply-updates.timer
  # An update run that came due mid-test would change what the later checks look at.
  [ "$mode" = laptop ] || systemctl stop os-update.timer
}

nix_as_a_user() {
  expect "/nix is /var/nix" sh -c 'findmnt --noheadings --output SOURCE /nix | grep -q "/var/nix\]"'
  expect_output "the Nix daemon is running" active systemctl is-active nix-daemon.service

  [ "$mode" = laptop ] || useradd --create-home "$account"
  # Nix builds without its sandbox when it cannot make one. Only inside the sandbox is there no /usr.
  # The time makes every run a build of its own: Nix does not build again what it has already built.
  cat > /tmp/probe.nix << EOF
derivation {
  name = "os-probe";
  system = builtins.currentSystem;
  builder = "/bin/sh";
  args = [ "-c" "[ ! -e /usr ] && echo built at $(date +%s) > \$out" ];
}
EOF
  chmod 644 /tmp/probe.nix
  expect_as_user "a user's first Nix command builds in the sandbox" \
    "nix build --no-link --file /tmp/probe.nix"
  expect_as_user "a user fetches a package from the cache and runs it" \
    "nix run github:NixOS/nixpkgs/$1#hello"
  ls -Zd /var/nix /nix /nix/store /nix/var/nix/daemon-socket
}

refuses() {
  if output=$(skopeo copy "docker://ghcr.io/amamparo/os:$1" dir:/var/tmp/refused 2>&1); then
    fail "the installed system refuses $1"
  elif printf '%s\n' "$output" | grep -qF -e "$2"; then
    echo "ok   the installed system refuses $1"
  else
    fail "the installed system refuses $1 for the expected reason"
    printf '%s\n' "$output"
  fi
  rm -rf /var/tmp/refused
}

# In a VM, run before any account is added: GNOME offers its first-boot setup only while there is none.
# On the laptop the owner has been through that setup, which made the account and saved the Wi-Fi network.
installed_by_the_stick() {
  expect "Secure Boot is on" sh -c 'mokutil --sb-state | grep -qx "SecureBoot enabled"'
  expect_output "the hostname is thinkpad" thinkpad hostname
  expect "the disk is unlocked from LUKS2" sh -c \
    'cryptsetup status "$(findmnt --noheadings --nofsroot --output SOURCE /sysroot)" | grep -q "type: *LUKS2"'
  expect "the kernel is told which disk to unlock" grep -q 'rd\.luks\.uuid=' /proc/cmdline
  for subvolume in /sysroot:root /var:var /var/home:home; do
    expect_output "${subvolume%:*} is the btrfs subvolume ${subvolume#*:}" "btrfs /${subvolume#*:}" \
      findmnt --noheadings --raw --output FSTYPE,FSROOT "${subvolume%:*}"
  done
  expect_output "fstab has no line for /, which the composefs root cannot be remounted with" "" \
    findmnt --fstab --noheadings --mountpoint /
  expect_output "the system follows the signed image, and enforces its signature" \
    "ghcr.io/amamparo/os:stable registry containerPolicy" \
    sh -c 'bootc status --json | jq -r ".status.booted.image.image | [.image, .transport, .signature] | join(\" \")"'
  expect "the installer's own policy file stayed behind" test ! -e /etc/containers/policy.json
  expect "the image's policy accepts the next update" bootc upgrade --check
  refuses test-unsigned 'A signature was required, but no signature exists'
  refuses test-foreign-key 'cryptographic signature verification failed'
  expect "the installer left no ostree remote" sh -c 'remotes=$(ostree remote list) && [ -z "$remotes" ]'
  [ "$mode" = laptop ] || expect "the installer's Wi-Fi profile, which holds the password, stayed behind" \
    sh -c '! grep -rqs -e type=wifi /etc/NetworkManager/system-connections'
  expect "root has no password" sh -c 'getent shadow root | cut -d: -f2 | grep -q "^[!*]"'
  expect_output "the system boots to the graphical login" graphical.target systemctl get-default
  [ "$mode" = laptop ] || expect "GNOME's first-boot setup is waiting for the owner" \
    timeout 300 sh -c 'until pgrep -f "^/usr/libexec/gnome-initial-setup( |\$)" > /dev/null; do sleep 5; done'
  cat /etc/fstab /proc/cmdline
  findmnt /var/home
  btrfs subvolume list /sysroot
  ostree remote list --show-urls
  mokutil --db --short
  flatpak list --system
  ls -l /etc/NetworkManager/system-connections
  ls -ld /opt /usr/local
  rpm --query bootc systemd flatpak
}

# What Fedora's own base is denied on every boot of this VM. Nothing here comes from this image:
# bootupd reads the record that bootc install leaves on the disk, from a domain Fedora ships permissive;
# and tuned runs bootc, whose probe for the right to set an unknown label is refused, as it should be.
without_fedoras_own() {
  grep -vE \
    -e 'denied +\{ (getattr|read|open) \} for +pid=[0-9]+ comm="bootupctl" (path="/sysroot/|name=")\.bootc-aleph\.json" dev="[^"]+" ino=[0-9]+ scontext=system_u:system_r:bootupd_t:s0 tcontext=system_u:object_r:default_t:s0 tclass=file permissive=1$' \
    -e 'denied +\{ mac_admin \} for +pid=[0-9]+ comm="chcon" capability=33 +scontext=system_u:system_r:tuned_t:s0 tcontext=system_u:system_r:tuned_t:s0 tclass=capability2 permissive=0$' \
    -e '^type=SELINUX_ERR msg=audit\([0-9.:]+\): op=setxattr invalid_context="system_u:object_r:invalid_bootcinstall_testlabel_t:s0"$'
}

selinux_denials() {
  records=$({
    ausearch --input-logs --message avc,user_avc,selinux_err --start boot --raw 2> /dev/null
    journalctl --boot --dmesg --no-pager --grep 'avc: +denied' 2> /dev/null
  } | grep -E 'denied|type=SELINUX_ERR')
  denials=$(printf '%s\n' "$records" | without_fedoras_own)
  if [ -z "$denials" ]; then
    echo "ok   SELinux denied nothing since boot, apart from $(printf '%s\n' "$records" | grep -c .) records Fedora's base causes"
  else
    fail "SELinux denied something since boot"
    printf '%s\n' "$denials"
  fi
}

# checks <nixpkgs revision>
checks() {
  expect_output "SELinux is enforcing" Enforcing getenforce
  expect "the system is a deployed image" test -e /run/ostree-booted
  expect "the system files are read-only" sh -c '! touch /usr/os-probe'
  boot
  [ "$mode" = vm ] || installed_by_the_stick
  updates
  nix_as_a_user "$1"
  selinux_denials
}

# The screen shows each check as it ends, and after one that failed what it found. The report keeps everything.
laptop() {
  mode=laptop
  account=${SUDO_USER:-}
  if [ "$(id -u)" != 0 ] || [ -z "$account" ] || [ "$account" = root ]; then
    echo "FAIL laptop: start this from your own account, with sudo"
    exit 1
  fi
  revision=$(curl --fail --silent --show-error --location --max-time 30 \
    https://raw.githubusercontent.com/amamparo/os/main/flake.lock |
    jq --raw-output .nodes.nixpkgs.locked.rev)
  case $revision in
    '' | *[!0-9a-f]*)
      echo "FAIL laptop: the repo on GitHub could not be read. Check that the laptop is online, and run this again"
      exit 1
      ;;
  esac
  echo "Checking the laptop. It installs nothing and changes no setting. It takes a few minutes, and near"
  echo "the end the screen can stand still for a minute or two while Nix fetches a small package."
  # bootc answers one caller at a time, and the laptop looks for an update four times a day.
  while [ "$(systemctl is-active os-update.service)" = activating ]; do
    echo "The laptop is fetching an update. This waits until it has, which can take a while. Ctrl-C stops the check."
    sleep 30
  done
  {
    checks "$revision"
    echo "every check ran"
  } 2>&1 | tee "$report" | awk '/^(ok  |FAIL) /{ failed = /^FAIL/; print; next } failed'
  if ! grep -qx "every check ran" "$report"; then
    echo "FAIL laptop: the check stopped before its end. The whole report is in $report"
  elif grep -q "^FAIL " "$report"; then
    echo "FAIL laptop: $(grep -c "^FAIL " "$report") failed. The whole report is in $report"
  else
    echo "ok   laptop: all $(grep -c "^ok   " "$report") checks passed"
    exit 0
  fi
  exit 1
}

# CI feeds this file to the shell on stdin. Running from a function, with stdin empty,
# keeps a command from reading the rest of the script as its input.
# A VM's checks add an account and stop the update timer. A mistyped "laptop" must not start them on the laptop.
main() {
  case ${1:-} in
    laptop) laptop ;;
    '' | *[!0-9a-f]*)
      echo "FAIL usage: vm.sh <nixpkgs revision> [installer], or vm.sh laptop"
      exit 2
      ;;
  esac
  [ "${2:-}" != installer ] || mode=installer
  checks "$1"
  exit "$failed"
}

main "$@" < /dev/null
