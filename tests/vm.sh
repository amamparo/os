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

# Neovim's own check of its setup, which it runs on a small Python file. It says what is missing.
neovim() {
  mkdir --parents /run/os-neovim
  echo 'x: int = "text"' > /run/os-neovim/try.py
  cat > /run/os-neovim/check.lua << 'LUA'
local problems = {}
local function need(ok, what)
  if not ok then problems[#problems + 1] = what end
end
local function tool(command, whose)
  -- Some servers choose their command by the project. What such a one would start is noted here and not started.
  if type(command) == "function" then
    local start = vim.lsp.rpc.start
    vim.lsp.rpc.start = function(chosen) command = chosen end
    pcall(command)
    vim.lsp.rpc.start = start
  end
  if type(command) == "table" then command = command[1] end
  need(type(command) == "string" and vim.fn.executable(command) == 1, whose .. " needs " .. tostring(command))
end

-- LazyVim asks for the tools of a shell that this laptop does not have.
local not_here = { fish = true, fish_indent = true }

-- Half of the plugins wait for a screen, which a headless Neovim never gets.
vim.api.nvim_exec_autocmds("UIEnter", {})
need(vim.wait(10000, function() return vim.g.did_very_lazy end), "the start did not end")

need(vim.wait(5000, function() return vim.uv.fs_stat(vim.g.lazyvim_json) end), "LazyVim cannot keep its notes")

for _, plugin in pairs(require("lazy").plugins()) do
  need(plugin._.installed, "no plugin " .. plugin.name)
  need(vim.startswith(plugin.dir, "/nix/store/"), plugin.name .. " is not from the store")
end
require("lazy").load({ plugins = vim.tbl_keys(require("lazy.core.config").plugins) })

local have = require("nvim-treesitter").get_installed("parsers")
for _, language in ipairs(LazyVim.opts("nvim-treesitter").ensure_installed) do
  need(vim.tbl_contains(have, language), "no parser for " .. language)
end
for name, server in pairs(LazyVim.opts("nvim-lspconfig").servers) do
  if name ~= "*" and server and server.enabled ~= false then tool(vim.lsp.config[name].cmd, name) end
end
for _, formatter in ipairs(require("conform").list_all_formatters()) do
  need(not_here[formatter.name] or not (formatter.available_msg or ""):find("^Command"), "no formatter " .. formatter.name)
end
for _, linters in pairs(require("lint").linters_by_ft) do
  for _, name in ipairs(linters) do
    if not not_here[name] then tool((require("lint").linters[name] or {}).cmd, name) end
  end
end

need(vim.wait(60000, function() return #vim.lsp.get_clients({ bufnr = 0, name = "basedpyright" }) > 0 end), "no language server")
need(vim.wait(60000, function() return #vim.diagnostic.get(0) > 0 end), "the language server says nothing")
need(vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()], "no highlighting")
need(vim.g.colors_name == "moonfly", "the colours are " .. tostring(vim.g.colors_name))
need(vim.v.errmsg == "", vim.v.errmsg)
for _, notice in ipairs(Snacks.notifier.get_history()) do
  need(notice.level ~= "error" and notice.level ~= "warn", notice.msg)
end

io.stdout:write(#problems == 0 and "all there\n" or table.concat(problems, "\n") .. "\n")
vim.cmd(#problems == 0 and "qall!" or "cquit")
LUA
  # Its state goes elsewhere, or this file would be in the last session that the owner can bring back.
  expect_as_user "Neovim has its plugins, parsers and tools, and starts a language server, all without a network" \
    "XDG_STATE_HOME=\$(mktemp --directory) timeout 180 unshare --map-current-user --net \
      .nix-profile/bin/nvim --headless -c 'luafile /run/os-neovim/check.lua' /run/os-neovim/try.py"
}

# Has the session make a report now, and prints it.
report_of_the_session() {
  touch /run/os-report-asked
  session start os-report-request.service
  # Before it is written, the report can wait half a minute for the network and a minute for Healthchecks.
  for _ in $(seq 180); do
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
  printf '[Unit]\nOnFailure=os-user-failed@%%n.service\nOnSuccess=os-user-succeeded@%%n.service\n[Service]\nType=oneshot\nExecCondition=/usr/bin/test ! -e /run/os-probe-skips\nExecStart=/usr/bin/test -e /run/os-probe\n' \
    > /run/systemd/user/os-probe.service
  session daemon-reload
  session start os-probe.service
  sleep 2
  session reset-failed
  report_now=$(report_of_the_session)
  expect "a failure is still reported after the next sign-in" \
    jq --null-input --exit-status "$report_now | any(.failures[]; startswith(\"os-probe.service has failed\"))"
  touch /run/os-probe-skips
  session start os-probe.service
  sleep 2
  expect "a run that was skipped does not end the report of a failure" test -e "/var/home/$account/.local/state/os/failed/os-probe.service"
  rm /run/os-probe-skips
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
    for unit in flatpak-managed-install flatpak-managed-install-timer vscode-extensions; do
      mkdir --parents "/run/systemd/user/$unit.service.d"
      printf '[Service]\nExecStart=\nExecStart=/usr/bin/true\n' > "/run/systemd/user/$unit.service.d/test.conf"
    done
    expect "the account gets a session" loginctl enable-linger "$account"
    for _ in $(seq 60); do
      ! session is-active --quiet timers.target || break
      sleep 1
    done
    # The environment is what must switch this on. The session that is running does not end without it.
    rm "/var/lib/systemd/linger/$account"
    expect "the session applies the user environment" session start --wait os-home.service
  fi
  [ "$mode" = laptop ] || failure_after_a_new_session
  expect_as_user "the user environment of this system is the one applied" \
    '/usr/libexec/os/home needed; [ $? = 1 ]'
  expect_as_user "a terminal's shell starts, with its theme and tools" \
    ".nix-profile/bin/zsh -ic '[ \$ZSH_THEME = robbyrussell ] && alias vi && whence -p bat claude herdr just mise nvim zoxide'"
  # The maker's builds run on the image's own libraries, so an image without one of them stops them.
  expect_as_user "herdr's app and its core start, with the usage report off" \
    "cd .nix-profile/bin && ./herdr-app --version && ./hc --version && grep HERDR_TELEMETRY=.0 herdr-app"
  expect "terminals and agents go on after a sign-out" test -e "/var/lib/systemd/linger/$account"
  expect_as_user "Claude Desktop starts with the sandbox of its browser engine on" \
    "WAYLAND_DISPLAY=wayland-0 claude-desktop-unofficial --doctor | grep -F 'Chrome sandbox: enabled at runtime'"
  expect_output "a desktop setting is the repo's" "'Moonfly'" runuser --login "$account" --command \
    "dconf read /org/gnome/Ptyxis/Profiles/\$(dconf read /org/gnome/Ptyxis/default-profile-uuid | tr -d \\')/palette"
  expect "Brave is the only browser" sh -c '! rpm --query firefox'
  expect_output "Brave is told not to ask to be the default browser" false \
    jq .DefaultBrowserSettingEnabled /etc/brave/policies/managed/os.json
  # An app that is not installed cannot be the default, and the VMs have none. One of them runs the laptop's checks.
  [ "$mode" != laptop ] || systemd-detect-virt --vm --quiet || expect_output "Brave is the default browser" com.brave.Browser.desktop \
    runuser --login "$account" --command "gio mime x-scheme-handler/https | sed -n '1s/.*: //p'"
  # The file is VS Code's own, so it can hold comments, which jq does not read.
  expect_as_user "VS Code has the repo's settings in a file that it can write" \
    "cd .var/app/com.visualstudio.code/config/Code/User && [ ! -L settings.json ] && grep -qF /app/bin/host-spawn settings.json"
  # On the laptop the owner may have taken this out, or chosen another theme below.
  [ "$mode" = laptop ] || expect_as_user "Files lists the folder of the repos once" \
    "[ \$(grep -cE \"^file://\$HOME/git( |\\\$)\" .config/gtk-3.0/bookmarks) = 1 ]"
  # It does its work only while REAPER is closed, so on the laptop REAPER must not be open now.
  for _ in $(seq 60); do
    [ "$(session show --property SubState --value reaper-settings.service)" = running ] || break
    sleep 1
  done
  expect_output "REAPER's settings are in place" exited session show --property SubState --value reaper-settings.service
  [ "$mode" = laptop ] || expect_as_user "REAPER will find its theme" \
    "cd .var/app/fm.reaper.Reaper/config/REAPER && theme=\$(sed -n 's/^lastthemefn5=//p' reaper.ini) && [ -f \"\$theme\" ] && [ ! -L \"\$theme\" ]"
  neovim
  # The account's units can start before anybody signs in, and what is reported then reaches nobody.
  expect_output "the owner gets a report at each sign-in" enabled session is-enabled os-report-request.service
  report_now=$(report_of_the_session)
  expect "the session reports on the laptop" jq --null-input --exit-status "$report_now | .time"
  if [ "$mode" != laptop ]; then
    expect "the report says that the secrets key is missing" jq --null-input --exit-status \
      "$report_now | .failures | any(startswith(\"The secrets key is not on this laptop yet\"))"
    expect_as_user "a new account holds nothing that the repo does not know" \
      '! /usr/libexec/os/user-drift 2>&1 | grep .'
  fi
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
