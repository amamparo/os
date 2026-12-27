#!/bin/bash
# Runs before the installer reads the rest of the kickstart, and ends only once the image can be fetched.
# Everything goes to the terminal. What a %pre script prints is copied to the installed system.
set -u
# Anaconda ignores Ctrl-C but gives its scripts the default, which would end the install.
trap '' INT
exec 3<> /dev/tty || exit 1
export LC_ALL=C.UTF-8

say() { printf '%s\n' "$*" >&3; }

# The registry answers 401 to anyone who has not signed in. A Wi-Fi sign-in page cannot give that answer.
online() {
  say 'Checking that the image can be fetched.'
  [[ $(curl --silent --output /dev/null --write-out '%{http_code}' --max-time 10 \
    --retry 3 --retry-delay 2 --retry-all-errors https://ghcr.io/v2/) == 401 ]]
}

join() {
  local line security ssid number key password='' names=() securities=()
  local -A listed=()
  say 'Looking for Wi-Fi networks.'
  nmcli radio wifi on > /dev/null 2>&1
  # The first scans after the radio comes up can find nothing.
  for _ in {1..6}; do
    while IFS= read -r line; do
      security=${line%%:*} ssid=${line#*:}
      [[ -n $ssid && -z ${listed[$line]+x} ]] || continue
      listed[$line]=1 names+=("$ssid") securities+=("$security")
    done < <(nmcli --terse --escape no --fields SECURITY,SSID device wifi list --rescan yes 2> /dev/null)
    ((${#names[@]} == 0)) || break
    sleep 3
  done
  # %q keeps a network's name from sending control codes to the screen.
  for number in "${!names[@]}"; do
    printf '%3d  %q  %s\n' $((number + 1)) "${names[number]}" "${securities[number]:-no password}" >&3
  done
  ((${#names[@]})) || say 'No Wi-Fi network was found.'

  printf 'Try %d. Network number, or Enter to look again: ' "$try" >&3
  IFS= read -r number <&3 || { sleep 5; return; }
  [[ $number =~ ^[1-9][0-9]{0,2}$ ]] && ((number <= ${#names[@]})) || return
  ssid=${names[number - 1]}
  case ${securities[number - 1]} in
    *802.1X*) key=unsupported ;;
    *WPA1* | *WPA2*) key=wpa-psk ;;
    *WPA3*) key=sae ;;
    '') key= ;;
    *) key=unsupported ;;
  esac
  if [[ $key == unsupported ]]; then
    say 'The installer cannot join that kind of network. A phone hotspot is one it can join.'
    return
  fi
  if [[ -n $key ]]; then
    printf 'Try %d. Password (nothing shows as you type): ' "$try" >&3
    IFS= read -rs password <&3
    say
    # nmcli undoes backslash escapes in a password file and trims the spaces at its ends.
    password=${password//\\/\\134}
    password=${password// /\\040}
  fi

  say 'Joining. This takes up to a minute.'
  # Anaconda copies saved profiles, password included, to the installed system. This one is never saved.
  nmcli connection delete id installer-wifi > /dev/null 2>&1
  if nmcli connection add save no type wifi con-name installer-wifi ssid "$ssid" \
    ${key:+wifi-sec.key-mgmt "$key"} > /dev/null 2>&3 &&
    nmcli --wait 45 connection up id installer-wifi \
      passwd-file <(printf 'wifi-sec.psk:%s\n' "$password" | tee -a /tmp/installer-wifi) > /dev/null 2>&3; then
    say 'Joined.'
  else
    nmcli connection delete id installer-wifi > /dev/null 2>&1
    say 'That did not work. The password may be wrong, or the network gave no address.'
  fi
}

nm-online -s -q -t 30
try=1
until online; do
  say 'The image cannot be fetched yet. Nothing on the disk has changed.'
  say 'To give up, hold the power button until the laptop turns off.'
  join
  try=$((try + 1))
done
say 'The image can be fetched.'
