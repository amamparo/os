#!/bin/sh
# Rehearses installer/network.sh on a terminal of its own, with stand-ins for nmcli, curl, nm-online and sleep.
# The stand-ins answer only the commands the real ones were seen to answer in the installer.
set -u

[ -e installer/network.sh ] || exit 0
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
: > "$work/started"

cat > "$work/bin/curl" << 'FAKE'
#!/bin/sh
# 401 is the registry's answer, 200 a sign-in page's, and 000 is what curl prints when nothing answered.
[ "$*" = '--silent --output /dev/null --write-out %{http_code} --max-time 10 --retry 3 --retry-delay 2 --retry-all-errors https://ghcr.io/v2/' ] ||
  exit 2
exec cat "$STAGE/answer"
FAKE

cat > "$work/bin/nmcli" << 'FAKE'
#!/bin/sh
called=$(printf '<%s>' "$@")
printf '%s\n' "$called" >> "$STAGE/nmcli"
case $called in
  '<radio><wifi><on>') ;;
  '<--terse><--escape><no><--fields><SECURITY,SSID><device><wifi><list><--rescan><yes>')
    empty=$(cat "$STAGE/empty-scans")
    if [ "$empty" -gt 0 ]; then
      echo $((empty - 1)) > "$STAGE/empty-scans"
    else
      cat "$STAGE/networks"
    fi
    ;;
  '<connection><delete><id><installer-wifi>') rm -f "$STAGE/profile" ;;
  '<connection><add><save><no><type><wifi><con-name><installer-wifi><ssid>'*) : > "$STAGE/profile" ;;
  '<--wait><45><connection><up><id><installer-wifi><passwd-file>'*)
    for file; do :; done
    line=$(cat "$file")
    case $line in
      wifi-sec.psk:*) ;;
      *)
        echo 'Error: the stand-in nmcli knows a secret by no other name than wifi-sec.psk' >&2
        exit 2
        ;;
    esac
    # As nmcli reads the file: the secret follows its name, and loses the spaces at its ends and its escapes.
    secret=$(printf '%s\n' "${line#wifi-sec.psk:}" |
      sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/\\\([0-7][0-7][0-7]\)/\\0\1/g')
    printf '%b' "$secret" > "$STAGE/secret"
    if [ -e "$STAGE/profile" ] && cmp -s "$STAGE/secret" "$STAGE/password"; then
      cp "$STAGE/behind" "$STAGE/answer"
    else
      echo 'Error: Timeout expired (45 seconds)' >&2
      exit 3
    fi
    ;;
  *)
    echo "Error: the stand-in nmcli does not know this command" >&2
    exit 2
    ;;
esac
FAKE

