#!/bin/bash
# Tries `just stick` on a Mac with stand-ins for GitHub, the disks, and the password prompt.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export FAKES=$scratch/fakes
log=$scratch/log
mkdir -p "$FAKES/bin" "$FAKES/dev" "$FAKES/disk" "$FAKES/holds" "$FAKES/artifact"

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
# A line that says "none" is a Mac with no disk plugged in at all.
fake diskutil << 'FAKE'
#!/bin/sh
plist() { printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>%s</dict></plist>\n' "$1"; }
case "$*" in
  "list -plist external physical")
    looks=$(($(cat "$FAKES/looks" 2> /dev/null || echo 0) + 1))
    echo "$looks" > "$FAKES/looks"
    disks=$(sed -n "${looks}p" "$FAKES/disk-lists")
    [ -n "$disks" ] || disks=$(tail -n 1 "$FAKES/disk-lists")
    [ "$disks" != none ] || disks=
    plist "<key>WholeDisks</key><array>$(for disk in $disks; do printf '<string>%s</string>' "$disk"; done)</array>"
    ;;
  "list /dev/"*) cat "$FAKES/holds/${2#/dev/}" 2> /dev/null || echo "   1:   Windows_FAT_32 HOLIDAY PHOTOS   ${2#/dev/}s1" ;;
  "info -plist "*) plist "$(cat "$FAKES/disk/$3")" ;;
  "unmountDisk /dev/"*)
    if [ -e "$FAKES/the-stick-is-in-use" ]; then
      echo "Unmount of ${2#/dev/} failed: at least one volume could not be unmounted" >&2
      exit 1
    fi
    echo "$1 $2" >> "$FAKES/disk-calls"
    ;;
  "eject /dev/"*) echo "$1 $2" >> "$FAKES/disk-calls" ;;
  *)
    echo "unexpected diskutil call: $*" >&2
    exit 1
    ;;
esac
FAKE

# The password is asked for once, by sudo -v. While it waits, the stand-in owner may swap the stick: for one of
# another make, for one of the same make that holds other things, or by plugging in a second disk.
fake sudo << 'FAKE'
#!/bin/sh
[ "$1" = -v ] || exec "$@"
echo asked >> "$FAKES/password-prompts"
[ ! -e "$FAKES/the-password-is-wrong" ] || exit 1
[ ! -e "$FAKES/the-stick-is-swapped" ] || cp "$FAKES/disk/disk8" "$FAKES/disk/disk9"
[ ! -e "$FAKES/the-stick-is-swapped-for-its-twin" ] || echo "   1:   Windows_FAT_32 TAX RETURNS   disk9s1" > "$FAKES/holds/disk9"
[ ! -e "$FAKES/a-disk-is-plugged-in" ] || echo "$(tail -n 1 "$FAKES/disk-lists") disk8" >> "$FAKES/disk-lists"
FAKE

