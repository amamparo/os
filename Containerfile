ARG BASE=quay.io/fedora/fedora-silverblue:45
FROM ${BASE} AS stock

FROM ${BASE}

LABEL org.opencontainers.image.source=https://github.com/amamparo/os

# Versions float on purpose: the daily rebuild is how Fedora's updates arrive.
# hadolint ignore=DL3041
RUN dnf5 install --assumeyes --exclude=gnome-extensions-app nix nix-daemon busybox snapper tailscale google-roboto-fonts \
      gnome-shell-extension-appindicator gnome-shell-extension-blur-my-shell gnome-shell-extension-no-overview && \
    dnf5 remove --assumeyes gnome-software-rpm-ostree firefox firefox-langpacks && \
    dnf5 clean all && \
    rm -rf /run/dnf /var/cache/* /var/lib/dnf /var/lib/tailscale /var/log/*

# Claude Desktop, the one package that is not Fedora's (docs/decisions.md). Its repository is known to this step
# alone, for this package only and under this key only. None of the package's scripts run, it changes no other
# package, and none of its files may run as root or be where they would not update with the image.
# On Wayland its launcher switches off the sandbox of its browser engine, unless told not to.
# hadolint ignore=DL3041
RUN --mount=type=tmpfs,target=/tmp \
    app=claude-desktop-unofficial && \
    signer=87494CF73ACC0F23AA9557B86E29E413B912E0F1 && \
    site=https://pkg.claude-desktop-debian.dev && \
    curl --fail --silent --show-error --location --retry 5 --output /tmp/keys "$site/KEY.gpg" && \
    mkdir --mode 0700 /tmp/gnupg && \
    gpg --homedir /tmp/gnupg --quiet --import /tmp/keys && \
    gpg --homedir /tmp/gnupg --armor --export "$signer" > /tmp/key && \
    rpm --query --all > /tmp/before && \
    dnf5 install --assumeyes --setopt=tsflags=noscripts --repofrompath="$app,$site/rpm/\$basearch" --repo="$app" \
      --setopt="$app.includepkgs=$app" --setopt="$app.gpgkey=file:///tmp/key" \
      --setopt="$app.pkg_gpgcheck=1" --setopt="$app.repo_gpgcheck=1" "$app" && \
    rpmkeys --delete "$signer" && \
    rpm --query --all > /tmp/after && \
    sort --output /tmp/before /tmp/before && \
    sort --output /tmp/after /tmp/after && \
    comm -3 /tmp/before /tmp/after > /tmp/changed && \
    ! grep -v "^[[:space:]]$app-" /tmp/changed && \
    rpm --query --list "$app" > /tmp/files && \
    ! grep -vE "^/usr/(bin/$app|lib/$app(/.*)?|share/(applications|icons|metainfo)/.*)$" /tmp/files && \
    ! grep -E '/\.\.(/|$)' /tmp/files && \
    find "/usr/bin/$app" "/usr/lib/$app" -perm /6000 -exec chmod ug-s {} + && \
    capable=$(getcap -r "/usr/bin/$app" "/usr/lib/$app") && test -z "$capable" && \
    sed --in-place '2i export CLAUDE_FORCE_SANDBOX=1' "/usr/bin/$app" && \
    update-desktop-database /usr/share/applications && \
    gtk-update-icon-cache --force --quiet /usr/share/icons/hicolor && \
    dnf5 clean all && \
    rm -rf /run/dnf /var/cache/* /var/lib/dnf /var/log/*

COPY rootfs/ /
COPY flake.nix flake.lock /usr/share/os/flake/
COPY home/ /usr/share/os/flake/home/
COPY secrets/ /usr/share/os/flake/secrets/

# GNOME Shell leaves out an extension that does not name its version, and says so only in the journal.
# Blur my Shell below 75 stalls the sign-in on GNOME 51.
WORKDIR /usr/share/gnome-shell/extensions
RUN glib-compile-schemas --strict rectangle@amamparo/schemas && \
    gnome=$(rpm --query --queryformat '%{version}' gnome-shell) && gnome=${gnome%%.*} && \
    for extension in rectangle@amamparo appindicatorsupport@rgcjonas.gmail.com blur-my-shell@aunetx no-overview@fthx; do \
      jq --exit-status --arg gnome "$gnome" '."shell-version" | index($gnome)' "$extension/metadata.json" > /dev/null || exit 1; \
    done && \
    jq --exit-status '.version >= 75' blur-my-shell@aunetx/metadata.json > /dev/null
WORKDIR /

# /boot is mounted read-only here, so Fedora's note for the boot menu that a start went well fails every time.
RUN systemctl --global disable grub-boot-success.timer

# The one unit that applies an update by rebooting is Fedora's, and nothing may start it.
RUN systemctl enable nix.mount nix-daemon.service os-update.timer fwupd-refresh.timer \
      os-health.path os-health.timer os-health-request.service \
      os-snapshots.service snapper-timeline.timer snapper-cleanup.timer tailscaled.service && \
    systemctl --global enable os-home.timer os-report.path os-report.timer os-report-request.service && \
    ! systemctl is-enabled --quiet bootc-fetch-apply-updates.timer && \
    test "$(grep -rl -e '--apply' /usr/lib/systemd /etc/systemd)" = /usr/lib/systemd/system/bootc-fetch-apply-updates.service

# systemd only warns about a key it does not know, and says nothing about a drop-in for a unit that does not exist.
# It also reads units of Fedora's own on the way. A warning about one of those must not stop the daily build.
RUN --mount=type=tmpfs,target=/run \
    systemd-analyze verify --man=no /usr/lib/systemd/system/nix.mount /usr/lib/systemd/system/os-*.* \
      /usr/lib/systemd/system/snapper-timeline.service /usr/lib/systemd/system/snapper-timeline.timer \
      /usr/lib/systemd/system/snapper-cleanup.service /usr/lib/systemd/system/snapper-cleanup.timer > /run/problems 2>&1; \
    systemd-analyze verify --user --man=no /usr/lib/systemd/user/os-*.* >> /run/problems 2>&1; \
    ! grep -E '(^|/)(nix\.mount|os-[^/:]*|snapper-[^/:]*\.d/os\.conf):' /run/problems || exit 1; \
    for drop_in in /usr/lib/systemd/system/*.d/os.conf; do test -e "${drop_in%.d/os.conf}" || exit 1; done

# /usr/libexec/os/health reads the date of the Fedora base from this line, which a reinstalled release package drops.
RUN grep -E "^OSTREE_VERSION='?[0-9]+\.[0-9]{8}\." /usr/lib/os-release

# Our policy.json replaces Fedora's whole, so a rule Fedora adds later has to be copied into ours by hand.
RUN --mount=type=bind,from=stock,source=/usr/share/containers/policy.json,target=/run/stock-policy.json \
    jq --exit-status --slurp '.[1].transports as $ours | .[0].transports | to_entries | all(.key as $transport | .value | to_entries | all(.value == $ours[$transport][.key]))' \
      /run/stock-policy.json /usr/share/containers/policy.json > /dev/null

RUN bootc container lint --fatal-warnings
