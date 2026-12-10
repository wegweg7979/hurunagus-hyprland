#!/bin/bash
# hurunagus-hyprland:lean -- the same desktop, built from the bare Fedora bootc
# base with nothing in it that a feature does not name.
#
# Phases (Containerfile.lean runs each as its own layer):
#   base    repos, the package manifests, payload, services   (cacheable)
#   kernel  the CachyOS kernel swap + initramfs               (weekly)  -- reuses
#   sign    Secure Boot signing of the kernel                 (key)     -- the
#                                                                          flagship
#                                                                          build.sh
# There is NO resolver, NO EXCLUDED_PACKAGES and NO dnf5-remove trim block here
# on purpose: every package is named by the manifest of the block that needs it,
# so "nothing unused" stays true across upstream releases. The one exception is
# firmware for hardware the fleet does not have, which arrives from the base and
# is removed explicitly (see below).
set -euo pipefail
PHASE="${1:-base}"

LEAN_DIR=/ctx/lean

# A unit that is not in the image is skipped on purpose; a unit that IS present
# and cannot be enabled fails the build: that would ship a box whose service
# silently never starts.
enable_unit() {
    local unit="$1"
    if systemctl cat "${unit}" >/dev/null 2>&1; then
        if ! systemctl enable "${unit}"; then
            echo "error: could not enable ${unit}" >&2
            return 1
        fi
    fi
}

# One manifest -> one dnf5 transaction. Weak deps are OFF for the whole image:
# they were 705 MB of awscli/fluid-soundfont/nvidia-firmware on the measured
# build. The wanted ones are named explicitly in the manifests.
install_manifest() {
    local manifest="$1"
    mapfile -t packages < <(sed -e 's/#.*//' -e '/^[[:space:]]*$/d' "${manifest}")
    echo "::group:: ${manifest##*/}: ${#packages[@]} packages"
    dnf5 install -y --setopt=install_weak_deps=False "${packages[@]}"
    echo "::endgroup::"
}

