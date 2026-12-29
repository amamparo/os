#!/bin/sh
# Run as root on a disk-installed, booted copy of the image: inside the test VM, or on the laptop.
# Usage: vm.sh <nixpkgs revision> [installer]. Every check runs, so one CI run shows every failure.
# With "installer", the VM was installed by the USB installer, and what only that leaves is checked too.
# Usage: vm.sh laptop. The owner runs it with sudo on the laptop the stick installed. It checks what the
# installer's VM is checked for, as the owner's own account, and it adds, stops and installs nothing.
# A VM gets an account of the owner's name, because the user environment in the image is for that one.
set -u

report=/run/os-laptop-check.txt
mode=vm
account=aaron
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

# The pipeline's VM has one btrfs filesystem and no subvolume for home, so it is given one, before any account
# exists. The unit that prepares the snapshots found none when the VM started, and skipped.
home_of_its_own() {
  truncate --size 2G /var/tmp/home.btrfs
  expect "home is given a btrfs filesystem of its own" \
    sh -c 'mkfs.btrfs --quiet /var/tmp/home.btrfs && mount -o loop /var/tmp/home.btrfs /var/home && restorecon /var/home'
  systemctl restart os-snapshots.service
}

host_report() {
  # Compared as lists, so that a report that is missing or broken is not taken for one with nothing in it.
  lacks=
  wrong='[]'
  [ "$mode" != vm ] || {
    lacks=", apart from what this VM lacks"
    wrong='["Secure Boot is not on","The disk is not encrypted"]'
  }
  # boot() has the word on mcelog. The next three say only that time has passed, which must not stop a fix from
  # being published. The pipeline's VM runs an image that is in no registry, so an update that comes due there fails.
  elsewhere='mcelog[.]service |No new system has been published|This system was built from a Fedora base|Fedora stops updating'
  [ "$mode" != vm ] || elsewhere="$elsewhere|os-update[.]service "
  # fwupd answers with an error on a machine without any firmware it knows. A VM can be one, the laptop is not.
  if systemd-detect-virt --vm --quiet && fwupdmgr get-updates --json 2>&1 | grep -qF 'No detected devices'; then
    elsewhere="$elsewhere|The waiting firmware updates could not be read"
  fi
  # The rehearsal reaches its VM over a serial console and SSH.
  rehearsal=
  ! systemd-detect-virt --vm --quiet || rehearsal='kernel argument console=ttyS0|added /etc/ssh/ssh_host_.*'

  # The first start only waits for a check that is already running, which began before the lines above this one.
  systemctl start os-health.service
  expect "the check of the host runs" systemctl start os-health.service
  expect_output "the host has nothing wrong$lacks" "$wrong" \
    jq --compact-output ".failures | map(select(test(\"^($elsewhere)\") | not))" /run/os/health.json
  jq . /run/os/health.json
  [ "$mode" = vm ] || expect_output "nothing on the host is unknown to the repo" "[]" \
    jq --compact-output ".drift | map(select(test(\"^($rehearsal)\$\") | not))" /run/os/health.json
  jq .drift /run/os/health.json
  ostree admin config-diff
}

# The handler of every unit's failure asks for a new check of the host. It must work without help from here.
failures_are_told() {
  touch /run/before-the-failure
  systemctl start os-failed@probe.service
  expect "a unit's failure brings a new report" \
    timeout 120 sh -c 'until [ /run/os/health.json -nt /run/before-the-failure ]; do sleep 1; done'
  expect "a unit's failure is in the journal" sh -c 'journalctl --boot --identifier os | grep -qF "probe failed"'
}

# The end of a hold looks for an update at once. Here that fetches nothing, and only leaves its mark.
holds() {
  mkdir --parents /run/systemd/system/os-update.service.d
  printf '[Service]\nExecCondition=\nExecStart=\nExecStart=/usr/bin/true\n' > /run/systemd/system/os-update.service.d/test.conf
  systemctl daemon-reload
  expect "updates are put on hold" /usr/libexec/os/hold "a test"
  systemctl start os-update.service
  expect_output "a hold stops the update" no systemctl show --property ConditionResult --value os-update.service
  touch --date '9 days ago' /var/lib/os/update-checked
  expect "the hold is ended" /usr/libexec/os/release
  expect "no hold is left" test ! -e /var/lib/os/hold
  expect "the laptop looks for an update when a hold ends" \
    timeout 60 sh -c 'until [ -n "$(find /var/lib/os/update-checked -mmin -30)" ]; do sleep 1; done'
  rm -r /run/systemd/system/os-update.service.d
  systemctl daemon-reload
}

snapshot_numbers() { snapper --jsonout --config home list --columns number | jq '.home[].number | select(. > 0)'; }
snapshot_count() { snapshot_numbers | wc -l; }