printf '#!/bin/sh\n' | tee "$work/bin/nm-online" > "$work/bin/sleep"
chmod +x "$work/bin"/*

problem() { printf '%s\n' "$1" >> "$work/problems"; }

# begin <scenario> <networks in range, as nmcli lists them> <the password that joins>
begin() {
  scenario=$1
  stage=$work/stages/$1
  mkdir -p "$stage"
  printf '%s' "$2" > "$stage/networks"
  printf '%s' "$3" > "$stage/password"
  # What curl prints now, and what it prints once the network is joined.
  printf 000 > "$stage/answer"
  printf 401 > "$stage/behind"
  echo 0 > "$stage/empty-scans"
  : > "$stage/nmcli"
  : > "$stage/typed"
  : > "$stage/screen"
}

# What the terminal shows goes to $stage/screen. What the script prints anywhere else goes to out and err.
# A shell has its background jobs ignore Ctrl-C, and the installer does not, so env gives the script the default.
start() {
  mkfifo "$stage/keys"
  STAGE=$stage PATH=$work/bin:$PATH script --quiet --flush --return \
    --command "exec env --default-signal=INT bash installer/network.sh > $stage/out 2> $stage/err" /dev/null \
    < "$stage/keys" > "$stage/screen" 2>&1 &
  run=$!
  trap 'kill "$run" 2> /dev/null' EXIT
  # A key typed to a script that has ended would otherwise end the scenario without a word.
  trap '' PIPE
  exec 7> "$stage/keys"
}

# The one thing the script must never do: end while the image cannot be fetched.
ended_early() {
  kill -0 "$run" 2> /dev/null || [ "$(cat "$stage/answer")" = 401 ] || {
    problem "ended-early: in $scenario, installer/network.sh ended while the image could not be fetched"
    exit 1
  }
}

shows() {
  waited=0
  until grep -qF -e "$1" "$stage/screen"; do
    ended_early
    waited=$((waited + 1))
    if [ "$waited" -gt 50 ]; then
      problem "dialogue: in $scenario, the terminal did not show: $1"
      exit 1
    fi
    sleep 0.1
  done
}

never_showed() {
  ! grep -qF -e "$1" "$stage/screen" || problem "dialogue: in $scenario, the terminal showed: $1"
}

asked_nmcli() {
  grep -qxF -e "$1" "$stage/nmcli" || problem "dialogue: in $scenario, nmcli was not asked: $1"
}

# made_profile <the network's name and its options, as the stand-in nmcli records them>
made_profile() { asked_nmcli "<connection><add><save><no><type><wifi><con-name><installer-wifi><ssid>$1"; }

types() { printf '%s\n' "$1" >&7 2> /dev/null || ended_early; }

# picks <try> <answer>
picks() {
  shows "Try $1. Network number"
  types "$2"
}

# types_password <try> <password>
# The terminal stops showing what is typed a moment after the prompt appears.
# The second line recorded is the password as the script hands it to nmcli.
types_password() {
  shows "Try $1. Password"
  printf '%s\n' "$2" >> "$stage/typed"
  printf '%s\n' "$2" | sed -e 's/\\/\\134/g' -e 's/ /\\040/g' >> "$stage/typed"
  sleep 0.3
  types "$2"
}

# Ctrl-C, then Ctrl-D: each ends a script that has not prepared for it.
interrupts() {
  sleep 0.3
  printf '\003' >&7 2> /dev/null
  sleep 0.3
  printf '\004' >&7 2> /dev/null
}

finished() { : > "$stage/done"; }

ends() {
  wait "$run" || problem "dialogue: in $scenario, the script failed"
}

still_asking() {
  shows "$1"
  sleep 0.3
  ended_early
}

a_cable_that_works() {
  begin a_cable_that_works '' ''
  printf 401 > "$stage/answer"
  start
  shows 'The image can be fetched.'
  ends
  never_showed 'Network number'
  [ ! -s "$stage/nmcli" ] || problem "dialogue: in $scenario, nmcli was called although the image could be fetched"
  finished
}

no_network_in_range() {
  begin no_network_in_range '' ''
  start
  shows 'Nothing on the disk has changed.'
  shows 'No Wi-Fi network was found.'
  picks 1 ''
  picks 2 'home'
  picks 3 1
  shows 'Try 4. Network number'
  interrupts
  try=5
  while [ "$try" -lt 15 ]; do
    picks "$try" ''
    try=$((try + 1))
  done
  still_asking 'Try 15. Network number'
  never_showed 'Password'
  finished
}

a_wrong_password_then_the_right_one() {
  right='right\040pass: word '
  begin a_wrong_password_then_the_right_one 'WPA2:Neighbours
WPA2:Home: 5G
WPA2:Home: 5G
:
WPA1 WPA2:Old one
:Neighbours
' "$right"
  echo 2 > "$stage/empty-scans"
  start
  shows '  1  Neighbours  WPA2'
  shows '  2  Home:\ 5G  WPA2'
  shows '  3  Old\ one  WPA1 WPA2'
  shows '  4  Neighbours  no password'
  shows 'Try 1. Network number'
  never_showed '  5  '
  types 2
  types_password 1 'wrong-password-1'
  shows 'That did not work.'
  picks 2 2
  shows 'Try 2. Password'
  interrupts
  picks 3 2
  types_password 3 "$right"
  shows 'The image can be fetched.'
  ends
  made_profile '<Home: 5G><wifi-sec.key-mgmt><wpa-psk>'
  finished
}

every_kind_of_network() {
  begin every_kind_of_network 'WPA3:Newer
WPA2 802.1X:Office
WEP:Ancient
WPA2 WPA3:Mixed
WPA1:Oldest
:Open one
' ''
  start
  shows '  6  Open\ one  no password'
  picks 1 0
  picks 2 2
  picks 3 3
  picks 4 1
  types_password 4 'wrong-password-2'
  picks 5 4
  types_password 5 'wrong-password-3'
  picks 6 5
  types_password 6 'wrong-password-4'
  picks 7 6
  shows 'The image can be fetched.'
  ends
  never_showed 'Try 7. Password'
  asked_nmcli '<radio><wifi><on>'
  made_profile '<Newer><wifi-sec.key-mgmt><sae>'
  made_profile '<Mixed><wifi-sec.key-mgmt><wpa-psk>'
  made_profile '<Oldest><wifi-sec.key-mgmt><wpa-psk>'
  made_profile '<Open one>'
  [ "$(grep -c -e '<connection><add>' "$stage/nmcli")" = 4 ] ||
    problem "dialogue: in $scenario, a network of a kind the installer cannot join was tried"
  finished
}

a_network_with_a_sign_in_page() {
  begin a_network_with_a_sign_in_page 'WPA2:Hotel
' 'hotel-password-5'
  printf 200 > "$stage/behind"
  start
  picks 1 1
  types_password 1 'hotel-password-5'
  shows 'Joined.'
  still_asking 'Try 2. Network number'
  finished
}

a_hostile_network_name() {
  # shellcheck disable=SC2016
  name='$(touch "$STAGE/run-as-a-command")'
  begin a_hostile_network_name "$(printf 'WPA2:\033[2J\033[31mred\nWPA2:%s\nWPA2:back\\slash\n' "$name")
" 'hostile-password-6'
  start
  picks 1 3
  types_password 1 'wrong-password-7'
  picks 2 2
  types_password 2 'hostile-password-6'
  shows 'The image can be fetched.'
  ends
  made_profile '<back\slash><wifi-sec.key-mgmt><wpa-psk>'
  made_profile "<$name><wifi-sec.key-mgmt><wpa-psk>"
  [ ! -e "$stage/run-as-a-command" ] || problem "dialogue: in $scenario, a network's name was run as a command"
  ! grep -q -e "$(printf '\033')" "$stage/screen" ||
    problem "dialogue: in $scenario, a network's name sent a control code to the terminal"
  finished
}

# Each scenario has a terminal and a stage of its own, so they run side by side.
a_cable_that_works &
no_network_in_range &
a_wrong_password_then_the_right_one &
every_kind_of_network &
a_network_with_a_sign_in_page &
a_hostile_network_name &
wait

for scenario in a_cable_that_works no_network_in_range a_wrong_password_then_the_right_one every_kind_of_network \
  a_network_with_a_sign_in_page a_hostile_network_name; do
  stage=$work/stages/$scenario
  [ -e "$stage/done" ] || grep -qsF -e "in $scenario," "$work/problems" ||
    problem "dialogue: in $scenario, the rehearsal stopped before its end"
  [ ! -s "$stage/out" ] && [ ! -s "$stage/err" ] ||
    problem "copied-output: in $scenario, installer/network.sh wrote outside the terminal, and the installer copies that to the installed system"
  [ ! -s "$stage/typed" ] || {
    ! grep -qF -f "$stage/typed" "$stage"/screen "$stage"/nmcli "$stage"/out "$stage"/err 2> /dev/null ||
      problem "password-leak: in $scenario, a typed password reached the terminal, a command line or the script's output"
    [ -z "$(find /tmp -path "$work" -prune -o -type f -newer "$work/started" -exec grep -lF -f "$stage/typed" {} +)" ] ||
      problem "password-leak: in $scenario, a typed password was written to a file"
  }
  ! grep -e '<connection><add>' "$stage/nmcli" | grep -qv -e '<connection><add><save><no>' ||
    problem "saved-profile: in $scenario, the Wi-Fi profile was not made with 'save no', so the installer would copy it and its password to the installed system"
  ! grep -q -e '<device><wifi><connect>' "$stage/nmcli" ||
    problem "saved-profile: in $scenario, 'nmcli device wifi connect' was used, which saves the profile and its password"
done

[ -e "$work/problems" ] || exit 0
sort -u "$work/problems"
exit 1
