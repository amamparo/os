#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

builder=registry.fedoraproject.org/fedora:45@sha256:e8f557c53f9cf21c1d1ee7a48630a1ab719ce43e3d3685b3c09ece33954eae8e
fedora_iso=Fedora-Everything-netinst-x86_64-45-1.4.iso
fedora_iso_sha256=42abc36792f91575b2f541db19110cc661864819031e57cd5f5c9ec764ebbddf
fedora_iso_url=https://download.fedoraproject.org/pub/fedora/linux/releases/45/Everything/x86_64/iso/$fedora_iso
# The profile gives Silverblue's disk layout and leaves the first account to the first boot.
# The pause makes the installer wait for a key before it touches the disk.
boot_options='inst.profile=fedora-silverblue inst.pauseatsummary'
image=ghcr.io/amamparo/os

if [[ ${1:-} != --in-builder ]]; then
  out=${1:?usage: installer/build.sh <output directory>}
  mkdir -p "$out"
  runtime=$(command -v docker || command -v podman) || {
    echo "Building the installer needs docker or podman." >&2
    exit 1
  }
  # mkksiso rebuilds the stick's EFI partition through a loop device, and only on the ISO's own architecture.
  exec "$runtime" run --rm --privileged --platform linux/amd64 \
    --volume "$PWD:/src:ro,z" --volume "$(cd "$out" && pwd):/out:z" \
    "$builder" /src/installer/build.sh --in-builder
fi

kickstart_for() {
  awk '/^@.*@$/ {
    file = substr($0, 2, length($0) - 2)
    while ((status = (getline line < file)) > 0) print line
    if (status < 0) {
      print "installer/os.ks names " file ", which cannot be read" > "/dev/stderr"
      exit 1
    }
    close(file)
    next
  } { print }' installer/os.ks | sed "s|$image:stable|$image:$1|"
}

# iso_for <tag> <boot options> <ISO> [a script the installer runs before the kickstart's own]
iso_for() {
  local tag=$1 options=$2 iso=$3 first=${4:-} work
  work=$(mktemp -d)
  {
    [[ -z $first ]] || printf '%%pre --interpreter=/bin/bash --erroronfail\n%s\n%%end\n' "$(< "$first")"
    kickstart_for "$tag"
  } > "$work/os.ks"
  ksvalidator --version F45 "$work/os.ks"
  rm -f "$iso"
  mkksiso --ks "$work/os.ks" --cmdline "$options" "/out/$fedora_iso" "$iso"
}

dnf --quiet --assumeyes install lorax pykickstart

if ! sha256sum --check --status <<< "$fedora_iso_sha256  /out/$fedora_iso"; then
  curl --fail --silent --show-error --location --retry 5 --output "/out/$fedora_iso" "$fedora_iso_url"
  sha256sum --check <<< "$fedora_iso_sha256  /out/$fedora_iso"
fi

iso_for stable "$boot_options" /out/os-installer.iso
(cd /out && sha256sum os-installer.iso > os-installer.iso.sha256)

# The rehearsal drives the installer over the serial console, which is the one thing it adds.
# The two images the laptop must refuse stand in for the real one, to show that the installer refuses them too.
mkdir -p /out/rehearsal
for tag in stable test-unsigned test-foreign-key; do
  iso_for "$tag" "$boot_options console=ttyS0" "/out/rehearsal/$tag.iso"
done
# The owner installs over Wi-Fi. This one finds a simulated network in range, and no other way to the image.
iso_for stable "$boot_options console=ttyS0" /out/rehearsal/wifi.iso tests/access-point.sh
