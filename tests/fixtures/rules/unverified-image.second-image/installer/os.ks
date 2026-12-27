text
xconfig --startxonboot
rootpw --lock
ostreesetup --osname=fedora --remote=fedora --url=https://example.org/repo --ref=fedora/45/x86_64/silverblue --nogpg
autopart --type=btrfs --encrypted
ostreecontainer --transport=registry --url=ghcr.io/amamparo/os:stable

%pre --interpreter=/bin/bash --erroronfail
@installer/network.sh@
%end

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
bootc switch --mutate-in-place --enforce-container-sigpolicy --transport registry ghcr.io/amamparo/os:stable
%end
