#!/bin/bash
# Tries `just stick` on a Mac with stand-ins for GitHub, the disks, and the password prompt.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export FAKES=$scratch/fakes
log=$scratch/log
mkdir -p "$FAKES/bin" "$FAKES/dev" "$FAKES/disk" "$FAKES/artifact"

fake() {
  cat > "$FAKES/bin/$1"
  chmod +x "$FAKES/bin/$1"
}

fake gh << 'FAKE'
#!/bin/sh
if [ -e "$FAKES/gh-is-signed-out" ]; then
  echo "To get started with GitHub CLI, please run: gh auth login" >&2
  exit 4
fi
case "$1 $2" in
  "api "*)
    while [ "$1" != --jq ]; do shift; done
    jq --raw-output "$2" "$FAKES/rehearsals.json"
    ;;
  "run download")
    echo "$3" >> "$FAKES/downloads"
    while [ "$1" != --dir ]; do shift; done
    mkdir -p "$2"
    cp "$FAKES/artifact/"* "$2/"
    ;;
  *)
    echo "unexpected gh call: $*" >&2
    exit 1
    ;;
esac
FAKE

# Each time the script looks for disks it gets the next line of disk-lists, and the last line from then on.
fake diskutil << 'FAKE'
#!/bin/sh
plist() { printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>%s</dict></plist>\n' "$1"; }
case "$*" in
  "list -plist external physical")
    looks=$(($(cat "$FAKES/looks" 2> /dev/null || echo 0) + 1))
    echo "$looks" > "$FAKES/looks"
    disks=$(sed -n "${looks}p" "$FAKES/disk-lists")
    [ -n "$disks" ] || disks=$(tail -n 1 "$FAKES/disk-lists")
    plist "<key>WholeDisks</key><array>$(printf '<string>%s</string>' $disks)</array>"
    ;;
  "list /dev/"*) echo "   1:   Windows_FAT_32 HOLIDAY PHOTOS   ${2#/dev/}s1" ;;
  "info -plist "*) plist "$(cat "$FAKES/disk/$3")" ;;
  "unmountDisk /dev/"* | "eject /dev/"*) echo "$1 $2" >> "$FAKES/disk-calls" ;;
  *)
    echo "unexpected diskutil call: $*" >&2
    exit 1
    ;;
esac
FAKE

# The password is asked for once, by sudo -v. While it waits, the stand-in owner may swap the stick.
fake sudo << 'FAKE'
#!/bin/sh
[ "$1" = -v ] || exec "$@"
echo asked >> "$FAKES/password-prompts"
[ ! -e "$FAKES/the-password-is-wrong" ] || exit 1
[ ! -e "$FAKES/the-stick-is-swapped" ] || cp "$FAKES/disk/disk8" "$FAKES/disk/disk9"
FAKE

# The stand-in disks are files, so a write to the wrong one would show up as a file that should not exist.
fake dd << 'FAKE'
#!/bin/sh
for arg in "$@"; do
  shift
  case $arg in of=/dev/r*) arg=of=$FAKES/dev/${arg#of=/dev/r} ;; esac
  set -- "$@" "$arg"
done
/bin/dd "$@" 2> /dev/null
if [ -e "$FAKES/the-write-goes-wrong" ]; then
  for arg in "$@"; do
    case $arg in of=*) printf 'x' | /bin/dd of="${arg#of=}" bs=1 seek=5000000 conv=notrunc 2> /dev/null ;; esac
  done
fi
FAKE

