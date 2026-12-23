# shellcheck shell=bash
# Shared build blocks for build.sh (flagship) and lean/build.sh.
#
# Sourced, never executed: both scripts run with build_files/ mounted at /ctx,
# so the flagship sources "$(dirname "${BASH_SOURCE[0]}")/common.sh" and lean
# sources the same file one level up. These blocks lived copy-pasted in both
# scripts and drifted in at least three places (bgutil arch handling, edge-tts
# placement, cleanup) -- that drift is the reason this file exists. When a
# block needs to differ per line, parameterise it here; do not fork it back
# into a build script.
#
# Everything here assumes the build container (dnf5/rpm/systemctl offline
# operations) and the caller's `set -euo pipefail`.

# Enable a unit only if it exists on this image; a present-but-unenableable
# unit is a build failure, an absent one is the caller's deliberate choice.
enable_unit() {
    local unit="$1"
    if systemctl cat "${unit}" >/dev/null 2>&1; then
        if ! systemctl enable "${unit}"; then
            echo "error: could not enable ${unit}" >&2
            return 1
        fi
    fi
}

# edge-tts vendored in a venv under /usr/lib (never pip into /usr/lib/python3,
# which a python update would strand). /usr/bin/edge-tts (system_files) is the
# wrapper every caller names. Pinned exact: an unpinned resolve floats on
# whatever PyPI serves that day. (Dependencies still float; hash-closure
# vendoring is the next step if wanted.)
vendor_edge_tts() {
    echo "::group:: Vendoring edge-tts for the Azure neural voice"
    dnf5 install -y python3-pip
    python3 -m venv /usr/lib/hurunagus/edge-tts
    /usr/lib/hurunagus/edge-tts/bin/pip install --no-cache-dir --disable-pip-version-check "edge-tts==7.4.2"
    test -x /usr/lib/hurunagus/edge-tts/bin/edge-tts
    echo "edge-tts: $(/usr/lib/hurunagus/edge-tts/bin/edge-tts --version)"
    echo "::endgroup::"
}

# Register the edge-tts module in speechd.conf. speech-dispatcher has no
# drop-in directory for its module list, so the packaged file is patched here;
# the module config itself is owned by omedora-settings. Guarded on file
# existence (a missing config is a warning), but a present file whose anchor
# lines moved fails NAMED -- a bare grep -q under set -e died mutely and the
# Azure voice vanished silently.
register_edge_tts_module() {
    echo "::group:: Registering the edge-tts speech-dispatcher module"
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
}

