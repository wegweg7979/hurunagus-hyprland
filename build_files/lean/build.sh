#!/bin/bash
# hurunagus-hyprland:lean -- the same desktop, built from the bare Fedora bootc
# base with nothing in it that a feature does not name.
#
# The kernel is the BASE image's stock Fedora kernel (quay.io/fedora/fedora-bootc)
# -- nothing in this line swaps it. Two consequences worth knowing before editing:
#   * `preempt=full` is a BOOT ARGUMENT, not a rebuild: Fedora's kernel is built
#     CONFIG_PREEMPT_DYNAMIC=y with PREEMPT_LAZY as the default model, so the
#     kargs.d drop-in installed in phase_base restores full preemption (which is
#     what the CachyOS kernel built in, and why leaving this out is a silent
#     behaviour change rather than a visible one).
#   * the base builds an initramfs for its own kernel before this build runs, so
#     the plymouth theme and plymouthd.conf that arrive with the payload are NOT
#     in it until dracut runs here. phase_base rebuilds it for that reason alone.
#
# Phases (Containerfile.lean runs each as its own layer):
#   base    repos, the package manifests, payload, services, initramfs (cacheable)
#   clean   the /run and /var caches every dnf transaction recreates  (last)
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

    echo "::group:: Checking the Qt stack against the apps' private API"
    # QML apps link Qt's PRIVATE API, whose symbols are versioned per MINOR release,
    # so an app built in COPR against a newer Qt cannot install beside an older one
    # -- and dnf does not fail, it silently settles for the newest build that still
    # fits (measured: THIS line shipped huruwave 0.2.3 while 0.4.2 was published).
    # Forcing a Qt upgrade here instead is worse than checking, and that is measured
    # too: dnf answered a forced move by DOWNGRADING whatever was still linked to the
    # old minor -- quickshell 0.3.2 -> 0.2.1 from Fedora, the shell regressed, and the
    # build went green and published it. Qt follows the apps when they install fresh;
    # this asserts the result and refuses to publish either failure.
    # Every substitution below ends in `|| true`: this script runs under `set -euo
    # pipefail`, and a `grep` that matches nothing exits 1 -- on an ASSIGNMENT that
    # aborts the whole build with no error line at all. Measured on the flagship
    # (same flag set): the first version of this check killed a run mutely.
    qt_minor="$(rpm -q --qf '%{VERSION}' qt6-qtbase 2>/dev/null | cut -d. -f1-2 || true)"
    installed_shell="$(rpm -q --qf '%{VERSION}' quickshell 2>/dev/null || true)"
    echo "  qt6-qtbase $(rpm -q --qf '%{VERSION}-%{RELEASE}' qt6-qtbase 2>/dev/null || true), quickshell ${installed_shell}"
    mismatched=()
    while read -r pkg_name; do
        [ -n "${pkg_name}" ] || continue
        needed="$(rpm -qR "${pkg_name}" 2>/dev/null | grep -oE 'Qt_6\.[0-9]+_PRIVATE_API' | sort -u | head -1 || true)"
        if [ -n "${needed}" ] && [ "${needed}" != "Qt_${qt_minor}_PRIVATE_API" ]; then
            mismatched+=("${pkg_name}: needs ${needed}, image carries Qt ${qt_minor}")
        fi
    done < <(rpm -qa --qf '%{NAME}\n' || true)
    newest_shell="$(dnf5 -q repoquery --available --latest-limit=1 --qf '%{VERSION}' quickshell 2>/dev/null | head -1 || true)"
    stale_shell=0
    if [ -n "${newest_shell}" ] && [ "${newest_shell}" != "${installed_shell}" ]; then stale_shell=1; fi
    if [ "${#mismatched[@]}" -gt 0 ] || [ "${stale_shell}" = "1" ]; then
        echo "::error::refusing to publish: Qt private-API mismatch, or a stale desktop shell"
        if [ "${#mismatched[@]}" -gt 0 ]; then printf '  %s\n' "${mismatched[@]}"; fi
        if [ "${stale_shell}" = "1" ]; then
            echo "  quickshell installed ${installed_shell}, newest published ${newest_shell}"
        fi
        exit 1
    fi
    echo "::endgroup::"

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
    # Filtered to installed names first: one absent name used to error the
    # whole transaction behind || true, silently trimming nothing.
    fw_trim=()
    for pkg in atheros-firmware nvidia-gpu-firmware; do
        if rpm -q "${pkg}" >/dev/null 2>&1; then fw_trim+=("${pkg}"); fi
    done
    if ((${#fw_trim[@]})); then
        dnf5 remove -y "${fw_trim[@]}"
    else
        echo "firmware trim: neither package installed; nothing to do"
    fi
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
    # Filtered to installed names: if a future base drops the trio, this is a
    # cosmetic trim and must not kill the build.
    orphan_trim=()
    for pkg in python3-boto3 python3-s3transfer python3-botocore; do
        if rpm -q "${pkg}" >/dev/null 2>&1; then orphan_trim+=("${pkg}"); fi
    done
    if ((${#orphan_trim[@]})); then
        rpm -e --noscripts "${orphan_trim[@]}"
    else
        echo "orphan trim: trio not installed; nothing to do"
    fi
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
    # Speech output: the Azure neural voice (`omarchy read`, speech-dispatcher).
    # Same block as the flagship's build.sh — kept in step with it the way the
    # bgutil block above is, because Containerfile.lean runs THIS script.
    # ---------------------------------------------------------------------
    echo "::group:: Vendoring edge-tts for the Azure neural voice"
    dnf5 install -y python3-pip
    python3 -m venv /usr/lib/hurunagus/edge-tts
    # Pinned exact (see flagship); dependencies still float.
    /usr/lib/hurunagus/edge-tts/bin/pip install --no-cache-dir --disable-pip-version-check "edge-tts==7.4.2"
    test -x /usr/lib/hurunagus/edge-tts/bin/edge-tts
    echo "edge-tts: $(/usr/lib/hurunagus/edge-tts/bin/edge-tts --version)"
    echo "::endgroup::"

    echo "::group:: Registering the edge-tts speech-dispatcher module"
    # speech-dispatcher is a named lean package (packages/30-host.txt); the
    # existence guard keeps a build alive if that ever changes. But a present
    # file whose anchors moved must fail named, not die on a bare grep -q.
    if [[ -f /etc/speech-dispatcher/speechd.conf ]]; then
        sed -i 's|^AddModule "espeak-ng".*|&\nAddModule "edge"      "sd_generic"  "edge-tts.conf"|' \
            /etc/speech-dispatcher/speechd.conf
        sed -i 's|^LogLevel .*|&\nDefaultModule "edge"|' /etc/speech-dispatcher/speechd.conf
        if ! grep -q '^AddModule "edge"' /etc/speech-dispatcher/speechd.conf; then
            echo "error: speechd.conf anchor AddModule \"espeak-ng\" not found; edge module NOT registered (upstream format change?)" >&2
            exit 1
        fi
        if ! grep -q '^DefaultModule "edge"' /etc/speech-dispatcher/speechd.conf; then
            echo "error: speechd.conf LogLevel anchor not found; DefaultModule edge NOT set (upstream format change?)" >&2
            exit 1
        fi
    else
        echo "warning: speech-dispatcher is not in this image; skipping module registration" >&2
    fi
    echo "::endgroup::"

    # ---------------------------------------------------------------------
    # Payload. Identical to the flagship's: the look, the bar plugins, the menu,
    # the payload replay, the SDDM theme and the units all live in system_files.
    # ---------------------------------------------------------------------
    echo "::group:: Copying Hurunagus system files"
    cp -avf /ctx/system_files/. /
    chmod 0755 /usr/bin/omarchy-hurunagus-configs
    # Payload flatpaks list, generated from the repo-root single source (same
    # block as the flagship's; cp above no longer carries a tracked copy).
    {
        echo "# Flatpaks this image suggests. hurureplay's Flatpaks tab reads this file;"
        echo "# nothing is installed unless someone ticks it. Installs are --user."
        echo "# Format: one flatpak id per line, optional '  # summary' after it."
        cat /ctx/system-flatpaks.list
    } > /usr/share/hurunagus/flatpaks.list
    echo "::endgroup::"

    echo "::group:: Caching the Hurunagus font"
    test -f /usr/share/fonts/hurunagus/HuruPixel-Regular.ttf
    fc-cache -f /usr/share/fonts/hurunagus
    echo "::endgroup::"

    echo "::group:: Seeding /etc/skel from the Hurunagus config payload"
    while IFS= read -r -d '' entry; do
        rel="${entry#/usr/share/hurunagus/config/}"
        mkdir -p "/etc/skel/$(dirname -- "${rel}")"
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

    # ---------------------------------------------------------------------
    # Boot-time kernel arguments. The kernel itself is the base's stock Fedora
    # build (CONFIG_PREEMPT_DYNAMIC=y, PREEMPT_LAZY default), so full preemption
    # is a kargs.d drop-in rather than a kernel to maintain: bootc applies it on
    # install and on upgrade, on every box the image lands on.
    # ---------------------------------------------------------------------
    echo "::group:: Full preemption at boot (bootc kargs.d)"
    install -Dm0644 "${LEAN_DIR}/kargs.d/40-preempt-full.toml" \
        /usr/lib/bootc/kargs.d/40-preempt-full.toml
    test -f /usr/lib/bootc/kargs.d/40-preempt-full.toml
    echo "::endgroup::"

    # ---------------------------------------------------------------------
    # Rebuild the stock kernel's initramfs. The base image built one before this
    # build started, so the plymouth theme, its plymouthd.conf and anything else
    # the payload ships for early boot are absent from it until dracut runs here.
    # Same invocation the flagship's kernel phase uses, minus the swap itself.
    # ---------------------------------------------------------------------
    echo "::group:: Regenerating the initramfs for the stock kernel"
    mapfile -t KERNEL_DIRS < <(find /usr/lib/modules -mindepth 1 -maxdepth 1 -type d | sort)
    if (( ${#KERNEL_DIRS[@]} != 1 )); then
        printf 'expected exactly one /usr/lib/modules entry, found %s\n' \
            "${#KERNEL_DIRS[@]}" >&2
        printf 'This line ships no kernel swap, so a second kernel means a package pulled one in; kernel-devel-matched resolving to a version other than the base kernel-core is the usual cause.\n' >&2
        exit 1
    fi
    KERNEL_VERSION="$(basename "${KERNEL_DIRS[0]}")"
    DRACUT_NO_XATTR=1 dracut \
        --no-hostonly \
        --kver "${KERNEL_VERSION}" \
        --reproducible \
        --add ostree \
        -f "${KERNEL_DIRS[0]}/initramfs.img"
    # dracut writes outside any RPM transaction, so no scriptlet labels it. The
    # base's own initramfs is 0600; match it.
    chmod 0600 "${KERNEL_DIRS[0]}/initramfs.img"
    if command -v restorecon >/dev/null 2>&1; then
        restorecon "${KERNEL_DIRS[0]}/initramfs.img" 2>/dev/null || true
    fi
    # dracut can log a failure and still exit 0, and a size check alone cannot
    # tell an empty initramfs from one missing the splash, so read the archive.
    # Assert on the theme's own watermark rather than the word "plymouth": the
    # libraries match that word while the theme is absent, and this file is
    # exactly what the payload overrides, so finding it proves the module, the
    # theme and our watermark all made it in.
    #
    # The listing goes into a variable FIRST and is matched with a here-string.
    # `lsinitrd ... | grep -q PATTERN` is a false negative under `set -o
    # pipefail`: grep -q exits on the first match, lsinitrd dies of SIGPIPE, and
    # the pipeline reports 141 -- so a perfectly good initramfs fails the check
    # (measured in a fedora-bootc:45 container: pipeline exit 141 while the
    # pattern was present).
    INITRAMFS_LISTING="$(lsinitrd "${KERNEL_DIRS[0]}/initramfs.img")"
    if ! grep -q 'usr/share/plymouth/themes/spinner/watermark.png' <<<"${INITRAMFS_LISTING}"; then
        printf 'initramfs for %s has no spinner theme watermark, so the boot splash would not appear (is plymouth + plymouth-theme-spinner in 00-desktop.txt?)\n' \
            "${KERNEL_VERSION}" >&2
        exit 1
    fi
    echo "initramfs rebuilt for ${KERNEL_VERSION}: $(stat -c %s "${KERNEL_DIRS[0]}/initramfs.img") bytes, spinner theme and watermark inside"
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
    # tailscaled: the node agent behind the Hermes Mobile app / tailnet-only
    # HTTPS access. Fedora ships the unit disabled and package presets do not
    # fire in the build container (same as sshd above); an unconfigured daemon
    # idles at boot without touching routes, DNS or the firewall.
    enable_unit tailscaled.service
    # network-online.target is a PASSIVE target: nothing activates it unless some
    # unit Wants it, and only then does its Wants=NetworkManager-wait-online run —
    # which is what finally marks it active. The flagship gets that pull from
    # flatpak-system-install.service (Wants=network-online.target), and this line
    # disables that unit on purpose. Consequence observed on the first lean boots:
    # the user-scope podman-user-wait-network-online.service (quadlet units depend
    # on it, e.g. frigate.container) polls `systemctl is-active network-online.target`
    # and died with result=timeout after 90 s, delaying the container and leaving a
    # failed unit in every session. add-wants adds the pull WITHOUT ordering, so the
    # boot does not block waiting for a connection.
    enable_unit NetworkManager-wait-online.service
    install -d /etc/systemd/system/multi-user.target.wants
    ln -sfn /usr/lib/systemd/system/network-online.target \
        /etc/systemd/system/multi-user.target.wants/network-online.target
    enable_unit virtqemud.socket
    enable_unit virtnetworkd.socket
    enable_unit btrfsmaintenance-refresh.path
    enable_unit btrfs-scrub.timer
    # The base image ships /usr/lib/systemd/system-preset/86-bootc-standard.preset
    # ("enable automatic updates by default"), so bootc-fetch-apply-updates.timer
    # is on before this script runs -- and the unit it activates is
    # `bootc upgrade --apply`, which reboots the box itself 1-3 h after a new
    # image appears (timer: OnBootSec=1h, OnUnitInactiveSec=8h,
    # RandomizedDelaySec=2h). On a daily driver that is an unattended restart in
    # the middle of work; the rpm owns both the unit and that ExecStart, so the
    # only place to change it is a drop-in. Dropping --apply keeps the useful
    # half (image pulled and queued, visible as `staged`) and leaves the reboot
    # to ostree-finalize-staged.service at the next shutdown the user asks for.
    # Flip this to `systemctl disable bootc-fetch-apply-updates.timer` instead if
    # the line should never touch the registry on its own.
    if systemctl cat bootc-fetch-apply-updates.service >/dev/null 2>&1; then
        install -d /usr/lib/systemd/system/bootc-fetch-apply-updates.service.d
        cat > /usr/lib/systemd/system/bootc-fetch-apply-updates.service.d/10-no-auto-reboot.conf <<'EOF'
# hurunagus-hyprland:lean -- stage updates, never reboot unattended.
[Service]
ExecStart=
ExecStart=/usr/bin/bootc upgrade --quiet
EOF
    fi
    # libvirt's default NAT network, baked from the RPM's own XML (the RPM's
    # %post cannot run virsh inside the build container).
    if [[ -f /usr/share/libvirt/networks/default.xml ]]; then
        install -Dm0644 /usr/share/libvirt/networks/default.xml /etc/libvirt/qemu/networks/default.xml
        install -d /etc/libvirt/qemu/networks/autostart
        ln -sfn ../default.xml /etc/libvirt/qemu/networks/autostart/default.xml
    fi
    systemctl enable add-default-user-groups.service
    # Same reasoning as the flagship: firewalld ships the kdeconnect service
    # definition but no zone includes it, and the unit is idempotent.
    systemctl enable kdeconnect-firewall.service
    systemctl --global enable add-hermes-agent.service
    # bgutil-pot + hcal: WantedBy=default.target user units, --global so users
    # can opt out per-user (see flagship; the old /etc symlinks could not).
    systemctl --global enable bgutil-pot.service
    systemctl --global enable hcal.service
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
        # Last step of the image: the payload is in, so prove every feature in
        # capabilities.tsv can actually run its backend. A wrapper without its
        # tool fails here instead of failing silently on somebody's box.
        bash /ctx/check-capabilities.sh
        ;;
    clean)
        # Runs LAST. /run/dnf and the /var caches are recreated by every dnf
        # transaction, so cleaning them inside phase_base is not enough -- that is
        # what the first build's nonempty-run-tmp lint warning was reporting.
        rm -rf /run/dnf /run/gluster \
               /var/lib/dnf /var/cache/ldconfig/aux-cache /var/cache/swcatalog \
               /var/cache/libX11 /var/cache/libvirt \
               /var/log/dnf.log /var/log/dnf.librepo.log /var/log/dnf.rpm.log /var/log/hawkey.log
        ;;
    *)
        echo "lean/build.sh: unknown phase '${PHASE}' (expected base|clean)" >&2
        exit 1
        ;;
esac