fake cmp << 'FAKE'
#!/bin/sh
for arg in "$@"; do
  shift
  case $arg in /dev/*) arg=$FAKES/dev/${arg#/dev/} ;; esac
  set -- "$@" "$arg"
done
exec /usr/bin/cmp "$@"
FAKE

disk() {
  printf '<key>MediaName</key><string>%s</string><key>TotalSize</key><integer>%s</integer>' "$2" "$3" > "$FAKES/disk/$1"
  printf '<key>BusProtocol</key><string>%s</string><key>Internal</key><%s/>' "$4" "$5" >> "$FAKES/disk/$1"
}

# rehearsals <newest first>, as GitHub lists them
rehearsals() { printf '{"workflow_runs": [%s]}\n' "$1" > "$FAKES/rehearsals.json"; }

# rehearsal <run> <status> <conclusion, as JSON> <days ago>
rehearsal() {
  printf '{"id": %s, "status": "%s", "conclusion": %s, "created_at": "%s"}' \
    "$1" "$2" "$3" "$(date -u -v "-$4d" +%Y-%m-%dT%H:%M:%SZ)"
}

passed() { rehearsal "$1" completed '"success"' "$2"; }

nothing_fetched() { test ! -e "$FAKES/downloads"; }

expect() {
  local what=$1
  shift
  if ! "$@"; then
    echo "FAIL stick rehearsal: $what"
    cat "$log"
    exit 1
  fi
}

# stick <what the owner types, one line per prompt>
stick() { printf '%b' "$1" | (cd "$repo" && PATH="$FAKES/bin:$PATH" TMPDIR="$scratch" ./stick.sh) > "$log" 2>&1; }

must_finish() { stick "$1" || expect "the run finishes" false; }

must_stop() { ! stick "$1" || expect "the run stops" false; }

written() { cmp -s "$FAKES/artifact/os-installer.iso" "$FAKES/dev/$1"; }

unchanged() { ! grep -q "A step failed" "$log" && test ! -e "$FAKES/dev/disk9"; }

head -c 10000123 /dev/urandom > "$FAKES/artifact/os-installer.iso"
(cd "$FAKES/artifact" && shasum --algorithm 256 os-installer.iso > os-installer.iso.sha256)
disk disk0 "The Mac's own disk" 4000000000000 "Apple Fabric" true
disk disk4 "A Thunderbolt disk" 32000000000 Thunderbolt false
disk disk5 "A backup drive" 250000000000 USB false
disk disk6 "A built-in card reader" 32000000000 USB true
# Smaller than the stand-in installer, as a real 1 GB stick is smaller than the real one.
disk disk7 "An old stick" 5000000 USB false
disk disk8 "Another Stick" 16000000000 USB false
disk disk9 "Rehearsal Stick" 32000000000 USB false
others="disk0 disk4 disk5 disk6"
echo "$others disk9" > "$FAKES/disk-lists"

rehearsals ''
must_stop ''
expect "with no rehearsal on GitHub, the run says where to get an installer" grep -q "Getting a new installer" "$log"
expect "nothing was fetched" nothing_fetched

touch "$FAKES/gh-is-signed-out"
must_stop ''
expect "a GitHub that cannot be reached is not mistaken for one with no installer" sh -c '! grep -q "new installer" "$1"' sh "$log"
rm "$FAKES/gh-is-signed-out"

rehearsals "$(rehearsal 300 completed '"failure"' 0), $(passed 100 1)"
must_stop ''
expect "a newest rehearsal that failed stops the run" grep -q "did not pass" "$log"
expect "and the installer of an older one is not used in its place" nothing_fetched

rehearsals "$(rehearsal 300 in_progress null 0), $(passed 100 1)"
must_stop ''
expect "a rehearsal still running stops the run" grep -q "is rehearsing a new installer right now" "$log"
expect "nothing was fetched" nothing_fetched

rehearsals "$(passed 100 8)"
must_stop ''
expect "an installer more than a week old is not used" grep -q "Getting a new installer" "$log"
expect "nothing was fetched" nothing_fetched

rehearsals "$(passed 100 7)"
echo broken >> "$FAKES/artifact/os-installer.iso"
must_stop ''
expect "an installer that arrives broken stops the run" grep -q "did not arrive whole" "$log"
expect "an installer a week old is fetched" test "$(cat "$FAKES/downloads")" = 100
(cd "$FAKES/artifact" && shasum --algorithm 256 os-installer.iso > os-installer.iso.sha256)

# No stick at first, then two, then the right one alone.
printf '%s\n' "$others" "$others disk8 disk9" "$others disk9" > "$FAKES/disk-lists"
must_finish '\n\nerase\n'
expect "the broken installer was not kept, so it is fetched again" test "$(grep -c . "$FAKES/downloads")" = 2
expect "the owner is asked to plug the stick in" grep -q "Plug the USB stick" "$log"
expect "two sticks are named, and neither is written" grep -q "Another Stick, 16 GB" "$log"
expect "the stick and what it holds are shown before it is erased" \
  sh -c 'grep -q "Rehearsal Stick, 32 GB" "$1" && grep -q "HOLIDAY PHOTOS" "$1"' sh "$log"
expect "the stick holds the installer" written disk9
expect "no other disk was written" test "$(ls "$FAKES/dev")" = disk9
expect "the stick was unmounted, then ejected" test "$(tr '\n' ' ' < "$FAKES/disk-calls")" = "unmountDisk /dev/disk9 eject /dev/disk9 "
expect "the password was asked for once" test "$(grep -c . "$FAKES/password-prompts")" = 1
expect "nothing is reported as failed along the way" sh -c '! grep -q "A step failed" "$1"' sh "$log"
rm "$FAKES/dev/disk9"

for answer in '\n' 'yes\n' ''; do
  must_stop "$answer"
  expect "anything but 'erase' stops the run" grep -q "The stick is unchanged" "$log"
  expect "and leaves the stick alone" unchanged
done
expect "the installer is not fetched twice" test "$(grep -c . "$FAKES/downloads")" = 2

rehearsals "$(passed 150 0), $(passed 100 1)"
touch "$FAKES/the-password-is-wrong"
must_stop 'erase\n'
expect "a refused password is said to be that" grep -q "did not accept the password" "$log"
expect "and leaves the stick alone" unchanged
expect "the installer of a newer rehearsal is fetched" test "$(tail -n 1 "$FAKES/downloads")" = 150
expect "the older one is cleared away" test "$(ls "$scratch/os-installer")" = 150
rm "$FAKES/the-password-is-wrong"

touch "$FAKES/the-stick-is-swapped"
must_stop 'erase\n'
expect "a stick swapped at the password prompt stops the run" grep -q "The USB disks changed" "$log"
expect "and nothing is written" unchanged
rm "$FAKES/the-stick-is-swapped"
disk disk9 "Rehearsal Stick" 32000000000 USB false

echo "$others disk7" > "$FAKES/disk-lists"
rm "$FAKES/looks"
must_stop 'erase\n'
expect "a stick too small for the installer is refused before it is erased" grep -q "is too small" "$log"
expect "no disk was written" test -z "$(ls "$FAKES/dev")"

echo "$others disk9" > "$FAKES/disk-lists"
touch "$FAKES/the-write-goes-wrong"
must_stop 'erase\n'
expect "a stick that reads back wrong stops the run" grep -q "does not hold the installer whole" "$log"

echo "ok stick rehearsal"
