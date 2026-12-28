ARG BASE=quay.io/fedora/fedora-silverblue:45
FROM ${BASE} AS stock

FROM ${BASE}

LABEL org.opencontainers.image.source=https://github.com/amamparo/os

# Versions float on purpose: the daily rebuild is how Fedora's updates arrive.
# hadolint ignore=DL3041
RUN dnf5 install --assumeyes nix nix-daemon busybox snapper && \
    dnf5 remove --assumeyes gnome-software-rpm-ostree && \
    dnf5 clean all && \
    rm -rf /run/dnf /var/cache/* /var/lib/dnf /var/log/*

COPY rootfs/ /

# The one unit that applies an update by rebooting is Fedora's, and nothing may start it.
RUN systemctl enable nix.mount nix-daemon.service os-update.timer fwupd-refresh.timer \
      os-health.path os-health.timer os-health-request.service \
      os-snapshots.service snapper-timeline.timer snapper-cleanup.timer && \
    ! systemctl is-enabled --quiet bootc-fetch-apply-updates.timer && \
    test "$(grep -rl -e '--apply' /usr/lib/systemd /etc/systemd)" = /usr/lib/systemd/system/bootc-fetch-apply-updates.service

# systemd only warns about a key it does not know, and says nothing about a drop-in for a unit that does not exist.
# It also reads units of Fedora's own on the way. A warning about one of those must not stop the daily build.
RUN --mount=type=tmpfs,target=/run \
    systemd-analyze verify --man=no /usr/lib/systemd/system/nix.mount /usr/lib/systemd/system/os-*.* \
      /usr/lib/systemd/system/snapper-timeline.service /usr/lib/systemd/system/snapper-timeline.timer \
      /usr/lib/systemd/system/snapper-cleanup.service /usr/lib/systemd/system/snapper-cleanup.timer > /run/problems 2>&1; \
    ! grep -E '(^|/)(nix\.mount|os-[^/:]*|snapper-[^/:]*\.d/os\.conf):' /run/problems || exit 1; \
    for drop_in in /usr/lib/systemd/system/*.d/os.conf; do test -e "${drop_in%.d/os.conf}" || exit 1; done

# /usr/libexec/os/health reads the date of the Fedora base from this line, which a reinstalled release package drops.
RUN grep -E "^OSTREE_VERSION='?[0-9]+\.[0-9]{8}\." /usr/lib/os-release

# Our policy.json replaces Fedora's whole, so a rule Fedora adds later has to be copied into ours by hand.
RUN --mount=type=bind,from=stock,source=/usr/share/containers/policy.json,target=/run/stock-policy.json \
    jq --exit-status --slurp '.[1].transports as $ours | .[0].transports | to_entries | all(.key as $transport | .value | to_entries | all(.value == $ours[$transport][.key]))' \
      /run/stock-policy.json /usr/share/containers/policy.json > /dev/null

RUN bootc container lint --fatal-warnings
