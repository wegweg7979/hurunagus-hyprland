# hurunagus-hyprland:lean
#
# The same desktop as the flagship, built from the bare Fedora bootc base with
# nothing in it that a feature does not name. Published as
# ghcr.io/wegweg7979/hurunagus-hyprland:lean; the flagship is untouched and the
# installer/hurubase reach either image by address.
#
# Measured (throwaway containers, rpm -qa after each block):
#   fedora-bootc:45                 540 packages / 1.63 GB
#   this spec (all blocks + kernel) 1,470 packages / 6.47 GB
#   the flagship today              2,253 packages / 8.73 GB
# The kernel is no longer swapped in: this line runs the BASE's stock Fedora
# kernel, and full preemption is a boot argument shipped as
# build_files/lean/kargs.d/40-preempt-full.toml (Fedora's kernel is built
# CONFIG_PREEMPT_DYNAMIC=y with PREEMPT_LAZY as the default model). See
# docs/lean-line.md for the block-by-block ladder and what is deliberately
# absent.

FROM scratch AS ctx
COPY build_files /
COPY system_files /system_files
COPY system-flatpaks.list /system-flatpaks.list

# quay.io/fedora/fedora-bootc is the Fedora base WITHOUT the ublue layer: no
# GNOME desktop stack, no firefox, no ublue tooling. Every package this desktop
# needs is named in build_files/lean/packages/. Pinned BY DIGEST (2026-12-25:
# the then-:45) for reproducible builds; renovate proposes digest bumps. Note
# fedora-bootc:45 rolls daily and quay prunes the old digest, so a stale pin
# fails with "manifest unknown" until bumped.
FROM quay.io/fedora/fedora-bootc@sha256:7e2f11b6594020e7af7f4f3dd81009bb150704183aacd8fb37eba15a1f847c16

ARG ALL_BUST=0

### [IM]MUTABLE /opt
## Same reason as the flagship: RPMs that unpack into /opt (brave-origin) fail
## when /opt is a symlink. Harmless when it is already a real directory.
RUN if [ -L /opt ]; then rm /opt && mkdir /opt; elif [ ! -d /opt ]; then mkdir /opt; fi

### Phase 1/2 -- packages, payload, services, kernel args, initramfs
RUN --mount=type=bind,from=ctx,source=/,target=/ctx \
    --mount=type=cache,dst=/var/cache/libdnf5 \
    --mount=type=tmpfs,dst=/var/log \
    --mount=type=tmpfs,dst=/tmp \
    ALL_BUST="${ALL_BUST}" /ctx/lean/build.sh base

# Cleaning up what every dnf transaction recreated. Must be last: the initramfs
# rebuild and the dnf work in phase_base leave /run and /var caches behind.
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
    /usr/lib/os-release && \
    grep -q '^ID=fedora' /usr/lib/os-release && \
    grep -q '^NAME="hurunagus-hyprland-lean"' /usr/lib/os-release && \
    grep -q '^PRETTY_NAME="hurunagus-hyprland-lean"' /usr/lib/os-release

RUN bootc container lint
