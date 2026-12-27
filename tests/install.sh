#!/bin/bash
# Rehearses the USB installer in a VM with Secure Boot on. It installs the signed image the way the owner
# will, boots the result and tests it, then shows that the installer refuses what the laptop must refuse.
# Usage: install.sh <directory of rehearsal ISOs> <work directory>
set -euo pipefail
cd "$(dirname "$0")/.."

isos=$(cd "$1" && pwd)
mkdir -p "$2"
work=$(cd "$2" && pwd)
firmware=/usr/share/OVMF
passphrase=Rehearsal-disk-passphrase-7421
ssh_port=2222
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
    -netdev "user,id=net,hostfwd=tcp:127.0.0.1:$ssh_port-:22" -device virtio-net-pci,netdev=net \
    -device virtio-serial -chardev "file,id=installer,path=$log.installer" \
    -device virtserialport,chardev=installer,name=org.fedoraproject.anaconda.log.0 \
    -chardev "stdio,id=console,signal=off,logfile=$log.console" -serial chardev:console \
    -display none -no-reboot "$@" < "$work/keys" > /dev/null &
  vm=$!
  exec 7> "$work/keys"
}

# What the installer's screen says when it gives up. It then waits for a key, with the VM still running.
gave_up='The following error occurred|There was an error running the kickstart script|An unknown error has occurred'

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

# What the owner does at the installer: type the disk passphrase twice, then start the install.
start_install() {
  start_vm "$1" "install-$1" -device qemu-xhci \
    -drive "if=none,id=stick,format=raw,readonly=on,file=$isos/$1.iso" -device usb-storage,drive=stick,bootindex=0
  await console 'Passphrase: ' 900
  type_line "$passphrase"
  await console 'Passphrase \(confirm\): ' 60
  type_line "$passphrase"
  await console "'b' to begin installation" 600
  type_line b
}

# The kickstart turns the machine off once the install is done. An install that fails shows why and waits.
installs() {
  local deadline=$((SECONDS + 3600 * ${SLOWNESS:-1}))
  start_install "$1"
  while kill -0 "$vm" 2> /dev/null; do
    ! said console "$gave_up" || die "The installer gave up on $1."
    ((SECONDS < deadline)) || die "The install of $1 did not finish within an hour."
    sleep 2
  done
  wait "$vm" || die "The VM ended badly after the install."
  vm=
  said installer 'The installation has finished' || die "The VM stopped before the install of $1 had finished."
  echo "ok   the installer installed $1"
}

refuses() {
  start_install "$1"
  await installer "$2" 1200
  await console 'The following error occurred while installing the payload' 120
  stop_vm
  echo "ok   the installer refused $1: $2"
}

# The first boot of what was installed. The passphrase is typed at the prompt, as the owner types it.
# The key and the unit that let the test in reach the VM as firmware strings, so the kickstart carries neither.
tests_pass() {
  local in_vm sshd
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
  stop_vm
}

installs stable
tests_pass stable
refuses test-unsigned 'A signature was required, but no signature exists'
refuses test-foreign-key 'cryptographic signature verification failed'
