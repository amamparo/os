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
  fail "on purpose, to prove that a failed run leaves stable where it is"
  exit "$failed"
}

main "$@" < /dev/null