snapshots() {
  expect_output "the snapshots have a subvolume that only root can read, with snapper's label" \
    "256 750 root:root system_u:object_r:snapperd_data_t:s0" stat --format '%i %a %U:%G %C' /var/home/.snapshots
  [ "$mode" != laptop ] || return 0

  data=/var/home/$account/.var/app/org.example.App
  runuser --login "$account" --command "mkdir --parents $data && echo before > $data/settings"
  label=$(stat --format '%U %C' "$data/settings")
  before=$(snapshot_count)
  expect "the hourly snapshot is taken" systemctl start --wait snapper-timeline.service
  expect_output "there is one snapshot more" $((before + 1)) snapshot_count
  expect "old snapshots are cleaned up" systemctl start --wait snapper-cleanup.service
  number=$(snapshot_numbers | tail -n 1)

  runuser --login "$account" --command "echo after > $data/settings"
  if output=$(echo yes | SUDO_USER=$account /usr/libexec/os/restore-app org.example.App "$number" 2>&1); then
    echo "ok   an app's settings are restored from a snapshot"
  else
    fail "an app's settings are restored from a snapshot"
    printf '%s\n' "$output"
  fi
  expect_output "the restored settings are the old ones" before cat "$data/settings"
  expect_output "the restored settings keep their owner and SELinux label" "$label" stat --format '%U %C' "$data/settings"
  expect_output "the settings they replaced are kept" after \
    sh -c "cat /var/home/$account/.var/app-before-restore/org.example.App-*/settings"
  expect "a snapshot is deleted" snapper --config home delete "$number"
  snapper --config home list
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

session() { systemctl --user --machine="$account@" "$@"; }

# Has the session make a report now, and prints it.
report_of_the_session() {
  touch /run/os-report-asked
  session start os-report-request.service
  for _ in $(seq 60); do
    made=$(find "/var/home/$account/.local/state/os/report.json" -newer /run/os-report-asked)
    [ -z "$made" ] || break
    sleep 1
  done
  # The report is written before it is shown, and showing it can still fail.
  while [ "$(session is-active os-report.service)" = activating ]; do sleep 1; done
  [ -z "$made" ] || cat "$made"
}

# GNOME clears the list of failed units when a session starts.
failure_after_a_new_session() {
  printf '[Unit]\nOnFailure=os-user-failed@%%n.service\nOnSuccess=os-user-succeeded@%%n.service\n[Service]\nType=oneshot\nExecStart=/usr/bin/test -e /run/os-probe\n' \
    > /run/systemd/user/os-probe.service
  session daemon-reload
  session start os-probe.service
  sleep 2
  session reset-failed
  report_now=$(report_of_the_session)
  expect "a failure is still reported after the next sign-in" \
    jq --null-input --exit-status "$report_now | any(.failures[]; startswith(\"os-probe.service has failed\"))"
  touch /run/os-probe
  session start os-probe.service
  sleep 2
  expect "a failure is forgotten once the unit has succeeded" sh -c "! test -e /var/home/$account/.local/state/os/failed/os-probe.service"
  rm /run/os-probe /run/systemd/user/os-probe.service
  session daemon-reload
}

# The account gets a session, in which the image's own units apply the user environment as they do on the laptop.
# Only the apps are left out: they are gigabytes, and nothing in the image decides whether Flathub has them.
user_environment() {
  if [ "$mode" != laptop ]; then
    for unit in flatpak-managed-install flatpak-managed-install-timer; do
      mkdir --parents "/run/systemd/user/$unit.service.d"
      printf '[Service]\nExecStart=\nExecStart=/usr/bin/true\n' > "/run/systemd/user/$unit.service.d/test.conf"
    done
    expect "the account gets a session" loginctl enable-linger "$account"
    for _ in $(seq 60); do
      ! session is-active --quiet timers.target || break
      sleep 1
    done
    expect "the session applies the user environment" session start --wait os-home.service
  fi
  [ "$mode" = laptop ] || failure_after_a_new_session
  expect_as_user "the user environment of this system is the one applied" \
    '/usr/libexec/os/home needed; [ $? = 1 ]'
  expect_as_user "a terminal's shell starts, with its theme and tools" \
    ".nix-profile/bin/zsh -ic '[ \$ZSH_THEME = robbyrussell ] && alias vi && whence -p bat claude herdr just mise nvim zoxide'"
  expect_output "a desktop setting is the repo's" "'Moonfly'" runuser --login "$account" --command \
    "dconf read /org/gnome/Ptyxis/Profiles/\$(dconf read /org/gnome/Ptyxis/default-profile-uuid | tr -d \\')/palette"
  report_now=$(report_of_the_session)
  expect "the session reports on the laptop" jq --null-input --exit-status "$report_now | .time"
  # A VM's session has no desktop to show a report on.
  if failures=$(session list-units --failed --plain --no-legend) && {
    [ -z "$failures" ] ||
      { [ "$(echo "$failures" | cut -d' ' -f1)" = os-report.service ] && systemd-detect-virt --vm --quiet; }
  }; then
    echo "ok   nothing in the session has failed"
  else
    fail "nothing in the session has failed: ${failures:-it could not be asked}"
  fi
  session --no-pager status os-home.service
  session --no-pager list-timers
  du --summarize --human-readable /var/nix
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
  expect_output "Secure Boot is on" "SecureBoot enabled" mokutil --sb-state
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

selinux_denials() {
  records=$({
    ausearch --input-logs --message avc,user_avc,selinux_err --start boot --raw 2> /dev/null
    journalctl --boot --dmesg --no-pager --grep 'avc: +denied' 2> /dev/null
  } | grep -E 'denied|type=SELINUX_ERR')
  # What Fedora's own base is denied on every boot. The check of the host sets the same records aside.
  if ! known=$(grep -vE -e '^(#|$)' /usr/share/os/known-denials); then
    fail "the list of known SELinux denials can be read"
    return
  fi
  denials=$(printf '%s\n' "$records" | grep -vE -e "$known")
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
  [ "$mode" != vm ] || home_of_its_own
  host_report
  [ "$mode" = laptop ] || failures_are_told
  updates
  [ "$mode" = laptop ] || holds
  nix_as_a_user "$1"
  user_environment
  snapshots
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
  while session is-active --quiet os-home.service; do
    echo "The laptop is applying its user environment. This waits until it has, which can take a while. Ctrl-C stops the check."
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
