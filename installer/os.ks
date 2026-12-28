# Fedora's installer reads this from the USB stick and installs the signed image with it.
# installer/build.sh puts the named file in place of each @file@ line.

text
# A text install would otherwise leave the laptop booting to a console, where no account can sign in.
xconfig --startxonboot
lang en_US.UTF-8
keyboard --vckeymap=us --xlayouts=us
network --hostname=thinkpad
rootpw --lock
# Without this the installer copies Fedora's firewall zone to /etc, where later changes to it never arrive.
firewall --use-system-defaults
# The laptop turns itself off when the install is done, so the stick is pulled out of a machine that is off.
shutdown

# The installer's stick is never an NVMe disk, so this cannot name it.
ignoredisk --only-use=nvme*n1
zerombr
clearpart --all --initlabel
# No passphrase is given, so the installer asks for one.
autopart --type=btrfs --encrypted --luks-version=luks2

ostreecontainer --transport=registry --url=ghcr.io/amamparo/os:stable

# This runs before the installer reads anything above. With no way to the image it asks for a Wi-Fi network
# and its password, and it ends only once the image can be fetched, so the disk is not erased while the image
# is out of reach.
%pre --interpreter=/bin/bash --erroronfail
@installer/network.sh@
%end

# The installer fetches the image under its own policy, which accepts anything. This gives it the image's policy.
%pre --erroronfail
set -eu
umask 022
mkdir -p /etc/containers/registries.d /usr/share/pki/containers
cat > /etc/containers/policy.json << 'END'
@rootfs/usr/share/containers/policy.json@
END
cat > /etc/containers/registries.d/os.yaml << 'END'
@rootfs/usr/share/containers/registries.d/os.yaml@
END
cat > /usr/share/pki/containers/os.pub << 'END'
@rootfs/usr/share/pki/containers/os.pub@
END
%end

%post --erroronfail
set -eu
# The installer records the image as unverified. This records it as one whose every update must pass the policy.
bootc switch --mutate-in-place --enforce-container-sigpolicy --transport registry ghcr.io/amamparo/os:stable
grep -qx 'container-image-reference=ostree-image-signed:docker://ghcr.io/amamparo/os:stable' \
  /sysroot/ostree/deploy/*/deploy/*.origin
test "$(systemctl get-default)" = graphical.target
# The installer leaves a remote, named after the stateroot, in the repository's own config. Nothing uses it.
ostree remote delete --if-exists default
# The composefs root cannot be remounted with the options on this line. Anaconda stops writing it in 46.6.
sed -i '/^[^#[:space:]]\+[[:space:]]\+\/[[:space:]]/d' /etc/fstab
%end
