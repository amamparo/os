#!/bin/bash
set -Eeuo pipefail
cd "$(dirname "$0")"

kept=${TMPDIR:-/tmp}/os-installer
# A USB disk bigger than this may be a drive that holds the owner's files. Its size has to be typed before it is erased.
biggest_stick_gb=130
# The image changes every day, and an installer was rehearsed with the image of its own day.
oldest_installer=7
new_installer="docs/runbooks/install.md says how to get a new one, under 'Getting a new installer'."
iso=
stick=
seen=

say() { printf '\n%s\n' "$*"; }

die() {
  printf '\n%s\n' "$*" >&2
  exit 1
}

trap 'printf "\nA step failed (line %s) and the script stopped. It is safe to run again.\n" "$LINENO" >&2' ERR

# The newest rehearsal on main decides. An older installer is never used in its place: it carries the key
# and the kickstart of its own day, and a rehearsal that failed since may be saying that those no longer work.
newest_rehearsal() {
  # shellcheck disable=SC2016
  gh api "repos/{owner}/{repo}/actions/workflows/installer.yml/runs?branch=main&per_page=1" --jq '
    .workflow_runs[0] | select(.) | (.created_at | fromdateiso8601) as $made |
    "\(.id) \(.conclusion // .status) \($made | strflocaltime("%Y-%m-%d")) \((now - $made) / 86400 | floor)"'
}

fetch_installer() {
  local newest run result day age
  newest=$(newest_rehearsal)
  read -r run result day age <<< "$newest"
  case $result in
    '') die "GitHub has not rehearsed an installer yet.
$new_installer" ;;
    success) ;;
    queued | in_progress | requested | waiting | pending)
      die "GitHub is rehearsing a new installer right now. Run this again when it has finished: a rehearsal takes about 20 minutes." ;;
    *) die "The newest rehearsal of the installer, on $day, did not pass, so there is no installer that is safe to use.
Start a Claude Code session in this repo and tell it that the installer workflow failed." ;;
  esac
  ((age <= oldest_installer)) ||
    die "The newest installer is from $day, and the image has changed since. It was never tried with today's image.
$new_installer"

  iso=$kept/$run/os-installer.iso
  if [[ ! -e $iso ]]; then
    say "Fetching the installer that GitHub built and rehearsed on $day. It is 1.2 GB, so this takes a few minutes."
    rm -rf "$kept"
    mkdir -p "$kept"
    gh run download "$run" --name os-installer --dir "$kept/$run.part"
    (cd "$kept/$run.part" && shasum --algorithm 256 --check --status os-installer.iso.sha256) ||
      die "The installer did not arrive whole. Run this again to fetch it once more."
    mv "$kept/$run.part" "$kept/$run"
  fi
  echo "The installer from $day is on this Mac."
}

# A disk that has only just been plugged in can lack a fact. It then gives nothing, and the disk counts as no stick.
disk_fact() { diskutil info -plist "$1" | plutil -extract "$2" raw -o - - 2> /dev/null || true; }

# The USB disks that are plugged in, one a line: "<disk> stick", or "<disk> big" for one too big to pass for a stick.
usb_disks() {
  local disk size
  for disk in $(diskutil list -plist external physical | plutil -extract WholeDisks json -o - - | jq --raw-output '.[]'); do
    [[ $(disk_fact "$disk" Internal) == false && $(disk_fact "$disk" BusProtocol) == USB ]] || continue
    size=$(disk_fact "$disk" TotalSize)
    [[ -n $size ]] || continue
    if ((size <= biggest_stick_gb * 1000 * 1000 * 1000)); then
      echo "$disk stick"
    else
      echo "$disk big"
    fi
  done
}

size_gb() {
  local size
  size=$(disk_fact "$1" TotalSize)
  echo $((${size:-0} / 1000000000))
}

describe() { echo "$(disk_fact "$1" MediaName), $(size_gb "$1") GB"; }

# Exactly one USB disk may be plugged in, so there is never a choice to get wrong.
find_stick() {
  local disk
  while :; do
    seen=$(usb_disks)
    case $(grep -c . <<< "$seen" || true) in
      0) say "Plug the USB stick into this Mac. It needs 2 GB or more, and everything on it will be erased." ;;
      1) break ;;
      *)
        say "More than one USB disk is plugged in:"
        while read -r disk _; do echo "  $(describe "$disk")"; done <<< "$seen"
        echo "Unplug all of them except the stick."
        ;;
    esac
    read -r -p "Press Enter when that is done, or Ctrl-C to stop. " || die "Stopped. Nothing was written."
  done
  stick=${seen% *}
}

write_stick() {
  local named holds bytes size answer
  named=$(describe "$stick")
  holds=$(diskutil list "/dev/$stick")
  bytes=$(disk_fact "$stick" TotalSize)
  ((${bytes:-0} >= $(stat -f %z "$iso"))) ||
    die "The USB disk that is plugged in ($named) is too small: the stick needs 2 GB or more. It is unchanged."

  say "This is the only USB disk plugged in: $named. This is what it holds now:"
  echo "$holds"
  echo "Everything on it will be erased."
  if [[ $seen == *" big" ]]; then
    size=$(size_gb "$stick")
    say "It is bigger than $biggest_stick_gb GB, which is big for a stick, so it may be a drive that holds your files.
If you do not recognise it, just press Enter to stop. To go on, type its size in GB, which is $size.
Type only the number."
    read -r -p "Its size in GB, then Enter: " answer || true
    [[ $answer == "$size" ]] || die "Stopped, because the size typed was not $size. The stick is unchanged."
  fi
  read -r -p "Type erase and press Enter to go on, or just press Enter to stop: " answer || true
  [[ $answer == erase ]] || die "Stopped. The stick is unchanged."

  say "Your Mac now asks for your password, because writing a whole disk needs it. Nothing shows as you type it."
  sudo -v || die "Your Mac did not accept the password. The stick is unchanged. Run this again."
  # Every prompt waits for as long as it takes, and a disk plugged in meanwhile can take the name of one pulled out.
  [[ $(usb_disks) == "$seen" && $(describe "$stick") == "$named" && $(diskutil list "/dev/$stick") == "$holds" ]] ||
    die "The USB disks changed while this was waiting. Nothing was written. Run this again."

  diskutil unmountDisk "/dev/$stick" > /dev/null ||
    die "The Mac is still using the stick, so nothing was written. Close every app and window that has it open, then run this again."
  say "Writing the installer to the stick, then reading it back to check that it is whole.
Expect about 10 minutes with nothing new on the screen.
If the Mac says meanwhile that the disk was not readable, click Ignore: the stick is not meant for a Mac to read."
  # shellcheck disable=SC2016
  sudo sh -c 'dd if="$1" of="/dev/r$2" bs=4m && cmp --bytes "$3" "$1" "/dev/$2"' sh "$iso" "$stick" "$(stat -f %z "$iso")" ||
    die "The stick does not hold the installer whole. Run this again, with another stick if you have one."
  diskutil eject "/dev/$stick" > /dev/null || true
}

main() {
  say "This makes the USB stick that installs the laptop. It changes nothing on the laptop, and nothing on
this Mac apart from the stick."
  fetch_installer
  find_stick
  write_stick
  say "The stick is ready, and you can pull it out.
If the Mac says the disk was not readable, click Ignore: the stick is not meant for a Mac to read.
docs/runbooks/install.md has the steps for the laptop."
}

main