phase_base() {
    echo "::group:: Repos"
    dnf5 install -y dnf5-plugins python3
    # omedora: Hyprland + the omarchy runtime. Kept enabled: its package helper
    # is what `omarchy-pkg-add` consults at runtime.
    dnf5 -y copr enable wegweg7979/omedora-4
    # mpv/ffmpeg with VA-API. Fedora has no mpv; hurutube/huruwave/huru-cam need it.
    dnf5 -y config-manager addrepo \
        --from-repofile=https://negativo17.org/repos/fedora-multimedia.repo
    dnf5 -y config-manager addrepo \
        --from-repofile=https://brave-browser-rpm-release.s3.brave.com/brave-browser.repo
    echo "::endgroup::"

    install_manifest "${LEAN_DIR}/packages/00-desktop.txt"
    install_manifest "${LEAN_DIR}/packages/10-omarchy.txt"

    echo "::group:: Enabling the app COPRs"
    mapfile -t app_pkgs < <(sed -e 's/#.*//' -e '/^[[:space:]]*$/d' "${LEAN_DIR}/packages/20-apps.txt")
    # The COPR list is the package list: one project per app, same name.
    for app in airgraph huruwave hurutube huru-calendar icloud-for-omarchy hyprglaze \
               flea radio-atlas omacontrol hurureplay hururebase huru-cam; do
        dnf5 -y copr enable "wegweg7979/${app}"
    done
    echo "::endgroup::"
    install_manifest "${LEAN_DIR}/packages/20-apps.txt"
    for app in airgraph huruwave hurutube huru-calendar icloud-for-omarchy hyprglaze \
               flea radio-atlas omacontrol hurureplay hururebase huru-cam; do
        dnf5 -y copr disable "wegweg7979/${app}"
    done

    install_manifest "${LEAN_DIR}/packages/30-host.txt"

    # Firmware for radios and GPUs no hurunagus box has. These arrive as part of
    # linux-firmware in the base, so no manifest can decline them.
    #   atheros-firmware    no box has an Atheros/Qualcomm-Atheros radio
    #                       (studiobox2 AX210 · mini CNVi + Realtek RTL8812BU ·
    #                       lounge-box wired only · MacBook Pro Broadcom)
    #   nvidia-gpu-firmware no box has an NVIDIA GPU
    # NOT removed, because a box needs them: iwlwifi-firmware (studiobox2, mini),
    # realtek-firmware (mini's dongle), cirrus-audio-firmware (MacBook codec).
    # brcmfmac-firmware also stays: the MacBook's BCM4360 runs the out-of-tree
    # `wl` driver (akmod-wl layered on that host), not brcmfmac, but trimming
    # firmware that costs nothing to keep is a risk with no payoff.
    echo "::group:: Removing firmware for hardware the fleet does not have"
    dnf5 remove -y atheros-firmware nvidia-gpu-firmware || true
    echo "::endgroup::"

    # Orphans the first real build proved are reachable by nothing. dnf5 remove
    # cannot express this: its solver drags unrelated consumers (gtk4, flea,
    # kde-connect) into the transaction, so rpm is asked instead -- it refuses on
    # a real Requires, which is the check wanted. No --nodeps (that would defeat
    # the point) and no "--nodeps=false" (invalid spelling: rpm exits with an
    # error that a trailing `|| true` would swallow silently -- that is exactly
    # how the first attempt removed nothing).
    #   python3-boto3 + python3-s3transfer + python3-botocore   124 MB
    #       boto3 is BASE Fedora cloud tooling, not a weak dep; the trio only
    #       requires itself, so `rpm -e --test` is silent on all three together.
    # NOT removed, and this is the trap the same audit caught:
    #   fluid-soundfont-lite-patches 186 MB <- wildmidi-libs <- libWildMidi.so.2,
    #   which gstreamer1-plugins-bad requires. `rpm -q --whatrequires wildmidi-libs`
    #   answers "nothing" because that edge is a soname dependency, not a package
    #   name. Cutting it would take gstreamer1-plugins-bad with it.
    echo "::group:: Removing orphaned cloud packages (124 MB)"
    rpm -e --noscripts python3-boto3 python3-s3transfer python3-botocore
    echo "::endgroup::"

    # ---------------------------------------------------------------------
    # cliamp -- the CLI music player. The flagship downloads it (soft-fail); here
    # a failed download fails the build, because "shipping without it" is a
    # silent feature loss and set -e is on. No upstream checksum is published,
    # so the hash below is the v2.4.0 asset pinned by hand.
    # ---------------------------------------------------------------------
    CLIAMP_URL="https://github.com/bjarneo/cliamp/releases/download/v2.4.0/cliamp-linux-amd64"
    CLIAMP_SHA256="2ee17d8f613d9dd23d124b8f5580111610f5aa396b20f2818e388f7b7a227152"
    echo "::group:: Installing cliamp (CLI music player)"
    curl -fsSL -o /tmp/cliamp "${CLIAMP_URL}"
    echo "${CLIAMP_SHA256}  /tmp/cliamp" | sha256sum -c -
    install -Dm0755 /tmp/cliamp /usr/bin/cliamp
    rm -f /tmp/cliamp
    echo "::endgroup::"

    # ---------------------------------------------------------------------
    # yt-dlp PO token provider. Same pinned release, hash and placement rules
    # as the flagship's build.sh (which documents why openssl3-libs is
    # installed here, after the package transaction, and why the --version
    # check is not optional). Keep the two blocks in sync until this line
    # becomes the only one.
    # ---------------------------------------------------------------------
    BGUTIL_POT_VERSION="v0.8.1"
    BGUTIL_POT_URL="https://github.com/jim60105/bgutil-ytdlp-pot-provider-rs/releases/download/${BGUTIL_POT_VERSION}"
    BGUTIL_POT_ZIP_SHA256="99fd83b98fa93b193d6a3b69dc74410d76e7a2b889868c54d16121cac9060344"
    echo "::group:: PO token provider (bgutil-pot ${BGUTIL_POT_VERSION})"
    curl -fsSL -o /tmp/bgutil-pot "${BGUTIL_POT_URL}/bgutil-pot-linux-x86_64"
    echo "e7c264a574fa2705b6e5dc62283a8a4e80130f27b9d7e9df44e6b09aa6151a87  /tmp/bgutil-pot" | sha256sum -c -
    install -Dm0755 /tmp/bgutil-pot /usr/bin/bgutil-pot
    rm -f /tmp/bgutil-pot
    /usr/bin/bgutil-pot --version
    curl -fsSL -o /tmp/bgutil-pot-plugin.zip "${BGUTIL_POT_URL}/bgutil-ytdlp-pot-provider-rs.zip"
    echo "${BGUTIL_POT_ZIP_SHA256}  /tmp/bgutil-pot-plugin.zip" | sha256sum -c -
    mkdir -p /usr/share/yt-dlp/plugins/bgutil-ytdlp-pot-provider
    python3 -c 'import zipfile, sys; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' \
        /tmp/bgutil-pot-plugin.zip /usr/share/yt-dlp/plugins/bgutil-ytdlp-pot-provider
    rm -f /tmp/bgutil-pot-plugin.zip
    test -f /usr/share/yt-dlp/plugins/bgutil-ytdlp-pot-provider/yt_dlp_plugins/extractor/getpot_bgutil_http.py
    echo "::endgroup::"

    # ---------------------------------------------------------------------
    # Payload. Identical to the flagship's: the look, the bar plugins, the menu,
    # the payload replay, the SDDM theme and the units all live in system_files.
    # ---------------------------------------------------------------------
    echo "::group:: Copying Hurunagus system files"
    cp -avf /ctx/system_files/. /
    chmod 0755 /usr/bin/omarchy-hurunagus-configs
    echo "::endgroup::"

    echo "::group:: Caching the Hurunagus font"
    test -f /usr/share/fonts/hurunagus/HuruPixel-Regular.ttf
    fc-cache -f /usr/share/fonts/hurunagus
    echo "::endgroup::"

    echo "::group:: Seeding /etc/skel from the Hurunagus config payload"
    while IFS= read -r -d '' entry; do
        rel="${entry#/usr/share/hurunagus/config/}"
        mkdir -p "/etc/skel/${rel%/*}"
        rm -f "/etc/skel/${rel}"
        cp -a "${entry}" "/etc/skel/${rel}"
    done < <(find /usr/share/hurunagus/config -mindepth 1 \( -type f -o -type l \) -print0)
    chown -R root:root /etc/skel
    echo "::endgroup::"

    echo "::group:: Mirroring the SDDM theme into Omarchy's defaults"
    mkdir -p /usr/share/omarchy/default/sddm
    rm -rf /usr/share/omarchy/default/sddm/omarchy
    chown -R root:root /usr/share/sddm/themes/omarchy
    chmod -R go-w /usr/share/sddm/themes/omarchy
    cp -a /usr/share/sddm/themes/omarchy /usr/share/omarchy/default/sddm/omarchy
    echo "::endgroup::"

    # One Hyprland login session only.
    rm -f /usr/share/wayland-sessions/omedora.desktop \
          /usr/share/wayland-sessions/hyprland.desktop \
          /usr/share/wayland-sessions/hyprland-uwsm.desktop

    echo "::group:: Enabling services"
    for dm in gdm.service gdm3.service lightdm.service greetd.service ly.service; do
        systemctl cat "${dm}" >/dev/null 2>&1 && systemctl disable "${dm}" >/dev/null 2>&1 || true
    done
    rm -f /etc/systemd/system/display-manager.service
    systemctl enable sddm.service
    enable_unit NetworkManager.service
    enable_unit bluetooth.service
    enable_unit sshd.service
    enable_unit avahi-daemon.service          # fleetmsg resolves peers over mDNS
    enable_unit systemd-oomd.service
    # The ones the VM test proved: power-profiles-daemon backs
    # org.freedesktop.UPower.PowerProfiles (the bar's profile widget) natively,
    # firewalld is the fleet's network policy, thermald/intel_lpmd are the
    # thermal daemons.
    enable_unit power-profiles-daemon.service
    enable_unit firewalld.service
    enable_unit thermald.service
    enable_unit intel_lpmd.service
    enable_unit podman.socket
    enable_unit virtqemud.socket
    enable_unit virtnetworkd.socket
    enable_unit btrfsmaintenance-refresh.path
    enable_unit btrfs-scrub.timer
    # libvirt's default NAT network, baked from the RPM's own XML (the RPM's
    # %post cannot run virsh inside the build container).
    if [[ -f /usr/share/libvirt/networks/default.xml ]]; then
        install -Dm0644 /usr/share/libvirt/networks/default.xml /etc/libvirt/qemu/networks/default.xml
        install -d /etc/libvirt/qemu/networks/autostart
        ln -sfn ../default.xml /etc/libvirt/qemu/networks/autostart/default.xml
    fi
    systemctl enable add-default-user-groups.service
    systemctl --global enable add-hermes-agent.service
    # NOT enabled on purpose: flatpak-system-install.service. Flatpaks are the
    # user's choice on this line; the image ships flatpak and nothing else.
    systemctl set-default graphical.target

    # Btrfs maintenance periods (scrub only) from the payload's /etc/default.
    if [[ -x /usr/share/btrfsmaintenance/btrfsmaintenance-refresh-cron.sh ]]; then
        /usr/share/btrfsmaintenance/btrfsmaintenance-refresh-cron.sh systemd-timer
    fi

    # bootc-image-builder builds the Anaconda environment from /etc/yum.repos.d
    # alone; F45 keeps its base repos in /usr/share/dnf5/repos.d.
    install -m 0644 /usr/share/dnf5/repos.d/fedora.repo \
                    /usr/share/dnf5/repos.d/fedora-updates.repo \
                    /usr/share/dnf5/repos.d/fedora-cisco-openh264.repo \
                    /etc/yum.repos.d/
    echo "::endgroup::"

    echo "::group:: Cleaning up"
    # bootc container lint flags files left in /var that tmpfiles.d does not own:
    # the dnf repodata cache, the ldconfig aux cache and the swcatalog cache.
    rm -rf /run/dnf /run/selinux-policy /run/tuned /var/lib/dnf /var/lib/rpm-state \
           /var/cache/ldconfig/aux-cache /var/cache/swcatalog \
           /var/log/dnf.log /var/log/dnf.librepo.log /var/log/dnf.rpm.log /var/log/hawkey.log
    echo "::endgroup::"
}

case "${PHASE}" in
    base)
        phase_base
        ;;
    kernel|sign)
        # The kernel swap and its Secure Boot signing are the flagship's, reused
        # verbatim (one implementation, two images).
        exec bash /ctx/build.sh "${PHASE}"
        ;;
    clean)
        # Runs LAST, after the kernel phase has used dnf again. /run/dnf and the
        # /var caches are recreated by every transaction, so cleaning them in
        # phase_base is not enough -- that is what the first build's
        # nonempty-run-tmp lint warning was reporting.
        rm -rf /run/dnf /run/gluster \
               /var/lib/dnf /var/cache/ldconfig/aux-cache /var/cache/swcatalog \
               /var/cache/libX11 /var/cache/libvirt \
               /var/log/dnf.log /var/log/dnf.librepo.log /var/log/dnf.rpm.log /var/log/hawkey.log
        ;;
    *)
        echo "lean/build.sh: unknown phase '${PHASE}' (expected base|kernel|sign|clean)" >&2
        exit 1
        ;;
esac
