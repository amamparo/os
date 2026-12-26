#!/bin/sh
# Run as root inside the test VM, on a disk-installed, booted copy of the image.
# Usage: vm.sh <nixpkgs revision>. Every check runs, so one CI run shows every failure.
set -u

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

expect_as_user() {
  if runuser --login probe --command "$2"; then echo "ok   $1"; else fail "$1"; fi
}

boot() {
  state=$(timeout 600 systemctl is-system-running --wait)
  if [ "$state" = running ]; then
    echo "ok   no unit failed during boot"
    return
  fi
  fail "the boot ended as '$state'"
  systemctl --failed --no-pager
  for unit in $(systemctl --failed --no-legend --plain | cut -d' ' -f1); do
    journalctl --boot --no-pager --lines 30 --unit "$unit"
  done
}

updates() {
  expect_output "the update timer is enabled" enabled systemctl is-enabled os-update.timer
  expect_output "the update timer is waiting" active systemctl is-active os-update.timer
  expect_output "the stock timer that reboots is disabled" disabled systemctl is-enabled bootc-fetch-apply-updates.timer
  # This VM follows no registry, so an update run that came due mid-test would fail.
  systemctl stop os-update.timer
}

nix_as_a_user() {
  expect "/nix is /var/nix" sh -c 'findmnt --noheadings --output SOURCE /nix | grep -q "/var/nix\]"'
  expect_output "the Nix daemon is running" active systemctl is-active nix-daemon.service

  useradd --create-home probe
  # Nix builds without its sandbox when it cannot make one. Only inside the sandbox is there no /usr.
  cat > /tmp/probe.nix << 'EOF'
derivation {
  name = "os-probe";
  system = builtins.currentSystem;
  builder = "/bin/sh";
  args = [ "-c" "[ ! -e /usr ] && echo built > $out" ];
}
EOF
  expect_as_user "a user's first Nix command builds in the sandbox" \
    "nix build --no-link --file /tmp/probe.nix"
  expect_as_user "a user fetches a package from the cache and runs it" \
    "nix run github:NixOS/nixpkgs/$1#hello"
  ls -Zd /var/nix /nix /nix/store /nix/var/nix/daemon-socket
}

selinux_denials() {
  denials=$({
    ausearch --input-logs --message avc,user_avc,selinux_err --start boot --raw 2> /dev/null
    journalctl --boot --dmesg --no-pager --grep 'avc: +denied' 2> /dev/null
  } | grep -E 'denied|type=SELINUX_ERR')
  if [ -z "$denials" ]; then
    echo "ok   SELinux denied nothing since boot"
  else
    fail "SELinux denied something since boot"
    printf '%s\n' "$denials"
  fi
}

# CI feeds this file to the shell on stdin. Running from a function, with stdin empty,
# keeps a command from reading the rest of the script as its input.
main() {
  expect_output "SELinux is enforcing" Enforcing getenforce
  expect "the system is a deployed image" test -e /run/ostree-booted
  expect "the system files are read-only" sh -c '! touch /usr/os-probe'
  boot
  updates
  nix_as_a_user "$1"
  selinux_denials
  exit "$failed"
}

main "$@" < /dev/null