# yt-dlp PO token provider (Rust port): a local BotGuard minter as
# bgutil-pot.service, plugin under /usr/share/yt-dlp/plugins (the payload's
# /etc/yt-dlp.conf points yt-dlp at that directory). The binary links OpenSSL
# 3 while Fedora 45 ships OpenSSL 4, so it installs its own dependency
# (openssl3-libs, the compat package) -- measured: the first two builds of
# this block failed on libssl.so.3, and the --version check is what named it.
install_bgutil_pot() {
    local bgutil_pot_version="v0.8.1"
    local bgutil_pot_url="https://github.com/jim60105/bgutil-ytdlp-pot-provider-rs/releases/download/${bgutil_pot_version}"
    local bgutil_pot_zip_sha256="99fd83b98fa93b193d6a3b69dc74410d76e7a2b889868c54d16121cac9060344"
    local pot_asset="" pot_sha256=""
    case "$(uname -m)" in
        x86_64)  pot_asset="bgutil-pot-linux-x86_64"
                 pot_sha256="e7c264a574fa2705b6e5dc62283a8a4e80130f27b9d7e9df44e6b09aa6151a87" ;;
        aarch64) pot_asset="bgutil-pot-linux-aarch64"
                 pot_sha256="4f4a1f681dba45e695e1c14d314517da180a1fd374afd09d634fd80ef6d0284b" ;;
    esac

    if [[ -z "${pot_asset}" ]]; then
        echo "warning: no bgutil-pot build for $(uname -m); shipping without PO tokens" >&2
        return 0
    fi

    echo "::group:: PO token provider (bgutil-pot ${bgutil_pot_version}, ${pot_asset})"
    curl -fsSL -o /tmp/bgutil-pot "${bgutil_pot_url}/${pot_asset}"
    echo "${pot_sha256}  /tmp/bgutil-pot" | sha256sum -c -
    install -Dm0755 /tmp/bgutil-pot /usr/bin/bgutil-pot
    rm -f /tmp/bgutil-pot
    dnf5 install -y openssl3-libs
    # A binary that cannot run is worse than none: every resolve would report
    # the provider as present-but-broken.
    /usr/bin/bgutil-pot --version

    curl -fsSL -o /tmp/bgutil-pot-plugin.zip "${bgutil_pot_url}/bgutil-ytdlp-pot-provider-rs.zip"
    echo "${bgutil_pot_zip_sha256}  /tmp/bgutil-pot-plugin.zip" | sha256sum -c -
    mkdir -p /usr/share/yt-dlp/plugins/bgutil-ytdlp-pot-provider
    python3 -c 'import zipfile, sys; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' \
        /tmp/bgutil-pot-plugin.zip /usr/share/yt-dlp/plugins/bgutil-ytdlp-pot-provider
    rm -f /tmp/bgutil-pot-plugin.zip
    test -f /usr/share/yt-dlp/plugins/bgutil-ytdlp-pot-provider/yt_dlp_plugins/extractor/getpot_bgutil_http.py
    echo "PO token provider installed"
    echo "::endgroup::"
}

# Qt private-API pairing + stale-settle assert. QML apps link Qt's PRIVATE
# API, versioned per MINOR release: an app built in COPR against a newer Qt
# cannot install beside an older one, and dnf does not fail -- it silently
# settles for the newest build that still fits (measured: huruwave 0.2.3
# shipped while 0.4.2 was published). Forcing a Qt upgrade instead is worse
# (measured: dnf downgraded quickshell 0.3.2 -> 0.2.1 from Fedora, green).
# So: assert, never force. Callers must run this AFTER the bulk install (the
# bulk transaction can itself move Qt) and while the app COPRs are still
# enabled (the stale repoquery needs them). Args: packages whose installed
# version must equal the newest published (quickshell + the COPR apps).
#
# Every substitution ends in `|| true`: under set -ouex pipefail a grep that
# matches nothing exits 1, and on an assignment that aborts the build with no
# error line at all (measured: run 49671090057, three seconds in, mutely).
qt_check() {
    echo "::group:: Checking the Qt stack against the apps' private API"
    local qt_minor installed_shell pkg_name needed installed_pkg newest_pkg
    qt_minor="$(rpm -q --qf '%{VERSION}' qt6-qtbase 2>/dev/null | cut -d. -f1-2 || true)"
    installed_shell="$(rpm -q --qf '%{VERSION}' quickshell 2>/dev/null || true)"
    echo "  qt6-qtbase $(rpm -q --qf '%{VERSION}-%{RELEASE}' qt6-qtbase 2>/dev/null || true), quickshell ${installed_shell}"
    local mismatched=()
    while read -r pkg_name; do
        [ -n "${pkg_name}" ] || continue
        needed="$(rpm -qR "${pkg_name}" 2>/dev/null | grep -oE 'Qt_6\.[0-9]+_PRIVATE_API' | sort -u | head -1 || true)"
        if [ -n "${needed}" ] && [ "${needed}" != "Qt_${qt_minor}_PRIVATE_API" ]; then
            mismatched+=("${pkg_name}: needs ${needed}, image carries Qt ${qt_minor}")
        fi
    done < <(rpm -qa --qf '%{NAME}\n' || true)

    local stale=()
    for pkg_name in "$@"; do
        installed_pkg="$(rpm -q --qf '%{VERSION}' "${pkg_name}" 2>/dev/null || true)"
        newest_pkg="$(dnf5 -q repoquery --available --latest-limit=1 --qf '%{VERSION}' "${pkg_name}" 2>/dev/null | head -1 || true)"
        if [ -n "${installed_pkg}" ] && [ -n "${newest_pkg}" ] && [ "${newest_pkg}" != "${installed_pkg}" ]; then
            stale+=("${pkg_name} installed ${installed_pkg}, newest published ${newest_pkg}")
        fi
    done

    if [ "${#mismatched[@]}" -gt 0 ] || [ "${#stale[@]}" -gt 0 ]; then
        echo "::error::refusing to publish: Qt private-API mismatch, or a stale-settled package"
        if [ "${#mismatched[@]}" -gt 0 ]; then printf '  %s\n' "${mismatched[@]}"; fi
        if [ "${#stale[@]}" -gt 0 ]; then printf '  %s\n' "${stale[@]}"; fi
        exit 1
    fi
    echo "::endgroup::"
}

