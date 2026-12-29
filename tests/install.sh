#!/bin/bash
# Rehearses the USB installer in a VM with Secure Boot on. It joins a Wi-Fi network and installs the signed
# image the way the owner will, boots the result and tests it. Then it shows that the installer refuses what
# the laptop must refuse, and that with no way to the image it never gets as far as the disk.
# Usage: install.sh <directory of rehearsal ISOs> <work directory>
set -euo pipefail
cd "$(dirname "$0")/.."

isos=$(cd "$1" && pwd)
mkdir -p "$2"
work=$(cd "$2" && pwd)
firmware=/usr/share/OVMF
passphrase=Rehearsal-disk-passphrase-7421
# The password of the network that tests/access-point.sh simulates. It holds what nmcli reads specially in a
# password file: a backslash, a colon, and spaces inside and at the end.
wifi_password='Rehearsal wifi\134:5093 '
wrong_wifi_password=Rehearsal-wrong-password-2816
# Every form a kept password could take: as typed, as installer/network.sh hands it to nmcli, and as
# NetworkManager writes it in a saved profile.
kept_passwords=("$wifi_password" 'Rehearsal\040wifi\134134:5093\040' 'Rehearsal wifi\\134:5093' "$wrong_wifi_password")
ssh_port=2222
# A machine has one network card, on QEMU's own network, unless a case takes it away.
network=(-netdev "user,id=net,hostfwd=tcp:127.0.0.1:$ssh_port-:22" -device "virtio-net-pci,netdev=net")
vm=
log=

die() {
  echo "::error::$*"
  exit 1
}

stop_vm() {
  [[ -n $vm ]] || return 0
  kill "$vm" 2> /dev/null || true
  wait "$vm" 2> /dev/null || true
  vm=
}

trap stop_vm EXIT

# start_vm <machine> <log name> [QEMU arguments]. A machine keeps its disk and its firmware settings
# between starts. The disk is NVMe, as the laptop's is, because the kickstart installs to nothing else.
start_vm() {
  local machine=$work/$1
  log=$work/$2
  shift 2
  [[ -e $machine.qcow2 ]] || qemu-img create -q -f qcow2 "$machine.qcow2" 40G
  [[ -e $machine.vars ]] || cp "$firmware/OVMF_VARS_4M.ms.fd" "$machine.vars"
  rm -f "$work/keys" "$log.console" "$log.installer"
  mkfifo "$work/keys"
  qemu-system-x86_64 \
    -machine "q35,smm=on,accel=${ACCEL:-kvm}" -cpu "${CPU:-host}" -smp 4 -m 8G \
    -global driver=cfi.pflash01,property=secure,value=on \
    -drive "if=pflash,format=raw,unit=0,readonly=on,file=$firmware/OVMF_CODE_4M.ms.fd" \
    -drive "if=pflash,format=raw,unit=1,file=$machine.vars" \
    -drive "if=none,id=disk,format=qcow2,file=$machine.qcow2" -device nvme,drive=disk,serial=rehearsal \
    "${network[@]}" \
    -device virtio-serial -chardev "file,id=installer,path=$log.installer" \
    -device virtserialport,chardev=installer,name=org.fedoraproject.anaconda.log.0 \
    -chardev "stdio,id=console,signal=off,logfile=$log.console" -serial chardev:console \
    -display none -no-reboot "$@" < "$work/keys" > /dev/null &
  vm=$!
  exec 7> "$work/keys"
}

# What the installer's screen says when it gives up. It then waits for a key, with the VM still running.
gave_up='The following error occurred|There was an error running the kickstart script|An unknown error has occurred|ScriptError'

# said <console|installer> <pattern>
said() { grep --quiet --text --extended-regexp -- "$2" "$log.$1" 2> /dev/null; }

# await <console|installer> <pattern> <seconds>
await() {
  local deadline=$((SECONDS + $3 * ${SLOWNESS:-1}))
  until said "$1" "$2"; do
    kill -0 "$vm" 2> /dev/null || die "The VM stopped before its $1 said: $2"
    [[ $1 != console ]] || ! said console "$gave_up" || die "The installer gave up before its console said: $2"
    ((SECONDS < deadline)) || die "The VM's $1 did not say within $3 seconds: $2"
    sleep 2
  done
}

type_line() { printf '%s\r' "$1" >&7; }

# boot_installer <machine> [ISO, when it is not named after the machine]
boot_installer() {
  start_vm "$1" "install-$1" -device qemu-xhci \
    -drive "if=none,id=stick,format=raw,readonly=on,file=$isos/${2:-$1}.iso" -device usb-storage,drive=stick,bootindex=0
}

# What the owner does when the installer has no way to the image: pick the network and type its password.
# join_wifi <try> <password>
join_wifi() {
  await console "Try $1\. Network number" 300
  type_line 1
  await console "Try $1\. Password" 60
  type_line "$2"
}

