ARG BASE=quay.io/fedora/fedora-silverblue:45
FROM ${BASE} AS stock

FROM ${BASE}

LABEL org.opencontainers.image.source=https://github.com/amamparo/os

# Versions float on purpose: the daily rebuild is how Fedora's updates arrive.
# hadolint ignore=DL3041
RUN dnf5 install --assumeyes nix nix-daemon busybox && \
    dnf5 remove --assumeyes gnome-software-rpm-ostree && \
    dnf5 clean all && \
    rm -rf /run/dnf /var/cache/* /var/lib/dnf /var/log/*

COPY rootfs/ /

# The one unit that applies an update by rebooting is Fedora's, and nothing may start it.
RUN systemctl enable nix.mount nix-daemon.service os-update.timer fwupd-refresh.timer && \
    ! systemctl is-enabled --quiet bootc-fetch-apply-updates.timer && \
    test "$(grep -rl -e '--apply' /usr/lib/systemd /etc/systemd)" = /usr/lib/systemd/system/bootc-fetch-apply-updates.service

# Our policy.json replaces Fedora's whole, so a rule Fedora adds later has to be copied into ours by hand.
RUN --mount=type=bind,from=stock,source=/usr/share/containers/policy.json,target=/run/stock-policy.json \
    jq --exit-status --slurp '.[1].transports as $ours | .[0].transports | to_entries | all(.key as $transport | .value | to_entries | all(.value == $ours[$transport][.key]))' \
      /run/stock-policy.json /usr/share/containers/policy.json > /dev/null

RUN bootc container lint --fatal-warnings
