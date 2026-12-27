#!/bin/bash
# Rehearsal only. installer/build.sh puts this in front of the kickstart of one rehearsal ISO, never the stick's.
# It gives the VM a Wi-Fi network to join: of two simulated radios, one becomes an access point that is bridged
# to the VM's network card. NetworkManager keeps the other radio and loses the card, so the only way to the
# image is the one the owner has: join the network.
exec &> /dev/tty
set -eux

nm-online -s -q -t 30 || true
wired=$(nmcli --terse --fields DEVICE,TYPE device | sed -n 's/:ethernet$//p')

mkdir -p /run/NetworkManager/conf.d
cat > /run/NetworkManager/conf.d/rehearsal.conf << 'END'
[keyfile]
unmanaged-devices=interface-name:wlan1;interface-name:access-point;type:ethernet
END
nmcli general reload conf
for _ in {1..30}; do
  [[ $(nmcli --get-values GENERAL.STATE device show "$wired") != *unmanaged* ]] || break
  sleep 1
done

modprobe mac80211_hwsim radios=2
for _ in {1..30}; do
  [[ ! -e /sys/class/net/wlan1 ]] || break
  sleep 1
done
# The simulated radio encrypts each frame itself and drops one with no room left at its end, which the kernel's
# short way of sending never leaves. A fragmentation limit turns the short way off, and this one splits nothing.
for radio in /sys/class/ieee80211/*; do
  iw phy "${radio##*/}" set frag 2346
done

ip link add access-point type bridge
echo 1 > /proc/sys/net/ipv6/conf/access-point/disable_ipv6
ip address flush dev "$wired"
ip link set "$wired" master access-point
ip link set "$wired" up
ip link set access-point up

# The key is derived from the network's name and the password that tests/install.sh types, as wpa_passphrase
# derives it, so the password itself is only ever typed.
cat > /tmp/access-point.conf << 'END'
network={
  ssid="rehearsal-wifi"
  mode=2
  frequency=2412
  key_mgmt=WPA-PSK
  proto=RSN
  pairwise=CCMP
  psk=4253ca11323baf68f473c81625338ac4a41ea4b4cb971d2f49982dfd5fed7d49
}
END
wpa_supplicant -B -i wlan1 -b access-point -c /tmp/access-point.conf -f /tmp/access-point.log
# A radio can join a bridge only once it is an access point.
for _ in {1..60}; do
  ! grep -q AP-ENABLED /tmp/access-point.log || break
  sleep 1
done
cat /tmp/access-point.log
ip link set wlan1 master access-point
nmcli device
ip -brief address

# With the card still a way out, the installer would never ask, and the rehearsal would prove nothing.
if curl --silent --output /dev/null --max-time 10 https://ghcr.io/v2/; then
  echo 'The image can still be fetched without joining the Wi-Fi network.'
  exit 1
fi
set +x