# What the owner does next: type the disk passphrase twice, then start the install.
start_install() {
  await console 'Passphrase: ' 900
  type_line "$passphrase"
  await console 'Passphrase \(confirm\): ' 60
  type_line "$passphrase"
  await console "'b' to begin installation" 600
  type_line b
}

# The first password is wrong, so the installer has to ask again. Neither may show anywhere.
# The kickstart turns the machine off once the install is done. An install that fails shows why and waits.
installs_over_wifi() {
  local deadline=$((SECONDS + 3600 * ${SLOWNESS:-1}))
  boot_installer wifi
  await console '1  rehearsal-wifi  WPA2' 900
  join_wifi 1 "$wrong_wifi_password"
  await console 'That did not work' 120
  join_wifi 2 "$wifi_password"
  await console 'The image can be fetched\.' 120
  start_install
  while kill -0 "$vm" 2> /dev/null; do
    ! said console "$gave_up" || die "The installer gave up on the install over Wi-Fi."
    ((SECONDS < deadline)) || die "The install over Wi-Fi did not finish within an hour."
    sleep 2
  done
  wait "$vm" || die "The VM ended badly after the install."
  vm=
  said installer 'The installation has finished' || die "The VM stopped before the install had finished."
  ! grep --quiet --text --fixed-strings "${kept_passwords[@]/#/--regexp=}" "$log.console" "$log.installer" ||
    die "A Wi-Fi password that was typed shows on the installer's screen or in its log."
  echo "ok   the installer joined a Wi-Fi network and installed stable over it"
}

refuses() {
  boot_installer "$1"
  start_install
  await installer "$2" 1200
  await console 'The following error occurred while installing the payload' 120
  if ! said console 'The image can be fetched\.' || said console 'Network number'; then
    die "The installer asked for a Wi-Fi network on a machine with a cable that works."
  fi
  stop_vm
  echo "ok   the installer refused $1: $2"
}

# With no way to the image the installer asks, and asks again, and never gets as far as the disk.
stops_without_a_network() {
  local network=(-nic none)
  boot_installer no-network stable
  await console 'No Wi-Fi network was found' 900
  await console 'Try 1\. Network number' 60
  type_line ''
  await console 'Try 2\. Network number' 300
  ! said console 'Passphrase' || die "The installer went on to the disk with no way to the image."
  stop_vm
  qemu-img create -q -f qcow2 "$work/blank.qcow2" 40G
  qemu-img compare -q "$work/no-network.qcow2" "$work/blank.qcow2" ||
    die "The installer changed the disk with no way to the image."
  echo "ok   the installer without a network asked for Wi-Fi and left the disk as it was"
}

# The first boot of what was installed. The passphrase is typed at the prompt, as the owner types it.
# The key and the unit that let the test in reach the VM as firmware strings, so the kickstart carries neither.
tests_pass() {
  local in_vm sshd found
  rm -f "$work/key" "$work/key.pub"
  ssh-keygen -q -t ed25519 -N '' -f "$work/key"
  sshd=$(printf '[Unit]\nWants=sshd.service\n' | base64 --wrap 0)
  start_vm "$1" "boot-$1" -smbios "type=11,value=io.systemd.credential.binary:ssh.authorized_keys.root=$(
    base64 --wrap 0 "$work/key.pub"
  ),value=io.systemd.credential.binary:systemd.unit-dropin.multi-user.target=$sshd"
  await console 'Please enter passphrase for disk' 600
  type_line "$passphrase"

  in_vm=(ssh -i "$work/key" -p "$ssh_port" -o IdentitiesOnly=yes -o StrictHostKeyChecking=no
    -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 -o LogLevel=ERROR root@127.0.0.1)
  for _ in {1..120}; do
    "${in_vm[@]}" true && break
    sleep 5
  done
  "${in_vm[@]}" sh -s -- "$(jq --raw-output .nodes.nixpkgs.locked.rev flake.lock)" installer < tests/vm.sh
  # What the owner runs on the installed laptop, with sudo from an account of their own. The run above
  # made an account, and stopped the timer that the laptop's check must find waiting.
  "${in_vm[@]}" systemctl start os-update.timer
  "${in_vm[@]}" env SUDO_USER=aaron sh -s -- laptop < tests/vm.sh || {
    "${in_vm[@]}" cat /run/os-laptop-check.txt || true
    die "The check that the owner runs on the installed laptop failed in the VM."
  }
  # The installer copies its logs, its kickstart and its saved network profiles to the installed system.
  found=0
  printf '%s\n' "${kept_passwords[@]}" | "${in_vm[@]}" grep --recursive --text --fixed-strings \
    --files-with-matches --file=- /etc /var/log /var/roothome || found=$?
  ((found == 1)) || die "The installed system holds a Wi-Fi password that was typed at the installer."
  echo "ok   the installed system holds neither Wi-Fi password"
  stop_vm
}

installs_over_wifi
tests_pass wifi
refuses test-unsigned 'A signature was required, but no signature exists'
refuses test-foreign-key 'cryptographic signature verification failed'
stops_without_a_network