# Seed /etc/skel from the payload config tree so a brand-new user starts with
# the identical settings omarchy-hurunagus-configs replays -- one source of
# truth, no second copy to drift. Unguarded on purpose: an image whose payload
# copy step broke must go red here, not ship empty home defaults.
seed_skel() {
    echo "::group:: Seeding /etc/skel from the Hurunagus config payload"
    if [[ ! -d /usr/share/hurunagus/config ]]; then
        echo "error: /usr/share/hurunagus/config is missing; /etc/skel not seeded" >&2
        exit 1
    fi
    local entry rel
    while IFS= read -r -d '' entry; do
        rel="${entry#/usr/share/hurunagus/config/}"
        mkdir -p "/etc/skel/$(dirname -- "${rel}")"
        rm -f "/etc/skel/${rel}"
        cp -a "${entry}" "/etc/skel/${rel}"
    done < <(find /usr/share/hurunagus/config -mindepth 1 \( -type f -o -type l \) -print0)
    chown -R root:root /etc/skel
    echo "seeded $(find /usr/share/hurunagus/config -mindepth 1 \( -type f -o -type l \) | wc -l) files into /etc/skel"
    echo "::endgroup::"
}

# Generate the payload flatpaks list OmaControl's Image page reads, from the single
# repo-root source (the flagship Containerfile ships that same file to the
# ublue path). $1 = source list (default: the /ctx copy both Containerfiles
# stage in).
generate_payload_flatpaks() {
    local source_list="${1:-/ctx/system-flatpaks.list}"
    {
        echo "# Flatpaks this image suggests. OmaControl's Image page reads this file;"
        echo "# nothing is installed unless someone ticks it. Installs are --user."
        echo "# Format: one flatpak id per line, optional '  # summary' after it."
        cat "${source_list}"
    } > /usr/share/hurunagus/flatpaks.list
}

# Mirror the Hurunagus SDDM theme into Omarchy's default slot, so
# omarchy-plymouth-set --refresh-sddm / omarchy-refresh-sddm (which copy
# /usr/share/omarchy/default/sddm/omarchy over the live theme) keep the user
# picker and branding instead of reverting to stock.
mirror_sddm_theme() {
    echo "::group:: Mirroring the Hurunagus SDDM theme into Omarchy's defaults"
    mkdir -p /usr/share/omarchy/default/sddm
    rm -rf /usr/share/omarchy/default/sddm/omarchy
    chown -R root:root /usr/share/sddm/themes/omarchy
    chmod -R go-w /usr/share/sddm/themes/omarchy
    cp -a /usr/share/sddm/themes/omarchy /usr/share/omarchy/default/sddm/omarchy
    chown -R root:root /usr/share/omarchy/default/sddm/omarchy
    chmod -R go-w /usr/share/omarchy/default/sddm/omarchy
    echo "::endgroup::"
}
