FROM ghcr.io/linuxserver/baseimage-alpine:3.24@sha256:7315b19a32460a84b4474993ef33065483ffec792fbc70dbe12eab918aa2bbf4
LABEL maintainer="6jarjar6"

# Healthy if the oldest peer handshake is at most 120s old.
# wg reports latest-handshakes as a human-readable duration ("1 hour ago",
# "never"), not an epoch, so the duration is converted to seconds (age).
# "never" and an empty result (wg0 missing) both fail the check, as they should.
HEALTHCHECK --start-period=60s CMD v="$(/etc/lib/wg_age.sh 2>/dev/null)"; [ -n "$v" ] && [ "$v" -le 120 ] || exit 1

COPY /root /

# Install bash (pinned; Renovate manages version bumps)
RUN apk add --no-cache bash=5.3.9-r1

# Set Bash as the default shell
SHELL ["/bin/bash", "-c"]

RUN chmod +x /etc/cont-init.d/* /etc/lib/wg_age.sh /etc/services.d/wireguard/* && \
    apk upgrade && \
    apk add --no-cache \
      wireguard-tools=1.0.20260223-r0 \
      curl=8.23.0-r0 \
      jq=1.8.2-r0 \
      iptables=1.8.13-r0 \
      conntrack-tools=1.4.9-r0 && \
    sed -i '/cmd sysctl -q net.ipv4.conf.all.src_valid_mark=1/s/^\(\t\)/\1# /' /usr/bin/wg-quick && \
    rm -rf /tmp/*
