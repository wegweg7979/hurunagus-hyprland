# hurunagus-hyprland:lean
#
# The same desktop as the flagship, built from the bare Fedora bootc base with
# nothing in it that a feature does not name. Published as
# ghcr.io/wegweg7979/hurunagus-hyprland:lean; the flagship is untouched and the
# installer/hurubase reach either image by address.
#
# Measured (throwaway containers, rpm -qa after each block):
#   fedora-bootc:45                540 packages / 1.63 GB
#   this spec (all blocks + kernel) 1,470 packages / 6.47 GB
#   the flagship today              2,253 packages / 8.73 GB
# See docs/lean-line.md for the block-by-block ladder and what is deliberately
# absent.

FROM scratch AS ctx
COPY build_files /
COPY system_files /system_files

# quay.io/fedora/fedora-bootc is the Fedora base WITHOUT the ublue layer: no
# GNOME desktop stack, no firefox, no ublue tooling. Every package this desktop
# needs is named in build_files/lean/packages/. Pin a dated tag here if a
# reproducible build is wanted.
FROM quay.io/fedora/fedora-bootc:45

ARG ALL_BUST=0
ARG KERNEL_BUST=0
ARG KERNEL_PIN=7.3.8-1.cachyos1.fc45

### [IM]MUTABLE /opt
## Same reason as the flagship: RPMs that unpack into /opt (brave-origin) fail
## when /opt is a symlink. Harmless when it is already a real directory.
RUN [ -L /opt ] && rm /opt && mkdir /opt || true

### Phase 1/3 -- packages, payload, services
RUN --mount=type=bind,from=ctx,source=/,target=/ctx \
    --mount=type=cache,dst=/var/cache/libdnf5 \
    --mount=type=tmpfs,dst=/var/log \
    --mount=type=tmpfs,dst=/tmp \
    ALL_BUST="${ALL_BUST}" /ctx/lean/build.sh base

### Phase 2/3 -- CachyOS kernel swap, pinned, and its initramfs
## Reuses the flagship's phase verbatim: one implementation, two images.
RUN --mount=type=bind,from=ctx,source=/,target=/ctx \
    --mount=type=cache,dst=/var/cache/libdnf5 \
    --mount=type=tmpfs,dst=/var/log \
    --mount=type=tmpfs,dst=/tmp \
    ALL_BUST="${ALL_BUST}" KERNEL_BUST="${KERNEL_BUST}" KERNEL_PIN="${KERNEL_PIN}" \
    /ctx/lean/build.sh kernel

### Phase 3/3 -- Secure Boot signing (own layer: the layer cache cannot see the
## secret, and a cached kernel layer must never ship unsigned)
ARG SB_SIGNING=on
RUN --mount=type=bind,from=ctx,source=/,target=/ctx \
    --mount=type=cache,dst=/var/cache/libdnf5 \
    --mount=type=tmpfs,dst=/var/log \
    --mount=type=tmpfs,dst=/tmp \
    --mount=type=secret,id=sb_signing_key,required=false \
    SB_SIGNING="${SB_SIGNING}" \
    SB_SIGNING_KEY_FILE=/run/secrets/sb_signing_key \
    /ctx/lean/build.sh sign

# Cleaning up what every dnf transaction recreated. Must be the last phase: the
# kernel phase runs dnf again after phase_base's own cleanup.
RUN --mount=type=bind,from=ctx,source=/,target=/ctx \
    /ctx/lean/build.sh clean

# Branding. ID/ID_LIKE stay fedora so omarchy-distro and every distro-conditional
# in the payload keep taking the Fedora branch.
RUN sed -i \
    -e 's/^ID=.*/ID=fedora/' \
    -e 's/^ID_LIKE=.*/ID_LIKE="fedora"/' \
    -e 's/^NAME=.*/NAME="hurunagus-hyprland-lean"/' \
    -e 's/^PRETTY_NAME=.*/PRETTY_NAME="hurunagus-hyprland-lean"/' \
    -e 's/^DEFAULT_HOSTNAME=.*/DEFAULT_HOSTNAME="hurunagus"/' \
    /usr/lib/os-release

RUN bootc container lint