# The stand-in disks are files, so a write to the wrong one would show up as a file that should not exist.
# Nothing else under /dev is written: a rehearsal must not reach a disk of this Mac, whatever the script asks for.
fake dd << 'FAKE'
#!/bin/sh
for arg in "$@"; do
  shift
  case $arg in
    of=/dev/r*) arg=of=$FAKES/dev/${arg#of=/dev/r} ;;
    of=/dev/*)
      echo "unexpected dd call: $arg" >&2
      exit 1
      ;;
  esac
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

# disk <disk> <name> <bytes> <how it is attached> <built in: true or false>. A fact given as '' is one macOS does not say.
disk() {
  {
    printf '<key>MediaName</key><string>%s</string>' "$2"
    [ -z "$3" ] || printf '<key>TotalSize</key><integer>%s</integer>' "$3"
    [ -z "$4" ] || printf '<key>BusProtocol</key><string>%s</string>' "$4"
    [ -z "$5" ] || printf '<key>Internal</key><%s/>' "$5"
  } > "$FAKES/disk/$1"
}

# plugged_in <USB disks>: what every look finds from now on, beside the disks that no stick can be.
plugged_in() {
  rm -f "$FAKES/looks"
  echo "$others $*" > "$FAKES/disk-lists"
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

sound() { ! grep -Eq "syntax error|unbound variable|command not found|unexpected .* call" "$log"; }

must_finish() {
  stick "$1" || expect "the run finishes" false
  expect "the script itself does not break" sound
}

must_stop() {
  ! stick "$1" || expect "the run stops" false
  expect "the script itself does not break" sound
}

says() { grep -qF -- "$1" "$log"; }

never_says() { ! says "$1"; }

written() { cmp -s "$FAKES/artifact/os-installer.iso" "$FAKES/dev/$1"; }

unchanged() { ! says "A step failed" && test -z "$(ls "$FAKES/dev")"; }

passwords_asked() { grep -c . "$FAKES/password-prompts" 2> /dev/null || true; }

head -c 10000123 /dev/urandom > "$FAKES/artifact/os-installer.iso"
(cd "$FAKES/artifact" && shasum --algorithm 256 os-installer.iso > os-installer.iso.sha256)
# The disks that no stick can be. The last three are as a disk can look in the moment it is plugged in: macOS lists
# it and does not yet say every fact about it.
disk disk0 "The Mac's own disk" 4000000000000 "Apple Fabric" true
disk disk1 "A Thunderbolt disk" 32000000000 Thunderbolt false
disk disk2 "A Thunderbolt drive" 2000000000000 Thunderbolt false
disk disk3 "A built-in card reader" 32000000000 USB true
disk disk4 "A built-in drive" 2000000000000 USB true
disk disk5 "A disk that does not yet say how it is attached" 64000000000 '' false
disk disk6 "A disk that does not yet say whether it is built in" 64000000000 USB ''
disk disk7 "A disk that does not yet say its size" '' USB false
others="disk0 disk1 disk2 disk3 disk4 disk5 disk6 disk7"
# Smaller than the stand-in installer, as a real 1 GB stick is smaller than the real one.
disk disk8 "An old stick" 5000000 USB false
disk disk9 "Rehearsal Stick" 32000000000 USB false
disk disk10 "Another Stick" 16000000000 USB false
disk disk11 "A stick as big as a stick gets" 130000000000 USB false
disk disk12 "A drive just bigger than a stick" 131000000000 USB false
disk disk13 "A backup drive" 250000000000 USB false
disk disk14 "Another backup drive" 500000000000 USB false
plugged_in disk9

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

# No disk at all, then none that a stick can be, then two sticks, then a stick beside a drive, then the stick alone.
printf '%s\n' none "$others" "$others disk9 disk10" "$others disk9 disk13" "$others disk9" > "$FAKES/disk-lists"
must_finish '\n\n\n\nerase\n'
expect "the broken installer was not kept, so it is fetched again" test "$(grep -c . "$FAKES/downloads")" = 2
expect "the owner is asked to plug the stick in, as long as no USB disk is there" test "$(grep -c "Plug the USB stick" "$log")" = 2
expect "two sticks are named, and neither is written" says "  Another Stick, 16 GB"
expect "a stick beside a bigger USB disk is not taken: both are named" says "  A backup drive, 250 GB"
expect "the owner is told to unplug all but the stick, each time" test "$(grep -c "Unplug all of them except the stick" "$log")" = 2
expect "the stick is named before it is erased" says "the only USB disk plugged in: Rehearsal Stick, 32 GB."
expect "what the stick holds is shown before it is erased" says "HOLIDAY PHOTOS   disk9s1"
expect "the owner is told that it will be erased" says "Everything on it will be erased."
expect "a disk no bigger than a stick is not asked for its size" never_says "size in GB"
expect "the stick holds the installer" written disk9
expect "no other disk was written" test "$(ls "$FAKES/dev")" = disk9
expect "the stick was unmounted, then ejected" test "$(tr '\n' ' ' < "$FAKES/disk-calls")" = "unmountDisk /dev/disk9 eject /dev/disk9 "
expect "the password was asked for once" test "$(passwords_asked)" = 1
expect "nothing is reported as failed along the way" sh -c '! grep -q "A step failed" "$1"' sh "$log"
rm "$FAKES/dev/disk9"

plugged_in disk9
for answer in '\n' 'yes\n' 'e\n' 'ERASE\n' 'do not erase\n' 'erase it\n' ''; do
  must_stop "$answer"
  expect "anything but 'erase' stops the run" says "Stopped. The stick is unchanged."
  expect "and leaves the stick alone" unchanged
done
expect "the installer is not fetched twice" test "$(grep -c . "$FAKES/downloads")" = 2
expect "the password is not asked for before 'erase' is typed" test "$(passwords_asked)" = 1

rehearsals "$(passed 150 0), $(passed 100 1)"
touch "$FAKES/the-password-is-wrong"
must_stop 'erase\n'
expect "a refused password is said to be that" says "did not accept the password"
expect "and leaves the stick alone" unchanged
expect "the installer of a newer rehearsal is fetched" test "$(tail -n 1 "$FAKES/downloads")" = 150
expect "the older one is cleared away" test "$(ls "$scratch/os-installer")" = 150
rm "$FAKES/the-password-is-wrong"

# What the owner agreed to erase is one disk, by its name, its size and what it holds. Each can change at a prompt.
for change in the-stick-is-swapped the-stick-is-swapped-for-its-twin a-disk-is-plugged-in; do
  plugged_in disk9
  touch "$FAKES/$change"
  must_stop 'erase\n'
  expect "$change at the password prompt, and the run stops" says "The USB disks changed"
  expect "and nothing is written" unchanged
  rm -f "$FAKES/$change" "$FAKES/holds/disk9"
  disk disk9 "Rehearsal Stick" 32000000000 USB false
done

# A USB disk too big to pass for a stick is erased only when the owner types its size, and then 'erase'.
plugged_in disk13
asked=$(passwords_asked)
for answers in '\n' '' 'erase\n' 'erase\nerase\n' '2500\nerase\n' '25\nerase\n' '2\nerase\n' '1\nerase\n' '*\nerase\n' \
  '250 GB\nerase\n' '250GB\nerase\n' '0\nerase\n' '500\nerase\n'; do
  must_stop "$answers"
  expect "a big disk is named before its size is asked for" says "the only USB disk plugged in: A backup drive, 250 GB."
  expect "what a big disk holds is shown" says "HOLIDAY PHOTOS   disk13s1"
  expect "the owner is told why a big disk is asked about" says "it may be a drive that holds your files"
  expect "the owner is told the size to type" says "type its size in GB, which is 250."
  expect "anything but that size stops the run" says "the size typed was not 250. The stick is unchanged."
  expect "and leaves the disk alone" unchanged
done
for answers in '250\n\n' '250\n' '250\n250\n' '250\nyes\n'; do
  must_stop "$answers"
  expect "the size of a big disk does not erase it without 'erase'" says "Stopped. The stick is unchanged."
  expect "and leaves the disk alone" unchanged
done
expect "the password is not asked for until both are typed" test "$(passwords_asked)" = "$asked"

touch "$FAKES/a-disk-is-plugged-in"
must_stop '250\nerase\n'
expect "a disk plugged in beside a big one at the password prompt stops the run" says "The USB disks changed"
expect "and nothing is written" unchanged
rm "$FAKES/a-disk-is-plugged-in"

plugged_in disk13
must_finish '250\nerase\n'
expect "its size and then 'erase' write a big disk" written disk13
expect "no other disk was written" test "$(ls "$FAKES/dev")" = disk13
rm "$FAKES/dev/disk13"

plugged_in disk13 disk14
must_stop '250\nerase\n500\nerase\n'
expect "two big disks are named" says "  A backup drive, 250 GB"
expect "both of them" says "  Another backup drive, 500 GB"
expect "and neither is offered" never_says "size in GB"
expect "end of input where the owner is to press Enter stops the run" says "Stopped. Nothing was written."
expect "and nothing is written" unchanged

plugged_in disk12
must_stop 'erase\n'
expect "a disk of 131 GB is too big to pass for a stick" says "the size typed was not 131."
expect "and nothing is written" unchanged

plugged_in disk11
must_finish 'erase\n'
expect "a disk of 130 GB passes for a stick" written disk11
expect "no other disk was written" test "$(ls "$FAKES/dev")" = disk11
rm "$FAKES/dev/disk11"

plugged_in
must_stop '2000\nerase\n64\nerase\n'
expect "a disk that is not USB, is built in, or does not yet say which is never offered" never_says "the only USB disk"
expect "the owner is asked for a stick every time instead" test "$(grep -c "Plug the USB stick" "$log")" = 5
expect "and nothing is written" unchanged

plugged_in disk8
must_stop 'erase\n'
expect "a stick too small for the installer is refused before it is erased" says "is too small"
expect "and nothing is written" unchanged

plugged_in disk9
touch "$FAKES/the-stick-is-in-use"
must_stop 'erase\n'
expect "a stick that the Mac will not let go of is said to be that" says "The Mac is still using the stick"
expect "and nothing is written" unchanged
rm "$FAKES/the-stick-is-in-use"

touch "$FAKES/the-write-goes-wrong"
must_stop 'erase\n'
expect "a stick that reads back wrong stops the run" says "does not hold the installer whole"

echo "ok stick rehearsal"
